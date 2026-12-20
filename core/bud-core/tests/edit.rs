//! Editing through the vault: every operation is a file operation first, then the index row.

use bud_core::{sanitize_filename, Bud, Error, Kind, Lens, Place, State, Vault};
use pretty_assertions::assert_eq;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

fn vault_with(files: &[(&str, &str)]) -> (Vault, tempfile::TempDir, tempfile::TempDir) {
    let dir = tempfile::tempdir().unwrap();
    for (name, text) in files {
        let path = dir.path().join(name);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }
    let index = tempfile::tempdir().unwrap();
    let mut vault = Vault::open(dir.path(), index.path().join("index.db")).unwrap();
    vault.rescan().unwrap();
    (vault, dir, index)
}

fn read(root: &Path, name: &str) -> String {
    std::fs::read_to_string(root.join(name)).unwrap()
}

/// Every row, with the mtime left out: a folder's own mtime moves when its entries do.
fn rows(vault: &Vault) -> Vec<Bud> {
    vault
        .all()
        .unwrap()
        .into_iter()
        .map(|mut bud| {
            bud.mtime = 0;
            bud
        })
        .collect()
}

/// The index agrees with what a fresh walk of the folder would make of it.
fn assert_matches_rescan(vault: &mut Vault) {
    let before = rows(vault);
    vault.rescan().unwrap();
    assert_eq!(rows(vault), before);
}

const TREE: [(&str, &str); 4] = [
    ("Launch.md", "---\nstate: open\n---\nTop\n"),
    ("Launch/Name.md", "Name body\n"),
    ("Launch/Name/Shortlist.md", "Shortlist body\n"),
    ("Other.md", "Other body\n"),
];

#[test]
fn sanitizes_file_names() {
    assert_eq!(sanitize_filename("Plain title"), "Plain title");
    assert_eq!(
        sanitize_filename("a/b\\c:d*e?f\"g<h>i|j"),
        "a b c d e f g h i j"
    );
    assert_eq!(sanitize_filename("  padded  "), "padded");
    assert_eq!(sanitize_filename(".hidden"), "hidden");
    assert_eq!(sanitize_filename("..."), "Untitled");
    assert_eq!(sanitize_filename(". .x"), "x");
    assert_eq!(sanitize_filename(""), "Untitled");
    assert_eq!(sanitize_filename(" / "), "Untitled");
    assert_eq!(sanitize_filename("v1.2 notes"), "v1.2 notes");
}

#[test]
fn cuts_a_long_title_to_a_name_the_file_system_takes() {
    let fits = "a".repeat(244);
    assert_eq!(sanitize_filename(&fits), fits);
    assert_eq!(sanitize_filename(&"a".repeat(300)), fits);
    // Never inside a character, and not ending in a space or a dot.
    assert_eq!(sanitize_filename(&"é".repeat(200)), "é".repeat(122));
    let cut = sanitize_filename(&format!("{}. .{}", "a".repeat(241), "b".repeat(20)));
    assert_eq!(cut, "a".repeat(241));
    // The longest name still takes a number, the extension and the dots of a file written first.
    let (mut vault, dir, _index) = vault_with(&[]);
    let title = "ü".repeat(400);
    let first = vault.create(None, &title, Kind::Note, None).unwrap();
    let second = vault.create(None, &title, Kind::Note, None).unwrap();
    assert!(dir.path().join(&first).is_file());
    assert!(dir.path().join(&second).is_file());
    assert!(second.len() <= 255, "{}", second.len());
    let renamed = vault.rename(&first, &"x".repeat(400)).unwrap();
    assert!(dir.path().join(&renamed).is_file());
}

#[test]
fn creates_at_the_root_with_created_and_an_empty_body() {
    let (mut vault, dir, _index) = vault_with(&[]);
    let path = vault.create(None, "Gift ideas", Kind::Note, None).unwrap();
    assert_eq!(path, "Gift ideas.md");
    let text = read(dir.path(), &path);
    assert!(text.starts_with("---\ncreated: "), "{text}");
    assert!(text.ends_with("---\n"), "{text}");
    assert!(!text.contains("state"));
    let bud = vault.bud(&path).unwrap().unwrap();
    assert_eq!(bud.kind, Kind::Note);
    assert_eq!(bud.parent, None);
    assert_eq!(bud.place, Place::Everything);
    assert_eq!(bud.body, "");
    let created = bud.created.unwrap();
    assert_eq!(created.len(), 20, "{created}");
    assert!(created.starts_with("20") && created.ends_with('Z'));
    assert_matches_rescan(&mut vault);
}

#[test]
fn creates_a_todo_with_state_and_source() {
    let (mut vault, dir, _index) = vault_with(&[]);
    let path = vault
        .create(None, "Call the printer", Kind::Todo, Some("phone"))
        .unwrap();
    let text = read(dir.path(), &path);
    assert!(text.contains("state: open\n"));
    assert!(text.contains("source: phone\n"));
    let bud = vault.bud(&path).unwrap().unwrap();
    assert!(bud.is_todo());
    assert_eq!(bud.state, Some(State::Open));
    assert_eq!(bud.source.as_deref(), Some("phone"));
}

#[test]
fn creates_nested_and_makes_the_parent_folder() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let path = vault
        .create(Some("Other.md"), "Child", Kind::Note, None)
        .unwrap();
    assert_eq!(path, "Other/Child.md");
    assert!(dir.path().join("Other").is_dir());
    let bud = vault.bud(&path).unwrap().unwrap();
    assert_eq!(bud.parent.as_deref(), Some("Other.md"));
    assert_eq!(vault.children("Other.md").unwrap().len(), 1);

    let deeper = vault
        .create(Some("Launch/Name.md"), "Deeper", Kind::Todo, None)
        .unwrap();
    assert_eq!(deeper, "Launch/Name/Deeper.md");
    assert_matches_rescan(&mut vault);
}

