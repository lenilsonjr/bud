//! Arrangement lives in the tree document: a bud's place among its siblings, a folder's kind and
//! its sort. A vault opened with the keys an earlier build wrote into its files reads them once;
//! the arrangement survives a relaunch and an index rebuild, and no file is written for it.

mod common;

use bud_core::Vault;
use common::fingerprint;
use pretty_assertions::assert_eq;
use std::collections::BTreeMap;
use std::path::Path;

/// A vault written by an earlier build: numbers on two levels, a sort, a folder's own file.
const OLD: [(&str, &str); 8] = [
    (
        "Issues.md",
        "---\norder: 2\nsort: newest\n---\nThe issues\n",
    ),
    ("Readers.md", "---\norder: 1\n---\nReader mail\n"),
    ("Sponsors.md", "Sponsor list\n"),
    ("Issues/First.md", "---\nstate: open\norder: 3\n---\nOne\n"),
    ("Issues/Second.md", "---\norder: 1\n---\nTwo\n"),
    ("Issues/Third.md", "Three\n"),
    ("Issues/Proofs.md", "---\norder: 2\nfolder: true\n---\n"),
    ("Issues/Proofs/Cover.md", "Cover\n"),
];

fn write_vault(root: &Path) {
    for (name, text) in OLD {
        let path = root.join(name);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }
}

fn open(root: &Path, index: &Path) -> Vault {
    let mut vault = Vault::open(root, index.join("index.db")).unwrap();
    vault.rescan().unwrap();
    vault
}

/// Each bud's arrangement as the index has it.
fn arrangement(vault: &Vault) -> BTreeMap<String, (Option<i64>, Option<String>, bool)> {
    vault
        .all()
        .unwrap()
        .into_iter()
        .map(|bud| (bud.path, (bud.order, bud.sort, bud.folder)))
        .collect()
}

fn expected() -> BTreeMap<String, (Option<i64>, Option<String>, bool)> {
    [
        ("Issues.md", (Some(2), Some("newest"), false)),
        ("Readers.md", (Some(1), None, false)),
        ("Sponsors.md", (None, None, false)),
        ("Issues/First.md", (Some(3), None, false)),
        ("Issues/Second.md", (Some(1), None, false)),
        ("Issues/Third.md", (None, None, false)),
        ("Issues/Proofs.md", (Some(2), None, true)),
        ("Issues/Proofs/Cover.md", (None, None, false)),
    ]
    .into_iter()
    .map(|(path, (order, sort, folder))| {
        (path.to_string(), (order, sort.map(str::to_string), folder))
    })
    .collect()
}

/// Drop the index's derived tables on the next open, as a schema change does.
fn force_rebuild(index: &Path) {
    let conn = rusqlite::Connection::open(index.join("index.db")).unwrap();
    conn.pragma_update(None, "user_version", 0).unwrap();
}

#[test]
fn a_vault_with_the_old_keys_opens_with_the_same_arrangement_and_no_file_is_touched() {
    let dir = tempfile::tempdir().unwrap();
    let index = tempfile::tempdir().unwrap();
    write_vault(dir.path());
    let before = fingerprint(dir.path());
    let vault = open(dir.path(), index.path());
    assert_eq!(arrangement(&vault), expected());
    assert_eq!(fingerprint(dir.path()), before);
}

#[test]
fn the_old_keys_are_read_once() {
    let dir = tempfile::tempdir().unwrap();
    let index = tempfile::tempdir().unwrap();
    write_vault(dir.path());
    let mut vault = open(dir.path(), index.path());
    // The person sorts the level by name and takes the sort off: the files keep their stale keys.
    vault.clear_order(Some("Issues.md"), None).unwrap();
    vault.set_sort("Issues.md", None).unwrap();
    vault.rescan().unwrap();
    let cleared = arrangement(&vault);
    assert_eq!(cleared["Issues/Second.md"].0, None);
    assert_eq!(cleared["Issues.md"].1, None);

    // An outside edit of a file that still has them does not bring them back.
    std::fs::write(
        dir.path().join("Issues/Second.md"),
        "---\norder: 1\n---\nTwo, edited\n",
    )
    .unwrap();
    vault.rescan().unwrap();
    assert_eq!(arrangement(&vault), cleared);

    // Nor does a relaunch, nor a rebuild of the index.
    drop(vault);
    let vault = open(dir.path(), index.path());
    assert_eq!(arrangement(&vault), cleared);
    drop(vault);
    force_rebuild(index.path());
    let vault = open(dir.path(), index.path());
    assert_eq!(arrangement(&vault), cleared);
}

