//! The FFI surface, called the way Swift calls it: through `Vault` and the records.

use bud_ffi::{
    open_vault, BudKind, BudPlace, BudState, DayRecord, Vault, VaultError, VaultLens, VaultListener,
};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::Duration;

struct Fixture {
    vault: Arc<Vault>,
    dir: tempfile::TempDir,
    _index: tempfile::TempDir,
}

fn fixture(files: &[(&str, &str)]) -> Fixture {
    let dir = tempfile::tempdir().unwrap();
    for (name, text) in files {
        let path = dir.path().join(name);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }
    let index = tempfile::tempdir().unwrap();
    let vault = open_vault(
        dir.path().to_str().unwrap().to_string(),
        index.path().join("index.db").to_str().unwrap().to_string(),
    )
    .unwrap();
    vault.rescan().unwrap();
    Fixture {
        vault,
        dir,
        _index: index,
    }
}

const DONE_TODO: &str = "---\nstate: done\n---\nShipped.\n";
const OPEN_TODO: &str =
    "---\nstate: open\ndue: 2026-11-01\npinned: true\ncreated: 2026-10-01\n---\nWrite the issue.\n";

fn newsletter() -> Fixture {
    fixture(&[
        ("Newsletter.md", "A note about the newsletter.\n"),
        ("Newsletter/Draft issue.md", OPEN_TODO),
        ("Newsletter/Send.md", DONE_TODO),
    ])
}

#[test]
fn opening_reads_the_index_as_it_is_and_a_rescan_walks_the_folder() {
    let dir = tempfile::tempdir().unwrap();
    std::fs::write(dir.path().join("Newsletter.md"), "A note.\n").unwrap();
    let index = tempfile::tempdir().unwrap();
    let open = || {
        open_vault(
            dir.path().to_str().unwrap().to_string(),
            index.path().join("index.db").to_str().unwrap().to_string(),
        )
        .unwrap()
    };
    let paths = |vault: &Vault| -> Vec<String> {
        vault
            .snapshot()
            .unwrap()
            .into_iter()
            .map(|b| b.path)
            .collect()
    };
    let vault = open();
    assert!(paths(&vault).is_empty(), "nothing walked on open");
    let scan = vault.rescan().unwrap();
    assert_eq!((scan.added, scan.updated, scan.removed), (1, 0, 0));
    assert_eq!(paths(&vault), vec!["Newsletter.md".to_string()]);
    drop(vault);

    // A file added while the vault is closed waits for the next rescan; the index opens as it was.
    std::fs::write(dir.path().join("Sponsors.md"), "Who pays.\n").unwrap();
    let vault = open();
    assert_eq!(paths(&vault), vec!["Newsletter.md".to_string()]);
    vault.rescan().unwrap();
    assert_eq!(paths(&vault).len(), 2);
}

#[test]
fn summaries_list_what_a_snapshot_does_without_the_bodies() {
    let f = newsletter();
    let snapshot = f.vault.snapshot().unwrap();
    let summaries = f.vault.summaries().unwrap();
    assert_eq!(summaries.len(), snapshot.len());
    for (summary, bud) in summaries.iter().zip(&snapshot) {
        assert_eq!(summary.path, bud.path);
        assert_eq!(summary.title, bud.title);
        assert_eq!(summary.state, bud.state);
        assert_eq!(summary.tags, bud.tags);
        assert!(summary.mtime > 0);
    }
}

#[test]
fn changes_since_names_what_changed_after_a_revision() {
    let f = newsletter();
    let rev = f.vault.revision().unwrap();
    assert!(rev > 0, "the first rescan is logged");
    assert_eq!(f.vault.changes_since(rev).unwrap(), Some(vec![]));
    let path = f
        .vault
        .create(None, "Sponsors".into(), BudKind::Note, None)
        .unwrap();
    assert_eq!(f.vault.changes_since(rev).unwrap(), Some(vec![path]));
    assert!(f.vault.revision().unwrap() > rev);
    assert_eq!(f.vault.changes_since(rev + 1_000_000).unwrap(), None);
}