#[test]
fn creates_in_the_inbox() {
    let (mut vault, dir, _index) = vault_with(&[]);
    let path = vault
        .create(Some("Inbox"), "Quick thought", Kind::Note, Some("share"))
        .unwrap();
    assert_eq!(path, "Inbox/Quick thought.md");
    assert!(dir.path().join("Inbox").is_dir());
    let bud = vault.bud(&path).unwrap().unwrap();
    assert_eq!(bud.place, Place::Inbox);
    assert_eq!(bud.parent, None);
    assert_eq!(vault.roots(Place::Inbox).unwrap().len(), 1);
    assert_matches_rescan(&mut vault);
}

#[test]
fn a_colliding_title_gets_a_number() {
    let (mut vault, _dir, _index) = vault_with(&[("Note.md", "x")]);
    let second = vault.create(None, "Note", Kind::Note, None).unwrap();
    let third = vault.create(None, "Note", Kind::Note, None).unwrap();
    assert_eq!(second, "Note 2.md");
    assert_eq!(third, "Note 3.md");
    assert_eq!(vault.bud("Note 3.md").unwrap().unwrap().title, "Note 3");
    let inbox = vault
        .create(Some("Inbox"), "Note", Kind::Note, None)
        .unwrap();
    assert_eq!(inbox, "Inbox/Note.md");
}

#[test]
fn a_title_is_made_safe_for_a_file_name() {
    let (mut vault, dir, _index) = vault_with(&[]);
    let path = vault.create(None, "../a/b: c?", Kind::Note, None).unwrap();
    assert_eq!(path, "a b  c.md");
    assert!(dir.path().join(&path).is_file());
    assert_eq!(
        vault.create(None, "///", Kind::Note, None).unwrap(),
        "Untitled.md"
    );
}

#[test]
fn creating_under_an_unknown_parent_is_an_error() {
    let (mut vault, _dir, _index) = vault_with(&[]);
    let err = vault
        .create(Some("Missing.md"), "x", Kind::Note, None)
        .unwrap_err();
    assert!(matches!(err, Error::NoSuchBud(_)));
}

#[test]
fn set_body_replaces_the_body_and_keeps_the_frontmatter() {
    let source = "---\n# by hand\ntags: [a]\nstate: open\n---\nOld body\n";
    let (mut vault, dir, _index) = vault_with(&[("Note.md", source)]);
    vault.set_body("Note.md", "New body\n\nSecond\n").unwrap();
    assert_eq!(
        read(dir.path(), "Note.md"),
        "---\n# by hand\ntags: [a]\nstate: open\n---\nNew body\n\nSecond\n"
    );
    assert_eq!(
        vault.bud("Note.md").unwrap().unwrap().body,
        "New body\n\nSecond\n"
    );
    assert!(!dir.path().join("Note.md.tmp").exists());

    vault.set_body("Note.md", "").unwrap();
    assert_eq!(vault.bud("Note.md").unwrap().unwrap().body, "");
    assert_matches_rescan(&mut vault);
}

#[test]
fn set_body_on_a_file_without_frontmatter_and_on_a_folder_bud() {
    let (mut vault, dir, _index) = vault_with(&[("Plain.md", "old"), ("Thread/Child.md", "c")]);
    vault.set_body("Plain.md", "new").unwrap();
    assert_eq!(read(dir.path(), "Plain.md"), "new");
    vault.set_body("Thread", "Thread notes\n").unwrap();
    // The file holds the content alone; the bud stays a folder in the tree document.
    assert_eq!(read(dir.path(), "Thread.md"), "Thread notes\n");
    assert!(vault.bud("Thread.md").unwrap().unwrap().folder);
    assert_eq!(vault.children("Thread.md").unwrap().len(), 1);
    assert!(matches!(
        vault.set_body("Nope.md", "x").unwrap_err(),
        Error::NoSuchBud(_)
    ));
}

#[test]
fn rename_moves_the_file_and_its_folder_and_rewrites_descendants() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let new = vault.rename("Launch.md", "Ship it").unwrap();
    assert_eq!(new, "Ship it.md");
    assert!(dir.path().join("Ship it.md").is_file());
    assert!(dir.path().join("Ship it/Name/Shortlist.md").is_file());
    assert!(!dir.path().join("Launch.md").exists());
    assert!(!dir.path().join("Launch").exists());

    assert!(vault.bud("Launch.md").unwrap().is_none());
    let top = vault.bud("Ship it.md").unwrap().unwrap();
    assert_eq!(top.title, "Ship it");
    assert_eq!(top.state, Some(State::Open));
    let mid = vault.bud("Ship it/Name.md").unwrap().unwrap();
    assert_eq!(mid.parent.as_deref(), Some("Ship it.md"));
    let leaf = vault.bud("Ship it/Name/Shortlist.md").unwrap().unwrap();
    assert_eq!(leaf.parent.as_deref(), Some("Ship it/Name.md"));
    assert_eq!(vault.all().unwrap().len(), 4);
    assert_matches_rescan(&mut vault);
}

#[test]
fn rename_a_middle_bud_and_a_folder_only_bud() {
    let (mut vault, _dir, _index) = vault_with(&TREE);
    assert_eq!(
        vault.rename("Launch/Name.md", "Pick a name").unwrap(),
        "Launch/Pick a name.md"
    );
    let leaf = vault
        .bud("Launch/Pick a name/Shortlist.md")
        .unwrap()
        .unwrap();
    assert_eq!(leaf.parent.as_deref(), Some("Launch/Pick a name.md"));

    let (mut vault, _dir, _index) = vault_with(&[("Thread/Child.md", "c")]);
    assert_eq!(vault.rename("Thread", "Renamed").unwrap(), "Renamed");
    let child = vault.bud("Renamed/Child.md").unwrap().unwrap();
    assert_eq!(child.parent.as_deref(), Some("Renamed"));
    assert_eq!(vault.bud("Renamed").unwrap().unwrap().title, "Renamed");
    assert_matches_rescan(&mut vault);
}