#[test]
fn an_arrangement_survives_a_relaunch_and_an_index_rebuild() {
    let dir = tempfile::tempdir().unwrap();
    let index = tempfile::tempdir().unwrap();
    write_vault(dir.path());
    let mut vault = open(dir.path(), index.path());
    let level = ["Issues/Third.md", "Issues/First.md", "Issues/Proofs.md"].map(String::from);
    vault.reorder(&level, Some("Issues.md")).unwrap();
    vault.set_sort("Readers.md", Some("manual")).unwrap();
    let kept = arrangement(&vault);
    assert_eq!(kept["Issues/Third.md"].0, Some(1));
    assert_eq!(kept["Issues/First.md"].0, Some(2));
    assert_eq!(kept["Issues/Proofs.md"].0, Some(3));
    assert_eq!(kept["Issues/Second.md"].0, Some(4));
    assert_eq!(kept["Readers.md"].1.as_deref(), Some("manual"));

    drop(vault);
    let vault = open(dir.path(), index.path());
    assert_eq!(arrangement(&vault), kept);
    drop(vault);
    force_rebuild(index.path());
    let vault = open(dir.path(), index.path());
    assert_eq!(arrangement(&vault), kept);
}

#[test]
fn a_move_and_a_sort_choice_write_no_file() {
    let dir = tempfile::tempdir().unwrap();
    let index = tempfile::tempdir().unwrap();
    write_vault(dir.path());
    let mut vault = open(dir.path(), index.path());
    let times = |root: &Path| -> BTreeMap<String, std::time::SystemTime> {
        OLD.iter()
            .map(|(name, _)| {
                let time = std::fs::metadata(root.join(name))
                    .unwrap()
                    .modified()
                    .unwrap();
                (name.to_string(), time)
            })
            .collect()
    };
    let (before, before_times) = (fingerprint(dir.path()), times(dir.path()));
    // Earlier, later, a drag across the level, and each sort.
    let earlier = ["Issues/First.md", "Issues/Second.md"].map(String::from);
    vault.reorder(&earlier, Some("Issues.md")).unwrap();
    let later = ["Issues/Second.md", "Issues/Proofs.md", "Issues/First.md"].map(String::from);
    vault.reorder(&later, Some("Issues.md")).unwrap();
    let dragged = ["Sponsors.md", "Readers.md", "Issues.md"].map(String::from);
    vault.reorder(&dragged, None).unwrap();
    for sort in ["name", "newest", "oldest", "manual"] {
        vault.set_sort("Issues.md", Some(sort)).unwrap();
    }
    vault.set_sort("Issues/Proofs.md", None).unwrap();
    vault.clear_order(None, None).unwrap();
    vault.rescan().unwrap();
    assert_eq!(fingerprint(dir.path()), before);
    assert_eq!(times(dir.path()), before_times);
}

#[test]
fn a_rename_outside_the_app_keeps_the_arrangement() {
    let dir = tempfile::tempdir().unwrap();
    let index = tempfile::tempdir().unwrap();
    write_vault(dir.path());
    let mut vault = open(dir.path(), index.path());
    let level = ["Issues/Third.md", "Issues/First.md"].map(String::from);
    vault.reorder(&level, Some("Issues.md")).unwrap();
    vault.set_sort("Issues/Proofs.md", Some("oldest")).unwrap();
    let before = arrangement(&vault);

    // Another program renames the area with its folder, and a note on its own.
    let root = dir.path();
    std::fs::rename(root.join("Issues.md"), root.join("Topics.md")).unwrap();
    std::fs::rename(root.join("Issues"), root.join("Topics")).unwrap();
    std::fs::rename(root.join("Readers.md"), root.join("Letters.md")).unwrap();
    vault.rescan().unwrap();

    let renamed = |path: &str| {
        path.replacen("Issues", "Topics", 1)
            .replacen("Readers", "Letters", 1)
    };
    let expected: BTreeMap<_, _> = before
        .into_iter()
        .map(|(path, arranged)| (renamed(&path), arranged))
        .collect();
    assert_eq!(arrangement(&vault), expected);
    // A sync after it keeps it too.
    vault.sync().unwrap();
    assert_eq!(arrangement(&vault), expected);
}

