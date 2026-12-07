//! A vault of a few thousand notes: a sync with nothing to do stores nothing, one outside edit
//! costs one document, and the change log names every path whose row changed.

mod common;

use bud_core::{Node, NodeOptions, Relay, Vault, VaultListener};
use common::{large_day, large_note, large_vault, large_vault_time, set_mtime, LARGE_DAYS};
use pretty_assertions::assert_eq;
use rusqlite::Connection;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

struct Large {
    vault: Vault,
    dir: tempfile::TempDir,
    index: PathBuf,
    _index_dir: tempfile::TempDir,
}

impl Large {
    /// A large vault, scanned and synced once.
    fn new() -> Large {
        let dir = tempfile::tempdir().unwrap();
        let files = large_vault(dir.path());
        assert!(files > 2_000, "about two thousand files, got {files}");
        let index_dir = tempfile::tempdir().unwrap();
        let index = index_dir.path().join("index.db");
        let mut vault = Vault::open(dir.path(), &index).unwrap();
        vault.rescan().unwrap();
        let first = vault.sync().unwrap();
        assert!(first.created > 2_000);
        Large {
            vault,
            dir,
            index,
            _index_dir: index_dir,
        }
    }

    fn rescan_and_sync(&mut self) -> bud_core::SyncReport {
        self.vault.rescan().unwrap();
        self.vault.sync().unwrap()
    }

    /// A second look at the index, as another program would have it.
    fn db(&self) -> Connection {
        Connection::open(&self.index).unwrap()
    }

    /// Every stored document row and the tree document, as bytes.
    fn stored(&self) -> (BTreeMap<String, Row>, Vec<u8>) {
        let db = self.db();
        let mut stmt = db
            .prepare("SELECT path, id, bytes, known_text, heads, known_mtime FROM docs")
            .unwrap();
        let docs = stmt
            .query_map([], |r| {
                Ok((
                    r.get(0)?,
                    Row {
                        id: r.get(1)?,
                        bytes: r.get(2)?,
                        known: r.get(3)?,
                        heads: r.get(4)?,
                        mtime: r.get(5)?,
                    },
                ))
            })
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        let tree = db
            .query_row("SELECT bytes FROM tree_doc WHERE id = 1", [], |r| r.get(0))
            .unwrap();
        (docs, tree)
    }

    /// Write `text` to the file at `rel` and give it a time a second sync cannot mistake.
    fn edit(&self, rel: &str, text: &str, later: u64) {
        let path = self.dir.path().join(rel);
        std::fs::write(&path, text).unwrap();
        set_mtime(&path, large_vault_time() + Duration::from_secs(later));
    }

    fn read(&self, rel: &str) -> String {
        std::fs::read_to_string(self.dir.path().join(rel)).unwrap()
    }
}

#[derive(Debug, PartialEq)]
struct Row {
    id: String,
    bytes: Vec<u8>,
    known: String,
    heads: Option<Vec<u8>>,
    mtime: Option<i64>,
}

fn differing(before: &BTreeMap<String, Row>, after: &BTreeMap<String, Row>) -> Vec<String> {
    let mut paths: Vec<String> = before
        .keys()
        .chain(after.keys())
        .filter(|path| before.get(*path) != after.get(*path))
        .cloned()
        .collect();
    paths.sort();
    paths.dedup();
    paths
}

#[test]
fn a_second_sync_of_an_unchanged_vault_stores_nothing() {
    let mut large = Large::new();
    let before = large.stored();
    let rev = large.vault.revision().unwrap();

    let report = large.rescan_and_sync();

    assert_eq!(report, bud_core::SyncReport::default());
    assert_eq!(large.vault.revision().unwrap(), rev, "no row changed");
    let after = large.stored();
    assert_eq!(differing(&before.0, &after.0), Vec::<String>::new());
    assert!(before.1 == after.1, "the tree document is not stored again");

    // A full sync finds nothing to store either.
    let full = large.vault.sync_all_paths().unwrap();
    assert_eq!(
        full,
        bud_core::SyncReport {
            read: full.read,
            ..Default::default()
        }
    );
    assert!(full.read > 2_000, "a full sync reads every file");
    assert_eq!(
        differing(&before.0, &large.stored().0),
        Vec::<String>::new()
    );
}