#[test]
fn rename_onto_an_existing_name_is_an_error() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let err = vault.rename("Other.md", "Launch").unwrap_err();
    assert!(matches!(err, Error::Exists(_)));
    assert!(dir.path().join("Other.md").is_file());
    assert!(vault.bud("Other.md").unwrap().is_some());
    assert_eq!(vault.rename("Other.md", "Other").unwrap(), "Other.md");
}

#[test]
fn move_to_carries_the_folder_and_the_descendants() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let new = vault.move_to("Launch/Name.md", Some("Other.md")).unwrap();
    assert_eq!(new, "Other/Name.md");
    assert!(dir.path().join("Other/Name/Shortlist.md").is_file());
    assert!(!dir.path().join("Launch/Name.md").exists());
    let moved = vault.bud("Other/Name.md").unwrap().unwrap();
    assert_eq!(moved.parent.as_deref(), Some("Other.md"));
    let leaf = vault.bud("Other/Name/Shortlist.md").unwrap().unwrap();
    assert_eq!(leaf.parent.as_deref(), Some("Other/Name.md"));
    assert_eq!(vault.all().unwrap().len(), 4);
    assert_matches_rescan(&mut vault);
}

#[test]
fn move_to_the_root_and_into_places() {
    let (mut vault, _dir, _index) = vault_with(&TREE);
    let root = vault.move_to("Launch/Name.md", None).unwrap();
    assert_eq!(root, "Name.md");
    let bud = vault.bud("Name.md").unwrap().unwrap();
    assert_eq!(bud.parent, None);
    assert_eq!(
        vault
            .bud("Name/Shortlist.md")
            .unwrap()
            .unwrap()
            .parent
            .as_deref(),
        Some("Name.md")
    );

    let archived = vault.move_to("Name.md", Some("Archive")).unwrap();
    assert_eq!(archived, "Archive/Name.md");
    let bud = vault.bud(&archived).unwrap().unwrap();
    assert_eq!(bud.place, Place::Archive);
    assert_eq!(bud.parent, None);
    let leaf = vault.bud("Archive/Name/Shortlist.md").unwrap().unwrap();
    assert_eq!(leaf.place, Place::Archive);
    assert_matches_rescan(&mut vault);
}

#[test]
fn moving_into_itself_or_a_descendant_is_an_error() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let before = rows(&vault);
    for target in ["Launch.md", "Launch/Name.md", "Launch/Name/Shortlist.md"] {
        let err = vault.move_to("Launch.md", Some(target)).unwrap_err();
        assert!(matches!(err, Error::Invalid(_)), "{target}: {err}");
    }
    assert!(dir.path().join("Launch.md").is_file());
    assert_eq!(rows(&vault), before);
    assert_eq!(vault.move_to("Launch.md", None).unwrap(), "Launch.md");
}

#[test]
fn move_onto_an_existing_name_is_an_error() {
    let (mut vault, _dir, _index) = vault_with(&[("A/Same.md", "1"), ("Same.md", "2")]);
    let err = vault.move_to("A/Same.md", None).unwrap_err();
    assert!(matches!(err, Error::Exists(_)));
}

#[test]
fn trash_and_restore_round_trip() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let before = rows(&vault);
    vault.trash("Launch/Name.md").unwrap();
    assert!(dir.path().join(".trash/Launch/Name.md").is_file());
    assert!(dir.path().join(".trash/Launch/Name/Shortlist.md").is_file());
    assert!(!dir.path().join("Launch/Name.md").exists());
    assert!(!dir.path().join("Launch/Name").exists());

    let trashed = vault.bud(".trash/Launch/Name.md").unwrap().unwrap();
    assert_eq!(trashed.place, Place::Trash);
    let leaf = vault
        .bud(".trash/Launch/Name/Shortlist.md")
        .unwrap()
        .unwrap();
    assert_eq!(leaf.place, Place::Trash);
    assert_eq!(leaf.parent.as_deref(), Some(".trash/Launch/Name.md"));
    assert!(vault.bud("Launch/Name.md").unwrap().is_none());
    assert_matches_rescan(&mut vault);

    let back = vault.restore(".trash/Launch/Name.md").unwrap();
    assert_eq!(back, "Launch/Name.md");
    assert!(dir.path().join("Launch/Name/Shortlist.md").is_file());
    assert!(!dir.path().join(".trash/Launch").exists());
    assert_eq!(rows(&vault), before);
    assert_matches_rescan(&mut vault);
}

#[test]
fn trash_a_top_level_bud_and_restore_it() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    vault.trash("Launch.md").unwrap();
    assert!(dir.path().join(".trash/Launch.md").is_file());
    let top = vault.bud(".trash/Launch.md").unwrap().unwrap();
    assert_eq!(top.place, Place::Trash);
    assert_eq!(top.parent, None);
    assert_eq!(vault.roots(Place::Trash).unwrap().len(), 1);
    vault.restore(".trash/Launch.md").unwrap();
    assert!(dir.path().join("Launch/Name/Shortlist.md").is_file());
    assert_eq!(vault.roots(Place::Everything).unwrap().len(), 2);
    assert_matches_rescan(&mut vault);
}