#[test]
fn a_folder_whose_file_is_deleted_outside_is_no_folder_for_the_next_note() {
    let dir = tempfile::tempdir().unwrap();
    let index = tempfile::tempdir().unwrap();
    std::fs::create_dir_all(dir.path().join("Plans")).unwrap();
    std::fs::write(dir.path().join("Plans/Spring.md"), "Spring\n").unwrap();
    let mut vault = open(dir.path(), index.path());
    vault.sync().unwrap();
    // The app gives the folder a file: it stays a folder.
    vault.set_emoji("Plans", Some("🌱")).unwrap();
    assert!(vault.bud("Plans.md").unwrap().unwrap().folder);
    vault.sync().unwrap();

    // The person deletes that file in another program, then writes a note by that name.
    std::fs::remove_file(dir.path().join("Plans.md")).unwrap();
    vault.rescan().unwrap();
    vault.sync().unwrap();
    assert!(
        vault.bud("Plans").unwrap().unwrap().folder,
        "no file: a folder"
    );
    std::fs::write(dir.path().join("Plans.md"), "What the spring holds.\n").unwrap();
    vault.rescan().unwrap();
    vault.sync().unwrap();
    assert!(!vault.bud("Plans.md").unwrap().unwrap().folder);
}

/// Each top-level bud's number in a place, by path.
fn numbers(vault: &Vault, place: bud_core::Place) -> BTreeMap<String, Option<i64>> {
    vault
        .roots(place)
        .unwrap()
        .into_iter()
        .map(|bud| (bud.path, bud.order))
        .collect()
}

/// The Archive is a level of its own, as the Inbox and the Warehouse are: putting the top of
/// Everything in order, or sorting it by name, leaves the archived areas as they were, and
/// putting the Archive in order leaves the top of Everything as it was.
#[test]
fn the_archive_is_a_level_apart_from_the_top_of_everything() {
    use bud_core::Place;
    let dir = tempfile::tempdir().unwrap();
    let index = tempfile::tempdir().unwrap();
    common::copy_dir(&common::fixture(), dir.path());
    std::fs::write(dir.path().join("Archive/Old thing.md"), "Kept\n").unwrap();
    let mut vault = open(dir.path(), index.path());
    let top = numbers(&vault, Place::Everything);

    let archived = ["Archive/Old thing.md", "Archive/Pilot issue.md"].map(String::from);
    vault.reorder(&archived, Some("Archive")).unwrap();
    let archive = numbers(&vault, Place::Archive);
    assert_eq!(archive["Archive/Old thing.md"], Some(1));
    assert_eq!(archive["Archive/Pilot issue.md"], Some(2));
    assert_eq!(
        numbers(&vault, Place::Everything),
        top,
        "The top is left as it was"
    );

    let areas = ["Routines", "Gift ideas.md"].map(String::from);
    vault.reorder(&areas, None).unwrap();
    assert_eq!(numbers(&vault, Place::Everything)["Routines"], Some(1));
    assert_eq!(
        numbers(&vault, Place::Archive),
        archive,
        "The Archive is left as it was"
    );

    // An archived area named for the top is not of that level.
    vault
        .reorder(&["Archive/Pilot issue.md".to_string()], None)
        .unwrap();
    assert_eq!(numbers(&vault, Place::Archive), archive);

    vault.clear_order(None, None).unwrap();
    assert!(numbers(&vault, Place::Everything)
        .values()
        .all(Option::is_none));
    assert_eq!(
        numbers(&vault, Place::Archive),
        archive,
        "Sort by name on Everything leaves the Archive alone"
    );
}
