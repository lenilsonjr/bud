//! The scan against the fixture vault: the fictional newsletter world, nothing personal.

use bud_core::{Kind, Place, State, Vault};
use pretty_assertions::assert_eq;
use std::collections::BTreeMap;
use std::hash::{DefaultHasher, Hash, Hasher};
use std::path::{Path, PathBuf};

fn fixture() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/vault")
}

/// A copy of the fixture in a temp folder, for tests that change files.
fn copy_of_fixture() -> tempfile::TempDir {
    let dir = tempfile::tempdir().unwrap();
    copy_dir(&fixture(), dir.path());
    dir
}

fn copy_dir(from: &Path, to: &Path) {
    std::fs::create_dir_all(to).unwrap();
    for entry in std::fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let target = to.join(entry.file_name());
        if entry.file_type().unwrap().is_dir() {
            copy_dir(&entry.path(), &target);
        } else {
            std::fs::copy(entry.path(), target).unwrap();
        }
    }
}

/// Every file's bytes, by relative path, so a test can prove nothing changed.
fn fingerprint(root: &Path) -> BTreeMap<String, u64> {
    fn visit(root: &Path, dir: &Path, out: &mut BTreeMap<String, u64>) {
        for entry in std::fs::read_dir(dir).unwrap() {
            let entry = entry.unwrap();
            if entry.file_type().unwrap().is_dir() {
                visit(root, &entry.path(), out);
            } else {
                let mut hasher = DefaultHasher::new();
                std::fs::read(entry.path()).unwrap().hash(&mut hasher);
                let rel = entry
                    .path()
                    .strip_prefix(root)
                    .unwrap()
                    .to_string_lossy()
                    .into_owned();
                out.insert(rel, hasher.finish());
            }
        }
    }
    let mut out = BTreeMap::new();
    visit(root, root, &mut out);
    out
}

fn open(root: &Path) -> (Vault, tempfile::TempDir) {
    let index_dir = tempfile::tempdir().unwrap();
    let vault = Vault::open(root, index_dir.path().join("index.sqlite")).unwrap();
    (vault, index_dir)
}

#[test]
fn open_makes_an_empty_index_outside_the_vault() {
    let index_dir = tempfile::tempdir().unwrap();
    let index = index_dir.path().join("index.sqlite");
    let vault = Vault::open(fixture(), &index).unwrap();
    assert!(index.exists());
    assert_eq!(vault.all().unwrap(), vec![]);
    assert_eq!(vault.root(), fixture());
}

#[test]
fn open_refuses_a_file_as_a_vault() {
    let index_dir = tempfile::tempdir().unwrap();
    let err = Vault::open(
        fixture().join("Gift ideas.md"),
        index_dir.path().join("i.sqlite"),
    );
    assert!(matches!(err, Err(bud_core::Error::NotAFolder(_))));
}

#[test]
fn scans_every_bud_and_nothing_else() {
    let (mut vault, _index) = open(&fixture());
    let report = vault.rescan().unwrap();
    assert_eq!(report.added, 13);
    let mut paths: Vec<String> = vault.all().unwrap().into_iter().map(|b| b.path).collect();
    paths.sort();
    assert_eq!(
        paths,
        vec![
            "Broken.md",
            "Routines",
            "Gift ideas.md",
            "Archive/Pilot issue.md",
            ".trash/Dropped idea.md",
            "Launch the newsletter.md",
            "Routines/Weekly review.md",
            "Launch the newsletter/Pick a name.md",
            "Launch the newsletter/Design notes.md",
            "Launch the newsletter/Set up the sender.md",
            "Inbox/Ask the printer about paper weight.md",
            "Launch the newsletter/Pick a name/Shortlist three candidates.md",
            "Launch the newsletter/Pick a name/Short names read better in the inbox.md",
        ]
        .into_iter()
        .map(String::from)
        .collect::<Vec<_>>()
        .into_iter()
        .collect::<std::collections::BTreeSet<_>>()
        .into_iter()
        .collect::<Vec<_>>()
    );
}

