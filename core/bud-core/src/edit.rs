//! Every edit the views make, as a file operation first and an index change second (ADR-001 §5).
//!
//! The file system step runs before the index is touched, so a failed write or rename changes no
//! row. A bud is a Markdown file plus an optional sibling folder of the same name that holds its
//! children; operations that move or rename the file carry the folder with it, and the rows of
//! every descendant follow.

use crate::attachments;
use crate::frontmatter;
use crate::lock;
use crate::scan;
use crate::{
    insert_row, links, tags, Error, Kind, Place, Placement, Properties, Result, State, Vault,
};
use crate::{read_bud, Bud, SELECT};
use rusqlite::{params, Connection, OptionalExtension};
use std::collections::HashSet;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

const TRASH: &str = ".trash";

/// The properties a bud's row holds, as its file writes them.
fn properties(bud: &Bud) -> Properties {
    Properties {
        state: bud.state,
        when: bud.when.clone(),
        due: bud.due.clone(),
        pinned: bud.pinned,
        created: bud.created.clone(),
        source: bud.source.clone(),
        from: bud.from.clone(),
        from_state: bud.from_state.clone(),
        emoji: bud.emoji.clone(),
        length: bud.length,
        closed: bud.closed.clone(),
        closed_from: bud.closed_from.clone(),
        order: bud.order,
        sort: bud.sort.clone(),
        folder: bud.folder && bud.path.ends_with(".md"),
    }
}

/// Whether `bud` is a child of `under`: a bud's path, a place's name, or none for the top of
/// Everything, where finished chapters stand among the areas.
fn is_child(bud: &Bud, under: Option<&str>) -> bool {
    let top = bud.parent.is_none();
    match under {
        None => top && matches!(bud.place, Place::Everything | Place::Archive),
        Some("Inbox") => top && bud.place == Place::Inbox,
        Some("Archive") => top && bud.place == Place::Archive,
        Some("Warehouse") => top && bud.place == Place::Warehouse,
        Some(path) => bud.parent.as_deref() == Some(path),
    }
}

/// The longest file name, in bytes, less room for a taken name's " 99", the ".md" and the dot and
/// ".tmp" of the file [`write_atomic`] writes first.
const MAX_NAME: usize = 255 - ". 99.md.tmp".len();

/// A title as a file name: `/ \ : * ? " < > |`, control characters and leading dots become a
/// space, then the ends are trimmed. A name too long for the file system is cut on a character
/// boundary and loses the spaces and dots it then ends with. Nothing left means "Untitled".
pub fn sanitize_filename(title: &str) -> String {
    let replaced: String = title
        .chars()
        .map(|c| {
            if "/\\:*?\"<>|".contains(c) || c.is_control() {
                ' '
            } else {
                c
            }
        })
        .collect();
    let mut name = replaced.trim();
    loop {
        let next = name.trim_start_matches('.').trim();
        if next.len() == name.len() {
            break;
        }
        name = next;
    }
    if name.len() > MAX_NAME {
        let mut end = MAX_NAME;
        while !name.is_char_boundary(end) {
            end -= 1;
        }
        name = name[..end].trim_end_matches([' ', '.']);
    }
    if name.is_empty() {
        "Untitled".to_string()
    } else {
        name.to_string()
    }
}

/// `1970-01-01T00:00:00Z` for second zero.
fn iso_utc(secs: i64) -> String {
    let days = secs.div_euclid(86_400);
    let rem = secs.rem_euclid(86_400);
    // Days since the epoch to a civil date (proleptic Gregorian).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
        rem / 3600,
        rem % 3600 / 60,
        rem % 60
    )
}

/// How long since the epoch the clock says it is; zero for a clock set before it.
pub(crate) fn since_epoch() -> std::time::Duration {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
}

/// The clock, in whole seconds since the epoch.
pub(crate) fn now_secs() -> i64 {
    i64::try_from(since_epoch().as_secs()).unwrap_or(i64::MAX)
}

fn now_iso() -> String {
    iso_utc(now_secs())
}

