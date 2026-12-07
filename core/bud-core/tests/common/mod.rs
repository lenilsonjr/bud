//! Two replicas of one vault, each with its own index, that exchange documents as bytes.

#![allow(dead_code)]

use bud_core::Vault;
use pretty_assertions::assert_eq;
use std::collections::BTreeMap;
use std::hash::{DefaultHasher, Hash, Hasher};
use std::path::{Path, PathBuf};

pub fn fixture() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/vault")
}

pub fn copy_dir(from: &Path, to: &Path) {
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

pub fn fingerprint(root: &Path) -> BTreeMap<String, u64> {
    fn visit(root: &Path, dir: &Path, out: &mut BTreeMap<String, u64>) {
        for entry in std::fs::read_dir(dir).unwrap() {
            let entry = entry.unwrap();
            if entry.file_type().unwrap().is_dir() {
                visit(root, &entry.path(), out);
            } else {
                let mut hasher = DefaultHasher::new();
                std::fs::read(entry.path()).unwrap().hash(&mut hasher);
                let path = entry.path();
                let rel = path.strip_prefix(root).unwrap().to_string_lossy();
                out.insert(rel.into_owned(), hasher.finish());
            }
        }
    }
    let mut out = BTreeMap::new();
    visit(root, root, &mut out);
    out
}

pub struct Replica {
    pub vault: Vault,
    pub dir: tempfile::TempDir,
    _index: tempfile::TempDir,
}

impl Replica {
    pub fn new() -> Replica {
        let dir = tempfile::tempdir().unwrap();
        copy_dir(&fixture(), dir.path());
        let index = tempfile::tempdir().unwrap();
        let mut vault = Vault::open(dir.path(), index.path().join("index.db")).unwrap();
        vault.rescan().unwrap();
        Replica {
            vault,
            dir,
            _index: index,
        }
    }

    pub fn read(&self, name: &str) -> String {
        std::fs::read_to_string(self.dir.path().join(name)).unwrap()
    }

    pub fn exists(&self, name: &str) -> bool {
        self.dir.path().join(name).exists()
    }

    pub fn write(&self, name: &str, text: &str) {
        std::fs::write(self.dir.path().join(name), text).unwrap();
    }

    pub fn rescan_and_sync(&mut self) -> bud_core::SyncReport {
        self.vault.rescan().unwrap();
        self.vault.sync().unwrap()
    }
}

/// Two replicas of one vault that share the identities of every bud.
pub fn pair() -> (Replica, Replica) {
    let mut a = Replica::new();
    let mut b = Replica::new();
    a.vault.sync().unwrap();
    for bud in b.vault.all().unwrap() {
        if bud.place == bud_core::Place::Trash && !bud.path.ends_with(".md") {
            continue;
        }
        let id = a.vault.doc_id(&bud.path).unwrap().unwrap();
        let bytes = a.vault.doc_bytes(&bud.path).unwrap().unwrap();
        b.vault.adopt_doc(&bud.path, &id, &bytes).unwrap();
    }
    b.vault.merge_tree(&a.vault.tree_bytes().unwrap()).unwrap();
    let (a_sync, b_sync) = (a.vault.sync().unwrap(), b.vault.sync().unwrap());
    assert_eq!((a_sync.ops, b_sync.ops), (0, 0));
    (a, b)
}

pub fn send_doc(from: &Replica, to: &mut Replica, path_in_from: &str) -> bud_core::SyncReport {
    let id = from.vault.doc_id(path_in_from).unwrap().unwrap();
    let bytes = from.vault.doc_bytes(path_in_from).unwrap().unwrap();
    to.vault.merge_doc(&id, &bytes).unwrap()
}

/// The areas at the top of a large vault: the newsletter world, and the person's own corner.
pub const LARGE_AREAS: [&str; 12] = [
    "Newsletter",
    "Sponsors",
    "Readers",
    "Writing",
    "Design",
    "Printing",
    "Events",
    "Podcast",
    "Finance",
    "Research",
    "Community",
    "Personal",
];

/// How many dated notes `Personal/Daily Notes/` holds in a large vault.
pub const LARGE_DAYS: usize = 1_300;

/// The time every file of a large vault is given, well in the past, so a sync tells a file just
/// written from one written long ago.
pub fn large_vault_time() -> std::time::SystemTime {
    std::time::UNIX_EPOCH + std::time::Duration::from_secs(1_767_225_600)
}

/// Give the file at `path` the modification time `time`.
pub fn set_mtime(path: &Path, time: std::time::SystemTime) {
    std::fs::OpenOptions::new()
        .write(true)
        .open(path)
        .unwrap()
        .set_modified(time)
        .unwrap();
}

/// The title of the `n`th note of an area in a large vault.
pub fn large_note(area: &str, n: usize) -> String {
    const TOPICS: [&str; 8] = [
        "Plan",
        "Ideas",
        "Checklist",
        "Notes",
        "Draft",
        "Review",
        "Follow-up",
        "Questions",
    ];
    format!("{area} {} {n}", TOPICS[n % TOPICS.len()])
}

/// The path of the daily note `n` days after the first.
pub fn large_day(n: usize) -> String {
    let (mut year, mut month, mut day) = (2023, 1, 1);
    for _ in 0..n {
        let days_in = match month {
            2 if year % 4 == 0 => 29,
            2 => 28,
            4 | 6 | 9 | 11 => 30,
            _ => 31,
        };
        day += 1;
        if day > days_in {
            day = 1;
            month += 1;
            if month > 12 {
                month = 1;
                year += 1;
            }
        }
    }
    format!("Personal/Daily Notes/{year:04}-{month:02}-{day:02}.md")
}

/// Write a vault of about two thousand Markdown files into `root`: a dozen areas of notes with
/// unknown frontmatter keys, some to-dos and a few folder-plus-file buds, and `LARGE_DAYS` daily
/// notes full of wikilinks to them. Every file is given [`large_vault_time`]. Returns how many
/// Markdown files it wrote.
pub fn large_vault(root: &Path) -> usize {
    const PER_AREA: usize = 55;
    let mut written = 0;
    let mut write = |rel: &str, text: &str| {
        let path = root.join(rel);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, text).unwrap();
        set_mtime(&path, large_vault_time());
        written += 1;
    };
    for (a, area) in LARGE_AREAS.iter().enumerate() {
        for n in 0..PER_AREA {
            let title = large_note(area, n);
            let mut yaml = format!(
                "aliases: [\"{area} {n}\"]\ncssclass: wide\nrating: {}\n",
                n % 5
            );
            if n % 4 == 0 {
                let state = if n % 8 == 0 { "done" } else { "open" };
                yaml.push_str(&format!("state: {state}\ndue: 2026-{:02}-15\n", 1 + n % 12));
            }
            if n % 6 == 0 {
                yaml.push_str("tags: [issue, draft]\n");
            }
            let next = large_note(LARGE_AREAS[(a + 1) % LARGE_AREAS.len()], (n * 7) % PER_AREA);
            let text = format!(
                "---\n{yaml}---\nWhat the {area} desk keeps for issue {n}.\n\n\
                 - Ask the editor about [[{next}]]\n- Read the reader letters again\n\n\
                 The printer wants the proofs by Friday. #newsletter\n"
            );
            write(&format!("{area}/{title}.md"), &text);
        }
        // A bud with its own file and a folder of children beside it.
        for n in 0..2 {
            let owner = format!("{area} issue {n}");
            write(
                &format!("{area}/{owner}.md"),
                &format!("---\nkind-of: issue\n---\nThe {area} issue {n}.\n"),
            );
            for child in ["Outline", "Proofs"] {
                write(
                    &format!("{area}/{owner}/{child}.md"),
                    &format!("{child} for the {area} issue {n}.\n"),
                );
            }
        }
    }
    for n in 0..LARGE_DAYS {
        let mut body = String::from("---\nmood: steady\nweather: grey\n---\n## Log\n\n");
        for k in 0..6 {
            let area = LARGE_AREAS[(n + k) % LARGE_AREAS.len()];
            let note = large_note(area, (n * 3 + k * 11) % PER_AREA);
            body.push_str(&format!("- Worked on [[{note}]] with the {area} desk\n"));
        }
        if n > 0 {
            let yesterday = large_day(n - 1);
            let name = yesterday
                .rsplit('/')
                .next()
                .unwrap()
                .trim_end_matches(".md");
            body.push_str(&format!("\nYesterday: [[{name}]]\n"));
        }
        body.push_str("\nA quiet day of reading proofs and answering readers.\n");
        write(&large_day(n), &body);
    }
    written
}
