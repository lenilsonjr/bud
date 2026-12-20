//! bud-core: a vault is a folder of Markdown files; SQLite is the index that follows it.
//!
//! The files are the only truth (ADR-001). This crate opens a vault folder, walks it into an
//! index kept outside the vault (the buds, and the pictures they embed), and answers the queries
//! the views need. The only write into the
//! vault are the edits in [`Vault::create`], [`Vault::set_body`], [`Vault::set_properties`],
//! [`Vault::rename`], [`Vault::move_to`], [`Vault::trash`] and [`Vault::restore`]: each changes
//! the file first and the index row after.

/// The places no listing of buds shows, as SQL for `place NOT IN`: the Trash and the journal.
/// `hidden_places!(warehouse)` leaves the Warehouse's templates out too.
macro_rules! hidden_places {
    () => {
        "('trash', 'journal')"
    };
    (warehouse) => {
        "('trash', 'journal', 'warehouse')"
    };
}

mod attachments;
mod edit;
mod emoji;
mod frontmatter;
mod journal;
mod links;
mod listing;
mod peer;
mod prose;
mod query;
mod scan;
mod sync;
mod tags;
mod watch;
mod words;

pub use edit::sanitize_filename;
pub use emoji::is_emoji;
pub use frontmatter::{
    layout as frontmatter_layout, parse as parse_frontmatter, split as split_frontmatter,
    write as write_frontmatter, write_layout as write_frontmatter_layout, Layout, Properties,
    MAX_LENGTH,
};

use rusqlite::{params, Connection, OptionalExtension, Row as SqlRow};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};

pub use attachments::Attachment;
pub use journal::{JournalLine, JOURNAL};
pub use links::Progress;
pub use links::{Embed, Link};
pub use listing::{FileEntry, Listing, Repository};
pub use peer::{
    Identity, JoinRequest, Node, NodeEvent, NodeListener, NodeOptions, NodeState, PeerInfo, Qr,
    Relay, RotateReport, RotationOutcome, Ticket, NODE_KEY_FILE, SESSION_TIMEOUT,
};
pub use query::{AreaNext, Counts, Day, Hit, Lens, Project, Row};
pub use sync::{Heads, SyncReport, Updates};
pub use tags::{TagCount, TagEdit, TagOrigin};
pub use watch::{VaultListener, Watch};

const SCHEMA: &str = include_str!("schema.sql");
const SCHEMA_VERSION: i64 = 15;
/// How many entries of the change log are kept: the newest. A revision older than what is left
/// gets no answer from [`Vault::changes_since`], and its caller reads everything again.
const CHANGES_KEPT: i64 = 10_000;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("sqlite: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("io: {0}")]
    Io(#[from] std::io::Error),
    #[error("not a folder: {0}")]
    NotAFolder(PathBuf),
    #[error("no such bud: {0}")]
    NoSuchBud(String),
    #[error("already exists: {0}")]
    Exists(String),
    #[error("not allowed: {0}")]
    Invalid(String),
    /// The connection to a peer or a stream on it failed, as against a refusal of this node's
    /// own, such as a message that does not open.
    #[error("peer: the link failed: {0}")]
    Link(String),
    #[error("watch: {0}")]
    Watch(String),
}

pub type Result<T> = std::result::Result<T, Error>;

/// A bud with `state` is a to-do; without it, a note (ADR-002 §3).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Note,
    Todo,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum State {
    Open,
    Done,
}

/// Where a bud lives: the tree of threads, or one of the reserved folders (ADR-002 §7).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Place {
    Everything,
    Inbox,
    Archive,
    /// The Library's Warehouse: templates, kept out of the lenses until a copy is stamped.
    Warehouse,
    Trash,
    /// The journal: one file per date. Synced like any bud, never listed as one.
    Journal,
}

impl Kind {
    pub fn as_str(self) -> &'static str {
        match self {
            Kind::Note => "note",
            Kind::Todo => "todo",
        }
    }

    pub fn parse(text: &str) -> Option<Kind> {
        match text {
            "note" => Some(Kind::Note),
            "todo" => Some(Kind::Todo),
            _ => None,
        }
    }
}

