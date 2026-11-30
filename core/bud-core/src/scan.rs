//! Walk a vault folder and say which buds and pictures are in it, without reading any file body.
//!
//! The rules are ADR-002's: a Markdown file is a bud; a folder with the same name beside it holds
//! its children; a folder with no such file is a bud of its own; `Inbox/`, `Archive/` and
//! `.trash/` at the root are places, not buds; a day of the journal, `Journal/2026-11-30.md`, is
//! in the journal place, and `Journal/` is a bud only when it holds more than days; other dot folders are skipped. A picture file is
//! an attachment, found by its extension; any other file is skipped. A folder below the root that
//! holds `.git` is a repository: the walk never goes into it, so nothing in it is a bud.

use crate::journal::{is_date, JOURNAL};
use crate::{Attachment, Place};
use std::path::{Component, Path, PathBuf};
use std::time::UNIX_EPOCH;
use walkdir::WalkDir;

/// A bud the walk found, before its file is read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Found {
    /// Relative to the vault root, `/`-separated, with `.md` for a file and nothing for a folder.
    pub path: String,
    pub parent: Option<String>,
    pub title: String,
    pub place: Place,
    pub is_folder: bool,
    pub absolute: PathBuf,
    pub mtime: i64,
}

/// What a walk found: the buds, and the pictures beside them.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Walked {
    pub buds: Vec<Found>,
    pub pictures: Vec<Attachment>,
}

pub(crate) const RESERVED: [&str; 4] = ["Inbox", "Archive", "Warehouse", ".trash"];

/// The extensions, in lower case, of the files that are pictures.
const PICTURES: [&str; 7] = ["png", "jpg", "jpeg", "gif", "heic", "webp", "svg"];

pub fn walk(root: &Path) -> std::io::Result<Walked> {
    walk_under(root, Path::new(""))
}

/// Walk `start`, a path relative to `root`, and everything below it. The start itself is
/// included when it is a bud or a picture. An empty `start` is the whole vault.
pub fn walk_under(root: &Path, start: &Path) -> std::io::Result<Walked> {
    let mut found = Walked::default();
    if repository_of(root, start).is_some() {
        return Ok(found);
    }
    let base = start.components().count();
    let walker = WalkDir::new(root.join(start))
        .min_depth(if base == 0 { 1 } else { 0 })
        .follow_links(false)
        .sort_by_file_name()
        .into_iter()
        .filter_entry(|entry| {
            let name = entry.file_name().to_string_lossy();
            // Dot entries are skipped, except the trash at the root, and so are repositories.
            let kept = !name.starts_with('.') || (entry.depth() + base == 1 && name == ".trash");
            kept && !(entry.file_type().is_dir() && is_repository(entry.path()))
        });
    for entry in walker {
        let entry = entry?;
        let relative = entry.path().strip_prefix(root).unwrap_or(entry.path());
        let file_type = entry.file_type();
        let meta = entry.metadata()?;
        let mtime = mtime_of(&meta);
        if let Some(item) = classify(
            root,
            relative,
            file_type.is_dir(),
            file_type.is_file(),
            mtime,
        ) {
            found.buds.push(item);
        } else if file_type.is_file() {
            if let Some(picture) = classify_picture(relative, meta.len(), mtime) {
                found.pictures.push(picture);
            }
        }
    }
    Ok(found)
}

/// What is at `relative` right now, by the same rules as the walk: none when it is missing,
/// ignored or not a bud.
pub fn probe(root: &Path, relative: &Path) -> Option<Found> {
    if is_ignored(relative) || repository_of(root, relative).is_some() {
        return None;
    }
    let meta = std::fs::symlink_metadata(root.join(relative)).ok()?;
    let file_type = meta.file_type();
    classify(
        root,
        relative,
        file_type.is_dir(),
        file_type.is_file(),
        mtime_of(&meta),
    )
}

/// The picture at `relative` right now, by the same rules as the walk: none when it is missing,
/// ignored or not a picture.
pub fn probe_picture(root: &Path, relative: &Path) -> Option<Attachment> {
    if is_ignored(relative) || repository_of(root, relative).is_some() {
        return None;
    }
    let meta = std::fs::symlink_metadata(root.join(relative)).ok()?;
    if !meta.file_type().is_file() {
        return None;
    }
    classify_picture(relative, meta.len(), mtime_of(&meta))
}

/// True for a file name with a picture's extension, in any case.
pub fn is_picture(name: &str) -> bool {
    name.rsplit_once('.')
        .is_some_and(|(_, ext)| PICTURES.contains(&ext.to_ascii_lowercase().as_str()))
}

/// True for a path the scan never looks at: any dot entry, except `.trash` at the root.
pub fn is_ignored(relative: &Path) -> bool {
    relative.components().enumerate().any(|(i, c)| match c {
        Component::Normal(part) => {
            let name = part.to_string_lossy();
            name.starts_with('.') && !(i == 0 && name == ".trash")
        }
        _ => false,
    })
}

/// True for a folder that holds a `.git` folder, or the `.git` file pointing at one that a
/// worktree or a submodule has. A stray empty `.git` file or a broken link is not a repository.
pub fn is_repository(dir: &Path) -> bool {
    let dot = dir.join(".git");
    match std::fs::metadata(&dot) {
        Ok(meta) if meta.is_dir() => true,
        Ok(meta) if meta.is_file() => {
            std::fs::read_to_string(&dot).is_ok_and(|text| text.trim_start().starts_with("gitdir:"))
        }
        _ => false,
    }
}

