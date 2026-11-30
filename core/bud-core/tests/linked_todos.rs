//! To-dos that hold to-dos living elsewhere: a list line with a link, checked where it points.

use bud_core::{Error, Place, Progress, State, Vault};
use pretty_assertions::assert_eq;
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

fn paths(vault: &Vault, path: &str) -> Vec<String> {
    vault
        .linked_todos(path)
        .unwrap()
        .into_iter()
        .map(|b| b.path)
        .collect()
}

const WORLD: &[(&str, &str)] = &[
    (
        "Launch the newsletter.md",
        "---\nstate: open\n---\nA monthly letter for the garden club.\n",
    ),
    (
        "Launch the newsletter/Pick a name.md",
        "---\nstate: open\n---\n",
    ),
    (
        "Launch the newsletter/Set up the sender.md",
        "---\nstate: done\n---\n",
    ),
    (
        "Launch the newsletter/Design notes.md",
        "Warm, not corporate.\n",
    ),
    (
        "Q4 roadmap/Review the onboarding flow.md",
        "---\nstate: open\n---\n",
    ),
    (
        "Learn a language/Ten minutes a day.md",
        "---\nstate: done\n---\n",
    ),
    (
        "Friday focus.md",
        "---\nstate: open\n---\nThe block for the week.\n",
    ),
];

#[test]
fn a_list_line_links_a_todo_with_its_state() {
    let (vault, _dir, _index) = vault_with(&[
        WORLD[0],
        WORLD[3],
        WORLD[4],
        WORLD[5],
        (
            "Friday focus.md",
            "---\nstate: open\n---\nAbout [[Ten minutes a day]] in prose.\n\
             - [[Review the onboarding flow]]\n- [[Design notes]]\n* [[ten minutes a day]]\n\
             - [[Nowhere]]\n- [[Friday focus]]\n- [[Review the onboarding flow]] again\n",
        ),
    ]);
    let linked = vault.linked_todos("Friday focus.md").unwrap();
    assert_eq!(
        linked
            .iter()
            .map(|b| (b.path.as_str(), b.state))
            .collect::<Vec<_>>(),
        vec![
            (
                "Q4 roadmap/Review the onboarding flow.md",
                Some(State::Open)
            ),
            ("Learn a language/Ten minutes a day.md", Some(State::Done)),
        ],
        "prose, notes, itself and unresolved links are left out; each to-do once"
    );
}

#[test]
fn linking_writes_a_list_line_and_moves_nothing() {
    let (mut vault, dir, _index) = vault_with(WORLD);
    let target = "Q4 roadmap/Review the onboarding flow.md";
    vault.link_todo("Friday focus.md", target).unwrap();
    vault.link_todo("Friday focus.md", target).unwrap();
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        "---\nstate: open\n---\nThe block for the week.\n- [[Review the onboarding flow]]\n",
        "linking twice writes one line"
    );
    let still = vault.bud(target).unwrap().unwrap();
    assert_eq!(still.parent.as_deref(), Some("Q4 roadmap"));
    assert_eq!(still.place, Place::Everything);
    assert_eq!(read(dir.path(), target), "---\nstate: open\n---\n");
    assert_eq!(paths(&vault, "Friday focus.md"), vec![target]);
}

#[test]
fn a_title_that_names_two_buds_links_by_path() {
    let (mut vault, dir, _index) = vault_with(&[
        WORLD[6],
        ("Garden/Water.md", "---\nstate: open\n---\n"),
        ("Kitchen/Water.md", "---\nstate: open\n---\n"),
    ]);
    vault
        .link_todo("Friday focus.md", "Kitchen/Water.md")
        .unwrap();
    assert!(read(dir.path(), "Friday focus.md").ends_with("- [[Kitchen/Water.md]]\n"));
    assert_eq!(paths(&vault, "Friday focus.md"), vec!["Kitchen/Water.md"]);
}

#[test]
fn only_todos_link_and_never_to_themselves() {
    let (mut vault, _dir, _index) = vault_with(WORLD);
    let note = "Launch the newsletter/Design notes.md";
    assert!(matches!(
        vault.link_todo("Friday focus.md", note),
        Err(Error::Invalid(_))
    ));
    assert!(matches!(
        vault.link_todo(note, "Friday focus.md"),
        Err(Error::Invalid(_))
    ));
    assert!(matches!(
        vault.link_todo("Friday focus.md", "Friday focus.md"),
        Err(Error::Invalid(_))
    ));
    assert!(matches!(
        vault.link_todo("Friday focus.md", "Nowhere.md"),
        Err(Error::NoSuchBud(_))
    ));
}