/// Write `text` to a temp file in the same folder, then rename it over `target`.
pub(crate) fn write_atomic(target: &Path, text: &str) -> std::io::Result<()> {
    // A dot name, which a scan skips, in the same folder so the rename stays on one volume.
    let mut name = std::ffi::OsString::from(".");
    name.push(target.file_name().unwrap_or_default());
    name.push(".tmp");
    let tmp = target.with_file_name(name);
    std::fs::write(&tmp, text)?;
    if let Err(err) = std::fs::rename(&tmp, target) {
        let _ = std::fs::remove_file(&tmp);
        return Err(err);
    }
    Ok(())
}

pub(crate) fn mtime_of(path: &Path) -> i64 {
    std::fs::metadata(path)
        .ok()
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// `a/b.md` → `a/b`; a folder bud's path is already its folder.
fn dir_of(path: &str) -> &str {
    path.strip_suffix(".md").unwrap_or(path)
}

fn join(dir: &str, name: &str) -> String {
    if dir.is_empty() {
        name.to_string()
    } else {
        format!("{dir}/{name}")
    }
}

/// Folders created on the way to `dir` that no file claims are buds of their own, as a rescan
/// would find them; give each a row.
fn ensure_folders(root: &Path, conn: &Connection, dir: &str) -> Result<()> {
    let mut acc = String::new();
    for (i, part) in dir.split('/').filter(|p| !p.is_empty()).enumerate() {
        let parent_dir = acc.clone();
        acc = join(&acc, part);
        if i == 0 && scan::RESERVED.contains(&part) {
            continue;
        }
        if scan::sibling_file(root, Path::new(&acc)).exists() {
            continue;
        }
        let known: Option<i64> = conn
            .query_row("SELECT 1 FROM buds WHERE path = ?1", params![acc], |r| {
                r.get(0)
            })
            .optional()?;
        if known.is_some() {
            continue;
        }
        let parent = scan::parent_bud(root, Path::new(&parent_dir));
        let row = Placement {
            path: &acc,
            parent: parent.as_deref(),
            title: part,
            place: scan::place_of(Path::new(&acc)),
            mtime: mtime_of(&root.join(&acc)),
        };
        insert_row(conn, &row, &Properties::default(), None, "")?;
    }
    Ok(())
}

/// What a relocation tells the trash's record of the names it gave numbers to.
enum TrashNote<'a> {
    Nothing,
    /// The bud went to the trash, with the name it had when the trash gave it a number.
    Trashed(Option<&'a str>),
    /// The bud left the trash.
    Restored,
}

impl Vault {
    /// Create `<parent folder>/<title>.md`: the root for none, `Inbox`, `Archive` or `Warehouse` for a place,
    /// else the folder beside the parent bud's file, made when it is not there yet. The file has
    /// `created` now, `state: open` for a to-do, `source` when given and an empty body. A taken
    /// name gets " 2", " 3". Returns the new bud's path.
    pub fn create(
        &mut self,
        parent: Option<&str>,
        title: &str,
        kind: Kind,
        source: Option<&str>,
    ) -> Result<String> {
        self.make(parent, title, kind, source, None)
    }

    /// `create` with the `from` key already in the first write, so a planted bud is never
    /// on disk without it.
    fn make(
        &mut self,
        parent: Option<&str>,
        title: &str,
        kind: Kind,
        source: Option<&str>,
        from: Option<&str>,
    ) -> Result<String> {
        let dir = self.parent_dir(parent)?;
        let base = sanitize_filename(title);
        std::fs::create_dir_all(self.root.join(&dir))?;
        let mut name = base.clone();
        let mut n = 2;
        while self.taken(&join(&dir, &name)) {
            name = format!("{base} {n}");
            n += 1;
        }
        let path = format!("{}.md", join(&dir, &name));
        let props = Properties {
            state: (kind == Kind::Todo).then_some(State::Open),
            created: Some(now_iso()),
            source: source.map(str::to_string),
            from: from.map(str::to_string),
            ..Default::default()
        };
        let text = frontmatter::write("", &props);
        let absolute = self.root.join(&path);
        write_atomic(&absolute, &text)?;

        let bud_parent = scan::parent_bud(&self.root, Path::new(&dir));
        let row = Placement {
            path: &path,
            parent: bud_parent.as_deref(),
            title: &name,
            place: scan::place_of(Path::new(&path)),
            mtime: mtime_of(&absolute),
        };
        lock(&self.written).insert(path.clone(), row.mtime);
        let mut conn = lock(&self.conn);
        let tx = conn.transaction()?;
        ensure_folders(&self.root, &tx, &dir)?;
        insert_row(&tx, &row, &props, None, "")?;
        tx.commit()?;
        Ok(path)
    }

    /// Replace the body of a bud and keep its frontmatter byte for byte. A bud that is only a
    /// folder gets its file first.
    pub fn set_body(&mut self, path: &str, text: &str) -> Result<()> {
        self.bud(path)?
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        let mut path = path.to_string();
        if !path.ends_with(".md") {
            self.set_properties(&path, &Properties::default())?;
            path.push_str(".md");
        }
        let absolute = self.root.join(&path);
        let old = std::fs::read_to_string(&absolute)?;
        let (yaml, body) = frontmatter::split(&old);
        let head = &old[..old.len() - body.len()];
        write_atomic(&absolute, &format!("{head}{text}"))?;
        let mtime = mtime_of(&absolute);
        lock(&self.written).insert(path.clone(), mtime);
        let mut conn = lock(&self.conn);
        let tx = conn.transaction()?;
        tx.execute(
            "UPDATE buds SET body = ?1, mtime = ?2 WHERE path = ?3",
            params![text, mtime, path],
        )?;
        links::relink(&tx, &path, text)?;
        tags::retag(&tx, &path, yaml, text)?;
        tx.commit()?;
        Ok(())
    }

    /// Rename a bud: its file and its sibling folder together, and every descendant row follows.
    /// Returns the new path. A name that is taken is an error.
    pub fn rename(&mut self, path: &str, new_title: &str) -> Result<String> {
        let dir = dir_of(path);
        let parent_dir = dir.rsplit_once('/').map_or("", |(parent, _)| parent);
        let new_dir = join(parent_dir, &sanitize_filename(new_title));
        self.relocate(path, &new_dir)
    }

    /// Move a bud under `new_parent` (a bud's path, `Inbox`, `Archive`, `Warehouse`, or none for the root),
    /// with its folder and descendants. Returns the new path. Moving a bud into itself or one of
    /// its own descendants is an error.
    pub fn move_to(&mut self, path: &str, new_parent: Option<&str>) -> Result<String> {
        let parent_dir = self.parent_dir(new_parent)?;
        let dir = dir_of(path);
        let leaf = dir.rsplit_once('/').map_or(dir, |(_, leaf)| leaf);
        let new_dir = join(&parent_dir, leaf);
        self.relocate(path, &new_dir)
    }

    /// Move a bud and its folder to `.trash/<same relative path>`. The rows get `place = trash`.
    /// When the trash already holds that name, the bud takes the first free one with a number,
    /// " 2", " 3", as a move in the Finder does, and the trash keeps the name it had for its
    /// restore. Returns the trashed path.
    pub fn trash(&mut self, path: &str) -> Result<String> {
        if dir_of(path) == TRASH || path.starts_with(".trash/") {
            return Err(Error::Invalid(format!("already in the trash: {path}")));
        }
        // The trash can be emptied, and a repository is never Bud's to delete.
        if scan::is_repository(&self.root.join(dir_of(path))) {
            return Err(Error::Invalid(format!("holds a repository: {path}")));
        }
        let wanted = join(TRASH, dir_of(path));
        let free = self.free_dir(&wanted);
        let own = wanted
            .rsplit_once('/')
            .map_or(wanted.as_str(), |(_, leaf)| leaf);
        let note = TrashNote::Trashed((free != wanted).then_some(own));
        self.relocate_noting(path, &free, note)
    }

    /// Move a trashed bud and its folder back to where it was. A bud the trash gave a number goes
    /// back under its own name when that is free, else under the numbered one; a name taken
    /// there gets the next free number. Returns the restored path.
    pub fn restore(&mut self, path: &str) -> Result<String> {
        let old_dir = dir_of(path);
        let Some(trashed_dir) = old_dir.strip_prefix(".trash/") else {
            return Err(Error::Invalid(format!("not in the trash: {path}")));
        };
        let own_dir = self.own_names(trashed_dir)?;
        let new_dir = if self.taken(&own_dir) {
            // Under its own folders, with the name the trash gave it and the next free number.
            let leaf = trashed_dir
                .rsplit_once('/')
                .map_or(trashed_dir, |(_, leaf)| leaf);
            let parent = own_dir.rsplit_once('/').map_or("", |(parent, _)| parent);
            self.free_dir(&join(parent, leaf))
        } else {
            own_dir
        };
        let restored = self.relocate_noting(path, &new_dir, TrashNote::Restored)?;
        self.prune_trash(old_dir)?;
        Ok(restored)
    }

    /// The folder a trashed bud's folder had before the trash, `trashed_dir` with no `.trash/`:
    /// every step of it that the trash gave a number, the bud's own or a parent's, takes back
    /// the name it had.
    fn own_names(&self, trashed_dir: &str) -> Result<String> {
        let conn = lock(&self.conn);
        let mut at = TRASH.to_string();
        let mut own = String::new();
        for part in trashed_dir.split('/') {
            at = join(&at, part);
            let name: Option<String> = conn
                .query_row(
                    "SELECT name FROM trash_names WHERE path = ?1 OR path = ?2",
                    params![format!("{at}.md"), at],
                    |r| r.get(0),
                )
                .optional()?;
            own = join(&own, name.as_deref().unwrap_or(part));
        }
        Ok(own)
    }

    /// Remove a trashed bud for good: its file and its folder first, then its row and every row
    /// below it. A bud outside the trash is refused. Its document stays until the next sync, which
    /// deletes it from the tree; a peer that merges that tree removes the bud from its own trash.
    pub fn delete_forever(&mut self, path: &str) -> Result<()> {
        if !dir_of(path).starts_with(".trash/") {
            return Err(Error::Invalid(format!("not in the trash: {path}")));
        }
        self.bud(path)?
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        self.purge(path)
    }

    /// Remove a bud's file, its folder and their rows. A file already gone counts as removed. When
    /// the folder cannot be removed whole, the rows of what did go below it are dropped before the
    /// error is returned, and the bud's own row stays, so a retry finds it and only what is left.
    pub(crate) fn purge(&mut self, path: &str) -> Result<()> {
        let dir = dir_of(path);
        if path.ends_with(".md") {
            match std::fs::remove_file(self.root.join(path)) {
                Err(err) if err.kind() != std::io::ErrorKind::NotFound => return Err(err.into()),
                _ => {}
            }
        }
        let folder = self.root.join(dir);
        let removed = if folder.is_dir() {
            std::fs::remove_dir_all(&folder)
        } else {
            Ok(())
        };

        {
            let mut conn = lock(&self.conn);
            let tx = conn.transaction()?;
            if removed.is_ok() {
                tx.execute(
                    "DELETE FROM buds WHERE path = ?1 OR path = ?2
                     OR substr(path, 1, length(?2) + 1) = ?2 || '/'",
                    params![path, dir],
                )?;
                attachments::remove_under(&tx, dir)?;
                tx.execute(
                    "DELETE FROM trash_names WHERE path = ?1
                     OR substr(path, 1, length(?2) + 1) = ?2 || '/'",
                    params![path, dir],
                )?;
            } else {
                let rows: Vec<String> = {
                    let mut stmt = tx.prepare(
                        "SELECT path FROM buds WHERE path = ?1 OR path = ?2
                         OR substr(path, 1, length(?2) + 1) = ?2 || '/'",
                    )?;
                    let found = stmt.query_map(params![path, dir], |r| r.get(0))?;
                    found.collect::<std::result::Result<_, _>>()?
                };
                let gone = |row: &&String| row.as_str() != path && !self.root.join(row).exists();
                for row in rows.iter().filter(gone) {
                    tx.execute("DELETE FROM buds WHERE path = ?1", params![row])?;
                }
                let left = scan::walk_under(&self.root, Path::new(dir))?.pictures;
                attachments::sync(&tx, dir, &left)?;
            }
            tx.commit()?;
        }
        removed?;
        self.prune_trash(dir)
    }

    /// Remove every bud in the trash for good.
    pub fn empty_trash(&mut self) -> Result<()> {
        for bud in self.roots(Place::Trash)? {
            self.delete_forever(&bud.path)?;
        }
        Ok(())
    }

    /// Folders the trash only held for the sake of the bud that left `dir` go with it, and so do
    /// their rows. A folder with a document is a bud that was trashed on purpose and stays, empty
    /// or not.
    fn prune_trash(&self, dir: &str) -> Result<()> {
        let mut dir = dir.rsplit_once('/').map_or("", |(parent, _)| parent);
        while dir.contains('/') {
            let kept: bool = lock(&self.conn).query_row(
                "SELECT EXISTS (SELECT 1 FROM docs WHERE path = ?1)",
                params![dir],
                |r| r.get(0),
            )?;
            if kept || std::fs::remove_dir(self.root.join(dir)).is_err() {
                break;
            }
            lock(&self.conn).execute("DELETE FROM buds WHERE path = ?1", params![dir])?;
            dir = dir.rsplit_once('/').map_or("", |(parent, _)| parent);
        }
        Ok(())
    }

    /// Set `state: open|done` on one bud; none removes it and makes the bud a note. Its children
    /// are untouched.
    pub fn set_state(&mut self, path: &str, state: Option<State>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.state = state;
        self.set_properties(path, &props)
    }

    /// Pin or unpin one bud.
    pub fn set_pinned(&mut self, path: &str, pinned: bool) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.pinned = pinned;
        self.set_properties(path, &props)
    }

    /// Set `when` on one bud: a day (`YYYY-MM-DD`) or a moment with its offset
    /// (`2026-11-30T14:00:00-03:00`), which every device reads as the same instant; none or an
    /// empty day removes it.
    pub fn set_when(&mut self, path: &str, when: Option<&str>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.when = when.filter(|day| !day.is_empty()).map(str::to_string);
        self.set_properties(path, &props)
    }

    /// Set `due` (`YYYY-MM-DD`) on one bud; none or an empty day removes it.
    pub fn set_due(&mut self, path: &str, due: Option<&str>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.due = due.filter(|day| !day.is_empty()).map(str::to_string);
        self.set_properties(path, &props)
    }

    /// Set `created` (an ISO moment, `2026-10-02T11:00:00Z`) on one bud, for a bud brought in
    /// from elsewhere that keeps the moment it was first made; none or an empty one removes it.
    pub fn set_created(&mut self, path: &str, created: Option<&str>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.created = created
            .filter(|moment| !moment.is_empty())
            .map(str::to_string);
        self.set_properties(path, &props)
    }

    /// Set `from-state` on a planted bud (`moved 2026-11-05T21:00:00Z`, `cancelled`, `closed`,
    /// `gone`); none or an empty one removes it.
    pub fn set_from_state(&mut self, path: &str, state: Option<&str>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.from_state = state.filter(|s| !s.is_empty()).map(str::to_string);
        self.set_properties(path, &props)
    }

    /// Set `emoji` on one bud: one emoji, as in `🚀`; none or an empty one removes it. A text
    /// that is not one emoji is refused. A bud that is only a folder gets its file first.
    pub fn set_emoji(&mut self, path: &str, emoji: Option<&str>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.emoji = emoji.filter(|e| !e.is_empty()).map(str::to_string);
        self.set_properties(path, &props)
    }

    /// Set `length` on one bud, in minutes, from one to [`crate::MAX_LENGTH`]; none removes it.
    /// A length outside that is refused.
    pub fn set_length(&mut self, path: &str, minutes: Option<u32>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.length = minutes;
        self.set_properties(path, &props)
    }

    /// Set `closed` (`YYYY-MM-DD`) and `closed-from` (an area's path) on one bud: the day it was
    /// closed into the Archive and the area it left. None or an empty one removes each.
    pub fn set_closed(
        &mut self,
        path: &str,
        closed: Option<&str>,
        from: Option<&str>,
    ) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.closed = closed.filter(|day| !day.is_empty()).map(str::to_string);
        props.closed_from = from.filter(|p| !p.is_empty()).map(str::to_string);
        self.set_properties(path, &props)
    }

    /// Set `sort` on a folder: how it sorts what it holds, one of [`frontmatter::SORTS`]; none
    /// removes it. Any other value is refused. A bud that is only a folder gets its file first.
    pub fn set_sort(&mut self, path: &str, sort: Option<&str>) -> Result<()> {
        let mut props = self.properties_of(path)?;
        props.sort = sort.map(str::to_string);
        self.set_properties(path, &props)
    }

    fn properties_of(&self, path: &str) -> Result<Properties> {
        let bud = self
            .bud(path)?
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        Ok(properties(&bud))
    }

    /// Put the children of `under` in the order of `paths`: each gets `order: 1..n` in that
    /// sequence, and only the files whose number changes are written, each with only its
    /// `order` line changed: what else the file says stays as it is on disk. `under` is a bud's
    /// path, `Inbox`, `Archive`, `Warehouse`, or none for the top of Everything, whose finished
    /// chapters stand among the areas. A path that is gone, or not a child of `under`, is
    /// skipped; a child left out keeps what it has. A bud that is only a folder gets its file
    /// beside the folder, frontmatter only.
    pub fn reorder(&mut self, paths: &[String], under: Option<&str>) -> Result<()> {
        let mut seen = HashSet::new();
        let mut changes = Vec::new();
        let mut number = 0;
        for path in paths {
            let Some(bud) = self.bud(path)? else {
                continue;
            };
            if !is_child(&bud, under) || !seen.insert(path.as_str()) {
                continue;
            }
            number += 1;
            changes.push((bud, Some(number)));
        }
        self.write_orders(changes)
    }

    /// Take `order` off the children of `under` (as in [`Vault::reorder`]), so they sort by name
    /// again: every child, or only the ones `only` names. Only the files that have it are
    /// written.
    pub fn clear_order(&mut self, under: Option<&str>, only: Option<&[String]>) -> Result<()> {
        let changes = self
            .children_of(under)?
            .into_iter()
            .filter(|bud| only.is_none_or(|paths| paths.contains(&bud.path)))
            .map(|bud| (bud, None))
            .collect();
        self.write_orders(changes)
    }

    /// The children of `under`, as [`Vault::reorder`] reads it.
    fn children_of(&self, under: Option<&str>) -> Result<Vec<Bud>> {
        Ok(match under {
            None => {
                let mut top = self.roots(Place::Everything)?;
                top.extend(self.roots(Place::Archive)?);
                top
            }
            Some("Inbox") => self.roots(Place::Inbox)?,
            Some("Archive") => self.roots(Place::Archive)?,
            Some("Warehouse") => self.roots(Place::Warehouse)?,
            Some(path) => self.children(path)?,
        })
    }

    /// Set `order` on each bud's file as its own frontmatter reads it, so an edit made on disk
    /// since the last scan is kept, then let their rows follow in one transaction. A file whose
    /// number is already the one wanted is not written. When a file cannot be read or written,
    /// the ones written before it still get their rows and the error is returned.
    fn write_orders(&mut self, changes: Vec<(Bud, Option<i64>)>) -> Result<()> {
        let mut written = Vec::with_capacity(changes.len());
        let mut failed = None;
        for (bud, order) in changes {
            let text = if bud.path.ends_with(".md") {
                match std::fs::read_to_string(self.root.join(&bud.path)) {
                    Ok(text) => text,
                    Err(err) => {
                        failed = Some(err.into());
                        break;
                    }
                }
            } else {
                String::new()
            };
            let mut props = frontmatter::split(&text)
                .0
                .map(frontmatter::parse)
                .unwrap_or_default();
            if props.order == order {
                continue;
            }
            props.order = order;
            // A folder's file made here carries the folder's mark.
            props.folder |= !bud.path.ends_with(".md");
            let text = frontmatter::write(&text, &props);
            match self.put_file(&bud.path, &text) {
                Ok(mtime) => written.push((bud, text, props, mtime)),
                Err(err) => {
                    failed = Some(err);
                    break;
                }
            }
        }
        if !written.is_empty() {
            let mut conn = lock(&self.conn);
            let tx = conn.transaction()?;
            for (bud, text, props, mtime) in &written {
                crate::index_written(&tx, bud, text, Some(props), *mtime)?;
            }
            tx.commit()?;
        }
        match failed {
            Some(err) => Err(err),
            None => Ok(()),
        }
    }

    /// The bud planted from a source item, by its `from:` key (`mail:M1234`), if there is one
    /// outside the trash.
    pub fn planted(&self, from: &str) -> Result<Option<Bud>> {
        let conn = lock(&self.conn);
        let mut stmt = conn.prepare(&format!(
            "{SELECT} WHERE planted_from = ?1 AND place NOT IN {} ORDER BY path LIMIT 1",
            hidden_places!()
        ))?;
        Ok(stmt.query_row(params![from], read_bud).optional()?)
    }

    /// Plant a source item: a new bud under `parent` (as in [`Vault::create`]) that carries
    /// `from:`. An item already planted is not planted twice: the bud that has it is returned
    /// instead. Returns the bud's path and whether it is new.
    pub fn plant(
        &mut self,
        parent: Option<&str>,
        title: &str,
        kind: Kind,
        from: &str,
    ) -> Result<(String, bool)> {
        if let Some(bud) = self.planted(from)? {
            return Ok((bud.path, false));
        }
        let path = self.make(parent, title, kind, None, Some(from))?;
        Ok((path, true))
    }

    /// The folder that holds the children of `parent`.
    pub(crate) fn parent_dir(&self, parent: Option<&str>) -> Result<String> {
        match parent {
            None => Ok(String::new()),
            Some(place @ ("Inbox" | "Archive" | "Warehouse")) => Ok(place.to_string()),
            Some(path) => {
                self.bud(path)?
                    .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
                let dir = dir_of(path);
                // A bud's folder that is a repository is not Bud's to write into.
                if scan::repository_of(&self.root, Path::new(dir)).is_some() {
                    return Err(Error::Invalid(format!("inside a repository: {path}")));
                }
                Ok(dir.to_string())
            }
        }
    }

    /// Whether a file or a folder already has this name (path without `.md`).
    fn taken(&self, path_without_ext: &str) -> bool {
        self.root.join(format!("{path_without_ext}.md")).exists()
            || self.root.join(path_without_ext).exists()
    }

    /// `dir` when no file or folder has its name, else the first free one with a number after
    /// it: `a/Test` → `a/Test 2`, `a/Test 3`.
    fn free_dir(&self, dir: &str) -> String {
        if !self.taken(dir) {
            return dir.to_string();
        }
        let mut n = 2;
        loop {
            let numbered = format!("{dir} {n}");
            if !self.taken(&numbered) {
                return numbered;
            }
            n += 1;
        }
    }

    /// Move a bud so its folder is `new_dir`. The files move first and the rows only once they
    /// have; a file that cannot move leaves every row as it was.
    fn relocate(&mut self, old: &str, new_dir: &str) -> Result<String> {
        self.relocate_noting(old, new_dir, TrashNote::Nothing)
    }

    /// `relocate`, keeping the names the trash gave numbers to in the same transaction as the
    /// rows, so a bud never sits numbered in the trash without the name it had.
    fn relocate_noting(&mut self, old: &str, new_dir: &str, note: TrashNote) -> Result<String> {
        self.bud(old)?
            .ok_or_else(|| Error::NoSuchBud(old.to_string()))?;
        let is_file = old.ends_with(".md");
        let old_dir = dir_of(old);
        let new_path = if is_file {
            format!("{new_dir}.md")
        } else {
            new_dir.to_string()
        };
        if new_path == old {
            return Ok(new_path);
        }
        if new_dir.starts_with(&format!("{old_dir}/")) {
            return Err(Error::Invalid(format!("{old} cannot move into itself")));
        }
        if self.taken(new_dir) {
            return Err(Error::Exists(new_path));
        }
        let (parent_dir, name) = new_dir.rsplit_once('/').unwrap_or(("", new_dir));
        std::fs::create_dir_all(self.root.join(parent_dir))?;

        let old_file = self.root.join(old);
        let new_file = self.root.join(&new_path);
        std::fs::rename(&old_file, &new_file)?;
        let old_folder = self.root.join(old_dir);
        if is_file && old_folder.is_dir() {
            if let Err(err) = std::fs::rename(&old_folder, self.root.join(new_dir)) {
                let _ = std::fs::rename(&new_file, &old_file);
                return Err(err.into());
            }
        }

        let rows: Vec<(String, Option<String>)> = {
            let conn = lock(&self.conn);
            let mut stmt = conn.prepare("SELECT path, parent FROM buds")?;
            let found = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        let bud_parent = scan::parent_bud(&self.root, Path::new(parent_dir));
        let prefix = format!("{old_dir}/");
        let follow = |p: &str| -> Option<String> {
            if p == old {
                Some(new_path.clone())
            } else {
                p.strip_prefix(&prefix)
                    .map(|rest| format!("{new_dir}/{rest}"))
            }
        };
        let place = scan::place_of(Path::new(&new_path));
        let mut conn = lock(&self.conn);
        let tx = conn.transaction()?;
        ensure_folders(&self.root, &tx, parent_dir)?;
        for (path, parent) in &rows {
            let Some(path_now) = follow(path) else {
                continue;
            };
            let (parent_now, title) = if path == old {
                (bud_parent.clone(), Some(name))
            } else {
                (parent.as_deref().and_then(follow).or(parent.clone()), None)
            };
            tx.execute(
                "UPDATE buds SET path = ?1, parent = ?2, place = ?3, title = COALESCE(?4, title)
                 WHERE path = ?5",
                params![path_now, parent_now, place.as_str(), title, path],
            )?;
            tx.execute(
                "UPDATE docs SET path = ?1 WHERE path = ?2",
                params![path_now, path],
            )?;
        }
        // The pictures in the bud's folder moved with it.
        attachments::relocate(&tx, old_dir, new_dir)?;
        match note {
            TrashNote::Nothing => {}
            TrashNote::Trashed(name) => {
                tx.execute("DELETE FROM trash_names WHERE path = ?1", params![new_path])?;
                if let Some(name) = name {
                    tx.execute(
                        "INSERT INTO trash_names (path, name) VALUES (?1, ?2)",
                        params![new_path, name],
                    )?;
                }
            }
            TrashNote::Restored => {
                tx.execute("DELETE FROM trash_names WHERE path = ?1", params![old])?;
            }
        }
        tx.commit()?;
        // A finished chapter names the area it left by path: it follows the area too.
        let chapters: Vec<(String, Option<String>, String)> = {
            let mut stmt = conn.prepare(
                "SELECT path, closed, closed_from FROM buds WHERE closed_from IS NOT NULL",
            )?;
            let found = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        drop(conn);
        for (path, closed, from) in chapters {
            if let Some(now) = follow(&from) {
                // The move has happened: a chapter that cannot be written keeps the old path.
                let _ = self.set_closed(&path, closed.as_deref(), Some(&now));
            }
        }
        Ok(new_path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso_dates() {
        assert_eq!(iso_utc(0), "1970-01-01T00:00:00Z");
        assert_eq!(iso_utc(1_700_000_000), "2023-11-14T22:13:20Z");
        assert_eq!(iso_utc(1_709_164_800), "2024-02-29T00:00:00Z");
    }
}