#[test]
fn a_rescan_after_open_fills_the_index() {
    let f = newsletter();
    let paths: Vec<String> = f
        .vault
        .snapshot()
        .unwrap()
        .into_iter()
        .map(|b| b.path)
        .collect();
    assert!(paths.contains(&"Newsletter.md".to_string()));
    assert!(paths.contains(&"Newsletter/Draft issue.md".to_string()));
}

#[test]
fn a_record_is_flat() {
    let f = newsletter();
    let bud = f
        .vault
        .bud("Newsletter/Draft issue.md".into())
        .unwrap()
        .unwrap();
    assert_eq!(bud.parent.as_deref(), Some("Newsletter.md"));
    assert_eq!(bud.title, "Draft issue");
    assert_eq!(bud.kind, BudKind::Todo);
    assert_eq!(bud.state, Some(BudState::Open));
    assert_eq!(bud.due.as_deref(), Some("2026-11-01"));
    assert!(bud.pinned);
    assert_eq!(bud.created.as_deref(), Some("2026-10-01"));
    assert_eq!(bud.place, BudPlace::Everything);
    assert_eq!(bud.body, "Write the issue.\n");
    assert!(f.vault.bud("Nothing.md".into()).unwrap().is_none());
}

#[test]
fn children_are_the_direct_ones() {
    let f = newsletter();
    let titles: Vec<String> = f
        .vault
        .children("Newsletter.md".into())
        .unwrap()
        .into_iter()
        .map(|b| b.title)
        .collect();
    assert_eq!(titles.len(), 2);
    assert!(titles.contains(&"Send".to_string()));
}

#[test]
fn edits_change_the_file_and_the_index() {
    let f = newsletter();
    let path = f
        .vault
        .create(
            Some("Newsletter.md".into()),
            "Pick a subject".into(),
            BudKind::Todo,
            None,
        )
        .unwrap();
    assert_eq!(path, "Newsletter/Pick a subject.md");
    f.vault
        .set_body(path.clone(), "Three options.\n".into())
        .unwrap();
    f.vault
        .set_state(path.clone(), Some(BudState::Done))
        .unwrap();
    f.vault.set_pinned(path.clone(), true).unwrap();
    let bud = f.vault.bud(path.clone()).unwrap().unwrap();
    assert_eq!(bud.state, Some(BudState::Done));
    assert!(bud.pinned);
    assert_eq!(bud.body, "Three options.\n");
    let on_disk = std::fs::read_to_string(f.dir.path().join(&path)).unwrap();
    assert!(on_disk.ends_with("Three options.\n"));

    let renamed = f.vault.rename(path, "Choose a subject".into()).unwrap();
    assert_eq!(renamed, "Newsletter/Choose a subject.md");
    let moved = f.vault.move_to(renamed, None).unwrap();
    assert_eq!(moved, "Choose a subject.md");
}

#[test]
fn trash_and_restore_round_trip() {
    let f = newsletter();
    f.vault.trash("Newsletter/Send.md".into()).unwrap();
    let trashed = f
        .vault
        .bud(".trash/Newsletter/Send.md".into())
        .unwrap()
        .unwrap();
    assert_eq!(trashed.place, BudPlace::Trash);
    let back = f.vault.restore(".trash/Newsletter/Send.md".into()).unwrap();
    assert_eq!(back, "Newsletter/Send.md");
}

#[test]
fn when_due_and_deleting_from_the_trash() {
    let f = newsletter();
    let path = "Newsletter/Draft issue.md".to_string();
    f.vault
        .set_when(path.clone(), Some("2026-11-02".into()))
        .unwrap();
    f.vault.set_due(path.clone(), None).unwrap();
    f.vault.set_state(path.clone(), None).unwrap();
    let bud = f.vault.bud(path.clone()).unwrap().unwrap();
    assert_eq!(bud.when.as_deref(), Some("2026-11-02"));
    assert_eq!(bud.due, None);
    assert_eq!((bud.kind, bud.state), (BudKind::Note, None));

    assert!(matches!(
        f.vault.delete_forever(path.clone()).unwrap_err(),
        VaultError::Invalid { .. }
    ));
    f.vault.trash(path).unwrap();
    f.vault.trash("Newsletter/Send.md".into()).unwrap();
    f.vault
        .delete_forever(".trash/Newsletter/Draft issue.md".into())
        .unwrap();
    assert!(!f
        .dir
        .path()
        .join(".trash/Newsletter/Draft issue.md")
        .exists());
    assert!(f
        .vault
        .bud(".trash/Newsletter/Send.md".into())
        .unwrap()
        .is_some());
    f.vault.empty_trash().unwrap();
    let left: Vec<String> = f
        .vault
        .snapshot()
        .unwrap()
        .into_iter()
        .map(|b| b.path)
        .collect();
    assert_eq!(left, ["Newsletter.md"]);
}