#[test]
fn trash_takes_a_number_when_the_trash_holds_the_name_and_restore_gives_it_back() {
    let (mut vault, dir, _index) = vault_with(&[("Inbox/Test.md", "first")]);
    assert_eq!(
        vault.trash("Inbox/Test.md").unwrap(),
        ".trash/Inbox/Test.md"
    );
    let again = vault
        .create(Some("Inbox"), "Test", Kind::Todo, None)
        .unwrap();
    assert_eq!(again, "Inbox/Test.md");
    assert_eq!(vault.trash(&again).unwrap(), ".trash/Inbox/Test 2.md");
    assert_eq!(read(dir.path(), ".trash/Inbox/Test.md"), "first");
    assert!(dir.path().join(".trash/Inbox/Test 2.md").is_file());
    assert!(!dir.path().join("Inbox/Test.md").exists());
    let numbered = vault.bud(".trash/Inbox/Test 2.md").unwrap().unwrap();
    assert_eq!(numbered.place, Place::Trash);
    assert_matches_rescan(&mut vault);

    // Its own name is free again: it goes back under it.
    assert_eq!(
        vault.restore(".trash/Inbox/Test 2.md").unwrap(),
        "Inbox/Test.md"
    );
    let back = vault.bud("Inbox/Test.md").unwrap().unwrap();
    assert_eq!(back.title, "Test");
    assert_eq!(back.state, Some(State::Open));
    // The first one finds its name taken and takes a number.
    assert_eq!(
        vault.restore(".trash/Inbox/Test.md").unwrap(),
        "Inbox/Test 2.md"
    );
    assert_eq!(read(dir.path(), "Inbox/Test 2.md"), "first");
    assert!(!dir.path().join(".trash/Inbox").exists());
    assert_matches_rescan(&mut vault);
}

#[test]
fn a_numbered_bud_keeps_its_number_when_its_own_name_is_taken() {
    let (mut vault, dir, _index) = vault_with(&[("Inbox/Test.md", "first")]);
    vault.trash("Inbox/Test.md").unwrap();
    let second = vault
        .create(Some("Inbox"), "Test", Kind::Note, None)
        .unwrap();
    assert_eq!(vault.trash(&second).unwrap(), ".trash/Inbox/Test 2.md");
    let third = vault
        .create(Some("Inbox"), "Test", Kind::Note, None)
        .unwrap();
    assert_eq!(third, "Inbox/Test.md");
    assert_eq!(
        vault.restore(".trash/Inbox/Test 2.md").unwrap(),
        "Inbox/Test 2.md"
    );
    assert!(dir.path().join("Inbox/Test.md").is_file());
    assert!(dir.path().join("Inbox/Test 2.md").is_file());
    assert_matches_rescan(&mut vault);
}

#[test]
fn trash_counts_a_folder_of_that_name_as_taken_and_moves_the_bud_folder_along() {
    let (mut vault, dir, _index) = vault_with(&[
        ("Launch/Name.md", "kept"),
        ("Launch/Name/Shortlist.md", "a"),
        (".trash/Launch/Name/Old.md", "b"),
        (".trash/Launch/Name 2.md", "c"),
    ]);
    assert_eq!(
        vault.trash("Launch/Name.md").unwrap(),
        ".trash/Launch/Name 3.md"
    );
    assert_eq!(read(dir.path(), ".trash/Launch/Name 3.md"), "kept");
    assert!(dir
        .path()
        .join(".trash/Launch/Name 3/Shortlist.md")
        .is_file());
    let leaf = vault
        .bud(".trash/Launch/Name 3/Shortlist.md")
        .unwrap()
        .unwrap();
    assert_eq!(leaf.parent.as_deref(), Some(".trash/Launch/Name 3.md"));
    assert_matches_rescan(&mut vault);
    assert_eq!(
        vault.restore(".trash/Launch/Name 3.md").unwrap(),
        "Launch/Name.md"
    );
    assert!(dir.path().join("Launch/Name/Shortlist.md").is_file());
    assert_matches_rescan(&mut vault);
}

#[test]
fn a_deleted_numbered_bud_leaves_no_name_behind_for_the_next_one() {
    let (mut vault, _dir, _index) = vault_with(&[("Note.md", "1"), (".trash/Note.md", "0")]);
    assert_eq!(vault.trash("Note.md").unwrap(), ".trash/Note 2.md");
    vault.delete_forever(".trash/Note 2.md").unwrap();
    let other = vault.create(None, "Note 2", Kind::Note, None).unwrap();
    assert_eq!(vault.trash(&other).unwrap(), ".trash/Note 2.md");
    assert_eq!(vault.restore(".trash/Note 2.md").unwrap(), "Note 2.md");
}

#[test]
fn a_bud_under_a_numbered_parent_restores_under_the_name_the_parent_had() {
    let (mut vault, dir, _index) = vault_with(&[
        ("Inbox/Test.md", "first"),
        ("Inbox/Test 2.md", "second"),
        ("Inbox/Test 2/Child.md", "c"),
    ]);
    vault.trash("Inbox/Test.md").unwrap();
    vault.rename("Inbox/Test 2.md", "Test").unwrap();
    assert_eq!(
        vault.trash("Inbox/Test.md").unwrap(),
        ".trash/Inbox/Test 2.md"
    );
    assert!(dir.path().join(".trash/Inbox/Test 2/Child.md").is_file());
    assert_eq!(
        vault.restore(".trash/Inbox/Test 2/Child.md").unwrap(),
        "Inbox/Test/Child.md"
    );
    assert_eq!(read(dir.path(), "Inbox/Test/Child.md"), "c");
    assert!(!dir.path().join("Inbox/Test 2").exists());
    assert!(dir.path().join(".trash/Inbox/Test 2.md").is_file());
    assert_matches_rescan(&mut vault);
}

#[test]
fn trash_and_restore_refuse_the_wrong_place() {
    let (mut vault, _dir, _index) = vault_with(&[("Note.md", "x"), (".trash/Old.md", "y")]);
    assert!(matches!(
        vault.restore("Note.md").unwrap_err(),
        Error::Invalid(_)
    ));
    assert!(matches!(
        vault.trash(".trash/Old.md").unwrap_err(),
        Error::Invalid(_)
    ));
}