#[test]
fn one_outside_edit_updates_that_one_document_only() {
    let mut large = Large::new();
    let day = large_day(700);
    let before = large.stored();
    let rev = large.vault.revision().unwrap();

    let text = large.read(&day).replace("A quiet day", "A busy day");
    large.edit(&day, &text, 60);
    let report = large.rescan_and_sync();

    assert_eq!((report.created, report.updated, report.written), (0, 1, 0));
    assert_eq!(differing(&before.0, &large.stored().0), vec![day.clone()]);
    assert_eq!(
        large.vault.changes_since(rev).unwrap(),
        Some(vec![day.clone()])
    );
    let moved = large.vault.revision().unwrap() - rev;
    assert!((1..=3).contains(&moved), "the revision moved by {moved}");
    assert!(large
        .vault
        .doc_text(&day)
        .unwrap()
        .unwrap()
        .contains("A busy day"));
}

#[test]
fn heads_read_from_the_index_match_the_decoded_documents() {
    let large = Large::new();
    let stored = large.vault.heads().unwrap();

    // Documents stored before their versions were kept, as an older index has them: opening
    // reads none of them, and the first call that needs the versions fills them.
    let nulls = |db: &Connection| -> i64 {
        db.query_row("SELECT COUNT(*) FROM docs WHERE heads IS NULL", [], |r| {
            r.get(0)
        })
        .unwrap()
    };
    large
        .db()
        .execute("UPDATE docs SET heads = NULL", [])
        .unwrap();
    let reopened = Vault::open(large.dir.path(), &large.index).unwrap();
    assert!(nulls(&large.db()) > 2_000, "opening decodes nothing");
    assert_eq!(reopened.heads().unwrap(), stored);
    drop(reopened);

    let db = large.db();
    assert_eq!(nulls(&db), 0, "every version was written back");
    let mut stmt = db.prepare("SELECT bytes, heads FROM docs").unwrap();
    let rows: Vec<(Vec<u8>, Vec<u8>)> = stmt
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert!(rows.len() > 2_000);
    for (bytes, heads) in rows {
        let decoded = loro::LoroDoc::from_snapshot(&bytes).unwrap();
        assert_eq!(decoded.oplog_vv().encode(), heads);
    }

    // A document that does not read keeps no version and stops nothing: the vault opens, scans
    // and says what it has without it.
    let day = large_day(5);
    db.execute(
        "UPDATE docs SET heads = NULL, bytes = x'00' WHERE path = ?1",
        [&day],
    )
    .unwrap();
    let mut reopened = Vault::open(large.dir.path(), &large.index).unwrap();
    reopened.rescan().unwrap();
    assert_eq!(nulls(&db), 1);
    assert!(reopened.heads().is_ok());
}

#[test]
fn pending_changes_follow_the_file_times_and_read_no_file() {
    let mut large = Large::new();
    assert_eq!(large.vault.pending_changes().unwrap(), 0);

    // One outside edit.
    let note = format!("Sponsors/{}.md", large_note("Sponsors", 3));
    let text = large.read(&note).replace("Friday", "Thursday");
    large.edit(&note, &text, 60);
    large.vault.rescan().unwrap();
    assert_eq!(large.vault.pending_changes().unwrap(), 1);
    large.vault.sync().unwrap();
    assert_eq!(large.vault.pending_changes().unwrap(), 0);

    // A new time and the same text is counted: the count goes by time.
    let day = large_day(12);
    let same = large.read(&day);
    large.edit(&day, &same, 120);
    large.vault.rescan().unwrap();
    assert_eq!(large.vault.pending_changes().unwrap(), 1);
    large.vault.sync().unwrap();
    assert_eq!(large.vault.pending_changes().unwrap(), 0);

    // New text under the old time is not: no file is read to count.
    let other = large_day(13);
    let changed = large.read(&other).replace("quiet", "loud");
    large.edit(&other, &changed, 0);
    large.vault.rescan().unwrap();
    assert_eq!(large.vault.pending_changes().unwrap(), 0);

    // A file with no document yet is counted.
    large.edit("Readers/Letters to answer.md", "Three letters.\n", 180);
    large.vault.rescan().unwrap();
    assert_eq!(large.vault.pending_changes().unwrap(), 1);
}