#[test]
fn queries_answer_from_the_index() {
    let f = newsletter();
    let hits = f.vault.search("draft".into(), 10).unwrap();
    assert_eq!(hits[0].path, "Newsletter/Draft issue.md");
    assert_eq!(hits[0].trail, vec!["Newsletter".to_string()]);

    let today = f.vault.today("2026-11-02".into()).unwrap();
    assert_eq!(today.len(), 1);
    assert_eq!(today[0].bud.path, "Newsletter/Draft issue.md");

    let counts = f.vault.counts("Newsletter.md".into()).unwrap();
    assert_eq!((counts.inside, counts.open_todos), (2, 1));

    let next = f
        .vault
        .next_step(None, "2026-11-02".into())
        .unwrap()
        .unwrap();
    assert_eq!(next.bud.title, "Draft issue");
    assert!(f
        .vault
        .next_step(Some("Newsletter/Send.md".into()), "2026-11-02".into())
        .unwrap()
        .is_none());

    assert_eq!(f.vault.lens(VaultLens::Todos).unwrap().len(), 1);
    assert_eq!(f.vault.lens(VaultLens::Pinned).unwrap().len(), 1);
}

#[test]
fn attachments_and_embeds_answer_from_the_index() {
    let f = fixture(&[
        (
            "Newsletter.md",
            "The cover: ![[cover.png]] and ![](Nowhere.png)\n",
        ),
        ("Newsletter/cover.png", "png bytes"),
    ]);
    let pictures = f.vault.attachments().unwrap();
    assert_eq!(pictures.len(), 1);
    assert_eq!(pictures[0].path, "Newsletter/cover.png");
    assert_eq!(pictures[0].name, "cover.png");
    assert_eq!(pictures[0].size, 9);
    assert_eq!(
        f.vault.attachment("Newsletter/cover.png".into()).unwrap(),
        pictures.first().cloned()
    );

    let embeds = f.vault.embeds("Newsletter.md".into()).unwrap();
    assert_eq!(embeds.len(), 2);
    assert_eq!(embeds[0].to.as_deref(), Some("Newsletter/cover.png"));
    assert_eq!(embeds[1].to, None);
    assert_eq!(
        f.vault.first_embed("Newsletter.md".into()).unwrap(),
        embeds.first().cloned()
    );
    let who: Vec<String> = f
        .vault
        .embedding("Newsletter/cover.png".into())
        .unwrap()
        .into_iter()
        .map(|e| e.from)
        .collect();
    assert_eq!(who, ["Newsletter.md"]);
    assert!(f.vault.links("Newsletter.md".into()).unwrap().is_empty());
}

#[test]
fn an_emoji_and_a_length_reach_the_record() {
    let f = newsletter();
    f.vault
        .set_emoji("Newsletter.md".into(), Some("🚀".into()))
        .unwrap();
    f.vault
        .set_length("Newsletter/Draft issue.md".into(), Some(90))
        .unwrap();
    let all = f.vault.snapshot().unwrap();
    let area = all.iter().find(|b| b.path == "Newsletter.md").unwrap();
    assert_eq!(area.emoji.as_deref(), Some("🚀"));
    let draft = all
        .iter()
        .find(|b| b.path == "Newsletter/Draft issue.md")
        .unwrap();
    assert_eq!(draft.length, Some(90));
    let bad = f.vault.set_emoji("Newsletter.md".into(), Some("no".into()));
    assert!(matches!(bad, Err(VaultError::Invalid { .. })));
    assert!(bud_ffi::is_one_emoji("🚀".into()));
    assert!(!bud_ffi::is_one_emoji("©".into()));
    let long = f.vault.set_length(
        "Newsletter.md".into(),
        Some(bud_ffi::max_length_minutes() + 1),
    );
    assert!(matches!(long, Err(VaultError::Invalid { .. })));
}