#[test]
fn set_state_and_set_pinned_write_the_file_and_never_cascade() {
    let (mut vault, dir, _index) = vault_with(&[
        ("Parent.md", "---\nstate: open\n---\nP\n"),
        ("Parent/Kid.md", "---\nstate: open\n---\nK\n"),
    ]);
    vault.set_state("Parent.md", Some(State::Done)).unwrap();
    assert_eq!(read(dir.path(), "Parent.md"), "---\nstate: done\n---\nP\n");
    assert_eq!(
        vault.bud("Parent.md").unwrap().unwrap().state,
        Some(State::Done)
    );
    let kid = vault.bud("Parent/Kid.md").unwrap().unwrap();
    assert_eq!(kid.state, Some(State::Open));
    assert_eq!(
        read(dir.path(), "Parent/Kid.md"),
        "---\nstate: open\n---\nK\n"
    );

    vault.set_state("Parent.md", Some(State::Open)).unwrap();
    vault.set_pinned("Parent.md", true).unwrap();
    assert_eq!(
        read(dir.path(), "Parent.md"),
        "---\nstate: open\npinned: true\n---\nP\n"
    );
    assert!(vault.bud("Parent.md").unwrap().unwrap().pinned);
    vault.set_pinned("Parent.md", false).unwrap();
    assert!(!vault.bud("Parent.md").unwrap().unwrap().pinned);
    assert_eq!(read(dir.path(), "Parent.md"), "---\nstate: open\n---\nP\n");
}

#[test]
fn set_state_none_makes_a_note() {
    let (mut vault, dir, _index) =
        vault_with(&[("Send.md", "---\nstate: done\npinned: true\n---\nS\n")]);
    vault.set_state("Send.md", None).unwrap();
    assert_eq!(read(dir.path(), "Send.md"), "---\npinned: true\n---\nS\n");
    let bud = vault.bud("Send.md").unwrap().unwrap();
    assert_eq!(bud.kind, Kind::Note);
    assert_eq!(bud.state, None);
    assert_matches_rescan(&mut vault);
}

#[test]
fn set_created_keeps_the_moment_a_bud_was_first_made() {
    let (mut vault, dir, _index) = vault_with(&[("Recipe.md", "Body\n")]);
    vault
        .set_created("Recipe.md", Some("2026-10-02T11:00:00Z"))
        .unwrap();
    assert_eq!(
        read(dir.path(), "Recipe.md"),
        "---\ncreated: 2026-10-02T11:00:00Z\n---\nBody\n"
    );
    let bud = vault.bud("Recipe.md").unwrap().unwrap();
    assert_eq!(bud.created.as_deref(), Some("2026-10-02T11:00:00Z"));
    vault.set_created("Recipe.md", Some("")).unwrap();
    assert_eq!(read(dir.path(), "Recipe.md"), "---\n---\nBody\n");
    assert_matches_rescan(&mut vault);
}

#[test]
fn set_when_and_set_due_write_the_file_and_clear_with_none() {
    let (mut vault, dir, _index) = vault_with(&[("Draft issue.md", "---\nstate: open\n---\nD\n")]);
    vault
        .set_when("Draft issue.md", Some("2026-11-02"))
        .unwrap();
    vault.set_due("Draft issue.md", Some("2026-11-05")).unwrap();
    assert_eq!(
        read(dir.path(), "Draft issue.md"),
        "---\nstate: open\nwhen: 2026-11-02\ndue: 2026-11-05\n---\nD\n"
    );
    let bud = vault.bud("Draft issue.md").unwrap().unwrap();
    assert_eq!(bud.when.as_deref(), Some("2026-11-02"));
    assert_eq!(bud.due.as_deref(), Some("2026-11-05"));
    assert_eq!(bud.state, Some(State::Open));

    vault.set_when("Draft issue.md", None).unwrap();
    vault.set_due("Draft issue.md", Some("")).unwrap();
    assert_eq!(
        read(dir.path(), "Draft issue.md"),
        "---\nstate: open\n---\nD\n"
    );
    let bud = vault.bud("Draft issue.md").unwrap().unwrap();
    assert_eq!((bud.when, bud.due), (None, None));
    assert!(matches!(
        vault.set_due("Nothing.md", Some("2026-11-05")).unwrap_err(),
        Error::NoSuchBud(_)
    ));
    assert_matches_rescan(&mut vault);
}

#[test]
fn delete_forever_removes_the_file_the_folder_and_the_rows() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    vault.trash("Launch/Name.md").unwrap();
    vault.delete_forever(".trash/Launch/Name.md").unwrap();
    assert!(!dir.path().join(".trash/Launch/Name.md").exists());
    assert!(!dir.path().join(".trash/Launch").exists());
    let paths: Vec<String> = rows(&vault).into_iter().map(|b| b.path).collect();
    assert_eq!(paths, ["Other.md", "Launch.md"]);
    assert_matches_rescan(&mut vault);
}

/// A folder that cannot go whole leaves the rows of what is left, and a retry finishes the job.
#[test]
fn delete_forever_that_fails_halfway_can_be_retried() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    vault.trash("Launch.md").unwrap();
    let locked = dir.path().join(".trash/Launch/Name");
    set_mode(&locked, 0o555);
    // Root ignores permission bits: nothing would fail halfway.
    if std::fs::write(locked.join(".probe"), "x").is_ok() {
        set_mode(&locked, 0o755);
        return;
    }
    let first = vault.delete_forever(".trash/Launch.md");
    set_mode(&locked, 0o755);
    assert!(matches!(first.unwrap_err(), Error::Io(_)));
    assert!(!dir.path().join(".trash/Launch.md").exists());
    let left: Vec<String> = rows(&vault).into_iter().map(|b| b.path).collect();
    assert!(left.contains(&".trash/Launch/Name/Shortlist.md".to_string()));
    assert!(
        left.contains(&".trash/Launch.md".to_string()),
        "kept for the retry"
    );
    assert!(left
        .iter()
        .filter(|path| path.starts_with(".trash/Launch/"))
        .all(|path| dir.path().join(path).exists()));

    vault.delete_forever(".trash/Launch.md").unwrap();
    let paths: Vec<String> = rows(&vault).into_iter().map(|b| b.path).collect();
    assert_eq!(paths, ["Other.md"]);
    assert!(!dir.path().join(".trash/Launch").exists());
    assert_matches_rescan(&mut vault);
}