#[test]
fn a_file_with_a_sibling_folder_is_one_bud_with_children() {
    let (mut vault, _index) = open(&fixture());
    vault.rescan().unwrap();
    let thread = vault.bud("Launch the newsletter.md").unwrap().unwrap();
    assert_eq!(thread.title, "Launch the newsletter");
    assert_eq!(thread.kind, Kind::Todo);
    assert_eq!(thread.state, Some(State::Open));
    assert_eq!(thread.parent, None);
    assert_eq!(thread.created.as_deref(), Some("2026-10-01T09:00:00Z"));
    assert_eq!(
        thread.body,
        "The first issue goes out in November. Warm, not corporate.\n"
    );

    let kids: Vec<String> = vault
        .children("Launch the newsletter.md")
        .unwrap()
        .into_iter()
        .map(|b| b.title)
        .collect();
    assert_eq!(
        kids,
        vec!["Design notes", "Pick a name", "Set up the sender"]
    );

    let name = vault
        .bud("Launch the newsletter/Pick a name.md")
        .unwrap()
        .unwrap();
    assert_eq!(name.parent.as_deref(), Some("Launch the newsletter.md"));
    assert_eq!(name.due.as_deref(), Some("2026-11-03"));
    let grandkids: Vec<String> = vault
        .children("Launch the newsletter/Pick a name.md")
        .unwrap()
        .into_iter()
        .map(|b| b.title)
        .collect();
    assert_eq!(
        grandkids,
        vec![
            "Shortlist three candidates",
            "Short names read better in the inbox"
        ]
    );
}

#[test]
fn a_folder_without_a_file_is_a_bud_with_an_empty_body() {
    let (mut vault, _index) = open(&fixture());
    vault.rescan().unwrap();
    let routines = vault.bud("Routines").unwrap().unwrap();
    assert_eq!(routines.title, "Routines");
    assert_eq!(routines.kind, Kind::Note);
    assert_eq!(routines.body, "");
    assert_eq!(routines.parent, None);
    let review = vault.bud("Routines/Weekly review.md").unwrap().unwrap();
    assert_eq!(review.parent.as_deref(), Some("Routines"));
    assert_eq!(review.when.as_deref(), Some("2026-11-02"));
    assert_eq!(review.created, None);
}

#[test]
fn reserved_roots_are_places_and_dot_folders_are_skipped() {
    let (mut vault, _index) = open(&fixture());
    vault.rescan().unwrap();
    let capture = vault
        .bud("Inbox/Ask the printer about paper weight.md")
        .unwrap()
        .unwrap();
    assert_eq!(capture.place, Place::Inbox);
    assert_eq!(capture.parent, None);
    assert_eq!(capture.source.as_deref(), Some("phone"));
    assert_eq!(
        vault.bud("Archive/Pilot issue.md").unwrap().unwrap().place,
        Place::Archive
    );
    assert_eq!(
        vault.bud(".trash/Dropped idea.md").unwrap().unwrap().place,
        Place::Trash
    );
    assert_eq!(vault.bud("Inbox").unwrap(), None);
    assert_eq!(vault.bud("Archive").unwrap(), None);
    assert_eq!(vault.bud(".trash").unwrap(), None);
    assert_eq!(vault.bud(".obsidian").unwrap(), None);
    assert_eq!(vault.bud(".obsidian/app.json").unwrap(), None);
    assert_eq!(vault.bud("notes.txt").unwrap(), None);
    let roots: Vec<String> = vault
        .roots(Place::Everything)
        .unwrap()
        .into_iter()
        .map(|b| b.title)
        .collect();
    assert_eq!(
        roots,
        vec!["Launch the newsletter", "Broken", "Gift ideas", "Routines"]
    );
    assert_eq!(vault.roots(Place::Inbox).unwrap().len(), 1);
}

/// An Obsidian vault often has an `Archive` folder of its own: a file in it with a folder beside
/// it is one bud in the Archive place with its children, never in Everything, and reading it
/// writes nothing.
#[test]
fn an_archive_folder_the_vault_already_has_is_the_place_and_is_left_as_it_is() {
    let copy = copy_of_fixture();
    let archive = copy.path().join("Archive");
    std::fs::write(archive.join("Old thing.md"), "Kept for the record.\n").unwrap();
    std::fs::create_dir_all(archive.join("Old thing")).unwrap();
    std::fs::write(archive.join("Old thing/Leftover.md"), "").unwrap();
    let before = fingerprint(copy.path());
    let (mut vault, _index) = open(copy.path());
    vault.rescan().unwrap();
    let old = vault.bud("Archive/Old thing.md").unwrap().unwrap();
    assert_eq!(old.place, Place::Archive);
    assert_eq!(old.parent, None);
    let leftover = vault.bud("Archive/Old thing/Leftover.md").unwrap().unwrap();
    assert_eq!(leftover.place, Place::Archive);
    assert_eq!(leftover.parent.as_deref(), Some("Archive/Old thing.md"));
    assert_eq!(vault.bud("Archive/Old thing").unwrap(), None);
    let archived: Vec<String> = vault
        .roots(Place::Archive)
        .unwrap()
        .into_iter()
        .map(|b| b.title)
        .collect();
    assert!(archived.contains(&"Old thing".to_string()));
    assert!(!vault
        .roots(Place::Everything)
        .unwrap()
        .iter()
        .any(|b| b.title == "Old thing"));
    assert_eq!(fingerprint(copy.path()), before);
}