#[test]
fn errors_are_one_enum() {
    let f = newsletter();
    let missing = f.vault.set_body("Nothing.md".into(), "x".into());
    assert!(matches!(missing, Err(VaultError::NoSuchBud { .. })));
    let not_a_folder = open_vault("/no/such/folder".into(), "/tmp/unused.db".into());
    assert!(matches!(not_a_folder, Err(VaultError::NotAFolder { .. })));
    let twice = f.vault.restore("Newsletter/Send.md".into());
    assert!(matches!(twice, Err(VaultError::Invalid { .. })));
}

struct Collect(Mutex<Sender<Vec<String>>>);

impl VaultListener for Collect {
    fn changed(&self, paths: Vec<String>) {
        let _ = self.0.lock().unwrap().send(paths);
    }
}

#[test]
fn the_listener_hears_a_change_made_outside() {
    let f = newsletter();
    let (tx, rx) = channel();
    let _watch = f.vault.watch(Box::new(Collect(Mutex::new(tx)))).unwrap();
    std::thread::sleep(Duration::from_millis(300));
    std::fs::write(f.dir.path().join("Newsletter/Outside.md"), "Hello.\n").unwrap();
    let paths = rx.recv_timeout(Duration::from_secs(10)).unwrap();
    assert!(paths.iter().any(|p| p == "Newsletter/Outside.md"));
    assert!(f
        .vault
        .bud("Newsletter/Outside.md".into())
        .unwrap()
        .is_some());
}

#[test]
fn tags_are_added_removed_and_renamed() {
    let f = fixture(&[("Groceries.md", "---\ntags: [home]\n---\nMilk #home\n")]);
    let path = "Groceries.md".to_string();
    f.vault.add_tag(path.clone(), "errands".into()).unwrap();
    let removed = f.vault.remove_tag(path.clone(), "home".into()).unwrap();
    assert_eq!(removed.map(|e| e.path), Some(path.clone()));
    assert_eq!(f.vault.tags_of(path.clone()).unwrap(), ["errands", "home"]);
    let edits = f.vault.rename_tag("home".into(), "house".into()).unwrap();
    assert_eq!(edits.len(), 1);
    let read = || std::fs::read_to_string(f.dir.path().join("Groceries.md")).unwrap();
    assert_eq!(read(), "---\ntags: [errands]\n---\nMilk #house\n");
    assert!(f
        .vault
        .restore_text(path, edits[0].after.clone(), edits[0].before.clone())
        .unwrap());
    assert_eq!(read(), "---\ntags: [errands]\n---\nMilk #home\n");
}

#[test]
fn a_journal_line_is_written_read_in_time_order_and_removed() {
    let f = newsletter();
    let late = f
        .vault
        .add_journal_line(
            "2026-11-30".into(),
            "14:05".into(),
            "Sent the issue.".into(),
        )
        .unwrap();
    f.vault
        .add_journal_line("2026-11-30".into(), "09:10".into(), "Slept well.".into())
        .unwrap();
    let times: Vec<String> = f
        .vault
        .journal("2026-11-30".into())
        .unwrap()
        .into_iter()
        .map(|l| l.time)
        .collect();
    assert_eq!(times, ["09:10", "14:05"]);
    assert!(f
        .vault
        .snapshot()
        .unwrap()
        .iter()
        .all(|b| !b.path.starts_with("Journal")));
    assert!(f
        .vault
        .remove_journal_line("2026-11-30".into(), late)
        .unwrap());
    assert_eq!(
        std::fs::read_to_string(f.dir.path().join("Journal/2026-11-30.md")).unwrap(),
        "- 09:10 Slept well.\n"
    );
    assert!(matches!(
        f.vault
            .add_journal_line("2026-11-30".into(), "9:10".into(), "x".into()),
        Err(VaultError::Invalid { .. })
    ));
}