#[test]
fn unlinking_takes_out_the_line_and_leaves_the_todo() {
    let (mut vault, dir, _index) = vault_with(WORLD);
    let target = "Q4 roadmap/Review the onboarding flow.md";
    vault.link_todo("Friday focus.md", target).unwrap();
    vault
        .link_todo("Friday focus.md", "Learn a language/Ten minutes a day.md")
        .unwrap();
    vault.unlink_todo("Friday focus.md", target).unwrap();
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        "---\nstate: open\n---\nThe block for the week.\n- [[Ten minutes a day]]\n"
    );
    assert!(vault.bud(target).unwrap().is_some());
    vault.unlink_todo("Friday focus.md", target).unwrap();
}

#[test]
fn checking_a_link_checks_the_todo_it_points_to() {
    let (mut vault, dir, _index) = vault_with(WORLD);
    let target = "Q4 roadmap/Review the onboarding flow.md";
    vault.link_todo("Friday focus.md", target).unwrap();
    let before = read(dir.path(), "Friday focus.md");
    vault
        .check_linked("Friday focus.md", target, State::Done)
        .unwrap();
    assert_eq!(vault.bud(target).unwrap().unwrap().state, Some(State::Done));
    assert_eq!(read(dir.path(), target), "---\nstate: done\n---\n");
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        before,
        "nothing is copied into the to-do that holds the link"
    );
    vault
        .check_linked("Friday focus.md", target, State::Open)
        .unwrap();
    assert_eq!(vault.bud(target).unwrap().unwrap().state, Some(State::Open));
    assert!(matches!(
        vault.check_linked(
            "Friday focus.md",
            "Launch the newsletter/Pick a name.md",
            State::Done
        ),
        Err(Error::Invalid(_))
    ));
}

#[test]
fn progress_counts_children_and_linked_todos_once() {
    let (mut vault, _dir, _index) = vault_with(WORLD);
    let parent = "Launch the newsletter.md";
    assert_eq!(
        vault.progress(parent).unwrap(),
        Progress { done: 1, total: 2 },
        "a note among the children is not a to-do"
    );
    vault
        .link_todo(parent, "Learn a language/Ten minutes a day.md")
        .unwrap();
    vault
        .link_todo(parent, "Q4 roadmap/Review the onboarding flow.md")
        .unwrap();
    vault
        .link_todo(parent, "Launch the newsletter/Pick a name.md")
        .unwrap();
    assert_eq!(
        vault.progress(parent).unwrap(),
        Progress { done: 2, total: 4 }
    );
}

#[test]
fn a_todo_with_open_linked_todos_stays_open() {
    let (mut vault, _dir, _index) = vault_with(WORLD);
    let target = "Q4 roadmap/Review the onboarding flow.md";
    vault.link_todo("Friday focus.md", target).unwrap();
    vault
        .check_linked("Friday focus.md", target, State::Done)
        .unwrap();
    vault
        .check_linked("Friday focus.md", target, State::Open)
        .unwrap();
    assert_eq!(
        vault.bud("Friday focus.md").unwrap().unwrap().state,
        Some(State::Open)
    );
    vault
        .set_state("Friday focus.md", Some(State::Done))
        .unwrap();
    assert_eq!(
        vault.bud(target).unwrap().unwrap().state,
        Some(State::Open),
        "closing the holder leaves its linked to-dos as they are"
    );
    vault
        .set_state("Friday focus.md", Some(State::Open))
        .unwrap();
    assert_eq!(
        vault.progress("Friday focus.md").unwrap(),
        Progress { done: 0, total: 1 }
    );
    assert_eq!(
        vault.bud("Friday focus.md").unwrap().unwrap().state,
        Some(State::Open)
    );
}