#[test]
fn bad_frontmatter_is_a_note_and_pinned_reads_true() {
    let (mut vault, _index) = open(&fixture());
    vault.rescan().unwrap();
    let broken = vault.bud("Broken.md").unwrap().unwrap();
    assert_eq!(broken.kind, Kind::Note);
    assert_eq!(broken.state, None);
    assert_eq!(broken.body, "A file whose frontmatter does not parse.\n");
    let gifts = vault.bud("Gift ideas.md").unwrap().unwrap();
    assert!(gifts.pinned);
    assert_eq!(gifts.kind, Kind::Note);
    let notes = vault
        .bud("Launch the newsletter/Design notes.md")
        .unwrap()
        .unwrap();
    assert_eq!(notes.kind, Kind::Note);
    assert_eq!(notes.body, "## Voice\n\nWarm, not corporate.\n");
}

#[test]
fn a_second_scan_changes_nothing_and_a_removed_file_leaves() {
    let copy = copy_of_fixture();
    let (mut vault, _index) = open(copy.path());
    let first = vault.rescan().unwrap();
    assert_eq!(first.added, 13);
    let second = vault.rescan().unwrap();
    assert!(second.is_unchanged(), "{second:?}");

    std::fs::remove_file(copy.path().join("Gift ideas.md")).unwrap();
    let third = vault.rescan().unwrap();
    assert_eq!(third.removed, 1);
    assert_eq!(vault.bud("Gift ideas.md").unwrap(), None);
}

#[test]
fn a_file_that_gains_a_sibling_folder_keeps_its_row_and_the_folder_bud_goes() {
    let copy = copy_of_fixture();
    let (mut vault, _index) = open(copy.path());
    vault.rescan().unwrap();
    std::fs::write(copy.path().join("Routines.md"), "---\nstate: open\n---\n").unwrap();
    let report = vault.rescan().unwrap();
    assert_eq!((report.added, report.removed), (1, 1));
    assert_eq!(vault.bud("Routines").unwrap(), None);
    let review = vault.bud("Routines/Weekly review.md").unwrap().unwrap();
    assert_eq!(review.parent.as_deref(), Some("Routines.md"));
}

#[test]
fn the_vault_is_never_written() {
    let before = fingerprint(&fixture());
    let (mut vault, _index) = open(&fixture());
    vault.rescan().unwrap();
    vault.rescan().unwrap();
    vault.all().unwrap();
    vault.children("Launch the newsletter.md").unwrap();
    assert_eq!(fingerprint(&fixture()), before);
}

#[test]
fn the_journal_is_a_place_and_its_days_are_not_buds() {
    let dir = copy_of_fixture();
    std::fs::create_dir_all(dir.path().join("Journal")).unwrap();
    std::fs::write(
        dir.path().join("Journal/2026-11-30.md"),
        "- 09:10 Slept well.\n",
    )
    .unwrap();
    let (mut vault, _index) = open(dir.path());
    vault.rescan().unwrap();
    let all = vault.all().unwrap();
    assert_eq!(all.len(), 13);
    assert!(all.iter().all(|b| !b.path.starts_with("Journal")));
    assert!(vault
        .roots(Place::Everything)
        .unwrap()
        .iter()
        .all(|b| b.title != "Journal"));
    let day = vault.bud("Journal/2026-11-30.md").unwrap().unwrap();
    assert_eq!((day.place, day.parent), (Place::Journal, None));
    assert_eq!(vault.bud("Journal").unwrap(), None);
}