#[test]
fn delete_forever_refuses_a_bud_outside_the_trash() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let before = rows(&vault);
    assert!(matches!(
        vault.delete_forever("Launch.md").unwrap_err(),
        Error::Invalid(_)
    ));
    assert!(matches!(
        vault.delete_forever(".trash").unwrap_err(),
        Error::Invalid(_)
    ));
    assert!(matches!(
        vault.delete_forever(".trash/Nothing.md").unwrap_err(),
        Error::NoSuchBud(_)
    ));
    assert!(dir.path().join("Launch/Name/Shortlist.md").is_file());
    assert_eq!(rows(&vault), before);
}

#[test]
fn empty_trash_removes_every_trashed_bud() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    vault.trash("Launch/Name.md").unwrap();
    vault.trash("Other.md").unwrap();
    vault.empty_trash().unwrap();
    assert!(vault.roots(Place::Trash).unwrap().is_empty());
    let paths: Vec<String> = rows(&vault).into_iter().map(|b| b.path).collect();
    assert_eq!(paths, ["Launch.md"]);
    let left: Vec<_> = std::fs::read_dir(dir.path().join(".trash"))
        .unwrap()
        .collect();
    assert!(left.is_empty());
    assert_matches_rescan(&mut vault);
}

fn set_mode(path: &Path, mode: u32) {
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).unwrap();
}

const FAILING: [(&str, &str); 4] = [
    ("Locked.md", "L"),
    ("Locked/Existing.md", "E"),
    ("Mover.md", "M"),
    ("Mover/Child.md", "C"),
];

fn assert_untouched(vault: &Vault, dir: &Path, before: &[Bud]) {
    assert_eq!(rows(vault), before);
    assert!(dir.join("Mover.md").is_file());
    assert!(dir.join("Mover/Child.md").is_file());
    assert!(dir.join("Locked/Existing.md").is_file());
    assert!(!dir.join("Locked/Mover.md").exists());
    assert!(!dir.join("Locked/Renamed.md").exists());
}

/// A plain file stands where a folder has to be, so the move fails for every user, root included.
#[test]
fn a_move_that_cannot_make_its_folder_changes_no_row() {
    let (mut vault, dir, _index) = vault_with(&FAILING);
    std::fs::remove_dir_all(dir.path().join("Locked")).unwrap();
    std::fs::write(dir.path().join("Locked"), "not a folder").unwrap();
    std::fs::write(dir.path().join(".trash"), "not a folder").unwrap();
    vault.rescan().unwrap();
    let before = rows(&vault);

    let err = vault.move_to("Mover.md", Some("Locked.md")).unwrap_err();
    assert!(matches!(err, Error::Io(_)), "{err}");
    let err = vault.trash("Mover.md").unwrap_err();
    assert!(matches!(err, Error::Io(_)), "{err}");
    assert_eq!(rows(&vault), before);
    assert!(dir.path().join("Mover.md").is_file());
    assert!(dir.path().join("Mover/Child.md").is_file());
}

/// The same with a read-only target folder. Root ignores permission bits, so the probe decides
/// whether the folder really is locked for this user.
#[test]
fn a_move_or_rename_into_a_read_only_folder_changes_no_row() {
    let (mut vault, dir, _index) = vault_with(&FAILING);
    let before = rows(&vault);
    let locked = dir.path().join("Locked");
    set_mode(&locked, 0o555);
    let enforced = std::fs::write(locked.join(".probe"), "x").is_err();
    let moved = vault.move_to("Mover.md", Some("Locked.md"));
    let renamed = vault.rename("Locked/Existing.md", "Renamed");
    set_mode(&locked, 0o755);
    if !enforced {
        return;
    }
    assert!(matches!(moved.unwrap_err(), Error::Io(_)));
    assert!(matches!(renamed.unwrap_err(), Error::Io(_)));
    assert_untouched(&vault, dir.path(), &before);
}

#[test]
fn atomic_writes_leave_no_temp_file_in_view() {
    let (mut vault, dir, _index) = vault_with(&[("Note.md", "x")]);
    vault.set_body("Note.md", "y").unwrap();
    let names: Vec<String> = std::fs::read_dir(dir.path())
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    assert_eq!(names, vec!["Note.md".to_string()]);
}

#[test]
fn planting_an_item_twice_finds_the_bud_it_made() {
    let (mut vault, _dir, _index) = vault_with(&[("Gift ideas.md", "Scarf\n")]);
    let (path, new) = vault
        .plant(None, "Lease draft", Kind::Note, "mail:M-1")
        .unwrap();
    assert!(new);
    assert_eq!(path, "Lease draft.md");
    let bud = vault.bud(&path).unwrap().unwrap();
    assert_eq!(bud.from.as_deref(), Some("mail:M-1"));

    let again = vault
        .plant(Some("Gift ideas.md"), "Lease draft", Kind::Note, "mail:M-1")
        .unwrap();
    assert_eq!(again, (path.clone(), false));
    assert_eq!(vault.planted("mail:M-1").unwrap().unwrap().path, path);
    assert!(vault.planted("mail:M-2").unwrap().is_none());

    vault.trash(&path).unwrap();
    assert!(
        vault.planted("mail:M-1").unwrap().is_none(),
        "a trashed bud is planted again"
    );
}

#[test]
fn a_template_in_the_warehouse_stays_out_of_the_lenses_until_it_leaves() {
    let (mut vault, _dir, _index) = vault_with(&[
        ("Weekly review.md", "---\nstate: open\npinned: true\n---\n"),
        (
            "Weekly review/Clear the inbox.md",
            "---\nstate: open\n---\n",
        ),
    ]);
    assert_eq!(vault.lens(Lens::Todos).unwrap().len(), 2);
    let kept = vault
        .move_to("Weekly review.md", Some("Warehouse"))
        .unwrap();
    assert_eq!(kept, "Warehouse/Weekly review.md");
    let template = vault.bud(&kept).unwrap().unwrap();
    assert_eq!(template.place, Place::Warehouse);
    assert_eq!(template.parent, None);
    assert_eq!(vault.roots(Place::Warehouse).unwrap().len(), 1);
    assert!(vault.lens(Lens::Todos).unwrap().is_empty());
    assert!(vault.lens(Lens::Pinned).unwrap().is_empty());
    assert!(vault.today("2099-01-01").unwrap().is_empty());
    assert_matches_rescan(&mut vault);
    vault.move_to(&kept, None).unwrap();
    assert_eq!(vault.lens(Lens::Todos).unwrap().len(), 2);
}

