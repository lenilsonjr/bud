//! The journal: one Markdown file per date in `Journal/`, a timed line for each thing written.

mod common;

use bud_core::{JournalLine, Place};
use common::{pair, Replica};
use pretty_assertions::assert_eq;

fn line(time: &str, text: &str) -> JournalLine {
    JournalLine {
        time: time.to_string(),
        text: text.to_string(),
    }
}

#[test]
fn a_line_is_saved_with_its_time_in_the_file_of_its_date() {
    let mut replica = Replica::new();
    let added = replica
        .vault
        .add_journal_line("2026-11-30", "09:10", "Slept well.")
        .unwrap();
    assert_eq!(added, line("09:10", "Slept well."));
    assert_eq!(
        replica.read("Journal/2026-11-30.md"),
        "- 09:10 Slept well.\n"
    );
}

#[test]
fn a_day_reads_in_time_order_and_a_later_line_lands_in_its_place() {
    let mut replica = Replica::new();
    for (time, text) in [
        ("14:05", "Sent the first issue to the printer."),
        ("09:10", "Slept well."),
        ("11:30", "Picked the masthead font."),
    ] {
        replica
            .vault
            .add_journal_line("2026-11-30", time, text)
            .unwrap();
    }
    assert_eq!(
        replica.vault.journal("2026-11-30").unwrap(),
        vec![
            line("09:10", "Slept well."),
            line("11:30", "Picked the masthead font."),
            line("14:05", "Sent the first issue to the printer."),
        ]
    );
    assert_eq!(
        replica.read("Journal/2026-11-30.md"),
        "- 09:10 Slept well.\n- 11:30 Picked the masthead font.\n- 14:05 Sent the first issue to the printer.\n"
    );
}

#[test]
fn a_day_written_by_hand_reads_in_time_order_and_keeps_its_other_lines() {
    let mut replica = Replica::new();
    std::fs::create_dir_all(replica.dir.path().join("Journal")).unwrap();
    replica.write(
        "Journal/2026-11-29.md",
        "# Sunday\n\n- 18:00 Proofread issue two.\n- 08:15 Coffee with the editor.\nA loose thought.\n",
    );
    assert_eq!(
        replica.vault.journal("2026-11-29").unwrap(),
        vec![
            line("08:15", "Coffee with the editor."),
            line("18:00", "Proofread issue two."),
        ]
    );
    replica
        .vault
        .add_journal_line("2026-11-29", "07:00", "Up early.\nStill tired.")
        .unwrap();
    assert_eq!(
        replica.read("Journal/2026-11-29.md"),
        "# Sunday\n\n- 07:00 Up early. Still tired.\n- 18:00 Proofread issue two.\n- 08:15 Coffee with the editor.\nA loose thought.\n"
    );
}

#[test]
fn a_day_with_no_file_has_no_lines() {
    let replica = Replica::new();
    assert_eq!(replica.vault.journal("2026-11-30").unwrap(), vec![]);
}

#[test]
fn a_line_is_removed_and_the_rest_stays() {
    let mut replica = Replica::new();
    let first = replica
        .vault
        .add_journal_line("2026-11-30", "09:10", "Slept well.")
        .unwrap();
    replica
        .vault
        .add_journal_line(
            "2026-11-30",
            "10:00",
            "Call the printer about paper weight.",
        )
        .unwrap();
    assert!(replica
        .vault
        .remove_journal_line("2026-11-30", &first)
        .unwrap());
    assert!(!replica
        .vault
        .remove_journal_line("2026-11-30", &first)
        .unwrap());
    assert_eq!(
        replica.vault.journal("2026-11-30").unwrap(),
        vec![line("10:00", "Call the printer about paper weight.")]
    );
}

#[test]
fn a_bad_date_time_or_empty_text_is_refused() {
    let mut replica = Replica::new();
    let vault = &mut replica.vault;
    assert!(vault.add_journal_line("30-11-2026", "09:10", "x").is_err());
    assert!(vault.add_journal_line("../2026-11", "09:10", "x").is_err());
    assert!(vault.add_journal_line("2026-11-30", "25:00", "x").is_err());
    assert!(vault.add_journal_line("2026-11-30", "9:10", "x").is_err());
    assert!(vault
        .add_journal_line("2026-11-30", "09:10", " \n ")
        .is_err());
    assert!(vault.journal("tomorrow").is_err());
}

#[test]
fn the_journal_is_not_a_bud_anywhere_a_bud_is_listed() {
    let mut replica = Replica::new();
    let before = replica.vault.all().unwrap();
    replica
        .vault
        .add_journal_line("2026-11-30", "09:10", "Slept well. #mood")
        .unwrap();
    replica.vault.rescan().unwrap();
    assert_eq!(replica.vault.all().unwrap(), before);
    assert_eq!(replica.vault.roots(Place::Everything).unwrap().len(), {
        before
            .iter()
            .filter(|b| b.parent.is_none() && b.place == Place::Everything)
            .count()
    });
    assert!(replica.vault.search("Slept", 10).unwrap().is_empty());
    assert!(replica.vault.tagged("mood").unwrap().is_empty());
    assert!(replica
        .vault
        .tags()
        .unwrap()
        .iter()
        .all(|t| t.tag != "mood"));
}