/// Write `text` at `name` under `root`, making the folders on the way.
fn put(root: &Path, name: &str, text: &str) {
    let path = root.join(name);
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, text).unwrap();
}

#[test]
fn a_folder_with_git_is_one_repository_and_nothing_in_it_is_a_bud() {
    let copy = copy_of_fixture();
    let root = copy.path();
    put(
        root,
        "Launch the newsletter/Website/.git/HEAD",
        "ref: refs/heads/main\n",
    );
    put(root, "Launch the newsletter/Website/README.md", "# Site\n");
    put(
        root,
        "Launch the newsletter/Website/docs/Setup.md",
        "Steps.\n",
    );
    put(root, "Launch the newsletter/Website/logo.png", "png");
    let (mut vault, _index) = open(root);
    vault.rescan().unwrap();
    let inside = |path: &str| path.starts_with("Launch the newsletter/Website");
    assert!(!vault.all().unwrap().iter().any(|b| inside(&b.path)));
    assert!(!vault.attachments().unwrap().iter().any(|a| inside(&a.path)));
    assert_eq!(vault.bud_count().unwrap(), 13);

    let listing = vault.listing("Launch the newsletter.md").unwrap();
    assert_eq!(listing.repositories.len(), 1);
    let repo = &listing.repositories[0];
    assert_eq!(repo.path, "Launch the newsletter/Website");
    assert_eq!(repo.name, "Website");
    assert_eq!(repo.branch.as_deref(), Some("main"));
    assert!(!listing.folders.iter().any(|f| inside(f)));
    assert!(!listing.buds.iter().any(|b| inside(b)));
    assert!(vault.listing("Launch the newsletter/Website").is_err());
    put(root, "Launch the newsletter/Website.md", "The site.\n");
    assert_eq!(
        vault.listing("Launch the newsletter/Website.md").unwrap(),
        Default::default()
    );
}

#[test]
fn a_repository_that_appears_or_goes_takes_its_buds_with_it() {
    let copy = copy_of_fixture();
    let root = copy.path();
    let (mut vault, _index) = open(root);
    vault.rescan().unwrap();
    assert!(vault.bud("Routines/Weekly review.md").unwrap().is_some());
    put(root, "Routines/.git/HEAD", "ref: refs/heads/main\n");
    let report = vault.rescan().unwrap();
    assert_eq!(report.removed, 2);
    assert_eq!(vault.bud("Routines").unwrap(), None);
    assert_eq!(vault.bud("Routines/Weekly review.md").unwrap(), None);
    std::fs::remove_dir_all(root.join("Routines/.git")).unwrap();
    assert_eq!(vault.rescan().unwrap().added, 2);
    assert!(vault.bud("Routines/Weekly review.md").unwrap().is_some());
}

#[test]
fn a_detached_head_shows_its_short_commit_and_a_worktree_follows_its_pointer() {
    let copy = copy_of_fixture();
    let root = copy.path();
    put(
        root,
        "Detached/.git/HEAD",
        "4b825dc642cb6eb9a060e54bf8d69288fbee4904\n",
    );
    put(root, "Elsewhere/HEAD", "ref: refs/heads/draft\n");
    std::fs::rename(root.join("Elsewhere"), root.join(".worktree")).unwrap();
    put(root, "Worktree/.git", "gitdir: ../.worktree\n");
    put(root, "Unreadable/.git/config", "");
    put(root, "Stray/.git", "");
    put(root, "Stray/Plan.md", "Plan.\n");
    let (mut vault, _index) = open(root);
    vault.rescan().unwrap();
    assert!(
        vault.bud("Stray/Plan.md").unwrap().is_some(),
        "An empty .git file is no repository"
    );
    assert!(vault
        .listing("")
        .unwrap()
        .folders
        .contains(&"Stray".to_string()));
    let listing = vault.listing("").unwrap();
    let branches: Vec<(&str, Option<&str>)> = listing
        .repositories
        .iter()
        .map(|r| (r.name.as_str(), r.branch.as_deref()))
        .collect();
    assert_eq!(
        branches,
        vec![
            ("Detached", Some("4b825dc")),
            ("Unreadable", None),
            ("Worktree", Some("draft")),
        ]
    );
}