#[test]
fn the_node_state_reads_the_index_and_no_file() {
    let large = Large::new();
    let note = format!("Sponsors/{}.md", large_note("Sponsors", 5));
    let text = large.read(&note).replace("Friday", "Monday");
    let Large {
        vault,
        dir,
        index: _index,
        _index_dir,
    } = large;
    let vault = Arc::new(Mutex::new(vault));
    let options = NodeOptions {
        relay: Relay::Off,
        interval: None,
        identity: Default::default(),
    };
    let node = Node::start_with(Arc::clone(&vault), options).unwrap();
    assert_eq!(node.state().unwrap().pending, 0);

    // A file newer than the index: the state does not walk the folder to find it.
    let path = dir.path().join(&note);
    std::fs::write(&path, text).unwrap();
    set_mtime(&path, large_vault_time() + Duration::from_secs(60));
    assert_eq!(node.state().unwrap().pending, 0);
    assert_eq!(node.state().unwrap().pending, 0);

    // Once a rescan takes the new time in, the state counts it.
    vault.lock().unwrap().rescan().unwrap();
    assert_eq!(node.state().unwrap().pending, 1);
}

struct Heard(Mutex<Sender<Vec<String>>>);

impl VaultListener for Heard {
    fn changed(&self, paths: Vec<String>) {
        let _ = self.0.lock().unwrap().send(paths);
    }
}

#[test]
fn the_change_log_names_every_kind_of_change() {
    let mut large = Large::new();
    let vault = &mut large.vault;
    let since = |vault: &Vault, rev: u64| -> Vec<String> {
        let mut paths = vault.changes_since(rev).unwrap().unwrap();
        paths.sort();
        paths
    };

    // A rename names the old path and the new.
    let old = format!("Design/{}.md", large_note("Design", 5));
    let rev = vault.revision().unwrap();
    let renamed = vault.rename(&old, "Cover sketches").unwrap();
    let paths = since(vault, rev);
    assert!(
        paths.contains(&old) && paths.contains(&renamed),
        "{paths:?}"
    );

    // A move names both, and so does every child that went along.
    let rev = vault.revision().unwrap();
    let moved = vault.move_to(&renamed, Some("Printing")).unwrap();
    assert_eq!(since(vault, rev), {
        let mut both = vec![renamed.clone(), moved.clone()];
        both.sort();
        both
    });
    let owner = "Events/Events issue 0.md";
    let rev = vault.revision().unwrap();
    let went = vault.move_to(owner, Some("Podcast")).unwrap();
    let paths = since(vault, rev);
    for path in [
        owner,
        "Events/Events issue 0/Outline.md",
        "Events/Events issue 0/Proofs.md",
        went.as_str(),
        "Podcast/Events issue 0/Outline.md",
    ] {
        assert!(paths.contains(&path.to_string()), "{path} in {paths:?}");
    }

    // A trash and a restore.
    let rev = vault.revision().unwrap();
    vault.trash(&moved).unwrap();
    let trashed = format!(".trash/{moved}");
    let paths = since(vault, rev);
    assert!(
        paths.contains(&moved) && paths.contains(&trashed),
        "{paths:?}"
    );
    let rev = vault.revision().unwrap();
    let restored = vault.restore(&trashed).unwrap();
    let paths = since(vault, rev);
    assert!(
        paths.contains(&trashed) && paths.contains(&restored),
        "{paths:?}"
    );

    // A delete for good.
    vault.trash(&restored).unwrap();
    let trashed = format!(".trash/{restored}");
    let rev = vault.revision().unwrap();
    vault.delete_forever(&trashed).unwrap();
    let paths = since(vault, rev);
    assert!(paths.contains(&trashed), "{paths:?}");
    assert!(vault.bud(&trashed).unwrap().is_none());

    // An outside edit the watcher reindexes.
    let (tx, rx) = channel();
    let watch = vault.watch(Box::new(Heard(Mutex::new(tx)))).unwrap();
    let rev = vault.revision().unwrap();
    let day = large_day(LARGE_DAYS - 1);
    let text = std::fs::read_to_string(large.dir.path().join(&day)).unwrap() + "One more line.\n";
    std::fs::write(large.dir.path().join(&day), text).unwrap();
    let start = Instant::now();
    while !large
        .vault
        .changes_since(rev)
        .unwrap()
        .unwrap()
        .contains(&day)
    {
        assert!(
            start.elapsed() < Duration::from_secs(10),
            "the watcher's reindex is logged"
        );
        let _ = rx.recv_timeout(Duration::from_millis(100));
    }
    drop(watch);

    // A revision the log no longer reaches has no answer, and a sync after it looks at
    // everything.
    large.vault.prune_changes(1).unwrap();
    let newest = large.vault.revision().unwrap();
    assert_eq!(large.vault.changes_since(newest).unwrap(), Some(vec![]));
    assert_eq!(
        large
            .vault
            .changes_since(newest - 1)
            .unwrap()
            .map(|paths| paths.len()),
        Some(1)
    );
    assert_eq!(large.vault.changes_since(newest - 2).unwrap(), None);
    assert_eq!(large.vault.changes_since(0).unwrap(), None);
    let note = format!("Finance/{}.md", large_note("Finance", 9));
    let text = large.read(&note) + "Pay the printer.\n";
    large.edit(&note, &text, 300);
    let report = large.rescan_and_sync();
    // The note, and the day the watcher reindexed and no sync took yet.
    assert_eq!(report.updated, 2);
    assert!(large
        .vault
        .doc_text(&note)
        .unwrap()
        .unwrap()
        .contains("Pay the printer."));
    assert_eq!(large.vault.pending_changes().unwrap(), 0);
}