impl State {
    pub fn as_str(self) -> &'static str {
        match self {
            State::Open => "open",
            State::Done => "done",
        }
    }

    pub fn parse(text: &str) -> Option<State> {
        match text {
            "open" => Some(State::Open),
            "done" => Some(State::Done),
            _ => None,
        }
    }
}

impl Place {
    pub fn as_str(self) -> &'static str {
        match self {
            Place::Everything => "everything",
            Place::Inbox => "inbox",
            Place::Archive => "archive",
            Place::Warehouse => "warehouse",
            Place::Trash => "trash",
            Place::Journal => "journal",
        }
    }

    /// The place a column of the index holds; Everything for one it does not know.
    pub(crate) fn from_column(text: &str) -> Place {
        Place::parse(text).unwrap_or(Place::Everything)
    }

    pub fn parse(text: &str) -> Option<Place> {
        match text {
            "everything" => Some(Place::Everything),
            "inbox" => Some(Place::Inbox),
            "archive" => Some(Place::Archive),
            "warehouse" => Some(Place::Warehouse),
            "trash" => Some(Place::Trash),
            "journal" => Some(Place::Journal),
            _ => None,
        }
    }
}

/// One row of the index: a bud as the folder has it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Bud {
    /// Relative to the vault root, `/`-separated: `Thread/Name.md` for a file, `Thread/Name` for
    /// a folder with no file of its own.
    pub path: String,
    /// The parent bud's path; none at the root of a place.
    pub parent: Option<String>,
    pub title: String,
    pub kind: Kind,
    pub state: Option<State>,
    pub when: Option<String>,
    pub due: Option<String>,
    pub pinned: bool,
    pub created: Option<String>,
    pub source: Option<String>,
    /// Where a planted bud came from, as in `mail:M1234`; none for a bud made here.
    pub from: Option<String>,
    /// `from-state:`: how a planted bud stands with its source; none while nothing happened.
    pub from_state: Option<String>,
    /// `emoji:`: one emoji shown before its name; none for a bud without one.
    pub emoji: Option<String>,
    /// `length:`: how long it takes, in minutes.
    pub length: Option<u32>,
    /// `closed:`: the day it was closed into the Archive, as in `2026-11-02`.
    pub closed: Option<String>,
    /// `closed-from:`: the path of the area it left for the Archive.
    pub closed_from: Option<String>,
    /// Where it stands among its siblings, numbered from 1 per level; none sorts it by name
    /// after the numbered. Kept in the tree document, never in the file.
    pub order: Option<i64>,
    /// How a folder sorts what it holds, `name`, `newest`, `oldest` or `manual`. Kept in the
    /// tree document, never in the file.
    pub sort: Option<String>,
    /// A folder: a bud with no file of its own, or one the tree document keeps as a folder, as
    /// it does for a file the app made for a folder.
    pub folder: bool,
    pub body: String,
    pub mtime: i64,
    pub place: Place,
    /// The tags of its frontmatter list, in order; the `#tags` in its body are not here.
    pub tags: Vec<String>,
}

impl Bud {
    pub fn is_todo(&self) -> bool {
        self.kind == Kind::Todo
    }

    pub fn is_done(&self) -> bool {
        self.state == Some(State::Done)
    }
}

/// What a rescan did, counting the rows of buds and of attachments alike.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct ScanReport {
    pub added: usize,
    pub updated: usize,
    pub removed: usize,
}

impl ScanReport {
    pub fn is_unchanged(&self) -> bool {
        self.added == 0 && self.updated == 0 && self.removed == 0
    }
}