#[test]
fn a_vault_kept_in_git_is_still_a_vault() {
    let copy = copy_of_fixture();
    put(copy.path(), ".git/HEAD", "ref: refs/heads/main\n");
    let (mut vault, _index) = open(copy.path());
    vault.rescan().unwrap();
    assert_eq!(vault.bud_count().unwrap(), 13);
    assert!(vault.listing("").unwrap().repositories.is_empty());
}

#[test]
fn a_listing_holds_folders_buds_files_and_keeps_pictures_as_attachments() {
    let copy = copy_of_fixture();
    let root = copy.path();
    put(root, "Launch the newsletter/Media kit.PDF", "pdf bytes");
    put(root, "Launch the newsletter/cover.png", "png");
    put(root, "Launch the newsletter/LICENSE", "text");
    put(root, "Launch the newsletter/.DS_Store", "x");
    let (mut vault, _index) = open(root);
    vault.rescan().unwrap();

    let listing = vault.listing("Launch the newsletter").unwrap();
    assert_eq!(listing, vault.listing("Launch the newsletter.md").unwrap());
    assert_eq!(listing.folders, vec!["Launch the newsletter/Pick a name"]);
    assert_eq!(
        listing.buds,
        vec![
            "Launch the newsletter/Design notes.md",
            "Launch the newsletter/Pick a name.md",
            "Launch the newsletter/Set up the sender.md",
        ]
    );
    let files: Vec<(&str, &str, &str, u64)> = listing
        .files
        .iter()
        .map(|f| {
            (
                f.path.as_str(),
                f.name.as_str(),
                f.extension.as_str(),
                f.size,
            )
        })
        .collect();
    assert_eq!(
        files,
        vec![
            ("Launch the newsletter/cover.png", "cover.png", "png", 3),
            ("Launch the newsletter/LICENSE", "LICENSE", "", 4),
            (
                "Launch the newsletter/Media kit.PDF",
                "Media kit.PDF",
                "pdf",
                9
            ),
        ]
    );
    assert!(listing.files.iter().all(|f| f.mtime > 0));
    assert!(listing.repositories.is_empty());
    let pictures: Vec<String> = vault
        .attachments()
        .unwrap()
        .into_iter()
        .map(|a| a.path)
        .collect();
    assert_eq!(pictures, vec!["Launch the newsletter/cover.png"]);

    let top = vault.listing("").unwrap();
    assert_eq!(top.folders, vec!["Launch the newsletter", "Routines"]);
    assert_eq!(
        top.buds,
        vec![
            "Broken.md",
            "Gift ideas.md",
            "Launch the newsletter.md",
            "Routines"
        ]
    );
    assert_eq!(top.files.len(), 1);
    assert_eq!(top.files[0].name, "notes.txt");
    assert!(vault.listing("Gift ideas.md").unwrap() == Default::default());
    assert!(vault.listing("../outside").is_err());
    assert!(vault.listing(".obsidian").is_err());
    assert!(vault.listing("Nowhere").is_err());
}

#[test]
fn bud_never_writes_into_a_repository_nor_trashes_one() {
    let copy = copy_of_fixture();
    let root = copy.path();
    put(
        root,
        "Launch the newsletter/Pick a name/.git/HEAD",
        "ref: refs/heads/main\n",
    );
    let (mut vault, _index) = open(root);
    vault.rescan().unwrap();
    let owner = "Launch the newsletter/Pick a name.md";
    let before = fingerprint(root);
    assert!(vault
        .create(Some(owner), "Ask readers", Kind::Note, None)
        .is_err());
    assert!(vault.move_to("Gift ideas.md", Some(owner)).is_err());
    assert!(vault.trash(owner).is_err());
    assert_eq!(fingerprint(root), before);
}

#[test]
fn a_listing_leaves_the_journal_to_the_journal() {
    let copy = copy_of_fixture();
    let root = copy.path();
    put(root, "Journal/2026-11-30.md", "- 09:10 Slept well.\n");
    put(root, "Journal/Reading notes.md", "Notes.\n");
    put(root, "Journal/scan.pdf", "pdf");
    let (mut vault, _index) = open(root);
    vault.rescan().unwrap();
    let top = vault.listing("").unwrap();
    assert!(!top.folders.iter().any(|f| f == "Journal"));
    assert!(!top.buds.iter().any(|b| b.starts_with("Journal")));
    let journal = vault.listing("Journal").unwrap();
    assert_eq!(journal.buds, vec!["Journal/Reading notes.md"]);
    assert_eq!(journal.files.len(), 1);
}