/// The repository `relative` is, or sits inside: the shortest folder on its way down from the
/// root that holds `.git`. The root itself is never one, so a vault kept in git is still a vault.
pub fn repository_of(root: &Path, relative: &Path) -> Option<PathBuf> {
    let mut dir = PathBuf::new();
    for component in relative.components() {
        let Component::Normal(part) = component else {
            continue;
        };
        dir.push(part);
        if root.join(&dir).is_dir() && is_repository(&root.join(&dir)) {
            return Some(dir);
        }
    }
    None
}

/// What a change at `relative` stands for: a change inside a repository, or to the `.git` that
/// makes a folder one, is a change to that whole folder, so its rows go when it becomes a
/// repository and come back when it stops being one. Any other path stands for itself.
pub fn change_scope(root: &Path, relative: PathBuf) -> PathBuf {
    let mut dir = PathBuf::new();
    for component in relative.components() {
        if component.as_os_str() == ".git" && !dir.as_os_str().is_empty() {
            return dir;
        }
        dir.push(component);
    }
    repository_of(root, &relative).unwrap_or(relative)
}

pub(crate) fn mtime_of(meta: &std::fs::Metadata) -> i64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub(crate) fn classify(
    root: &Path,
    relative: &Path,
    is_dir: bool,
    is_file: bool,
    mtime: i64,
) -> Option<Found> {
    let rel = relative_string(relative);
    let name = relative.file_name()?.to_string_lossy().to_string();
    let depth = relative.components().count();
    let absolute = root.join(relative);
    if is_dir {
        if depth == 1 && RESERVED.contains(&name.as_str()) {
            return None;
        }
        // A folder beside `Name.md` holds that bud's children and is not a bud itself.
        if sibling_file(root, relative).exists() {
            return None;
        }
        // The journal's folder holding only days is the place, not a bud.
        if depth == 1 && name == JOURNAL && !holds_more_than_days(&absolute) {
            return None;
        }
        let parent = parent_bud(root, relative.parent().unwrap_or(Path::new("")));
        Some(Found {
            path: rel,
            parent,
            title: name,
            place: place_of(relative),
            is_folder: true,
            absolute,
            mtime,
        })
    } else if is_file {
        let title = name.strip_suffix(".md")?.to_string();
        let parent = if is_journal_day(relative) {
            None
        } else {
            parent_bud(root, relative.parent().unwrap_or(Path::new("")))
        };
        Some(Found {
            path: rel,
            parent,
            title,
            place: place_of(relative),
            is_folder: false,
            absolute,
            mtime,
        })
    } else {
        None
    }
}

/// True for `Journal/2026-11-30.md`: a day of the journal, not a bud.
pub(crate) fn is_journal_day(relative: &Path) -> bool {
    let mut parts = relative.components();
    match (parts.next(), parts.next(), parts.next()) {
        (Some(Component::Normal(dir)), Some(Component::Normal(file)), None) => {
            dir == JOURNAL
                && file
                    .to_str()
                    .and_then(|f| f.strip_suffix(".md"))
                    .is_some_and(is_date)
        }
        _ => false,
    }
}

/// Whether the journal's folder holds anything besides days and dot entries.
fn holds_more_than_days(dir: &Path) -> bool {
    std::fs::read_dir(dir).is_ok_and(|entries| {
        entries.flatten().any(|entry| {
            let name = entry.file_name().to_string_lossy().to_string();
            let day = entry.file_type().is_ok_and(|t| t.is_file())
                && name.strip_suffix(".md").is_some_and(is_date);
            !name.starts_with('.') && !day
        })
    })
}

fn classify_picture(relative: &Path, size: u64, mtime: i64) -> Option<Attachment> {
    let name = relative.file_name()?.to_string_lossy().to_string();
    is_picture(&name).then(|| Attachment {
        path: relative_string(relative),
        name,
        size,
        mtime,
    })
}

/// The bud that owns the entries of `dir`: `dir.md` when it exists, else the folder itself, and
/// none at the root or directly inside a place.
pub(crate) fn parent_bud(root: &Path, dir: &Path) -> Option<String> {
    if dir.as_os_str().is_empty() {
        return None;
    }
    if dir.components().count() == 1 && RESERVED.contains(&relative_string(dir).as_str()) {
        return None;
    }
    if sibling_file(root, dir).exists() {
        Some(format!("{}.md", relative_string(dir)))
    } else {
        Some(relative_string(dir))
    }
}

/// `a/b` → `root/a/b.md`.
pub(crate) fn sibling_file(root: &Path, dir: &Path) -> PathBuf {
    let mut file = root.join(dir).into_os_string();
    file.push(".md");
    PathBuf::from(file)
}

pub(crate) fn place_of(relative: &Path) -> Place {
    if is_journal_day(relative) {
        return Place::Journal;
    }
    match relative.components().next() {
        Some(Component::Normal(first)) => match first.to_string_lossy().as_ref() {
            "Inbox" => Place::Inbox,
            "Archive" => Place::Archive,
            "Warehouse" => Place::Warehouse,
            ".trash" => Place::Trash,
            _ => Place::Everything,
        },
        _ => Place::Everything,
    }
}

pub fn relative_string(path: &Path) -> String {
    path.components()
        .filter_map(|c| match c {
            Component::Normal(part) => Some(part.to_string_lossy().into_owned()),
            _ => None,
        })
        .collect::<Vec<_>>()
        .join("/")
}
