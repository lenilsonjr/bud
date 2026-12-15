//! Writing properties through the vault: one file changes, its body does not, the index follows.

use bud_core::{split_frontmatter, Properties, State, Vault};
use pretty_assertions::assert_eq;
use std::path::Path;

const SOURCE: &str = "---\n# written by hand\ntags: [brand, 'launch']\naliases:\n  - Sender\nstate: open\n---\nDomain records are in the shared doc.\n\nSecond paragraph.\n";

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

fn body_of(root: &Path, name: &str) -> String {
    let text = std::fs::read_to_string(root.join(name)).unwrap();
    split_frontmatter(&text).1.to_string()
}

#[test]
fn sets_one_key_and_leaves_the_rest_of_the_file_alone() {
    let (mut vault, dir, _index) = vault_with(&[("Set up the sender.md", SOURCE)]);
    let before = body_of(dir.path(), "Set up the sender.md");
    let bud = vault.bud("Set up the sender.md").unwrap().unwrap();
    let props = Properties {
        state: Some(State::Done),
        ..Default::default()
    };
    vault.set_properties(&bud.path, &props).unwrap();

    let text = std::fs::read_to_string(dir.path().join("Set up the sender.md")).unwrap();
    assert_eq!(
        text,
        SOURCE.replace("state: open", "state: done"),
        "only the state line changes"
    );
    assert_eq!(body_of(dir.path(), "Set up the sender.md"), before);
    let after = vault.bud("Set up the sender.md").unwrap().unwrap();
    assert_eq!(after.state, Some(State::Done));
    assert_eq!(after.body, bud.body);
    assert!(!dir.path().join("Set up the sender.md.tmp").exists());
}

#[test]
fn the_row_follows_every_property() {
    let (mut vault, _dir, _index) = vault_with(&[("Note.md", "Just a note\n")]);
    let props = Properties {
        state: Some(State::Open),
        when: Some("2026-11-02".into()),
        due: Some("2026-11-05".into()),
        pinned: true,
        created: Some("2026-10-02T11:00:00Z".into()),
        source: Some("phone".into()),
        from: None,
        from_state: None,
        emoji: Some("🚀".into()),
        length: Some(90),
        closed: None,
        closed_from: None,
        order: None,
        sort: None,
        folder: false,
    };
    vault.set_properties("Note.md", &props).unwrap();
    let bud = vault.bud("Note.md").unwrap().unwrap();
    assert!(bud.is_todo());
    assert_eq!(bud.when.as_deref(), Some("2026-11-02"));
    assert_eq!(bud.due.as_deref(), Some("2026-11-05"));
    assert!(bud.pinned);
    assert_eq!(bud.created.as_deref(), Some("2026-10-02T11:00:00Z"));
    assert_eq!(bud.source.as_deref(), Some("phone"));
    assert_eq!(bud.emoji.as_deref(), Some("🚀"));
    assert_eq!(bud.length, Some(90));
    assert_eq!(bud.body, "Just a note\n");

    vault
        .set_properties("Note.md", &Properties::default())
        .unwrap();
    let bud = vault.bud("Note.md").unwrap().unwrap();
    assert!(!bud.is_todo());
    assert!(!bud.pinned);
    assert_eq!(bud.due, None);
}

#[test]
fn a_folder_only_bud_gets_a_file_beside_it_and_keeps_its_children() {
    let (mut vault, dir, _index) = vault_with(&[("Thread/Child.md", "Child body\n")]);
    assert!(vault.bud("Thread").unwrap().is_some());
    let props = Properties {
        state: Some(State::Open),
        ..Default::default()
    };
    vault.set_properties("Thread", &props).unwrap();

    let text = std::fs::read_to_string(dir.path().join("Thread.md")).unwrap();
    assert_eq!(text, "---\nstate: open\nfolder: true\n---\n");
    assert!(
        vault.bud("Thread.md").unwrap().unwrap().folder,
        "the file carries the folder's mark"
    );
    assert!(dir.path().join("Thread").is_dir());
    assert!(vault.bud("Thread").unwrap().is_none());
    let bud = vault.bud("Thread.md").unwrap().unwrap();
    assert_eq!(bud.title, "Thread");
    assert_eq!(bud.state, Some(State::Open));
    let children = vault.children("Thread.md").unwrap();
    assert_eq!(children.len(), 1);
    assert_eq!(children[0].path, "Thread/Child.md");

    // A rescan agrees with what set_properties left in the index.
    let before = vault.all().unwrap();
    vault.rescan().unwrap();
    assert_eq!(vault.all().unwrap(), before);
}