#[test]
fn a_top_level_title_shared_by_two_todos_links_by_path_and_only_once() {
    let (mut vault, dir, _index) = vault_with(&[
        WORLD[6],
        ("Water.md", "---\nstate: open\n---\n"),
        ("Kitchen/Water.md", "---\nstate: open\n---\n"),
    ]);
    vault.link_todo("Friday focus.md", "Water.md").unwrap();
    vault.link_todo("Friday focus.md", "Water.md").unwrap();
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        "---\nstate: open\n---\nThe block for the week.\n- [[Water.md]]\n"
    );
    assert_eq!(paths(&vault, "Friday focus.md"), vec!["Water.md"]);
}

#[test]
fn a_target_no_link_can_name_is_refused_and_nothing_is_written() {
    let (mut vault, dir, _index) = vault_with(&[
        WORLD[6],
        ("Fix bug #12.md", "---\nstate: open\n---\n"),
        ("Fix bug.md", "---\nstate: open\n---\n"),
    ]);
    let before = read(dir.path(), "Friday focus.md");
    assert!(matches!(
        vault.link_todo("Friday focus.md", "Fix bug #12.md"),
        Err(Error::Invalid(_))
    ));
    assert_eq!(read(dir.path(), "Friday focus.md"), before);
    assert!(paths(&vault, "Friday focus.md").is_empty());
}

#[test]
fn a_body_that_ends_in_a_fence_has_it_closed_before_the_link() {
    let (mut vault, dir, _index) = vault_with(&[
        ("Friday focus.md", "---\nstate: open\n---\n~~~~\nsome code"),
        WORLD[4],
    ]);
    let target = "Q4 roadmap/Review the onboarding flow.md";
    vault.link_todo("Friday focus.md", target).unwrap();
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        "---\nstate: open\n---\n~~~~\nsome code\n~~~~\n- [[Review the onboarding flow]]\n"
    );
    assert_eq!(paths(&vault, "Friday focus.md"), vec![target]);
}

#[test]
fn linking_and_unlinking_start_from_the_file_on_disk() {
    let (mut vault, dir, _index) = vault_with(WORLD);
    std::fs::write(
        dir.path().join("Friday focus.md"),
        "---\nstate: open\n---\nWritten elsewhere.\n",
    )
    .unwrap();
    let target = "Q4 roadmap/Review the onboarding flow.md";
    vault.link_todo("Friday focus.md", target).unwrap();
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        "---\nstate: open\n---\nWritten elsewhere.\n- [[Review the onboarding flow]]\n"
    );
    std::fs::write(
        dir.path().join("Friday focus.md"),
        "---\nstate: open\n---\nWritten again.\n- [[Review the onboarding flow]]\n",
    )
    .unwrap();
    vault.unlink_todo("Friday focus.md", target).unwrap();
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        "---\nstate: open\n---\nWritten again.\n"
    );
}

#[test]
fn unlinking_keeps_the_rest_of_a_line_and_its_endings() {
    let (mut vault, dir, _index) = vault_with(&[
        (
            "Friday focus.md",
            "---\nstate: open\n---\r\n- [ ] [[Review the onboarding flow]]\r\n\
             - [[Review the onboarding flow]] before lunch\r\n\
             - [[Ten minutes a day]] and [[Review the onboarding flow]]\r\nEnd.\r\n",
        ),
        WORLD[4],
        WORLD[5],
    ]);
    vault
        .unlink_todo(
            "Friday focus.md",
            "Q4 roadmap/Review the onboarding flow.md",
        )
        .unwrap();
    assert_eq!(
        read(dir.path(), "Friday focus.md"),
        "---\nstate: open\n---\r\n-  before lunch\r\n- [[Ten minutes a day]] and \r\nEnd.\r\n"
    );
    assert_eq!(
        paths(&vault, "Friday focus.md"),
        vec!["Learn a language/Ten minutes a day.md"]
    );
}

#[test]
fn a_journal_day_is_never_a_linked_todo() {
    let (mut vault, _dir, _index) = vault_with(&[
        (
            "Friday focus.md",
            "---\nstate: open\n---\n- [[2026-11-30]]\n- [[Journal/2026-11-30.md]]\n",
        ),
        (
            "Journal/2026-11-30.md",
            "---\nstate: open\n---\n- 09:10 Slept well.\n",
        ),
    ]);
    assert!(paths(&vault, "Friday focus.md").is_empty());
    assert!(vault
        .link_todo("Friday focus.md", "Journal/2026-11-30.md")
        .is_err());
}