/// A folder of Markdown files and the index that follows it.
pub struct Vault {
    root: PathBuf,
    /// The folder of the index: what belongs to this machine and not to the vault lives here.
    index_dir: PathBuf,
    /// Behind a mutex because the watcher thread writes to the index too.
    conn: Arc<Mutex<Connection>>,
    /// The modification time of each file this vault wrote, so the watcher can skip its echo.
    written: Arc<Mutex<HashMap<String, i64>>>,
    /// Where the last sync stood in the change log, and when it started; none before the first
    /// sync after open, which looks at every bud.
    synced: Option<sync::Synced>,
    /// Files a sync read in the second they were last written, with the exact time they had:
    /// the next sync reads one again when that time moved, which the index's seconds cannot tell.
    racy: HashMap<String, std::time::SystemTime>,
    /// Whether every document stored before versions were kept has had its version filled.
    heads_filled: std::sync::atomic::AtomicBool,
    /// Whether the rows have taken their arrangement from the tree document since open.
    arranged: bool,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

impl Vault {
    /// Open the vault at `vault_dir` with its index at `index_path`. The index file is created when
    /// missing and rebuilt when its schema is older than this crate's. Nothing in the vault is
    /// touched. Call [`Vault::rescan`] to fill the index.
    pub fn open(vault_dir: impl AsRef<Path>, index_path: impl AsRef<Path>) -> Result<Vault> {
        let root = vault_dir.as_ref().to_path_buf();
        if !root.is_dir() {
            return Err(Error::NotAFolder(root));
        }
        let conn = Connection::open(index_path.as_ref())?;
        conn.pragma_update(None, "journal_mode", "WAL")?;
        let version: i64 = conn.pragma_query_value(None, "user_version", |row| row.get(0))?;
        if version != SCHEMA_VERSION {
            // Issued tickets are short-lived, so an older shape of their table is dropped too.
            conn.execute_batch(
                "DROP TABLE IF EXISTS buds; DROP TABLE IF EXISTS buds_fts; DROP TABLE IF EXISTS links; DROP TABLE IF EXISTS bud_tags;
                 DROP TABLE IF EXISTS attachments; DROP TABLE IF EXISTS tickets_issued;",
            )?;
        }
        conn.execute_batch(SCHEMA)?;
        // `docs` outlives a schema change, so a column it gained is added to an older table.
        for (column, kind) in [("heads", "BLOB"), ("known_mtime", "INTEGER")] {
            let has: bool = conn.query_row(
                "SELECT EXISTS (SELECT 1 FROM pragma_table_info('docs') WHERE name = ?1)",
                params![column],
                |row| row.get(0),
            )?;
            if !has {
                conn.execute_batch(&format!("ALTER TABLE docs ADD COLUMN {column} {kind}"))?;
            }
        }
        // What a replica has and what waits to sync are read from these alone, never from the
        // rows that hold the document bytes.
        conn.execute_batch(
            "CREATE INDEX IF NOT EXISTS docs_heads ON docs(id, heads);
             CREATE INDEX IF NOT EXISTS docs_known ON docs(path, known_mtime);",
        )?;
        conn.pragma_update(None, "user_version", SCHEMA_VERSION)?;
        prune_changes(&conn, CHANGES_KEPT)?;
        let index_dir = match index_path.as_ref().parent() {
            Some(dir) if !dir.as_os_str().is_empty() => dir.to_path_buf(),
            _ => PathBuf::from("."),
        };
        Ok(Vault {
            root,
            index_dir,
            conn: Arc::new(Mutex::new(conn)),
            written: Arc::new(Mutex::new(HashMap::new())),
            synced: None,
            racy: HashMap::new(),
            heads_filled: std::sync::atomic::AtomicBool::new(false),
            arranged: false,
        })
    }

    /// The newest revision of the change log: every made, changed or removed row of the index
    /// moves it on. 0 while nothing was ever logged.
    pub fn revision(&self) -> Result<u64> {
        revision(&lock(&self.conn))
    }

    /// The paths whose row was made, changed or removed after revision `rev`, each once, in the
    /// order of their newest change. A path may name a row that is gone; [`Vault::bud`] says so.
    /// None when the log no longer reaches back to `rev`, or `rev` is ahead of it: the caller
    /// reads everything again.
    pub fn changes_since(&self, rev: u64) -> Result<Option<Vec<String>>> {
        changes_since(&lock(&self.conn), rev)
    }

