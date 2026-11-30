//! What one folder holds, read from the folder itself: its sub-folders, its buds, the files that
//! are not Markdown and the repositories. Nothing here writes a file, and nothing is indexed:
//! files that are not Markdown stay on the device that has them, and a repository is one row
//! with its branch, never walked into.

use crate::journal::JOURNAL;
use crate::scan::{self, RESERVED};
use crate::{Error, Result, Vault};
use std::path::{Component, Path, PathBuf};

/// One folder's contents, each list by name, case aside.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Listing {
    /// The sub-folders that are not repositories, by path. A folder with no `Name.md` beside it
    /// is a bud as well, so it is in `buds` too.
    pub folders: Vec<String>,
    /// The paths of the buds whose file or folder sits in this folder, by the scan's rules.
    pub buds: Vec<String>,
    /// Every file that is not Markdown, pictures included.
    pub files: Vec<FileEntry>,
    pub repositories: Vec<Repository>,
}

/// A file that is not Markdown.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileEntry {
    /// Relative to the vault root, `/`-separated.
    pub path: String,
    pub name: String,
    /// The extension in lower case, without the dot; empty when the name has none.
    pub extension: String,
    pub size: u64,
    pub mtime: i64,
}

/// A folder that holds `.git`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Repository {
    /// Relative to the vault root, `/`-separated.
    pub path: String,
    pub name: String,
    /// The branch its `HEAD` names, or the short commit of a detached `HEAD`; none when `HEAD`
    /// cannot be read.
    pub branch: Option<String>,
    pub mtime: i64,
}

impl Vault {
    /// What the folder at `folder` holds; an empty path is the vault root, where the places are
    /// not listed, the journal among them. The journal's days are not buds and are not listed
    /// either, in the journal's folder or anywhere: the journal shows them. A bud's file path names the folder beside it, which holds its children: a bud
    /// with no such folder holds nothing yet.
    pub fn listing(&self, folder: &str) -> Result<Listing> {
        let dir = folder.strip_suffix(".md").unwrap_or(folder);
        let relative = PathBuf::from(dir);
        if relative
            .components()
            .any(|c| !matches!(c, Component::Normal(_)))
        {
            return Err(Error::Invalid(format!(
                "not a folder in the vault: {folder}"
            )));
        }
        if scan::is_ignored(&relative) {
            return Err(Error::Invalid(format!("not listed: {folder}")));
        }
        if scan::repository_of(&self.root, &relative).is_some() {
            // A bud whose folder is a repository holds no buds: the repository is a row of the
            // folder the bud is in.
            if dir != folder {
                return Ok(Listing::default());
            }
            return Err(Error::Invalid(format!("a repository: {folder}")));
        }
        let absolute = self.root.join(&relative);
        if !absolute.is_dir() {
            if dir != folder && self.root.join(folder).is_file() {
                return Ok(Listing::default());
            }
            return Err(Error::NotAFolder(absolute));
        }
        // An entry that goes while the folder is read is left out, not an error.
        let mut entries: Vec<(String, std::fs::DirEntry)> = std::fs::read_dir(&absolute)?
            .filter_map(|entry| entry.ok())
            .map(|entry| (entry.file_name().to_string_lossy().into_owned(), entry))
            .collect();
        entries.sort_by_cached_key(|(name, _)| (name.to_lowercase(), name.clone()));
        let mut listing = Listing::default();
        for (name, entry) in entries {
            if name.starts_with('.') {
                continue;
            }
            let at_root = relative.as_os_str().is_empty();
            if at_root && (RESERVED.contains(&name.as_str()) || name == JOURNAL) {
                continue;
            }
            let rel = relative.join(&name);
            if scan::is_journal_day(&rel) {
                continue;
            }
            let path = scan::relative_string(&rel);
            // Not followed: a link is neither a folder nor a file here, as in the walk.
            let Ok(meta) = std::fs::symlink_metadata(entry.path()) else {
                continue;
            };
            let mtime = scan::mtime_of(&meta);
            if meta.is_dir() {
                if scan::is_repository(&entry.path()) {
                    listing.repositories.push(Repository {
                        path,
                        branch: branch_of(&entry.path()),
                        name,
                        mtime,
                    });
                    continue;
                }
                listing.folders.push(path);
            } else if meta.is_file() && !name.ends_with(".md") {
                let extension = Path::new(&name)
                    .extension()
                    .map(|ext| ext.to_string_lossy().to_ascii_lowercase())
                    .unwrap_or_default();
                listing.files.push(FileEntry {
                    path,
                    name,
                    extension,
                    size: meta.len(),
                    mtime,
                });
                continue;
            }
            // The folder is not in a repository and this entry is none: no need to probe again.
            if let Some(found) =
                scan::classify(&self.root, &rel, meta.is_dir(), meta.is_file(), mtime)
            {
                listing.buds.push(found.path);
            }
        }
        Ok(listing)
    }
}

/// The branch the repository at `dir` is on, read from its `HEAD`. A `.git` file, as a worktree
/// or a submodule has, points at the folder that holds it.
fn branch_of(dir: &Path) -> Option<String> {
    let dot = dir.join(".git");
    let git_dir = if dot.is_dir() {
        dot
    } else {
        let pointer = std::fs::read_to_string(&dot).ok()?;
        dir.join(pointer.trim().strip_prefix("gitdir:")?.trim())
    };
    let head = std::fs::read_to_string(git_dir.join("HEAD")).ok()?;
    let head = head.trim();
    match head.strip_prefix("ref:") {
        Some(name) => {
            let name = name.trim();
            Some(name.strip_prefix("refs/heads/").unwrap_or(name).to_string())
        }
        None if head.len() >= 7 && head.chars().all(|c| c.is_ascii_hexdigit()) => {
            Some(head[..7].to_string())
        }
        None => None,
    }
}