#[test]
fn text_is_the_file_as_written_and_a_folder_bud_has_none() {
    let (mut vault, dir, _index) = vault_with(&[
        (
            "Kitchen/Shelf.md",
            "---\nstate: open\n# kept\n---\nTop shelf.\n",
        ),
        ("Garage/Bike.md", "Needs air.\n"),
    ]);
    assert_eq!(
        vault.text("Kitchen/Shelf.md").unwrap(),
        "---\nstate: open\n# kept\n---\nTop shelf.\n"
    );
    assert_eq!(vault.text("Kitchen").unwrap(), "");
    vault.set_pinned("Garage/Bike.md", true).unwrap();
    assert_eq!(
        vault.text("Garage/Bike.md").unwrap(),
        read(dir.path(), "Garage/Bike.md")
    );
    assert!(matches!(vault.text("Nowhere.md"), Err(Error::NoSuchBud(_))));
}

const LEVEL: [(&str, &str); 5] = [
    ("Studio.md", "---\nstate: open\n---\nStudio body\n"),
    (
        "Studio/Ink.md",
        "---\ntags: [print]\norder: 1\n---\nInk body\n",
    ),
    (
        "Studio/Paper.md",
        "---\n# kept\norder: 2\nsource: phone\n---\nPaper body\n",
    ),
    ("Studio/Bindery/Thread.md", "Thread body\n"),
    ("Studio/Glue.md", "Glue body\n"),
];

/// Every file of the vault with its text and modification time.
fn files(root: &Path) -> std::collections::BTreeMap<String, (String, std::time::SystemTime)> {
    fn visit(
        root: &Path,
        dir: &Path,
        out: &mut std::collections::BTreeMap<String, (String, std::time::SystemTime)>,
    ) {
        for entry in std::fs::read_dir(dir).unwrap() {
            let entry = entry.unwrap();
            if entry.file_type().unwrap().is_dir() {
                visit(root, &entry.path(), out);
            } else {
                let path = entry.path();
                let rel = path
                    .strip_prefix(root)
                    .unwrap()
                    .to_string_lossy()
                    .into_owned();
                let time = entry.metadata().unwrap().modified().unwrap();
                out.insert(rel, (std::fs::read_to_string(&path).unwrap(), time));
            }
        }
    }
    let mut out = std::collections::BTreeMap::new();
    visit(root, root, &mut out);
    out
}

fn order(vault: &Vault, path: &str) -> Option<i64> {
    vault.bud(path).unwrap().unwrap().order
}

#[test]
fn reorder_numbers_the_level_and_writes_no_file() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    // The numbers an earlier build wrote were read on open.
    assert_eq!(order(&vault, "Studio/Ink.md"), Some(1));
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(2));
    assert_eq!(order(&vault, "Studio/Glue.md"), None);
    let before = files(dir.path());
    let paths = ["Studio/Ink.md", "Studio/Paper.md", "Studio/Glue.md"].map(String::from);
    vault.reorder(&paths, Some("Studio.md")).unwrap();
    assert_eq!(order(&vault, "Studio/Glue.md"), Some(3));

    // A move earlier: the first two swap.
    let swapped = ["Studio/Paper.md", "Studio/Ink.md", "Studio/Glue.md"].map(String::from);
    vault.reorder(&swapped, Some("Studio.md")).unwrap();
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(1));
    assert_eq!(order(&vault, "Studio/Ink.md"), Some(2));
    assert_eq!(order(&vault, "Studio/Glue.md"), Some(3));
    // A drag: the last to the front.
    let dragged = ["Studio/Glue.md", "Studio/Paper.md", "Studio/Ink.md"].map(String::from);
    vault.reorder(&dragged, Some("Studio.md")).unwrap();
    assert_eq!(order(&vault, "Studio/Glue.md"), Some(1));
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(2));
    assert_eq!(order(&vault, "Studio/Ink.md"), Some(3));
    assert_eq!(files(dir.path()), before);
    assert_matches_rescan(&mut vault);
}

#[test]
fn reorder_skips_a_path_that_is_gone_or_not_a_child() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    let before = files(dir.path());
    let paths = [
        "Studio/Gone.md",
        "Studio/Bindery/Thread.md",
        "Studio/Glue.md",
        "Studio/Glue.md",
        "Studio.md",
    ]
    .map(String::from);
    vault.reorder(&paths, Some("Studio.md")).unwrap();
    // Named first; the ones left out keep their places after it.
    assert_eq!(order(&vault, "Studio/Glue.md"), Some(1));
    assert_eq!(order(&vault, "Studio/Ink.md"), Some(2));
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(3));
    assert_eq!(order(&vault, "Studio/Bindery/Thread.md"), None);
    assert_eq!(order(&vault, "Studio.md"), None);
    assert_eq!(files(dir.path()), before);
    assert_matches_rescan(&mut vault);
}

#[test]
fn reorder_numbers_a_folder_without_a_file_and_makes_none() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    let before = files(dir.path());
    let paths = ["Studio/Bindery", "Studio/Ink.md"].map(String::from);
    vault.reorder(&paths, Some("Studio.md")).unwrap();
    assert!(!dir.path().join("Studio/Bindery.md").exists());
    let bindery = vault.bud("Studio/Bindery").unwrap().unwrap();
    assert_eq!(bindery.order, Some(1));
    assert!(bindery.folder);
    assert_eq!(order(&vault, "Studio/Ink.md"), Some(2));
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(3));
    assert_eq!(files(dir.path()), before);
    assert_matches_rescan(&mut vault);
}