#[test]
fn an_unknown_path_is_an_error_and_writes_nothing() {
    let (mut vault, dir, _index) = vault_with(&[("Note.md", "x")]);
    let err = vault
        .set_properties("Missing.md", &Properties::default())
        .unwrap_err();
    assert!(matches!(err, bud_core::Error::NoSuchBud(_)));
    assert!(!dir.path().join("Missing.md").exists());
}

#[test]
fn an_area_a_folder_and_a_todo_each_take_one_emoji() {
    let (mut vault, dir, _index) = vault_with(&[
        ("Garden.md", "An area\n"),
        ("Garden/Seeds/Order.md", "---\nstate: open\n---\n"),
    ]);
    vault.set_emoji("Garden.md", Some("🌱")).unwrap();
    vault
        .set_emoji("Garden/Seeds/Order.md", Some("📦"))
        .unwrap();
    vault.set_emoji("Garden/Seeds", Some("🫘")).unwrap();

    assert_eq!(
        std::fs::read_to_string(dir.path().join("Garden.md")).unwrap(),
        "---\nemoji: 🌱\n---\nAn area\n"
    );
    assert_eq!(
        std::fs::read_to_string(dir.path().join("Garden/Seeds/Order.md")).unwrap(),
        "---\nstate: open\nemoji: 📦\n---\n"
    );
    let order = vault.bud("Garden/Seeds/Order.md").unwrap().unwrap();
    assert_eq!(order.emoji.as_deref(), Some("📦"));
    assert!(order.is_todo());

    // The folder gained its own file beside it and kept its child.
    assert_eq!(
        std::fs::read_to_string(dir.path().join("Garden/Seeds.md")).unwrap(),
        "---\nemoji: 🫘\nfolder: true\n---\n"
    );
    assert!(vault.bud("Garden/Seeds").unwrap().is_none());
    let folder = vault.bud("Garden/Seeds.md").unwrap().unwrap();
    assert_eq!(folder.emoji.as_deref(), Some("🫘"));
    let children = vault.children("Garden/Seeds.md").unwrap();
    assert_eq!(children.len(), 1);
    assert_eq!(children[0].path, "Garden/Seeds/Order.md");
    assert_eq!(children[0].parent.as_deref(), Some("Garden/Seeds.md"));

    let before = vault.all().unwrap();
    vault.rescan().unwrap();
    assert_eq!(vault.all().unwrap(), before, "a rescan reads the same");

    vault.set_emoji("Garden.md", None).unwrap();
    assert_eq!(
        std::fs::read_to_string(dir.path().join("Garden.md")).unwrap(),
        "---\n---\nAn area\n"
    );
}

#[test]
fn an_emoji_that_is_not_one_emoji_is_refused_and_writes_nothing() {
    let (mut vault, dir, _index) = vault_with(&[("Note.md", "x")]);
    for bad in ["🚀🚀", "a", "🚀 Launch", ":)"] {
        let err = vault.set_emoji("Note.md", Some(bad)).unwrap_err();
        assert!(matches!(err, bud_core::Error::Invalid(_)), "{bad}");
        let props = Properties {
            emoji: Some(bad.into()),
            ..Default::default()
        };
        assert!(vault.set_properties("Note.md", &props).is_err());
    }
    let err = vault
        .set_properties(
            "Note.md",
            &Properties {
                length: Some(0),
                ..Default::default()
            },
        )
        .unwrap_err();
    assert!(matches!(err, bud_core::Error::Invalid(_)));
    assert_eq!(
        std::fs::read_to_string(dir.path().join("Note.md")).unwrap(),
        "x"
    );
    assert_eq!(vault.bud("Note.md").unwrap().unwrap().emoji, None);
}