#[test]
fn a_journal_line_reaches_the_peer_and_an_edit_there_comes_back() {
    let (mut a, mut b) = pair();
    a.vault
        .add_journal_line("2026-11-30", "09:10", "Slept well.")
        .unwrap();
    a.vault.sync().unwrap();
    let updates = a.vault.updates_for(&b.vault.heads().unwrap()).unwrap();
    b.vault.apply_updates(&updates).unwrap();
    b.vault.sync().unwrap();
    assert_eq!(b.read("Journal/2026-11-30.md"), "- 09:10 Slept well.\n");
    assert!(b
        .vault
        .all()
        .unwrap()
        .iter()
        .all(|bud| !bud.path.starts_with("Journal")));

    b.vault
        .add_journal_line("2026-11-30", "12:00", "Lunch with the designer.")
        .unwrap();
    b.vault.sync().unwrap();
    let updates = b.vault.updates_for(&a.vault.heads().unwrap()).unwrap();
    a.vault.apply_updates(&updates).unwrap();
    a.vault.sync().unwrap();
    assert_eq!(
        a.vault.journal("2026-11-30").unwrap(),
        vec![
            line("09:10", "Slept well."),
            line("12:00", "Lunch with the designer."),
        ]
    );
}

#[test]
fn a_link_or_tag_in_a_journal_day_is_no_backlink_and_no_rename() {
    let mut replica = Replica::new();
    replica
        .vault
        .add_journal_line(
            "2026-11-30",
            "09:10",
            "Reread [[Gift ideas]] and [[Nowhere yet]]. #mood",
        )
        .unwrap();
    replica.vault.rescan().unwrap();
    assert!(replica
        .vault
        .backlinks("Gift ideas.md")
        .unwrap()
        .iter()
        .all(|l| !l.from.starts_with("Journal")));
    assert!(replica
        .vault
        .unresolved_links()
        .unwrap()
        .iter()
        .all(|l| !l.from.starts_with("Journal")));
    assert!(replica
        .vault
        .rename_tag("mood", "feeling")
        .unwrap()
        .is_empty());
    assert!(replica.read("Journal/2026-11-30.md").contains("#mood"));
}

#[test]
fn other_files_in_the_journal_folder_stay_ordinary_buds() {
    let mut replica = Replica::new();
    std::fs::create_dir_all(replica.dir.path().join("Journal")).unwrap();
    replica.write("Journal/Ideas for issue three.md", "Interviews.\n");
    replica
        .vault
        .add_journal_line("2026-11-30", "09:10", "Slept well.")
        .unwrap();
    replica.vault.rescan().unwrap();
    let journal = replica.vault.bud("Journal").unwrap().unwrap();
    assert_eq!(journal.place, Place::Everything);
    let ideas = replica
        .vault
        .bud("Journal/Ideas for issue three.md")
        .unwrap()
        .unwrap();
    assert_eq!(ideas.parent.as_deref(), Some("Journal"));
    let children: Vec<String> = replica
        .vault
        .children("Journal")
        .unwrap()
        .into_iter()
        .map(|b| b.path)
        .collect();
    assert_eq!(children, ["Journal/Ideas for issue three.md"]);

    replica.write("Journal.md", "My own journal notes.\n");
    replica.vault.rescan().unwrap();
    assert!(replica.vault.bud("Journal.md").unwrap().is_some());
    assert_eq!(
        replica
            .vault
            .bud("Journal/Ideas for issue three.md")
            .unwrap()
            .unwrap()
            .parent
            .as_deref(),
        Some("Journal.md")
    );
    assert_eq!(replica.vault.journal("2026-11-30").unwrap().len(), 1);
}

#[test]
fn the_journal_is_not_a_place_to_create_or_move_into() {
    let mut replica = Replica::new();
    assert!(replica
        .vault
        .create(Some("Journal"), "2026-11-30", bud_core::Kind::Note, None)
        .is_err());
    assert!(replica
        .vault
        .move_to("Gift ideas.md", Some("Journal"))
        .is_err());
}

#[cfg(unix)]
#[test]
fn a_day_that_cannot_be_read_is_an_error_and_is_not_written() {
    use std::os::unix::fs::PermissionsExt;
    let mut replica = Replica::new();
    std::fs::create_dir_all(replica.dir.path().join("Journal")).unwrap();
    replica.write("Journal/2026-11-30.md", "- 09:10 Slept well.\n");
    let day = replica.dir.path().join("Journal/2026-11-30.md");
    std::fs::set_permissions(&day, std::fs::Permissions::from_mode(0o200)).unwrap();
    if std::fs::read_to_string(&day).is_ok() {
        // Running as a user that reads anything: nothing to prove here.
        return;
    }
    assert!(replica
        .vault
        .add_journal_line("2026-11-30", "10:00", "Lunch.")
        .is_err());
    assert!(replica
        .vault
        .remove_journal_line("2026-11-30", &line("09:10", "Slept well."))
        .is_err());
    std::fs::set_permissions(&day, std::fs::Permissions::from_mode(0o644)).unwrap();
    assert_eq!(
        replica.read("Journal/2026-11-30.md"),
        "- 09:10 Slept well.\n"
    );
}