#[test]
fn reorder_at_the_top_numbers_the_areas() {
    let (mut vault, dir, _index) = vault_with(&TREE);
    let before = files(dir.path());
    let paths = ["Other.md", "Launch.md"].map(String::from);
    vault.reorder(&paths, None).unwrap();
    assert_eq!(order(&vault, "Other.md"), Some(1));
    assert_eq!(order(&vault, "Launch.md"), Some(2));
    // A child is not an area: naming it at the top does nothing.
    let inner = ["Launch/Name.md".to_string()];
    vault.reorder(&inner, None).unwrap();
    assert_eq!(order(&vault, "Launch/Name.md"), None);
    assert_eq!(order(&vault, "Other.md"), Some(1));
    assert_eq!(files(dir.path()), before);
    assert_matches_rescan(&mut vault);
}

#[test]
fn clear_order_takes_the_numbers_off_and_writes_no_file() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    let before = files(dir.path());
    vault.clear_order(Some("Studio.md"), None).unwrap();
    for bud in vault.children("Studio.md").unwrap() {
        assert_eq!(bud.order, None, "{}", bud.path);
    }
    // The numbers an earlier build wrote stay in the files, stale, and are not read again.
    assert_eq!(files(dir.path()), before);
    assert_matches_rescan(&mut vault);
    assert_eq!(order(&vault, "Studio/Ink.md"), None);
}

#[test]
fn a_content_edit_leaves_the_old_keys_as_they_are_and_keeps_the_place() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    vault
        .set_state("Studio/Paper.md", Some(State::Done))
        .unwrap();
    // A device that still reads the keys keeps reading them.
    assert_eq!(
        read(dir.path(), "Studio/Paper.md"),
        "---\n# kept\norder: 2\nsource: phone\nstate: done\n---\nPaper body\n"
    );
    vault.set_body("Studio/Ink.md", "Ink, again\n").unwrap();
    assert_eq!(
        read(dir.path(), "Studio/Ink.md"),
        "---\ntags: [print]\norder: 1\n---\nInk, again\n"
    );
    assert_eq!(order(&vault, "Studio/Ink.md"), Some(1));
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(2));
    // Read once: taking the numbers off sticks through the edits and a rescan.
    vault.clear_order(Some("Studio.md"), None).unwrap();
    vault
        .set_body("Studio/Ink.md", "Ink, a third time\n")
        .unwrap();
    vault.rescan().unwrap();
    assert_eq!(order(&vault, "Studio/Ink.md"), None);
    assert_matches_rescan(&mut vault);
}

#[test]
fn reorder_skips_a_file_deleted_outside_since_the_last_scan() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    std::fs::remove_file(dir.path().join("Studio/Glue.md")).unwrap();
    let paths = ["Studio/Glue.md", "Studio/Paper.md", "Studio/Ink.md"].map(String::from);
    vault.reorder(&paths, Some("Studio.md")).unwrap();
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(1));
    assert_eq!(order(&vault, "Studio/Ink.md"), Some(2));
    vault.set_sort("Studio/Glue.md", Some("newest")).unwrap();
}

#[test]
fn clear_order_can_take_the_number_off_some_children_only() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    let before = files(dir.path());
    let only = ["Studio/Ink.md".to_string()];
    vault.clear_order(Some("Studio.md"), Some(&only)).unwrap();
    assert_eq!(order(&vault, "Studio/Ink.md"), None);
    assert_eq!(order(&vault, "Studio/Paper.md"), Some(1));
    assert_eq!(files(dir.path()), before);
    assert_matches_rescan(&mut vault);
}

#[test]
fn set_sort_keeps_how_a_folder_sorts_writes_no_file_and_refuses_another_word() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    let before = files(dir.path());
    vault.set_sort("Studio.md", Some("newest")).unwrap();
    assert_eq!(
        vault.bud("Studio.md").unwrap().unwrap().sort.as_deref(),
        Some("newest")
    );
    assert!(vault.set_sort("Studio.md", Some("size")).is_err());
    assert_eq!(
        vault.bud("Studio.md").unwrap().unwrap().sort.as_deref(),
        Some("newest")
    );
    // A folder with no file of its own keeps its sort without one.
    vault.set_sort("Studio/Bindery", Some("manual")).unwrap();
    assert!(!dir.path().join("Studio/Bindery.md").exists());
    assert_eq!(
        vault
            .bud("Studio/Bindery")
            .unwrap()
            .unwrap()
            .sort
            .as_deref(),
        Some("manual")
    );
    vault.set_sort("Studio.md", None).unwrap();
    assert_eq!(vault.bud("Studio.md").unwrap().unwrap().sort, None);
    assert_eq!(files(dir.path()), before);
    assert_matches_rescan(&mut vault);
}

#[test]
fn a_file_made_for_a_folder_keeps_it_a_folder_and_a_persons_file_is_not_one() {
    let (mut vault, dir, _index) = vault_with(&LEVEL);
    assert!(
        vault.bud("Studio/Bindery").unwrap().unwrap().folder,
        "no file of its own"
    );
    assert!(!vault.bud("Studio/Ink.md").unwrap().unwrap().folder);
    vault.set_sort("Studio/Bindery", Some("oldest")).unwrap();
    vault
        .reorder(&["Studio/Bindery".to_string()], Some("Studio.md"))
        .unwrap();
    vault
        .set_state("Studio/Bindery", Some(State::Open))
        .unwrap();
    assert_eq!(
        read(dir.path(), "Studio/Bindery.md"),
        "---\nstate: open\n---\n"
    );
    let bindery = vault.bud("Studio/Bindery.md").unwrap().unwrap();
    assert!(bindery.folder);
    // Its arrangement went with it to its file.
    assert_eq!(bindery.order, Some(1));
    assert_eq!(bindery.sort.as_deref(), Some("oldest"));
    vault.set_sort("Studio.md", Some("name")).unwrap();
    assert!(!vault.bud("Studio.md").unwrap().unwrap().folder);
    assert_matches_rescan(&mut vault);
}