#[test]
fn a_listing_reaches_the_bindings_with_files_and_repositories() {
    let f = fixture(&[
        ("Launch the newsletter.md", "Plan.\n"),
        ("Launch the newsletter/Design notes.md", "Warm.\n"),
        ("Launch the newsletter/Media kit.pdf", "pdf"),
        (
            "Launch the newsletter/Website/.git/HEAD",
            "ref: refs/heads/main\n",
        ),
        ("Launch the newsletter/Website/README.md", "# Site\n"),
    ]);
    let listing = f
        .vault
        .listing("Launch the newsletter.md".to_string())
        .unwrap();
    assert_eq!(listing.buds, vec!["Launch the newsletter/Design notes.md"]);
    assert!(listing.folders.is_empty());
    assert_eq!(listing.files.len(), 1);
    assert_eq!(listing.files[0].extension, "pdf");
    assert_eq!(listing.files[0].size, 3);
    assert_eq!(listing.repositories.len(), 1);
    assert_eq!(listing.repositories[0].branch.as_deref(), Some("main"));
    assert!(f
        .vault
        .bud("Launch the newsletter/Website/README.md".to_string())
        .unwrap()
        .is_none());
}

#[test]
fn a_linked_todo_is_checked_where_it_lives() {
    let f = fixture(&[
        ("Friday focus.md", "---\nstate: open\n---\n"),
        ("Q4 roadmap/Review the onboarding flow.md", OPEN_TODO),
    ]);
    let target = "Q4 roadmap/Review the onboarding flow.md".to_string();
    f.vault
        .link_todo("Friday focus.md".into(), target.clone())
        .unwrap();
    let linked = f.vault.linked_todos("Friday focus.md".into()).unwrap();
    assert_eq!(linked.len(), 1);
    assert_eq!(linked[0].path, target);
    assert_eq!(linked[0].state, Some(BudState::Open));
    f.vault
        .check_linked("Friday focus.md".into(), target.clone(), BudState::Done)
        .unwrap();
    let progress = f.vault.progress("Friday focus.md".into()).unwrap();
    assert_eq!((progress.done, progress.total), (1, 1));
    assert_eq!(
        f.vault
            .bud(target.clone())
            .unwrap()
            .unwrap()
            .parent
            .as_deref(),
        Some("Q4 roadmap")
    );
    f.vault
        .unlink_todo("Friday focus.md".into(), target)
        .unwrap();
    assert!(f
        .vault
        .linked_todos("Friday focus.md".into())
        .unwrap()
        .is_empty());
    assert!(f
        .dir
        .path()
        .join("Q4 roadmap/Review the onboarding flow.md")
        .exists());
}

#[test]
fn day_queries_answer_from_the_index() {
    let f = fixture(&[
        ("Newsletter.md", "A note about the newsletter.\n"),
        (
            "Newsletter/Issue one.md",
            "---\nstate: open\nwhen: 2026-11-30\ndue: 2026-12-02\n---\n",
        ),
        ("Newsletter/Issue one/Draft.md", OPEN_TODO),
        ("Newsletter/Issue one/Send.md", DONE_TODO),
        (
            "Newsletter/Thank readers.md",
            "---\nstate: open\nwhen: 2026-11-28T09:00\n---\n",
        ),
    ]);
    let on = |date: &str, start: i64| DayRecord {
        date: date.into(),
        start,
        end: start + 86_400,
    };
    let today = on("2026-11-30", 1_795_996_800);
    let day = f.vault.day(today.clone()).unwrap();
    assert_eq!(day.len(), 1);
    assert_eq!(day[0].bud.path, "Newsletter/Issue one.md");

    let left = f.vault.left_from(today.clone()).unwrap();
    assert_eq!(left[0].bud.path, "Newsletter/Thank readers.md");

    let due = f.vault.due_soon(today.clone()).unwrap();
    let due: Vec<&str> = due.iter().map(|r| r.bud.title.as_str()).collect();
    assert_eq!(due, ["Draft", "Issue one"]);

    let areas = f.vault.area_next_steps().unwrap();
    assert_eq!(areas.len(), 1);
    assert_eq!(
        (areas[0].title.as_str(), areas[0].next.bud.title.as_str()),
        ("Newsletter", "Draft")
    );

    let projects = f.vault.projects(today.clone()).unwrap();
    assert_eq!(projects.len(), 1);
    let project = &projects[0];
    assert_eq!(project.row.bud.title, "Issue one");
    assert_eq!(project.area.as_deref(), Some("Newsletter.md"));
    assert_eq!((project.done, project.total), (1, 2));
    assert_eq!(project.next.as_ref().unwrap().bud.title, "Draft");
}