    /// Forget all but the newest `keep` entries of the change log. Opening a vault and syncing
    /// keep the log to its size on their own.
    pub fn prune_changes(&self, keep: u64) -> Result<()> {
        prune_changes(&lock(&self.conn), i64::try_from(keep).unwrap_or(i64::MAX))
    }

    /// Follow the folder: watch it for changes made by other programs, reindex the paths each
    /// batch touched, and tell `listener` once per batch. Watching stops when the returned
    /// [`Watch`] is dropped.
    pub fn watch(&self, listener: Box<dyn VaultListener>) -> Result<Watch> {
        watch::start(
            self.root.clone(),
            Arc::clone(&self.conn),
            Arc::clone(&self.written),
            listener,
        )
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Walk the folder and bring the index up to date. Files whose modification time did not
    /// change since the last scan are not read again. Rows for files that are gone are removed.
    /// Pictures follow the same rule, by their size and modification time.
    pub fn rescan(&mut self) -> Result<ScanReport> {
        // Documents stored before their versions were kept get them here, off the caller that
        // opened the vault.
        self.fill_heads_once()?;
        let found = scan::walk(&self.root)?;
        let mut conn = lock(&self.conn);
        let known: HashMap<String, (i64, Option<String>)> = {
            let mut stmt = conn.prepare("SELECT path, mtime, parent FROM buds")?;
            let rows = stmt.query_map([], |row| Ok((row.get(0)?, (row.get(1)?, row.get(2)?))))?;
            rows.collect::<std::result::Result<_, _>>()?
        };
        let mut report = ScanReport::default();
        let tx = conn.transaction()?;
        let mut seen = std::collections::HashSet::with_capacity(found.buds.len());
        let mut added: Vec<String> = Vec::new();
        for item in &found.buds {
            seen.insert(item.path.clone());
            match known.get(&item.path) {
                Some((mtime, parent)) if *mtime == item.mtime && *parent == item.parent => continue,
                Some(_) => report.updated += 1,
                None => {
                    report.added += 1;
                    added.push(item.path.clone());
                }
            }
            index_found(&tx, item)?;
        }
        for path in known.keys() {
            if !seen.contains(path) {
                tx.execute("DELETE FROM buds WHERE path = ?1", params![path])?;
                report.removed += 1;
            }
        }
        let pictures = attachments::sync(&tx, "", &found.pictures)?;
        report.added += pictures.added.len();
        report.updated += pictures.updated.len();
        report.removed += pictures.removed.len();
        tx.commit()?;
        drop(conn);
        // The rows take their arrangement from the tree document: all of them after open, and
        // the new ones on every scan. A file with the arrangement keys an earlier build wrote
        // has them read into the tree document once.
        self.follow_renames()?;
        let arranged = self.migrate_arrangement()?;
        if !arranged {
            if !self.arranged {
                self.refresh_arrangement()?;
            } else {
                self.refresh_paths(&added)?;
            }
        }
        self.arranged = true;
        Ok(report)
    }

    /// Set the known frontmatter keys of a bud to `props`: a key that is none is removed. Nothing
    /// else in the file changes. The file is written to `<name>.md.tmp` beside it and renamed into
    /// place, and the index row follows. A bud that is only a folder gets `Name.md` beside the
    /// folder first, and its children now belong to that file.
    /// An emoji that is not one emoji, or a length outside one minute to a week, is refused and
    /// writes nothing.
    pub fn set_properties(&mut self, path: &str, props: &Properties) -> Result<()> {
        if let Some(emoji) = props.emoji.as_deref().filter(|e| !emoji::is_emoji(e)) {
            return Err(Error::Invalid(format!("not one emoji: {emoji}")));
        }
        if let Some(n) = props
            .length
            .filter(|n| !(1..=frontmatter::MAX_LENGTH).contains(n))
        {
            return Err(Error::Invalid(format!("not a length in minutes: {n}")));
        }
        self.write_properties(path, props, None)
    }

    /// [`Vault::set_properties`], and with a layout the unknown keys of the block follow it too.
    pub(crate) fn write_properties(
        &mut self,
        path: &str,
        props: &Properties,
        layout: Option<&Layout>,
    ) -> Result<()> {
        self.bud(path)?
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        let text = if path.ends_with(".md") {
            std::fs::read_to_string(self.root.join(path))?
        } else {
            String::new()
        };
        let mut written = frontmatter::write(&text, props);
        if let Some(layout) = layout {
            written = frontmatter::write_layout(&written, layout);
        }
        self.write_file(path, &written, Some(props))
    }

    /// Write the whole text of the bud at `path` and let its row follow: its properties (`props`,
    /// or what the text says), links and tags. A bud that is only a folder gets `Name.md` beside
    /// the folder, and its children now belong to that file; the tree document keeps it a folder.
    pub(crate) fn write_file(
        &mut self,
        path: &str,
        written: &str,
        props: Option<&Properties>,
    ) -> Result<()> {
        let bud = self
            .bud(path)?
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        // The tree document keeps the bud a folder before the file is made, so a failure here
        // leaves the bud as it was, and the mark never misses a file the app made.
        if !path.ends_with(".md") {
            self.keep_folder(path)?;
        }
        let mtime = self.put_file(path, written)?;
        let mut conn = lock(&self.conn);
        let tx = conn.transaction()?;
        index_written(&tx, &bud, written, props, mtime)?;
        tx.commit()?;
        Ok(())
    }

    /// Write `written` as the whole text of the file of the bud at `path`, `Name.md` beside the
    /// folder for a bud that is only a folder, and note it as this vault's own write so the
    /// watcher skips its echo. Returns the file's modification time; the row is the caller's.
    pub(crate) fn put_file(&self, path: &str, written: &str) -> Result<i64> {
        let file_path = if path.ends_with(".md") {
            path.to_string()
        } else {
            format!("{path}.md")
        };
        let absolute = self.root.join(&file_path);
        edit::write_atomic(&absolute, written)?;
        let mtime = edit::mtime_of(&absolute);
        lock(&self.written).insert(file_path, mtime);
        Ok(mtime)
    }

    /// The bud's file as it is on disk, front matter and body. A bud that is only a folder has
    /// no file yet, and no text.
    pub fn text(&self, path: &str) -> Result<String> {
        self.bud(path)?
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        if !path.ends_with(".md") {
            return Ok(String::new());
        }
        Ok(std::fs::read_to_string(self.root.join(path))?)
    }

    /// One bud by its path.
    pub fn bud(&self, path: &str) -> Result<Option<Bud>> {
        let bud = lock(&self.conn)
            .query_row(
                &format!("{SELECT} WHERE path = ?1"),
                params![path],
                read_bud,
            )
            .optional()?;
        Ok(bud)
    }

    /// The direct children of a bud, by `created` then title.
    pub fn children(&self, path: &str) -> Result<Vec<Bud>> {
        self.query(
            &format!("{SELECT} WHERE parent = ?1 {ORDER}"),
            params![path],
        )
    }

    /// The buds at the top of a place: the threads of Everything, the captures in the Inbox.
    pub fn roots(&self, place: Place) -> Result<Vec<Bud>> {
        self.query(
            &format!("{SELECT} WHERE parent IS NULL AND place = ?1 {ORDER}"),
            params![place.as_str()],
        )
    }

    /// How many buds the index holds, the Trash included.
    pub fn bud_count(&self) -> Result<usize> {
        let count: i64 =
            lock(&self.conn).query_row("SELECT COUNT(*) FROM buds", [], |r| r.get(0))?;
        Ok(usize::try_from(count).unwrap_or(0))
    }

    /// Every bud in the index, parents before children. The journal's days are not buds.
    pub fn all(&self) -> Result<Vec<Bud>> {
        self.query(
            &format!("{SELECT} WHERE place != 'journal' ORDER BY length(path), path"),
            [],
        )
    }

    fn query(&self, sql: &str, args: impl rusqlite::Params) -> Result<Vec<Bud>> {
        let conn = lock(&self.conn);
        let mut stmt = conn.prepare(sql)?;
        let rows = stmt.query_map(args, read_bud)?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }
}

pub(crate) fn revision(conn: &Connection) -> Result<u64> {
    let rev: i64 = conn.query_row("SELECT COALESCE(MAX(rev), 0) FROM changes", [], |r| {
        r.get(0)
    })?;
    Ok(u64::try_from(rev).unwrap_or(0))
}

pub(crate) fn changes_since(conn: &Connection, rev: u64) -> Result<Option<Vec<String>>> {
    let (oldest, newest): (Option<i64>, i64) = conn.query_row(
        "SELECT MIN(rev), COALESCE(MAX(rev), 0) FROM changes",
        [],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    let rev = i64::try_from(rev).unwrap_or(i64::MAX);
    if rev > newest || oldest.is_some_and(|oldest| rev.saturating_add(1) < oldest) {
        return Ok(None);
    }
    let mut stmt =
        conn.prepare("SELECT path FROM changes WHERE rev > ?1 GROUP BY path ORDER BY MAX(rev)")?;
    let rows = stmt.query_map(params![rev], |r| r.get(0))?;
    Ok(Some(rows.collect::<std::result::Result<_, _>>()?))
}

fn prune_changes(conn: &Connection, keep: i64) -> Result<()> {
    conn.execute(
        "DELETE FROM changes WHERE rev <= (SELECT MAX(rev) FROM changes) - ?1",
        params![keep],
    )?;
    Ok(())
}

/// The row of `bud` after `written` became the whole text of its file: its properties (`props`,
/// or what the text says), links and tags. A bud that was only a folder now has `Name.md` beside
/// the folder, and its children and its sync document belong to that file.
pub(crate) fn index_written(
    conn: &Connection,
    bud: &Bud,
    written: &str,
    props: Option<&Properties>,
    mtime: i64,
) -> Result<()> {
    let path = bud.path.as_str();
    let is_folder = !path.ends_with(".md");
    let file_path = if is_folder {
        format!("{path}.md")
    } else {
        path.to_string()
    };
    let (yaml, body) = frontmatter::split(written);
    let (read, old) = yaml.map(frontmatter::read).unwrap_or_default();
    let props = props.unwrap_or(&read);
    let row = Placement {
        path: &file_path,
        parent: bud.parent.as_deref(),
        title: &bud.title,
        place: bud.place,
        mtime,
    };
    if is_folder {
        // One move of the row: it keeps its rowid, which the search index, the links and the
        // tags follow, and its arrangement.
        conn.execute(
            "UPDATE buds SET path = ?1 WHERE path = ?2",
            params![file_path, path],
        )?;
        conn.execute(
            "UPDATE buds SET parent = ?1 WHERE parent = ?2",
            params![file_path, path],
        )?;
        // The bud's sync document moves with it, so a sync sees the same bud at its file
        // and not a folder gone and a new bud come.
        conn.execute(
            "UPDATE docs SET path = ?1 WHERE path = ?2",
            params![file_path, path],
        )?;
    }
    insert_row(conn, &row, props, &old, yaml, body)
}

/// Read the file behind `item` (a folder has none) and write its row.
pub(crate) fn index_found(conn: &Connection, item: &scan::Found) -> Result<()> {
    let text = if item.is_folder {
        String::new()
    } else {
        std::fs::read_to_string(&item.absolute)?
    };
    let (yaml, body) = frontmatter::split(&text);
    let (props, old) = yaml.map(frontmatter::read).unwrap_or_default();
    let row = Placement {
        path: &item.path,
        parent: item.parent.as_deref(),
        title: &item.title,
        place: item.place,
        mtime: item.mtime,
    };
    insert_row(conn, &row, &props, &old, yaml, body)
}

/// The parts of a row that come from the folder rather than from the file's frontmatter.
struct Placement<'a> {
    path: &'a str,
    parent: Option<&'a str>,
    title: &'a str,
    place: Place,
    mtime: i64,
}

/// `old` is the arrangement keys an earlier build wrote into the file, kept until the migration
/// reads them once.
fn insert_row(
    conn: &Connection,
    row: &Placement<'_>,
    props: &Properties,
    old: &frontmatter::Arrangement,
    yaml: Option<&str>,
    body: &str,
) -> Result<()> {
    let kind = if props.state.is_some() {
        Kind::Todo
    } else {
        Kind::Note
    };

    // An upsert and not a replace: the row keeps its rowid, which the search index follows, and
    // its arrangement, which comes from the tree document.
    conn.execute(
        "INSERT INTO buds
         (path, parent, title, kind, state, when_date, due, pinned, created, source, body, mtime, place,
          planted_from, from_state, emoji, length, closed, closed_from, file_order, file_sort, file_folder)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21, ?22)
         ON CONFLICT(path) DO UPDATE SET
            parent = excluded.parent, title = excluded.title, kind = excluded.kind,
            state = excluded.state, when_date = excluded.when_date, due = excluded.due,
            pinned = excluded.pinned, created = excluded.created, source = excluded.source,
            body = excluded.body, mtime = excluded.mtime, place = excluded.place,
            planted_from = excluded.planted_from, from_state = excluded.from_state,
            emoji = excluded.emoji, length = excluded.length,
            closed = excluded.closed, closed_from = excluded.closed_from,
            file_order = excluded.file_order, file_sort = excluded.file_sort,
            file_folder = excluded.file_folder",
        params![
            row.path,
            row.parent,
            row.title,
            kind.as_str(),
            props.state.map(State::as_str),
            props.when,
            props.due,
            props.pinned as i64,
            props.created,
            props.source,
            body,
            row.mtime,
            row.place.as_str(),
            props.from,
            props.from_state,
            props.emoji,
            props.length,
            props.closed,
            props.closed_from,
            old.order,
            old.sort,
            old.folder.then_some(true),
        ],
    )?;
    links::relink(conn, row.path, body)?;
    tags::retag(conn, row.path, yaml, body)
}

pub(crate) const SELECT: &str = "SELECT path, parent, title, kind, state, when_date, due, pinned, created, source, body, mtime, place,
    (SELECT group_concat(tag, char(31) ORDER BY position) FROM bud_tags
     WHERE bud_tags.source = buds.rowid AND origin = 'frontmatter'), planted_from, from_state, emoji, length,
    closed, closed_from, sort_order, sort, folder FROM buds";
const ORDER: &str = "ORDER BY created IS NULL, created, title COLLATE NOCASE";

pub(crate) fn read_bud(row: &SqlRow<'_>) -> rusqlite::Result<Bud> {
    let kind: String = row.get(3)?;
    let state: Option<String> = row.get(4)?;
    let place: String = row.get(12)?;
    let pinned: i64 = row.get(7)?;
    let tags: Option<String> = row.get(13)?;
    Ok(Bud {
        path: row.get(0)?,
        parent: row.get(1)?,
        title: row.get(2)?,
        kind: Kind::parse(&kind).unwrap_or(Kind::Note),
        state: state.as_deref().and_then(State::parse),
        when: row.get(5)?,
        due: row.get(6)?,
        pinned: pinned != 0,
        created: row.get(8)?,
        source: row.get(9)?,
        from: row.get(14)?,
        from_state: row.get(15)?,
        emoji: row.get(16)?,
        length: row.get(17)?,
        closed: row.get(18)?,
        closed_from: row.get(19)?,
        order: row.get(20)?,
        sort: row.get(21)?,
        folder: !row.get::<_, String>(0)?.ends_with(".md")
            || row.get::<_, Option<bool>>(22)?.unwrap_or(false),
        body: row.get(10)?,
        mtime: row.get(11)?,
        place: Place::from_column(&place),
        tags: tags.map_or_else(Vec::new, |t| {
            t.split('\u{1f}').map(str::to_string).collect()
        }),
    })
}