#[test]
fn a_length_and_a_timed_when_are_kept() {
    let (mut vault, dir, _index) = vault_with(&[("Call.md", "---\nwhen: 2026-11-30\n---\n")]);
    assert_eq!(
        vault.bud("Call.md").unwrap().unwrap().when.as_deref(),
        Some("2026-11-30"),
        "a day alone still loads"
    );
    vault
        .set_when("Call.md", Some("2026-11-30T14:00:00-03:00"))
        .unwrap();
    vault.set_length("Call.md", Some(45)).unwrap();
    assert_eq!(
        std::fs::read_to_string(dir.path().join("Call.md")).unwrap(),
        "---\nwhen: 2026-11-30T14:00:00-03:00\nlength: 45\n---\n"
    );
    let bud = vault.bud("Call.md").unwrap().unwrap();
    assert_eq!(bud.when.as_deref(), Some("2026-11-30T14:00:00-03:00"));
    assert_eq!(bud.length, Some(45));
    for bad in [0, bud_core::MAX_LENGTH + 1] {
        assert!(vault.set_length("Call.md", Some(bad)).is_err(), "{bad}");
    }
    assert_eq!(
        vault.bud("Call.md").unwrap().unwrap().length,
        Some(45),
        "kept"
    );
    vault.set_length("Call.md", None).unwrap();
    assert_eq!(vault.bud("Call.md").unwrap().unwrap().length, None);
}

#[test]
fn a_close_and_the_area_it_left_are_written_read_back_and_removed() {
    let (mut vault, dir, _index) = vault_with(&[("Set up the sender.md", SOURCE)]);
    vault
        .set_closed(
            "Set up the sender.md",
            Some("2026-11-02"),
            Some("Launch the newsletter.md"),
        )
        .unwrap();
    let text = std::fs::read_to_string(dir.path().join("Set up the sender.md")).unwrap();
    assert!(text.contains("closed: 2026-11-02\nclosed-from: Launch the newsletter.md\n---\n"));
    let bud = vault.bud("Set up the sender.md").unwrap().unwrap();
    assert_eq!(bud.closed.as_deref(), Some("2026-11-02"));
    assert_eq!(bud.closed_from.as_deref(), Some("Launch the newsletter.md"));

    vault
        .set_closed("Set up the sender.md", None, Some(""))
        .unwrap();
    let text = std::fs::read_to_string(dir.path().join("Set up the sender.md")).unwrap();
    assert_eq!(text, SOURCE, "the file is back as it was");
    let bud = vault.bud("Set up the sender.md").unwrap().unwrap();
    assert_eq!((bud.closed, bud.closed_from), (None, None));
}

#[test]
fn a_chapter_follows_the_area_it_left_through_a_rename_and_a_move() {
    let (mut vault, dir, _index) = vault_with(&[
        ("Home.md", "The house\n"),
        ("Home/Paint the fence.md", "---\nstate: open\n---\n"),
        ("Studio.md", "The studio\n"),
        ("Move the press.md", "---\nstate: done\n---\n"),
    ]);
    vault
        .set_closed("Move the press.md", Some("2026-11-02"), Some("Home.md"))
        .unwrap();

    let renamed = vault.rename("Home.md", "House").unwrap();
    assert_eq!(renamed, "House.md");
    let bud = vault.bud("Move the press.md").unwrap().unwrap();
    assert_eq!(bud.closed_from.as_deref(), Some("House.md"));
    assert_eq!(bud.closed.as_deref(), Some("2026-11-02"));
    let text = std::fs::read_to_string(dir.path().join("Move the press.md")).unwrap();
    assert!(text.contains("closed-from: House.md\n"), "{text}");

    let moved = vault.move_to("House.md", Some("Studio.md")).unwrap();
    assert_eq!(moved, "Studio/House.md");
    let bud = vault.bud("Move the press.md").unwrap().unwrap();
    assert_eq!(bud.closed_from.as_deref(), Some("Studio/House.md"));

    // A bud that left no area is untouched.
    let other = vault.bud("Paint the fence.md");
    assert!(other.unwrap().is_none());
    let fence = vault
        .bud("Studio/House/Paint the fence.md")
        .unwrap()
        .unwrap();
    assert_eq!(fence.closed_from, None);
}