#[test]
fn a_document_made_from_a_peer_is_logged_where_its_file_lands() {
    let (mut a, mut b) = common::pair();
    let made = a
        .vault
        .create(
            None,
            "Ask readers for questions",
            bud_core::Kind::Note,
            None,
        )
        .unwrap();
    a.vault
        .set_body(&made, "What would they like to read?\n")
        .unwrap();
    a.vault.sync().unwrap();

    let rev = b.vault.revision().unwrap();
    let updates = a.vault.updates_for(&b.vault.heads().unwrap()).unwrap();
    let report = b.vault.apply_updates(&updates).unwrap();
    assert_eq!(report.created, 1);
    assert!(b.vault.changes_since(rev).unwrap().unwrap().contains(&made));
    assert_eq!(b.read(&made), a.read(&made));
}

#[test]
fn the_sync_after_the_first_reads_no_file() {
    let mut large = Large::new();
    // However long after the launch's scan and full sync it comes.
    assert_eq!(large.vault.sync().unwrap(), bud_core::SyncReport::default());
    assert_eq!(large.rescan_and_sync(), bud_core::SyncReport::default());
}

#[test]
fn a_file_read_in_the_second_it_was_written_is_read_again_by_the_next_sync() {
    let mut large = Large::new();
    let day = large_day(400);
    // A second no clock has reached yet stands for the second the sync reads the file in.
    let second = std::time::UNIX_EPOCH
        + Duration::from_secs(
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_secs()
                + 3_600,
        );
    let path = large.dir.path().join(&day);
    let text = large.read(&day).replace("quiet", "first");
    std::fs::write(&path, &text).unwrap();
    set_mtime(&path, second);
    assert_eq!(large.rescan_and_sync().updated, 1);

    // Written again within that second, after the sync read it: the same time, and the scan
    // sees no change.
    std::fs::write(&path, text.replace("first", "second")).unwrap();
    set_mtime(&path, second + Duration::from_millis(500));
    let rev = large.vault.revision().unwrap();
    let report = large.rescan_and_sync();
    assert_eq!(large.vault.revision().unwrap(), rev, "the scan saw nothing");
    assert_eq!((report.read, report.updated), (1, 1));
    assert!(large
        .vault
        .doc_text(&day)
        .unwrap()
        .unwrap()
        .contains("A second day"));
}

#[test]
fn the_tick_after_one_that_took_a_peer_update_stores_nothing() {
    let (mut a, mut b) = common::pair();
    let made = a
        .vault
        .create(None, "Thank the first readers", bud_core::Kind::Note, None)
        .unwrap();
    a.vault
        .set_body(&made, "Write to the first fifty.\n")
        .unwrap();
    a.vault
        .set_body("Gift ideas.md", "A mug with the masthead.\n")
        .unwrap();
    a.vault.sync().unwrap();
    let updates = a.vault.updates_for(&b.vault.heads().unwrap()).unwrap();
    let applied = b.vault.apply_updates(&updates).unwrap();
    assert!(applied.created == 1 && applied.written >= 1, "{applied:?}");

    // The first tick takes the files the update wrote; the second has nothing to do.
    b.rescan_and_sync();
    let rev = b.vault.revision().unwrap();
    let before = b.vault.heads().unwrap();
    // Nothing is read either: the files the update wrote are the ones the documents hold.
    assert_eq!(b.rescan_and_sync(), bud_core::SyncReport::default());
    assert_eq!(b.vault.revision().unwrap(), rev);
    assert_eq!(b.vault.heads().unwrap(), before);
    assert_eq!(b.read(&made), a.read(&made));
    assert_eq!(b.read("Gift ideas.md"), a.read("Gift ideas.md"));
}
