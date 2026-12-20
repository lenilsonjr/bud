//! One CRDT document per bud, kept in step with the Markdown file (ADR-001: the file stays the
//! truth a person can read; the document is what replicas merge).
//!
//! A bud's document has a text `body` and a map `props` of the frontmatter keys. A second document
//! holds the tree of buds, one node per bud keyed by the bud's identity: a rename sets the node's
//! name, a move re-parents the node, trashing sets a flag. Two replicas that move the same bud
//! converge on one parent. The tree also holds the arrangement, which no file carries: the order
//! of siblings as the tree's own child order, a folder's kind and its sort.
//!
//! The table `docs` maps a path to the identity of its document and keeps the document bytes and
//! the last full file text the document knew. A file that differs from that text was edited by
//! someone else; the difference becomes text operations and map sets. A document that differs from
//! its file is written back through [`Vault::set_properties`] and [`Vault::set_body`], the writers
//! every other edit uses. When the two agree nothing is written.
//!
//! Identity contract: a bud's identity is made by the replica that first syncs it. Another
//! replica of the same vault takes it over with [`Vault::adopt_doc`] and [`Vault::merge_tree`]
//! before it syncs on its own; two replicas that each sync a vault alone make different
//! identities. A file renamed or moved by another program is a removed path and a new path, so it
//! gets a new identity.

use crate::frontmatter;
use crate::lock;
use crate::{Error, Place, Properties, Result, State, Vault};
use loro::{
    ExportMode, LoroDoc, LoroMap, LoroText, LoroTree, LoroValue, TreeID, TreeParentId,
    ValueOrContainer, VersionVector,
};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

const KEYS: [&str; 12] = [
    "state",
    "when",
    "due",
    "pinned",
    "created",
    "source",
    "from",
    "from-state",
    "emoji",
    "length",
    "closed",
    "closed-from",
];

/// A middle part longer than this (in characters, both sides multiplied) is replaced in one
/// operation instead of diffed.
const DIFF_LIMIT: usize = 4_000_000;

/// What a sync did.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct SyncReport {
    /// Documents made for buds that had none.
    pub created: usize,
    /// Documents that took operations from an outside edit of their file.
    pub updated: usize,
    /// Files written because their document had moved on.
    pub written: usize,
    /// Buds renamed, moved, trashed, restored or deleted for good on disk to follow the tree
    /// document.
    pub moved: usize,
    /// Operations added to the documents, the tree document included.
    pub ops: usize,
    /// Files read to compare with their documents.
    pub read: usize,
}

impl SyncReport {
    pub(crate) fn add(&mut self, other: SyncReport) {
        self.created += other.created;
        self.updated += other.updated;
        self.written += other.written;
        self.moved += other.moved;
        self.ops += other.ops;
        self.read += other.read;
    }

    /// Whether the sync made, changed, wrote or moved a bud on this device, not only operations.
    pub fn changed(&self) -> bool {
        self.created + self.updated + self.written + self.moved > 0
    }
}

/// How far each document of a replica has come: version vectors, encoded.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Heads {
    tree: Vec<u8>,
    docs: Vec<(String, Vec<u8>)>,
}

/// The changes one replica sends another: new operations, or a whole document when the other
/// has none.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Updates {
    tree: Option<Vec<u8>>,
    docs: Vec<DocUpdate>,
}

impl Updates {
    pub fn is_empty(&self) -> bool {
        self.tree.is_none() && self.docs.is_empty()
    }

    /// How many documents these updates carry, whole or as operations.
    pub fn doc_count(&self) -> usize {
        self.docs.len()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
struct DocUpdate {
    id: String,
    whole: bool,
    bytes: Vec<u8>,
}

/// Where a sync stood: the newest revision of the change log it settled, and the paths logged
/// meanwhile that the sync did not write itself.
#[derive(Debug, Clone)]
pub(crate) struct Synced {
    rev: u64,
    carry: Vec<String>,
}

/// How many paths one `IN (...)` list carries.
const CHUNK: usize = 500;

/// Run `sql`, which ends in `IN`, over `keys` a chunk at a time, and collect what `read` makes
/// of each row.
fn query_in<T>(
    conn: &Connection,
    sql: &str,
    keys: &[&str],
    read: impl Fn(&rusqlite::Row<'_>) -> rusqlite::Result<T>,
) -> Result<Vec<T>> {
    let mut found = Vec::new();
    for chunk in keys.chunks(CHUNK) {
        let marks = vec!["?"; chunk.len()].join(", ");
        let mut stmt = conn.prepare(&format!("{sql} ({marks})"))?;
        let rows = stmt.query_map(rusqlite::params_from_iter(chunk.iter()), &read)?;
        for row in rows {
            found.push(row?);
        }
    }
    Ok(found)
}

/// Keep the version of every document stored without one, in one transaction: a document stored
/// before versions were kept is read once. A document that does not read keeps none, and is
/// left out of what this replica says it has.
fn fill_heads(conn: &mut Connection) -> Result<()> {
    let missing: Vec<String> = {
        let mut stmt = conn.prepare("SELECT id FROM docs WHERE heads IS NULL")?;
        let rows = stmt.query_map([], |r| r.get(0))?;
        rows.collect::<std::result::Result<_, _>>()?
    };
    if missing.is_empty() {
        return Ok(());
    }
    let tx = conn.transaction()?;
    for id in missing {
        let bytes: Vec<u8> =
            tx.query_row("SELECT bytes FROM docs WHERE id = ?1", params![id], |r| {
                r.get(0)
            })?;
        let heads = match open_doc(&bytes) {
            Ok(doc) => doc.oplog_vv().encode(),
            Err(err) => {
                eprintln!("bud-core: a document does not read, its version stays unknown: {err}");
                continue;
            }
        };
        tx.execute(
            "UPDATE docs SET heads = ?1 WHERE id = ?2",
            params![heads, id],
        )?;
    }
    tx.commit()?;
    Ok(())
}

fn secs_of(time: std::time::SystemTime) -> i64 {
    time.duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(i64::MAX))
}

fn by_depth(a: &str, b: &str) -> std::cmp::Ordering {
    a.len().cmp(&b.len()).then_with(|| a.cmp(b))
}

fn version_of(bytes: &[u8]) -> Result<VersionVector> {
    VersionVector::decode(bytes).map_err(|err| Error::Invalid(format!("document version: {err}")))
}

/// Whether `ours` holds anything `theirs` lacks.
fn ahead(ours: &VersionVector, theirs: &VersionVector) -> bool {
    !matches!(
        ours.partial_cmp(theirs),
        Some(std::cmp::Ordering::Less | std::cmp::Ordering::Equal)
    )
}

struct Stored {
    id: String,
    doc: LoroDoc,
    known: String,
}

fn snapshot(doc: &LoroDoc) -> Result<Vec<u8>> {
    doc.export(ExportMode::Snapshot)
        .map_err(|err| Error::Invalid(format!("document export: {err}")))
}

fn open_doc(bytes: &[u8]) -> Result<LoroDoc> {
    LoroDoc::from_snapshot(bytes).map_err(|err| Error::Invalid(format!("document: {err}")))
}

fn text_of(value: Option<ValueOrContainer>) -> Option<String> {
    match value? {
        ValueOrContainer::Value(LoroValue::String(s)) => Some(s.to_string()),
        _ => None,
    }
}

fn flag_of(value: Option<ValueOrContainer>) -> bool {
    matches!(value, Some(ValueOrContainer::Value(LoroValue::Bool(true))))
}

/// The text of each key as the document keeps it; none means the key is absent.
fn wanted(props: &Properties) -> [Option<String>; 12] {
    [
        props.state.map(|s| s.as_str().to_string()),
        props.when.clone(),
        props.due.clone(),
        props.pinned.then(|| "true".to_string()),
        props.created.clone(),
        props.source.clone(),
        props.from.clone(),
        props.from_state.clone(),
        props.emoji.clone(),
        props.length.map(|n| n.to_string()),
        props.closed.clone(),
        props.closed_from.clone(),
    ]
}

fn props_of(map: &LoroMap) -> Properties {
    let get = |key: &str| text_of(map.get(key));
    Properties {
        state: get("state").and_then(|s| State::parse(&s)),
        when: get("when"),
        due: get("due"),
        pinned: get("pinned").is_some(),
        created: get("created"),
        source: get("source"),
        from: get("from"),
        from_state: get("from-state"),
        emoji: get("emoji").filter(|e| crate::emoji::is_emoji(e)),
        length: get("length").and_then(|n| frontmatter::length(&n)),
        closed: get("closed"),
        closed_from: get("closed-from"),
    }
}

/// The properties and the unknown keys a document holds, as a file writes them. `emoji` and
/// `length` count as properties only with a value they read; a replica made before they were
/// properties keeps them among the unknown keys, and they move over here so a file writes each
/// once, whichever replica wrote the document. A value that does not read stays an unknown key
/// and comes back as written.
fn read_doc(doc: &LoroDoc) -> (Properties, frontmatter::Layout) {
    let map = doc.get_map("props");
    let mut props = props_of(&map);
    let mut layout = layout_of(doc);
    for key in ["emoji", "length"] {
        let held = if key == "emoji" {
            props.emoji.is_some()
        } else {
            props.length.is_some()
        };
        if held {
            layout.extras.retain(|(k, _)| k != key);
            continue;
        }
        if let Some(i) = layout.extras.iter().position(|(k, _)| k == key) {
            if frontmatter::is_known(key, &layout.extras[i].1) {
                let read = frontmatter::parse(&layout.extras.remove(i).1);
                props.emoji = props.emoji.or(read.emoji);
                props.length = props.length.or(read.length);
            }
        } else if let Some(raw) = text_of(map.get(key)) {
            layout.extras.push((
                key.to_string(),
                format!("{key}: {}\n", frontmatter::scalar(&raw)),
            ));
        }
    }
    // A replica made before a finished chapter kept its close keeps them among the unknown
    // keys; they move over here, so a file writes each once.
    for key in ["closed", "closed-from"] {
        if let Some(i) = layout.extras.iter().position(|(k, _)| k == key) {
            let read = frontmatter::parse(&layout.extras.remove(i).1);
            props.closed = props.closed.or(read.closed);
            props.closed_from = props.closed_from.or(read.closed_from);
        }
    }
    // A replica made before siblings kept their order may hold the arrangement keys among the
    // unknown keys: the arrangement lives in the tree document, so a file never gets them back.
    layout.extras.retain(|(key, text)| {
        !matches!(key.as_str(), "order" | "sort" | "folder") || !frontmatter::is_known(key, text)
    });
    (props, layout)
}

fn set_props(map: &LoroMap, props: &Properties) -> Result<()> {
    for (key, value) in KEYS.iter().zip(wanted(props)) {
        if text_of(map.get(key)) == value {
            continue;
        }
        match value {
            Some(value) => map.insert(key, value.as_str()),
            None => map.delete(key),
        }
        .map_err(|err| Error::Invalid(format!("document: {err}")))?;
    }
    Ok(())
}

/// Whether the document keeps the unknown keys at all: a document made before they travelled has
/// no order entry, and its file is the truth for them until it is looked at once.
fn tracks_layout(doc: &LoroDoc) -> bool {
    text_of(doc.get_map("layout").get("order")).is_some()
}

/// The unknown keys the document holds, in the order it holds for them.
fn layout_of(doc: &LoroDoc) -> frontmatter::Layout {
    let order: Vec<String> = text_of(doc.get_map("layout").get("order"))
        .unwrap_or_default()
        .lines()
        .map(str::to_string)
        .collect();
    let map = doc.get_map("extra");
    let mut extras: Vec<(String, String)> = map
        .keys()
        .filter_map(|key| Some((key.to_string(), text_of(map.get(&key))?)))
        .collect();
    let at = |key: &str| order.iter().position(|k| k == key).unwrap_or(usize::MAX);
    extras.sort_by(|a, b| at(&a.0).cmp(&at(&b.0)).then_with(|| a.0.cmp(&b.0)));
    frontmatter::Layout { extras, order }
}

/// Make the document hold the unknown keys of the block `yaml`, each as its lines.
fn set_layout(doc: &LoroDoc, yaml: Option<&str>) -> Result<()> {
    let fail = |err: loro::LoroError| Error::Invalid(format!("document: {err}"));
    let wanted = yaml.map(frontmatter::layout).unwrap_or_default();
    let map = doc.get_map("extra");
    let mut stale: Vec<String> = map
        .keys()
        .map(|key| key.to_string())
        .filter(|key| !wanted.extras.iter().any(|(k, _)| k == key))
        .collect();
    // The same edit must make the same operations on every device; see [`absorb`].
    stale.sort();
    for key in stale {
        map.delete(&key).map_err(fail)?;
    }
    for (key, text) in &wanted.extras {
        if text_of(map.get(key)).as_deref() != Some(text.as_str()) {
            map.insert(key, text.as_str()).map_err(fail)?;
        }
    }
    let order = wanted.order.join("\n");
    let layout = doc.get_map("layout");
    if text_of(layout.get("order")).as_deref() != Some(order.as_str()) {
        layout.insert("order", order.as_str()).map_err(fail)?;
    }
    Ok(())
}

/// Turn the difference between the text the document has and `new` into text operations.
fn set_text(text: &LoroText, new: &str) -> Result<()> {
    let old: Vec<char> = text.to_string().chars().collect();
    let new: Vec<char> = new.chars().collect();
    let prefix = old.iter().zip(&new).take_while(|(a, b)| a == b).count();
    let suffix = old[prefix..]
        .iter()
        .rev()
        .zip(new[prefix..].iter().rev())
        .take_while(|(a, b)| a == b)
        .count();
    let old = &old[prefix..old.len() - suffix];
    let new = &new[prefix..new.len() - suffix];
    let fail = |err: loro::LoroError| Error::Invalid(format!("document: {err}"));
    if old.len().saturating_mul(new.len()) > DIFF_LIMIT {
        text.delete(prefix, old.len()).map_err(fail)?;
        return text
            .insert(prefix, &new.iter().collect::<String>())
            .map_err(fail);
    }
    let mut pos = prefix;
    for step in diff::slice(old, new) {
        match step {
            diff::Result::Both(..) => pos += 1,
            diff::Result::Left(_) => text.delete(pos, 1).map_err(fail)?,
            diff::Result::Right(c) => {
                text.insert(pos, &c.to_string()).map_err(fail)?;
                pos += 1;
            }
        }
    }
    Ok(())
}

/// Bring `doc` to what `file` says. Returns how many operations that took.
///
/// The operations are written as a peer named after the document's version and the file, so two
/// devices that take the same file from the same version, a file that reached both through a
/// cloud folder for instance, make the very same operations, and the merge keeps them once.
/// That holds while the version settles everything an operation carries: documents stay attached
/// and record no timestamps.
fn absorb(doc: &LoroDoc, file: &str) -> Result<usize> {
    let fail = |err: loro::LoroError| Error::Invalid(format!("document: {err}"));
    doc.commit();
    let own = doc.peer_id();
    let mut version: Vec<(u64, i32)> = doc.oplog_vv().iter().map(|(p, c)| (*p, *c)).collect();
    version.sort();
    let mut hasher = blake3::Hasher::new();
    for (peer, counter) in version {
        hasher.update(&peer.to_le_bytes());
        hasher.update(&counter.to_le_bytes());
    }
    hasher.update(file.as_bytes());
    let mut first = [0u8; 8];
    first.copy_from_slice(&hasher.finalize().as_bytes()[..8]);
    // The largest peer is reserved.
    doc.set_peer_id(u64::from_le_bytes(first).min(u64::MAX - 1))
        .map_err(fail)?;
    let made = absorb_as_is(doc, file);
    doc.commit();
    doc.set_peer_id(own).map_err(fail)?;
    made
}

fn absorb_as_is(doc: &LoroDoc, file: &str) -> Result<usize> {
    let before = doc.len_ops();
    let (yaml, body) = frontmatter::split(file);
    set_text(&doc.get_text("body"), body)?;
    set_props(
        &doc.get_map("props"),
        &yaml.map(frontmatter::parse).unwrap_or_default(),
    )?;
    set_layout(doc, yaml)?;
    doc.commit();
    Ok(doc.len_ops() - before)
}

fn tree_fail(err: loro::LoroError) -> Error {
    Error::Invalid(format!("tree document: {err}"))
}

/// The tree of buds, keyed by bud identity.
struct Tree {
    doc: LoroDoc,
    tree: LoroTree,
}

impl Tree {
    fn new(doc: LoroDoc) -> Tree {
        let tree = doc.get_tree("buds");
        Tree { doc, tree }
    }

    /// Bud identity to node. Two devices that kept one restored bud each made a node for it;
    /// until [`Tree::settle_twins`] runs, the smallest stands for both.
    fn nodes(&self) -> HashMap<String, TreeID> {
        let mut nodes: HashMap<String, TreeID> = HashMap::new();
        for (id, node) in self.live() {
            let kept = nodes.entry(id).or_insert(node);
            *kept = (*kept).min(node);
        }
        nodes
    }

    /// Every live node with the bud identity it carries.
    fn live(&self) -> Vec<(String, TreeID)> {
        self.tree
            .nodes()
            .into_iter()
            .filter(|node| !self.tree.is_node_deleted(node).unwrap_or(true))
            .filter_map(|node| {
                let id = text_of(self.tree.get_meta(node).ok()?.get("bud"))?;
                Some((id, node))
            })
            .collect()
    }

    /// Keep one node per bud identity: the smallest. The shallowest twins go first, one identity
    /// at a time, and what was under a twin moves under the node kept, so a bud below is chosen
    /// among what is left and nothing goes with the twin. Every device chooses the same, so
    /// they converge.
    fn settle_twins(&mut self) -> Result<()> {
        loop {
            let mut by_id: HashMap<String, Vec<TreeID>> = HashMap::new();
            for (id, node) in self.live() {
                by_id.entry(id).or_default().push(node);
            }
            let twins =
                by_id
                    .into_iter()
                    .filter(|(_, nodes)| nodes.len() > 1)
                    .map(|(id, mut nodes)| {
                        nodes.sort();
                        let depth = nodes.iter().map(|n| self.depth(*n)).min().unwrap_or(0);
                        (depth, id, nodes)
                    });
            let Some((_, _, nodes)) = twins.min() else {
                return Ok(());
            };
            let kept = nodes[0];
            for twin in &nodes[1..] {
                // A kept node below its twin would go with it: it takes the twin's place first.
                if self.holds(*twin, kept) {
                    self.set_parent(kept, self.parent(*twin))?;
                }
                for child in self.tree.children(*twin).unwrap_or_default() {
                    self.set_parent(child, Some(kept))?;
                }
                self.tree.delete(*twin).map_err(tree_fail)?;
            }
        }
    }

    /// Bud identities whose node is deleted, itself or with an ancestor, and that no live node
    /// carries.
    fn gone(&self) -> HashSet<String> {
        let live = self.nodes();
        self.tree
            .nodes()
            .into_iter()
            .filter(|node| self.tree.is_node_deleted(node).unwrap_or(false))
            .filter_map(|node| text_of(self.tree.get_meta(node).ok()?.get("bud")))
            .filter(|id| !live.contains_key(id))
            .collect()
    }

    fn meta(&self, node: TreeID) -> Result<LoroMap> {
        self.tree.get_meta(node).map_err(tree_fail)
    }

    fn name(&self, node: TreeID) -> Option<String> {
        text_of(self.meta(node).ok()?.get("name"))
    }

    fn place(&self, node: TreeID) -> Option<Place> {
        Place::parse(&text_of(self.meta(node).ok()?.get("place"))?)
    }

    fn own_trashed(&self, node: TreeID) -> bool {
        self.meta(node)
            .map(|meta| flag_of(meta.get("trashed")))
            .unwrap_or(false)
    }

    fn parent(&self, node: TreeID) -> Option<TreeID> {
        match self.tree.parent(node)? {
            TreeParentId::Node(parent) => Some(parent),
            _ => None,
        }
    }

    /// Trashed itself or under a bud that is.
    fn trashed(&self, node: TreeID) -> bool {
        let mut at = Some(node);
        while let Some(node) = at {
            if self.own_trashed(node) {
                return true;
            }
            at = self.parent(node);
        }
        false
    }

    /// Whether `node` is `inner` or one of its ancestors.
    fn holds(&self, node: TreeID, inner: TreeID) -> bool {
        let mut at = Some(inner);
        while let Some(here) = at {
            if here == node {
                return true;
            }
            at = self.parent(here);
        }
        false
    }

    fn depth(&self, node: TreeID) -> usize {
        let mut depth = 0;
        let mut at = self.parent(node);
        while let Some(node) = at {
            depth += 1;
            at = self.parent(node);
        }
        depth
    }

    fn set_name(&self, node: TreeID, name: &str) -> Result<()> {
        self.meta(node)?.insert("name", name).map_err(tree_fail)
    }

    fn set_place(&self, node: TreeID, place: Place) -> Result<()> {
        self.meta(node)?
            .insert("place", place.as_str())
            .map_err(tree_fail)
    }

    fn set_trashed(&self, node: TreeID, trashed: bool) -> Result<()> {
        self.meta(node)?
            .insert("trashed", trashed)
            .map_err(tree_fail)
    }

    fn set_parent(&self, node: TreeID, parent: Option<TreeID>) -> Result<()> {
        let parent = parent.map_or(TreeParentId::Root, TreeParentId::Node);
        self.tree.mov(node, parent).map_err(tree_fail)
    }

    // The arrangement (the arrangement record): a node's place among its siblings is the tree's
    // own child order; `placed` says the person put it there, so it is numbered, while a node
    // without it sorts by name after the numbered. `kind` is `folder` for a bud kept as a folder
    // though it has a file; `sort` is how a folder sorts what it holds. `arranged` says the
    // node's arrangement is held here, so the keys an earlier build wrote into its file are
    // never read again.

    fn placed(&self, node: TreeID) -> bool {
        self.meta(node)
            .map(|meta| flag_of(meta.get(PLACED)))
            .unwrap_or(false)
    }

    fn set_placed(&self, node: TreeID, placed: bool) -> Result<()> {
        if self.placed(node) == placed {
            return Ok(());
        }
        let meta = self.meta(node)?;
        if placed {
            meta.insert(PLACED, true).map_err(tree_fail)
        } else {
            meta.delete(PLACED).map_err(tree_fail)
        }
    }

    fn is_folder(&self, node: TreeID) -> bool {
        self.meta(node)
            .ok()
            .and_then(|meta| text_of(meta.get(KIND)))
            .as_deref()
            == Some(FOLDER)
    }

    fn set_folder(&self, node: TreeID) -> Result<()> {
        if self.is_folder(node) {
            return Ok(());
        }
        self.meta(node)?.insert(KIND, FOLDER).map_err(tree_fail)
    }

    /// A document again: the folder mark goes.
    fn set_document(&self, node: TreeID) -> Result<()> {
        if !self.is_folder(node) {
            return Ok(());
        }
        self.meta(node)?.delete(KIND).map_err(tree_fail)
    }

    fn sort(&self, node: TreeID) -> Option<String> {
        text_of(self.meta(node).ok()?.get(SORT)).and_then(|s| frontmatter::sort(&s))
    }

    fn set_sort(&self, node: TreeID, sort: Option<&str>) -> Result<()> {
        let meta = self.meta(node)?;
        if text_of(meta.get(SORT)).as_deref() == sort {
            return Ok(());
        }
        match sort {
            Some(sort) => meta.insert(SORT, sort),
            None => meta.delete(SORT),
        }
        .map_err(tree_fail)
    }

    fn arranged(&self, node: TreeID) -> bool {
        self.meta(node)
            .map(|meta| flag_of(meta.get(ARRANGED)))
            .unwrap_or(false)
    }

    fn set_arranged(&self, node: TreeID) -> Result<()> {
        if self.arranged(node) {
            return Ok(());
        }
        self.meta(node)?.insert(ARRANGED, true).map_err(tree_fail)
    }

    /// The level a node is numbered in: its parent, and at the top its place, the finished
    /// chapters counting with the areas and the archived areas apart from them. None for the
    /// journal and the trash.
    fn level(&self, node: TreeID) -> Option<Level> {
        match self.tree.parent(node)? {
            TreeParentId::Node(parent) => Some(Level::Under(parent)),
            TreeParentId::Root => match self.place(node).unwrap_or(Place::Everything) {
                Place::Everything => Some(Level::Top),
                Place::Archive => Some(Level::Archive),
                Place::Inbox => Some(Level::Inbox),
                Place::Warehouse => Some(Level::Warehouse),
                Place::Trash | Place::Journal => None,
            },
            _ => None,
        }
    }

    /// The live siblings of `node`'s level in their order, `node` among them.
    fn level_of(&self, node: TreeID) -> Vec<TreeID> {
        let Some(level) = self.level(node) else {
            return Vec::new();
        };
        let parent = match level {
            Level::Under(parent) => TreeParentId::Node(parent),
            _ => TreeParentId::Root,
        };
        self.tree
            .children(parent)
            .unwrap_or_default()
            .into_iter()
            .filter(|n| self.level(*n) == Some(level))
            .collect()
    }

    /// Put `nodes`, siblings under one parent, first among that parent's children, in their
    /// sequence. Only the nodes out of place move, so two replicas that each move one bud make
    /// one move each.
    fn put_first(&self, nodes: &[TreeID]) -> Result<()> {
        let Some(first) = nodes.first() else {
            return Ok(());
        };
        let Some(parent) = self.tree.parent(*first) else {
            return Ok(());
        };
        let current = self.tree.children(parent).unwrap_or_default();
        let at: HashMap<TreeID, usize> = current.iter().enumerate().map(|(i, n)| (*n, i)).collect();
        let named: HashSet<TreeID> = nodes.iter().copied().collect();
        let mut wanted: Vec<TreeID> = nodes
            .iter()
            .copied()
            .filter(|n| at.contains_key(n))
            .collect();
        wanted.extend(current.iter().copied().filter(|n| !named.contains(n)));
        let stay = longest_rising(&wanted.iter().map(|n| at[n]).collect::<Vec<_>>());
        for (k, node) in wanted.iter().enumerate() {
            if stay.contains(&k) {
                continue;
            }
            if k == 0 {
                self.tree.mov_to(*node, parent, 0).map_err(tree_fail)?;
            } else {
                self.tree
                    .mov_after(*node, wanted[k - 1])
                    .map_err(tree_fail)?;
            }
        }
        Ok(())
    }

    /// The arrangement of the buds of `levels`, by bud identity, as [`Tree::arrangement`] has it.
    fn arrangement_in(&self, levels: &HashSet<Level>) -> HashMap<String, Arranged> {
        let mut found: HashMap<String, Arranged> = HashMap::new();
        for level in levels {
            let parent = match level {
                Level::Under(parent) => TreeParentId::Node(*parent),
                _ => TreeParentId::Root,
            };
            let mut number = 0;
            for node in self.tree.children(parent).unwrap_or_default() {
                if self.level(node) != Some(*level) {
                    continue;
                }
                let placed = self.placed(node) && !self.own_trashed(node);
                if placed {
                    number += 1;
                }
                let Some(id) = text_of(self.meta(node).ok().and_then(|m| m.get("bud"))) else {
                    continue;
                };
                found.insert(
                    id,
                    Arranged {
                        order: placed.then_some(number),
                        sort: self.sort(node),
                        folder: self.is_folder(node),
                    },
                );
            }
        }
        found
    }

    /// The arrangement of every bud the tree holds, by bud identity: its number among the
    /// placed siblings of its level, from 1, its sort and whether it is kept as a folder.
    fn arrangement(&self) -> HashMap<String, Arranged> {
        let mut levels: HashMap<Level, Vec<(usize, TreeID)>> = HashMap::new();
        for found in self.tree.get_nodes(false) {
            if !self.placed(found.id) || self.own_trashed(found.id) {
                continue;
            }
            if let Some(level) = self.level(found.id) {
                levels
                    .entry(level)
                    .or_default()
                    .push((found.index, found.id));
            }
        }
        let mut numbers: HashMap<TreeID, i64> = HashMap::new();
        for (_, mut siblings) in levels {
            siblings.sort();
            for (n, (_, node)) in siblings.into_iter().enumerate() {
                numbers.insert(node, i64::try_from(n + 1).unwrap_or(i64::MAX));
            }
        }
        self.nodes()
            .into_iter()
            .map(|(id, node)| {
                let arranged = Arranged {
                    order: numbers.get(&node).copied(),
                    sort: self.sort(node),
                    folder: self.is_folder(node),
                };
                (id, arranged)
            })
            .collect()
    }
}

const PLACED: &str = "placed";
const KIND: &str = "kind";
const FOLDER: &str = "folder";
const SORT: &str = "sort";
const ARRANGED: &str = "arranged";

/// A level of siblings that are numbered together.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
enum Level {
    Under(TreeID),
    Top,
    Inbox,
    Archive,
    Warehouse,
}

/// A bud's arrangement as the index row holds it.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
struct Arranged {
    order: Option<i64>,
    sort: Option<String>,
    folder: bool,
}

/// Which rows follow a change of the tree document.
enum Rows {
    All,
    /// The rows of the buds of these levels.
    Levels(HashSet<Level>),
}

/// The rows a sync lets follow: every one for a sync that looks at every bud.
fn rows_for(changed: Option<&HashSet<String>>, touched: HashSet<Level>) -> Rows {
    match changed {
        None => Rows::All,
        Some(_) => Rows::Levels(touched),
    }
}

/// A row's path, its bud's identity and the arrangement it holds.
type Held = (
    String,
    Option<String>,
    Option<i64>,
    Option<String>,
    Option<bool>,
);

fn read_held(r: &rusqlite::Row<'_>) -> rusqlite::Result<Held> {
    Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
}

/// The tree document as [`Vault::nodes_for`] left it, with the operations it held before, the
/// levels it touched and the node of each path asked for.
struct Nodes {
    tree: Tree,
    before: usize,
    touched: HashSet<Level>,
    found: HashMap<String, TreeID>,
}

/// The indexes of one longest rising run through `values`, not necessarily adjacent.
fn longest_rising(values: &[usize]) -> HashSet<usize> {
    // Patience sorting: the index ending the best run of each length, and each one's
    // predecessor.
    let mut ends: Vec<usize> = Vec::new();
    let mut before: Vec<Option<usize>> = vec![None; values.len()];
    for (i, value) in values.iter().enumerate() {
        let at = ends.partition_point(|&e| values[e] < *value);
        before[i] = at.checked_sub(1).map(|j| ends[j]);
        if at == ends.len() {
            ends.push(i);
        } else {
            ends[at] = i;
        }
    }
    let mut run = HashSet::new();
    let mut at = ends.last().copied();
    while let Some(i) = at {
        run.insert(i);
        at = before[i];
    }
    run
}

fn place_root(place: Place) -> Option<&'static str> {
    match place {
        Place::Inbox => Some("Inbox"),
        Place::Archive => Some("Archive"),
        Place::Warehouse => Some("Warehouse"),
        _ => None,
    }
}

impl Vault {
    /// Reconcile the buds with their documents: make documents for new buds, turn outside edits of
    /// files into operations, write back what a document has that its file lacks, and record
    /// renames, moves and trashing in the tree document. Call after [`Vault::rescan`].
    ///
    /// Only the buds whose row changed since the last sync are looked at, as the change log has
    /// them, with the files written within a second of it, whose time cannot tell a second edit.
    /// The first sync after open, and one whose revision the log no longer reaches, looks at every
    /// bud, as [`Vault::sync_all_paths`] does.
    pub fn sync(&mut self) -> Result<SyncReport> {
        self.sync_from(self.synced.clone())
    }

    /// [`Vault::sync`] over every bud, whatever the change log says.
    pub fn sync_all_paths(&mut self) -> Result<SyncReport> {
        self.sync_from(None)
    }

    fn sync_from(&mut self, from: Option<Synced>) -> Result<SyncReport> {
        let moved = self.recheck_racy();
        // The revision and what changed up to it are read together, so a change the watcher
        // makes meanwhile is left for the next sync.
        let (rev, changed) = {
            let conn = lock(&self.conn);
            let rev = crate::revision(&conn)?;
            let changed = match from {
                None => None,
                Some(from) => match crate::changes_since(&conn, from.rev)? {
                    None => None,
                    Some(paths) => {
                        let mut changed: HashSet<String> = paths.into_iter().collect();
                        changed.extend(from.carry);
                        changed.extend(moved);
                        Some(changed)
                    }
                },
            };
            (rev, changed)
        };
        let wanted = |path: &str| changed.as_ref().is_none_or(|set| set.contains(path));
        let mut report = SyncReport::default();
        // A bud renamed or moved outside the app keeps its document before the paths it left
        // are taken for gone.
        self.follow_renames()?;
        let tree = self.load_tree()?;
        let before = tree.doc.len_ops();
        let mut touched: HashSet<Level> = HashSet::new();
        self.forget_gone(&tree, &mut report)?;
        let read_bud = |r: &rusqlite::Row<'_>| {
            let place: String = r.get(1)?;
            Ok((r.get::<_, String>(0)?, Place::from_column(&place)))
        };
        let (mut buds, documented): (Vec<(String, Place)>, HashSet<String>) = {
            let conn = lock(&self.conn);
            match &changed {
                None => {
                    let mut stmt = conn.prepare("SELECT path, place FROM buds")?;
                    let buds = stmt
                        .query_map([], read_bud)?
                        .collect::<std::result::Result<_, _>>()?;
                    let mut stmt = conn.prepare("SELECT path FROM docs")?;
                    let docs = stmt
                        .query_map([], |r| r.get(0))?
                        .collect::<std::result::Result<_, _>>()?;
                    (buds, docs)
                }
                // The changed paths, with the file of each folder and the folder of each file,
                // which the follow below asks about.
                Some(changed) => {
                    let mut near: HashSet<String> = HashSet::with_capacity(changed.len() * 2);
                    for path in changed {
                        near.insert(path.clone());
                        match path.strip_suffix(".md") {
                            Some(folder) => near.insert(folder.to_string()),
                            None => near.insert(format!("{path}.md")),
                        };
                    }
                    let keys: Vec<&str> = near.iter().map(String::as_str).collect();
                    let buds = query_in(
                        &conn,
                        "SELECT path, place FROM buds WHERE path IN",
                        &keys,
                        read_bud,
                    )?;
                    let docs =
                        query_in(&conn, "SELECT path FROM docs WHERE path IN", &keys, |r| {
                            r.get(0)
                        })?;
                    (buds, docs.into_iter().collect())
                }
            }
        };
        buds.sort_by(|a, b| by_depth(&a.0, &b.0));
        let live: HashSet<&str> = buds.iter().map(|(path, _)| path.as_str()).collect();
        // A document whose bud left its path changed that path's row, so the log names it.
        let mut stale: Vec<String> = documented.iter().filter(|p| wanted(p)).cloned().collect();
        stale.sort_by(|a, b| by_depth(a, b));
        // A folder bud that gained its `Name.md` from outside the app is the same bud at its
        // file: its document follows it there, unless the file has a document of its own. The
        // folder still being there tells a file it gained from a folder a file replaced.
        let mut followed = Vec::new();
        for path in &stale {
            let file = format!("{path}.md");
            let gained = !path.ends_with(".md")
                && !live.contains(path.as_str())
                && live.contains(file.as_str())
                && self.root.join(path).is_dir();
            if gained && !documented.contains(&file) {
                lock(&self.conn).execute(
                    "UPDATE docs SET path = ?1 WHERE path = ?2",
                    params![file, path],
                )?;
                followed.push(path.clone());
            }
        }
        // The other way round: a `Name.md` deleted outside the app while its folder stays is the
        // same bud at its folder, so the folder keeps the identity and its children their parent.
        for path in &stale {
            let Some(folder) = path.strip_suffix(".md") else {
                continue;
            };
            // In the trash a folder only holds what was trashed inside it.
            let lost = !path.starts_with(".trash/")
                && !live.contains(path.as_str())
                && live.contains(folder)
                && self.root.join(folder).is_dir();
            if lost && !documented.contains(folder) && !followed.contains(path) {
                lock(&self.conn).execute(
                    "UPDATE docs SET path = ?1 WHERE path = ?2",
                    params![folder, path],
                )?;
                // A folder again: the mark the app set when it made the file goes with the file,
                // so a note the person writes there later is a document.
                let node = self
                    .doc_id(folder)?
                    .and_then(|id| tree.nodes().get(&id).copied());
                if let Some(node) = node {
                    tree.set_document(node)?;
                    touched.extend(tree.level(node));
                }
                followed.push(path.clone());
            }
        }
        stale.retain(|path| !followed.contains(path));
        let nodes = tree.nodes();
        for path in stale.iter().filter(|p| !live.contains(p.as_str())) {
            let conn = lock(&self.conn);
            let id: Option<String> = conn
                .query_row("SELECT id FROM docs WHERE path = ?1", params![path], |r| {
                    r.get(0)
                })
                .optional()?;
            conn.execute("DELETE FROM docs WHERE path = ?1", params![path])?;
            // A child goes with its parent: its node is already deleted when its turn comes.
            if let Some(node) = id.and_then(|id| nodes.get(&id)) {
                if !tree.tree.is_node_deleted(node).unwrap_or(true) {
                    touched.extend(tree.level(*node));
                    tree.tree.delete(*node).map_err(tree_fail)?;
                }
            }
        }
        // The tree is kept before the buds are looked at: a folder that gets its file there
        // marks its node in the tree document itself.
        tree.doc.commit();
        let mut ops = tree.doc.len_ops() - before;
        if ops > 0 {
            self.store_tree(&tree.doc, rows_for(changed.as_ref(), touched))?;
        }
        for (path, place) in &buds {
            // A folder the trash only holds for the sake of a bud inside it is not a bud.
            if *place == Place::Trash && !path.ends_with(".md") {
                continue;
            }
            if wanted(path) {
                report.add(self.sync_path(path)?);
            }
        }
        // A file this sync found gone is not looked at again.
        self.racy
            .retain(|path, _| !wanted(path) || live.contains(path.as_str()));
        let mut tree = self.load_tree()?;
        let before = tree.doc.len_ops();
        let touched = self.observe_tree(&mut tree, changed.as_ref())?;
        tree.doc.commit();
        let observed = tree.doc.len_ops() - before;
        ops += observed;
        report.ops += ops;
        if observed > 0 {
            self.store_tree(&tree.doc, rows_for(changed.as_ref(), touched))?;
        }
        self.synced = Some(self.settle(rev)?);
        Ok(report)
    }

    /// Where this sync leaves the change log: past the rows it wrote itself, whose files the
    /// documents already hold, with what someone else changed meanwhile carried to the next.
    fn settle(&self, rev: u64) -> Result<Synced> {
        let (end, logged) = {
            let conn = lock(&self.conn);
            crate::prune_changes(&conn, crate::CHANGES_KEPT)?;
            let end = crate::revision(&conn)?;
            let Some(paths) = crate::changes_since(&conn, rev)? else {
                return Ok(Synced {
                    rev,
                    carry: Vec::new(),
                });
            };
            let keys: Vec<&str> = paths.iter().map(String::as_str).collect();
            let mtimes: HashMap<String, i64> = query_in(
                &conn,
                "SELECT path, mtime FROM buds WHERE path IN",
                &keys,
                |r| Ok((r.get(0)?, r.get(1)?)),
            )?
            .into_iter()
            .collect();
            let logged: Vec<(String, Option<i64>)> = paths
                .into_iter()
                .map(|path| {
                    let mtime = mtimes.get(&path).copied();
                    (path, mtime)
                })
                .collect();
            (end, logged)
        };
        let written = lock(&self.written);
        let carry = logged
            .into_iter()
            .filter(|(path, mtime)| mtime.is_none() || written.get(path) != mtime.as_ref())
            .map(|(path, _)| path)
            .collect();
        Ok(Synced { rev: end, carry })
    }

    /// How many files changed since their document last took them in, by their modification
    /// time, or have no document yet: the edits the next sync will take. Reads the index and no
    /// file; the watcher and the sync tick keep the index current through [`Vault::rescan`].
    pub fn pending_changes(&self) -> Result<usize> {
        let count: i64 = lock(&self.conn).query_row(
            "SELECT COUNT(*) FROM buds LEFT JOIN docs ON docs.path = buds.path
             WHERE substr(buds.path, -3) = '.md'
               AND (docs.path IS NULL OR docs.known_mtime IS NOT buds.mtime)",
            [],
            |r| r.get(0),
        )?;
        Ok(usize::try_from(count).unwrap_or(0))
    }

    /// The identity of the bud's document.
    pub fn doc_id(&self, path: &str) -> Result<Option<String>> {
        Ok(lock(&self.conn)
            .query_row("SELECT id FROM docs WHERE path = ?1", params![path], |r| {
                r.get(0)
            })
            .optional()?)
    }

    /// The bud's document as bytes another replica can merge.
    pub fn doc_bytes(&self, path: &str) -> Result<Option<Vec<u8>>> {
        Ok(lock(&self.conn)
            .query_row(
                "SELECT bytes FROM docs WHERE path = ?1",
                params![path],
                |r| r.get(0),
            )
            .optional()?)
    }

    /// The body text the bud's document holds.
    pub fn doc_text(&self, path: &str) -> Result<Option<String>> {
        let Some(bytes) = self.doc_bytes(path)? else {
            return Ok(None);
        };
        Ok(Some(open_doc(&bytes)?.get_text("body").to_string()))
    }

    /// The tree document as bytes another replica can merge.
    pub fn tree_bytes(&self) -> Result<Vec<u8>> {
        snapshot(&self.load_tree()?.doc)
    }

    /// Take the document another replica made for the bud at `path`, under that replica's
    /// identity `id`, and reconcile it with the file there. For a bud this replica has no
    /// document for yet.
    pub fn adopt_doc(&mut self, path: &str, id: &str, bytes: &[u8]) -> Result<SyncReport> {
        self.bud(path)?
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        let heads = open_doc(bytes)?.oplog_vv().encode();
        lock(&self.conn).execute(
            "INSERT INTO docs (path, id, bytes, known_text, heads) VALUES (?1, ?2, ?3, '', ?4)",
            params![path, id, bytes, heads],
        )?;
        self.sync_path(path)
    }

    /// Merge the document bytes another replica holds for the bud with identity `id`, then
    /// write the file if the merged document differs from it.
    pub fn merge_doc(&mut self, id: &str, bytes: &[u8]) -> Result<SyncReport> {
        let path: String = lock(&self.conn)
            .query_row("SELECT path FROM docs WHERE id = ?1", params![id], |r| {
                r.get(0)
            })
            .optional()?
            .ok_or_else(|| Error::NoSuchBud(id.to_string()))?;
        let stored = self.load(&path)?.ok_or(Error::NoSuchBud(path.clone()))?;
        let before = stored.doc.len_ops();
        // An outside edit the document has not seen goes in first, while the document still
        // holds what the file was diffed from; imported changes then merge with it.
        let file = if path.ends_with(".md") {
            std::fs::read_to_string(self.root.join(&path))?
        } else {
            String::new()
        };
        if file != stored.known {
            absorb(&stored.doc, &file)?;
        }
        stored
            .doc
            .import(bytes)
            .map_err(|err| Error::Invalid(format!("document: {err}")))?;
        let ops = stored.doc.len_ops() - before;
        if ops > 0 {
            self.store(&path, &stored.id, &stored.doc, Some(&file))?;
        }
        let mut report = self.sync_path(&path)?;
        report.ops += ops;
        Ok(report)
    }

    /// What this replica has: the version of the tree document and of every bud's document. A peer
    /// answers with [`Vault::updates_for`]. The versions are read as stored, and no document is.
    pub fn heads(&self) -> Result<Heads> {
        self.fill_heads_once()?;
        let docs: Vec<(String, Vec<u8>)> = {
            let conn = lock(&self.conn);
            let mut stmt =
                conn.prepare("SELECT id, heads FROM docs WHERE heads IS NOT NULL ORDER BY id")?;
            let found = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        Ok(Heads {
            tree: self.load_tree()?.doc.oplog_vv().encode(),
            docs,
        })
    }

    /// Fill the versions a document stored before they were kept lacks, the first time they are
    /// needed after open; every document stored since keeps its own.
    pub(crate) fn fill_heads_once(&self) -> Result<()> {
        if self.heads_filled.load(std::sync::atomic::Ordering::Relaxed) {
            return Ok(());
        }
        fill_heads(&mut lock(&self.conn))?;
        self.heads_filled
            .store(true, std::sync::atomic::Ordering::Relaxed);
        Ok(())
    }

    fn bytes_of(&self, id: &str) -> Result<Vec<u8>> {
        lock(&self.conn)
            .query_row("SELECT bytes FROM docs WHERE id = ?1", params![id], |r| {
                r.get(0)
            })
            .optional()?
            .ok_or_else(|| Error::NoSuchBud(id.to_string()))
    }

    /// The changes `theirs` lacks: only the new operations of a document the peer has, the whole
    /// document of one it has not, and nothing for what it already holds. Only a document that
    /// has something to send is read.
    pub fn updates_for(&self, theirs: &Heads) -> Result<Updates> {
        let export = |doc: &LoroDoc, from: &VersionVector| {
            doc.export(ExportMode::updates(from))
                .map_err(|err| Error::Invalid(format!("document export: {err}")))
        };
        let tree = self.load_tree()?.doc;
        let their_tree = version_of(&theirs.tree)?;
        let tree = if ahead(&tree.oplog_vv(), &their_tree) {
            Some(export(&tree, &their_tree)?)
        } else {
            None
        };
        let known: HashMap<&str, &Vec<u8>> = theirs
            .docs
            .iter()
            .map(|(id, vv)| (id.as_str(), vv))
            .collect();
        self.fill_heads_once()?;
        let rows: Vec<(String, Option<Vec<u8>>)> = {
            let conn = lock(&self.conn);
            let mut stmt = conn.prepare("SELECT id, heads FROM docs ORDER BY id")?;
            let found = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        let mut docs = Vec::new();
        for (id, heads) in rows {
            match known.get(id.as_str()) {
                None => {
                    let bytes = self.bytes_of(&id)?;
                    docs.push(DocUpdate {
                        id,
                        whole: true,
                        bytes,
                    });
                }
                Some(vv) => {
                    // A document that does not read has nothing to send to a peer that has it.
                    let Some(heads) = heads else {
                        continue;
                    };
                    let vv = version_of(vv)?;
                    if !ahead(&version_of(&heads)?, &vv) {
                        continue;
                    }
                    let doc = open_doc(&self.bytes_of(&id)?)?;
                    docs.push(DocUpdate {
                        id,
                        whole: false,
                        bytes: export(&doc, &vv)?,
                    });
                }
            }
        }
        Ok(Updates { tree, docs })
    }

    /// Apply what a peer sent: merge the tree document, merge every document this replica has,
    /// and make a file for each document it has not, where the tree says it belongs. A document
    /// the tree does not place yet waits for the next exchange. Files are written through the
    /// same writers every other edit uses.
    pub fn apply_updates(&mut self, updates: &Updates) -> Result<SyncReport> {
        let mut report = SyncReport::default();
        if let Some(bytes) = &updates.tree {
            report.add(self.merge_tree(bytes)?);
        }
        let mut fresh = Vec::new();
        for update in &updates.docs {
            if self.path_of(&update.id).is_ok() {
                report.add(self.merge_doc(&update.id, &update.bytes)?);
            } else if update.whole {
                fresh.push(update);
            }
        }
        // Parents first, so a bud's folder is there when its children are made.
        let tree = self.load_tree()?;
        let nodes = tree.nodes();
        fresh.sort_by_key(|u| nodes.get(&u.id).map_or(usize::MAX, |n| tree.depth(*n)));
        let made = !fresh.is_empty();
        for update in fresh {
            report.add(self.materialize(&tree, &update.id, &update.bytes)?);
        }
        // The buds made here take the arrangement the tree holds for them.
        if made {
            self.refresh_arrangement()?;
        }
        Ok(report)
    }

    /// Make the file for a document that came from a peer, placed where the tree puts it. A file
    /// already at that place that has no document of its own takes the identity over, as
    /// [`Vault::adopt_doc`] does.
    fn materialize(&mut self, tree: &Tree, id: &str, bytes: &[u8]) -> Result<SyncReport> {
        let Some(node) = tree.nodes().get(id).copied() else {
            return Ok(SyncReport::default());
        };
        if tree.trashed(node) {
            return Ok(SyncReport::default());
        }
        let parent = match tree.parent(node) {
            Some(parent) => {
                let parent_id = tree
                    .nodes()
                    .into_iter()
                    .find_map(|(id, n)| (n == parent).then_some(id));
                let Some(parent_id) = parent_id else {
                    return Ok(SyncReport::default());
                };
                match self.path_of(&parent_id) {
                    Ok(path) => Some(path),
                    Err(_) => return Ok(SyncReport::default()),
                }
            }
            None => place_root(tree.place(node).unwrap_or(Place::Everything)).map(str::to_string),
        };
        let title = tree.name(node).unwrap_or_else(|| "Untitled".to_string());
        // A day of the journal comes back to the journal, written as a day. A bud that would
        // land in a repository here, or beside one as its owner, is not made: a repository is
        // never written by sync.
        let journal = parent.is_none() && tree.place(node) == Some(Place::Journal);
        let dir = if journal {
            crate::JOURNAL.to_string()
        } else {
            match self.parent_dir(parent.as_deref()) {
                Err(Error::Invalid(_)) => return Ok(SyncReport::default()),
                dir => dir?,
            }
        };
        let leaf = crate::sanitize_filename(&title);
        let folder = if dir.is_empty() {
            leaf.clone()
        } else {
            format!("{dir}/{leaf}")
        };
        if crate::scan::is_repository(&self.root.join(folder)) {
            return Ok(SyncReport::default());
        }
        let path = if dir.is_empty() {
            format!("{leaf}.md")
        } else {
            format!("{dir}/{leaf}.md")
        };
        if self.bud(&path)?.is_some() {
            if self.doc_id(&path)?.is_some() {
                // Another bud holds the place under its own identity: leave both alone.
                return Ok(SyncReport::default());
            }
            return self.adopt_doc(&path, id, bytes);
        }
        let path = if journal {
            self.write_day(&path, &[])?;
            path
        } else {
            self.create(parent.as_deref(), &title, crate::Kind::Note, None)?
        };
        // The file starts empty: what it holds comes from the document, not from the defaults
        // `create` writes, which would leave an empty property block behind.
        let absolute = self.root.join(&path);
        crate::edit::write_atomic(&absolute, "")?;
        let mtime = crate::edit::mtime_of(&absolute);
        lock(&self.written).insert(path.clone(), mtime);
        lock(&self.conn).execute(
            "UPDATE buds SET created = NULL, mtime = ?1 WHERE path = ?2",
            params![mtime, path],
        )?;
        let heads = open_doc(bytes)?.oplog_vv().encode();
        lock(&self.conn).execute(
            "INSERT INTO docs (path, id, bytes, known_text, heads) VALUES (?1, ?2, ?3, '', ?4)",
            params![path, id, bytes, heads],
        )?;
        let mut report = self.sync_path(&path)?;
        report.created += 1;
        Ok(report)
    }

    /// Merge the tree document another replica holds, then rename, move, trash and restore
    /// files until the folder matches it.
    pub fn merge_tree(&mut self, bytes: &[u8]) -> Result<SyncReport> {
        let tree = self.load_tree()?;
        let before = tree.doc.len_ops();
        tree.doc
            .import(bytes)
            .map_err(|err| Error::Invalid(format!("tree document: {err}")))?;
        // What a peer changed is not known level by level: every row follows.
        self.store_tree(&tree.doc, Rows::All)?;
        let mut report = SyncReport {
            ops: tree.doc.len_ops() - before,
            ..Default::default()
        };
        self.apply_tree(&tree, &mut report)?;
        Ok(report)
    }

    fn load(&self, path: &str) -> Result<Option<Stored>> {
        let row: Option<(String, Vec<u8>, String)> = lock(&self.conn)
            .query_row(
                "SELECT id, bytes, known_text FROM docs WHERE path = ?1",
                params![path],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?;
        row.map(|(id, bytes, known)| {
            Ok(Stored {
                id,
                doc: open_doc(&bytes)?,
                known,
            })
        })
        .transpose()
    }

    /// Save the document and its version; the known text only when one is given.
    fn store(&self, path: &str, id: &str, doc: &LoroDoc, known: Option<&str>) -> Result<()> {
        let bytes = snapshot(doc)?;
        let heads = doc.oplog_vv().encode();
        let conn = lock(&self.conn);
        conn.execute(
            "INSERT INTO docs (path, id, bytes, known_text, heads)
             VALUES (?1, ?2, ?3, COALESCE(?4, ''), ?5)
             ON CONFLICT(path) DO UPDATE SET
                bytes = excluded.bytes, heads = excluded.heads,
                known_text = COALESCE(?4, known_text)",
            params![path, id, bytes, known, heads],
        )?;
        Ok(())
    }

    /// Record that the document at `path` took in `known`, the file as its row has it now. A row
    /// that says so already is not written.
    fn settle_known(&self, path: &str, known: &str) -> Result<()> {
        lock(&self.conn).execute(
            "UPDATE docs SET known_text = ?1,
                known_mtime = (SELECT mtime FROM buds WHERE path = ?2)
             WHERE path = ?2 AND (known_text IS NOT ?1
                OR known_mtime IS NOT (SELECT mtime FROM buds WHERE path = ?2))",
            params![known, path],
        )?;
        Ok(())
    }

    /// The settings of each connected source, by account id, as the app wrote them: never a
    /// token. They ride in the tree document, so every replica of the vault sees the same list.
    pub fn sources(&self) -> Result<Vec<(String, String)>> {
        self.shared("sources")
    }

    /// Keep one source's settings in the tree document; none forgets the source.
    pub fn set_source(&mut self, id: &str, settings: Option<&str>) -> Result<()> {
        self.set_shared("sources", id, settings)
    }

    /// Which device keeps each account's planted buds live, until when, and when it last synced,
    /// by account id, as the app wrote it.
    pub fn leases(&self) -> Result<Vec<(String, String)>> {
        self.shared("leases")
    }

    /// Take, renew or drop one account's lease.
    pub fn set_lease(&mut self, id: &str, lease: Option<&str>) -> Result<()> {
        self.set_shared("leases", id, lease)
    }

    /// The Library's triggers, by id, as the app wrote them: what each stamps, when, into where,
    /// and its firing log.
    pub fn triggers(&self) -> Result<Vec<(String, String)>> {
        self.shared("triggers")
    }

    /// Keep one trigger; none deletes it.
    pub fn set_trigger(&mut self, id: &str, trigger: Option<&str>) -> Result<()> {
        self.set_shared("triggers", id, trigger)
    }

    /// How the panels around a page are arranged, as the app wrote it: one layout for the
    /// vault, so every replica shows the same.
    pub fn layout(&self) -> Result<Vec<(String, String)>> {
        self.shared("layout")
    }

    /// Keep one entry of the layout; none drops it.
    pub fn set_layout(&mut self, key: &str, layout: Option<&str>) -> Result<()> {
        self.set_shared("layout", key, layout)
    }

    /// Which tag columns each bud's board shows, as the app wrote it: one list per bud under
    /// the bud's id, so every replica shows the same board.
    pub fn board(&self) -> Result<Vec<(String, String)>> {
        self.shared("board")
    }

    /// Keep one bud's board columns; none drops them.
    pub fn set_board(&mut self, key: &str, columns: Option<&str>) -> Result<()> {
        self.set_shared("board", key, columns)
    }

    /// The lenses the person named and kept, as the app wrote them: one per lens under its
    /// own id, so every replica offers the same.
    pub fn lenses(&self) -> Result<Vec<(String, String)>> {
        self.shared("lenses")
    }

    /// Keep one saved lens; none deletes it.
    pub fn set_lens(&mut self, id: &str, lens: Option<&str>) -> Result<()> {
        self.set_shared("lenses", id, lens)
    }

    /// The views the person saved from the To-dos view, as the app wrote them: one per view
    /// under its own id, so every replica offers the same.
    pub fn views(&self) -> Result<Vec<(String, String)>> {
        self.shared("views")
    }

    /// Keep one saved view; none deletes it.
    pub fn set_view(&mut self, id: &str, view: Option<&str>) -> Result<()> {
        self.set_shared("views", id, view)
    }

    /// A map of text the tree document carries beside the buds, sorted by key.
    fn shared(&self, name: &str) -> Result<Vec<(String, String)>> {
        let tree = self.load_tree()?;
        let map = tree.doc.get_map(name);
        let mut found: Vec<(String, String)> = map
            .keys()
            .filter_map(|key| Some((key.to_string(), text_of(map.get(&key))?)))
            .collect();
        found.sort();
        Ok(found)
    }

    fn set_shared(&mut self, name: &str, key: &str, value: Option<&str>) -> Result<()> {
        let tree = self.load_tree()?;
        let map = tree.doc.get_map(name);
        match value {
            Some(text) => map.insert(key, text).map_err(tree_fail)?,
            None => map.delete(key).map_err(tree_fail)?,
        }
        tree.doc.commit();
        self.save_tree(&tree.doc)
    }

    fn load_tree(&self) -> Result<Tree> {
        let bytes: Option<Vec<u8>> = lock(&self.conn)
            .query_row("SELECT bytes FROM tree_doc WHERE id = 1", [], |r| r.get(0))
            .optional()?;
        Ok(Tree::new(match bytes {
            Some(bytes) => open_doc(&bytes)?,
            None => LoroDoc::new(),
        }))
    }

    /// Keep the tree document, and let the rows of `rows` follow the arrangement it holds.
    fn store_tree(&self, doc: &LoroDoc, rows: Rows) -> Result<()> {
        self.save_tree(doc)?;
        let tree = Tree::new(doc.clone());
        match rows {
            Rows::All => self.write_all(&tree.arrangement()),
            Rows::Levels(levels) => self.write_levels(&tree.arrangement_in(&levels)),
        }
    }

    /// Keep the tree document only: for a change beside the buds.
    fn save_tree(&self, doc: &LoroDoc) -> Result<()> {
        let bytes = snapshot(doc)?;
        lock(&self.conn).execute(
            "INSERT INTO tree_doc (id, bytes) VALUES (1, ?1)
             ON CONFLICT(id) DO UPDATE SET bytes = excluded.bytes",
            params![bytes],
        )?;
        Ok(())
    }

    /// Let every row take the arrangement the tree document holds for its bud.
    pub(crate) fn refresh_arrangement(&self) -> Result<()> {
        self.write_all(&self.load_tree()?.arrangement())
    }

    /// Let the rows of `paths`, and of the levels they stand in, take the arrangement the tree
    /// document holds: rows a scan just made.
    pub(crate) fn refresh_paths(&self, paths: &[String]) -> Result<()> {
        if paths.is_empty() {
            return Ok(());
        }
        let keys: Vec<&str> = paths.iter().map(String::as_str).collect();
        let ids: Vec<String> = query_in(
            &lock(&self.conn),
            "SELECT id FROM docs WHERE path IN",
            &keys,
            |r| r.get(0),
        )?;
        if ids.is_empty() {
            return Ok(());
        }
        let tree = self.load_tree()?;
        let nodes = tree.nodes();
        let levels: HashSet<Level> = ids
            .iter()
            .filter_map(|id| nodes.get(id))
            .filter_map(|node| tree.level(*node))
            .collect();
        self.write_levels(&tree.arrangement_in(&levels))
    }

    /// Write `found` into every row, by bud identity; a row whose bud the tree does not hold has
    /// none. Only the rows that change are written, so the change log names only them.
    fn write_all(&self, found: &HashMap<String, Arranged>) -> Result<()> {
        let rows: Vec<Held> = {
            let conn = lock(&self.conn);
            let mut stmt = conn.prepare(
                "SELECT buds.path, docs.id, buds.sort_order, buds.sort, buds.folder
                 FROM buds LEFT JOIN docs ON docs.path = buds.path",
            )?;
            let found = stmt.query_map([], read_held)?;
            found.collect::<std::result::Result<_, _>>()?
        };
        self.write_rows(rows, found)
    }

    /// Write `found` into the rows of the buds it names alone: the levels a change touched.
    fn write_levels(&self, found: &HashMap<String, Arranged>) -> Result<()> {
        if found.is_empty() {
            return Ok(());
        }
        let ids: Vec<&str> = found.keys().map(String::as_str).collect();
        let rows: Vec<Held> = query_in(
            &lock(&self.conn),
            "SELECT buds.path, docs.id, buds.sort_order, buds.sort, buds.folder
             FROM docs JOIN buds ON buds.path = docs.path WHERE docs.id IN",
            &ids,
            read_held,
        )?;
        self.write_rows(rows, found)
    }

    fn write_rows(&self, rows: Vec<Held>, found: &HashMap<String, Arranged>) -> Result<()> {
        let none = Arranged::default();
        let mut conn = lock(&self.conn);
        let tx = conn.transaction()?;
        for (path, id, order, sort, folder) in rows {
            let wanted = id.and_then(|id| found.get(&id)).unwrap_or(&none);
            let held = Arranged {
                order,
                sort,
                folder: folder.unwrap_or(false),
            };
            if held != *wanted {
                tx.execute(
                    "UPDATE buds SET sort_order = ?1, sort = ?2, folder = ?3 WHERE path = ?4",
                    params![wanted.order, wanted.sort, wanted.folder, path],
                )?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// The tree document with a node for each bud of `paths` and for each bud above them, each
    /// where the folder has it now, and the node of each of `paths`. A bud with no document yet
    /// gets one first, made from its file; nothing is written to the vault. A path whose bud or
    /// file is gone, deleted outside the app since the last scan, gets no node and is skipped.
    fn nodes_for(&mut self, paths: &[String]) -> Result<Nodes> {
        self.follow_renames()?;
        let mut wanted: Vec<String> = Vec::new();
        let mut seen: HashSet<String> = HashSet::new();
        for path in paths {
            let mut at = Some(path.clone());
            while let Some(path) = at.take() {
                if !seen.insert(path.clone()) {
                    break;
                }
                let Some(bud) = self.bud(&path)? else { break };
                // A folder the trash only holds for the sake of a bud inside it is not a bud.
                if bud.place == Place::Trash && !path.ends_with(".md") {
                    break;
                }
                at = bud.parent.clone();
                wanted.push(path);
            }
        }
        wanted.sort_by(|a, b| by_depth(a, b));
        for path in &wanted {
            if self.doc_id(path)?.is_some() {
                continue;
            }
            match self.sync_path(path) {
                Err(Error::Io(err)) if err.kind() == std::io::ErrorKind::NotFound => continue,
                done => {
                    done?;
                }
            }
        }
        let mut tree = self.load_tree()?;
        let before = tree.doc.len_ops();
        let changed: HashSet<String> = wanted.into_iter().collect();
        let touched = self.observe_tree(&mut tree, Some(&changed))?;
        let nodes = tree.nodes();
        let mut found = HashMap::new();
        for path in paths {
            if let Some(node) = self.doc_id(path)?.and_then(|id| nodes.get(&id).copied()) {
                found.insert(path.clone(), node);
            }
        }
        Ok(Nodes {
            tree,
            before,
            touched,
            found,
        })
    }

    /// Keep the tree document when it holds operations since `nodes` was made, and let the rows
    /// of the levels of `nodes`, and of the ones it touched, follow.
    fn keep_tree(&self, nodes: Nodes) -> Result<()> {
        let Nodes {
            tree,
            before,
            mut touched,
            found,
        } = nodes;
        tree.doc.commit();
        if tree.doc.len_ops() == before {
            return Ok(());
        }
        touched.extend(found.values().filter_map(|node| tree.level(*node)));
        self.store_tree(&tree.doc, Rows::Levels(touched))
    }

    /// The bud at `path` is a folder again, its file gone: the mark the app set when it made the
    /// file goes with it, so a note written there later is a document.
    fn forget_folder_mark(&self, path: &str) -> Result<()> {
        let Some(id) = self.doc_id(path)? else {
            return Ok(());
        };
        let tree = self.load_tree()?;
        let Some(node) = tree.nodes().get(&id).copied() else {
            return Ok(());
        };
        let before = tree.doc.len_ops();
        tree.set_document(node)?;
        self.keep_tree(Nodes {
            touched: tree.level(node).into_iter().collect(),
            tree,
            before,
            found: HashMap::new(),
        })
    }

    /// Follow the buds renamed or moved outside the app, as another program does it: a path
    /// gone with a document, and a path come without one whose file holds the very text the
    /// document last knew, are one bud, and the document moves to the new path, so its identity,
    /// its node in the tree and its arrangement stay. A folder renamed with its file takes every
    /// document below it along. Reads only the files whose body the index already finds the same.
    pub(crate) fn follow_renames(&mut self) -> Result<()> {
        let gone: Vec<(String, String)> = {
            let conn = lock(&self.conn);
            let mut stmt = conn.prepare(
                "SELECT path, known_text FROM docs
                 WHERE NOT EXISTS (SELECT 1 FROM buds WHERE buds.path = docs.path)
                 ORDER BY length(path), path",
            )?;
            let found = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        if gone.is_empty() {
            return Ok(());
        }
        let fresh = |conn: &Connection, path: &str| -> Result<bool> {
            Ok(conn.query_row(
                "SELECT EXISTS (SELECT 1 FROM buds WHERE path = ?1)
                    AND NOT EXISTS (SELECT 1 FROM docs WHERE path = ?1)",
                params![path],
                |r| r.get(0),
            )?)
        };
        let mut moved: HashMap<String, String> = HashMap::new();
        let mut taken: HashSet<String> = HashSet::new();
        // A file by its text: only a match no other file shares.
        for (old, known) in &gone {
            if !old.ends_with(".md") || known.trim().is_empty() {
                continue;
            }
            let body = frontmatter::split(known).1;
            let candidates: Vec<String> = {
                let conn = lock(&self.conn);
                let mut stmt = conn.prepare(
                    "SELECT path FROM buds WHERE body = ?1 AND substr(path, -3) = '.md'
                       AND NOT EXISTS (SELECT 1 FROM docs WHERE docs.path = buds.path)",
                )?;
                let found = stmt.query_map(params![body], |r| r.get(0))?;
                found.collect::<std::result::Result<_, _>>()?
            };
            let same: Vec<String> = candidates
                .into_iter()
                .filter(|path| {
                    std::fs::read_to_string(self.root.join(path)).is_ok_and(|t| t == *known)
                })
                .collect();
            if let [new] = same.as_slice() {
                if taken.insert(new.clone()) {
                    moved.insert(old.clone(), new.clone());
                }
            }
        }
        // A folder follows its file, or a child that kept its name: what was below it goes with
        // it, until nothing more follows.
        loop {
            let mut dirs: Vec<(String, String)> = Vec::new();
            for (old, new) in &moved {
                let (old_dir, new_dir) = (
                    old.strip_suffix(".md").unwrap_or(old),
                    new.strip_suffix(".md").unwrap_or(new),
                );
                dirs.push((old_dir.to_string(), new_dir.to_string()));
                let (old_up, old_name) = old_dir.rsplit_once('/').unwrap_or(("", old_dir));
                let (new_up, new_name) = new_dir.rsplit_once('/').unwrap_or(("", new_dir));
                if old_name == new_name && old_up != new_up && !old_up.is_empty() {
                    dirs.push((old_up.to_string(), new_up.to_string()));
                }
            }
            // The deepest folder first: it says the most.
            dirs.sort_by(|a, b| b.0.len().cmp(&a.0.len()).then_with(|| a.cmp(b)));
            let mut more = false;
            for (old, _) in &gone {
                if moved.contains_key(old) {
                    continue;
                }
                let target = dirs.iter().find_map(|(from, to)| {
                    if old == from {
                        Some(to.clone())
                    } else {
                        old.strip_prefix(&format!("{from}/"))
                            .map(|rest| format!("{to}/{rest}"))
                    }
                });
                let Some(new) = target else { continue };
                if !taken.contains(&new) && fresh(&lock(&self.conn), &new)? {
                    taken.insert(new.clone());
                    moved.insert(old.clone(), new);
                    more = true;
                }
            }
            if !more {
                break;
            }
        }
        if moved.is_empty() {
            return Ok(());
        }
        {
            let mut conn = lock(&self.conn);
            let tx = conn.transaction()?;
            for (old, new) in &moved {
                tx.execute(
                    "UPDATE docs SET path = ?1 WHERE path = ?2",
                    params![new, old],
                )?;
            }
            tx.commit()?;
        }
        // The nodes take their new names and parents, and the new rows their arrangement.
        let mut tree = self.load_tree()?;
        let before = tree.doc.len_ops();
        let changed: HashSet<String> = moved.into_values().collect();
        let mut touched = self.observe_tree(&mut tree, Some(&changed))?;
        let nodes = tree.nodes();
        for path in &changed {
            if let Some(node) = self.doc_id(path)?.and_then(|id| nodes.get(&id).copied()) {
                touched.extend(tree.level(node));
            }
        }
        tree.doc.commit();
        if tree.doc.len_ops() != before {
            self.save_tree(&tree.doc)?;
        }
        self.write_levels(&tree.arrangement_in(&touched))
    }

    /// Put the buds of `paths`, siblings in one level, first in that level in that sequence and
    /// numbered: an operation on the tree document, and no file is written.
    pub(crate) fn place_in_order(&mut self, paths: &[String]) -> Result<()> {
        let nodes = self.nodes_for(paths)?;
        let placed: Vec<TreeID> = paths
            .iter()
            .filter_map(|p| nodes.found.get(p).copied())
            .collect();
        nodes.tree.put_first(&placed)?;
        for node in &placed {
            nodes.tree.set_placed(*node, true)?;
            nodes.tree.set_arranged(*node)?;
        }
        self.keep_tree(nodes)
    }

    /// Take the numbers off the buds of `paths`, so they sort by name. A bud the tree holds no
    /// node for has none to take.
    pub(crate) fn unplace(&mut self, paths: &[String]) -> Result<()> {
        let tree = self.load_tree()?;
        let before = tree.doc.len_ops();
        let all = tree.nodes();
        let mut found = HashMap::new();
        for path in paths {
            let Some(node) = self.doc_id(path)?.and_then(|id| all.get(&id).copied()) else {
                continue;
            };
            if tree.placed(node) {
                tree.set_placed(node, false)?;
                tree.set_arranged(node)?;
                found.insert(path.clone(), node);
            }
        }
        self.keep_tree(Nodes {
            tree,
            before,
            touched: HashSet::new(),
            found,
        })
    }

    /// Keep how the folder at `path` sorts what it holds; none removes it.
    pub(crate) fn sort_folder(&mut self, path: &str, sort: Option<&str>) -> Result<()> {
        let nodes = self.nodes_for(&[path.to_string()])?;
        if let Some(node) = nodes.found.get(path) {
            nodes.tree.set_sort(*node, sort)?;
            nodes.tree.set_arranged(*node)?;
        }
        self.keep_tree(nodes)
    }

    /// Keep the bud at `path` a folder though it has a file: the app is making the file of a bud
    /// that is only a folder.
    pub(crate) fn keep_folder(&mut self, path: &str) -> Result<()> {
        let nodes = self.nodes_for(&[path.to_string()])?;
        if let Some(node) = nodes.found.get(path) {
            nodes.tree.set_folder(*node)?;
            nodes.tree.set_arranged(*node)?;
        }
        self.keep_tree(nodes)
    }

    /// Read the arrangement keys an earlier build wrote into files into the tree document, once
    /// per bud: a bud whose node holds its arrangement already keeps it, and its file's keys are
    /// stale. The numbered buds of a level come after the ones placed already, in their numbers.
    /// No file is touched. Returns whether the tree document changed.
    pub(crate) fn migrate_arrangement(&mut self) -> Result<bool> {
        type Old = (String, Option<i64>, Option<String>, Option<bool>);
        let rows: Vec<Old> = {
            let conn = lock(&self.conn);
            let mut stmt = conn.prepare(
                "SELECT path, file_order, file_sort, file_folder FROM buds
                 WHERE (file_order IS NOT NULL OR file_sort IS NOT NULL OR file_folder)
                   AND place != 'journal'
                 ORDER BY length(path), path",
            )?;
            let found = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        if rows.is_empty() {
            return Ok(false);
        }
        let paths: Vec<String> = rows.iter().map(|row| row.0.clone()).collect();
        let Nodes {
            tree,
            before,
            found: nodes,
            ..
        } = self.nodes_for(&paths)?;
        let mut numbered: HashMap<Level, Vec<(i64, String, TreeID)>> = HashMap::new();
        for (path, order, sort, folder) in rows {
            let Some(node) = nodes.get(&path).copied() else {
                continue;
            };
            if tree.arranged(node) {
                continue;
            }
            if folder == Some(true) {
                tree.set_folder(node)?;
            }
            if let Some(sort) = sort.as_deref().and_then(frontmatter::sort) {
                tree.set_sort(node, Some(&sort))?;
            }
            if let (Some(order), Some(level)) = (order, tree.level(node)) {
                let name = tree.name(node).unwrap_or_default().to_lowercase();
                numbered.entry(level).or_default().push((order, name, node));
            }
            tree.set_arranged(node)?;
        }
        let mut levels: Vec<Vec<(i64, String, TreeID)>> = numbered.into_values().collect();
        // Every device that migrates the same files makes the same moves.
        levels.sort();
        for mut fresh in levels {
            fresh.sort();
            let Some((_, _, first)) = fresh.first() else {
                continue;
            };
            let mut sequence: Vec<TreeID> = tree
                .level_of(*first)
                .into_iter()
                .filter(|n| tree.placed(*n) && !fresh.iter().any(|(_, _, f)| f == n))
                .collect();
            sequence.extend(fresh.iter().map(|(_, _, node)| *node));
            tree.put_first(&sequence)?;
            for (_, _, node) in &fresh {
                tree.set_placed(*node, true)?;
            }
        }
        tree.doc.commit();
        let changed = tree.doc.len_ops() != before;
        if changed {
            self.store_tree(&tree.doc, Rows::All)?;
        }
        let mut conn = lock(&self.conn);
        let tx = conn.transaction()?;
        for path in &paths {
            tx.execute(
                "UPDATE buds SET file_order = NULL, file_sort = NULL, file_folder = NULL
                 WHERE path = ?1",
                params![path],
            )?;
        }
        tx.commit()?;
        Ok(changed)
    }

    /// Whether `path` is a folder's file holding nothing, with no document of the folder's own.
    fn emptied_folder_file(&self, path: &str, text: &str) -> Result<bool> {
        let Some(folder) = path.strip_suffix(".md") else {
            return Ok(false);
        };
        let (yaml, body) = frontmatter::split(text);
        if !yaml.is_none_or(|y| y.trim().is_empty()) || !body.trim().is_empty() {
            return Ok(false);
        }
        Ok(self.root.join(folder).is_dir() && self.doc_id(folder)?.is_none())
    }

    /// Reconcile one bud with its document.
    fn sync_path(&mut self, path: &str) -> Result<SyncReport> {
        let mut report = SyncReport::default();
        let is_file = path.ends_with(".md");
        let read_at = crate::edit::now_secs();
        let file = if is_file {
            report.read = 1;
            std::fs::read_to_string(self.root.join(path))?
        } else {
            String::new()
        };
        let Some(stored) = self.load(path)? else {
            let id: String =
                lock(&self.conn)
                    .query_row("SELECT lower(hex(randomblob(16)))", [], |r| r.get(0))?;
            let doc = LoroDoc::new();
            report.ops = absorb(&doc, &file)?;
            report.created = 1;
            self.store(path, &id, &doc, Some(&file))?;
            self.settle_known(path, &file)?;
            self.note_read(path, read_at);
            return Ok(report);
        };
        let Stored { id, doc, known } = stored;
        let before = doc.len_ops();
        if file != known {
            report.ops = absorb(&doc, &file)?;
            report.updated = 1;
        } else if !tracks_layout(&doc) {
            set_layout(&doc, frontmatter::split(&file).0)?;
            doc.commit();
            report.ops = doc.len_ops() - before;
        }
        // The document first, so a failed write leaves it with what it was given; a document the
        // file did not move is not stored again.
        if doc.len_ops() != before {
            self.store(path, &id, &doc, None)?;
        }

        let (props, layout) = read_doc(&doc);
        let body = doc.get_text("body").to_string();
        let (yaml, file_body) = frontmatter::split(&file);
        let file_props = yaml.map(frontmatter::parse).unwrap_or_default();
        let mut path = path.to_string();
        let mut wrote = false;
        if props != file_props || frontmatter::write_layout(&file, &layout) != file {
            // A folder's write gives it its file, and the document moves there with it.
            self.write_properties(&path, &props, Some(&layout))?;
            if !is_file {
                path.push_str(".md");
            }
            wrote = true;
        }
        if body != file_body {
            self.set_body(&path, &body)?;
            if !path.ends_with(".md") {
                path.push_str(".md");
            }
            wrote = true;
        }
        let known = if wrote {
            std::fs::read_to_string(self.root.join(&path))?
        } else {
            file
        };
        // A folder's file emptied by a merge, because another replica's file was deleted while
        // its folder stayed, goes too: the bud is its folder again, as it is there.
        if wrote && self.emptied_folder_file(&path, &known)? {
            let folder = path.trim_end_matches(".md").to_string();
            std::fs::remove_file(self.root.join(&path))?;
            lock(&self.conn).execute(
                "UPDATE docs SET path = ?1, known_text = '' WHERE path = ?2",
                params![folder, path],
            )?;
            self.forget_folder_mark(&folder)?;
            self.rescan()?;
            report.written = 1;
            return Ok(report);
        }
        self.settle_known(&path, &known)?;
        self.note_read(&path, read_at);
        report.written = usize::from(wrote);
        Ok(report)
    }

    /// Remember a file read in the second it was last written, or later, with its exact time: a
    /// write in that same second keeps the seconds the index holds, so the scan cannot tell it.
    fn note_read(&mut self, path: &str, read_at: i64) {
        let modified = std::fs::metadata(self.root.join(path)).and_then(|m| m.modified());
        match modified {
            Ok(time) if path.ends_with(".md") && secs_of(time) >= read_at => {
                self.racy.insert(path.to_string(), time);
            }
            _ => {
                self.racy.remove(path);
            }
        }
    }

    /// The remembered files whose exact time moved since they were read: the sync reads them
    /// again. One whose second has passed unchanged is forgotten, since a later write lands in a
    /// later second, which the scan sees. Looks at the files' times and reads none.
    fn recheck_racy(&mut self) -> Vec<String> {
        let now = crate::edit::now_secs();
        let root = self.root.clone();
        let mut moved = Vec::new();
        self.racy.retain(|path, seen| {
            match std::fs::metadata(root.join(path)).and_then(|m| m.modified()) {
                Ok(time) if time == *seen => secs_of(time) >= now,
                Ok(_) => {
                    moved.push(path.clone());
                    false
                }
                Err(_) => false,
            }
        });
        moved
    }

    /// Record in the tree what the folder has: new buds, renames, moves, trashing. With
    /// `changed`, only those paths are looked at, and any document the tree has no node for.
    /// Returns the levels whose numbering or rows the change may have moved.
    fn observe_tree(
        &self,
        tree: &mut Tree,
        changed: Option<&HashSet<String>>,
    ) -> Result<HashSet<Level>> {
        let mut touched: HashSet<Level> = HashSet::new();
        struct Seen {
            id: String,
            path: String,
            parent: Option<String>,
            title: String,
            place: Place,
        }
        tree.settle_twins()?;
        let mut nodes = tree.nodes();
        let gone = tree.gone();
        const SEEN: &str = "SELECT docs.id, docs.path, up.id, buds.title, buds.place
             FROM docs JOIN buds ON buds.path = docs.path
             LEFT JOIN docs AS up ON up.path = buds.parent
                AND EXISTS (SELECT 1 FROM buds AS above WHERE above.path = up.path)";
        let read = |r: &rusqlite::Row<'_>| {
            let place: String = r.get(4)?;
            Ok(Seen {
                id: r.get(0)?,
                path: r.get(1)?,
                parent: r.get(2)?,
                title: r.get(3)?,
                place: Place::from_column(&place),
            })
        };
        let mut rows: Vec<Seen> = {
            let conn = lock(&self.conn);
            match changed {
                None => {
                    let mut stmt = conn.prepare(SEEN)?;
                    let found = stmt.query_map([], read)?;
                    found.collect::<std::result::Result<_, _>>()?
                }
                Some(changed) => {
                    let paths: Vec<&str> = changed.iter().map(String::as_str).collect();
                    let mut rows =
                        query_in(&conn, &format!("{SEEN} WHERE docs.path IN"), &paths, read)?;
                    // A document the tree has no node for: a bud that took a new identity.
                    let unplaced: Vec<String> = {
                        let mut stmt = conn.prepare("SELECT id FROM docs")?;
                        let ids = stmt.query_map([], |r| r.get::<_, String>(0))?;
                        let mut unplaced = Vec::new();
                        for id in ids {
                            let id = id?;
                            if !nodes.contains_key(&id) && !gone.contains(&id) {
                                unplaced.push(id);
                            }
                        }
                        unplaced
                    };
                    let ids: Vec<&str> = unplaced.iter().map(String::as_str).collect();
                    for row in query_in(&conn, &format!("{SEEN} WHERE docs.id IN"), &ids, read)? {
                        if !changed.contains(&row.path) {
                            rows.push(row);
                        }
                    }
                    rows
                }
            }
        };
        rows.sort_by(|a, b| by_depth(&a.path, &b.path));
        for row in &rows {
            let Seen {
                id,
                path: _,
                parent,
                title,
                place,
            } = row;
            // A deleted bud stays deleted; [`Vault::forget_gone`] settles what is left of it here.
            if gone.contains(id) {
                continue;
            }
            let parent = parent.as_deref().and_then(|p| nodes.get(p)).copied();
            let trashed = *place == Place::Trash;
            let Some(node) = nodes.get(id).copied() else {
                let node = tree
                    .tree
                    .create(parent.map_or(TreeParentId::Root, TreeParentId::Node))
                    .map_err(tree_fail)?;
                let meta = tree.meta(node)?;
                meta.insert("bud", id.as_str()).map_err(tree_fail)?;
                tree.set_name(node, title)?;
                tree.set_place(node, *place)?;
                if trashed {
                    tree.set_trashed(node, true)?;
                }
                nodes.insert(id.clone(), node);
                continue;
            };
            touched.extend(tree.level(node));
            if trashed {
                // A bud under a trashed bud went with it; only the one that was trashed is marked.
                if !tree.trashed(node) {
                    tree.set_trashed(node, true)?;
                }
                continue;
            }
            if tree.own_trashed(node) {
                tree.set_trashed(node, false)?;
            }
            if tree.name(node).as_deref() != Some(title.as_str()) {
                tree.set_name(node, title)?;
            }
            if parent.is_none() && tree.place(node) != Some(*place) {
                tree.set_place(node, *place)?;
            }
            if tree.parent(node) != parent {
                tree.set_parent(node, parent)?;
            }
            touched.extend(tree.level(node));
        }
        Ok(touched)
    }

    /// Make the folder follow the tree: parents first, so a bud's place is settled before its
    /// children are looked at.
    fn apply_tree(&mut self, tree: &Tree, report: &mut SyncReport) -> Result<()> {
        self.forget_gone(tree, report)?;
        let nodes = tree.nodes();
        let mut order: Vec<(usize, String, TreeID)> = nodes
            .iter()
            .map(|(id, node)| (tree.depth(*node), id.clone(), *node))
            .collect();
        order.sort();
        for (_, id, node) in order {
            let path: Option<String> = lock(&self.conn)
                .query_row("SELECT path FROM docs WHERE id = ?1", params![id], |r| {
                    r.get(0)
                })
                .optional()?;
            let Some(mut path) = path else { continue };
            let Some(mut bud) = self.bud(&path)? else {
                continue;
            };
            if tree.trashed(node) {
                if bud.place != Place::Trash {
                    match self.trash(&path) {
                        // A bud whose folder is a repository here stays where it is.
                        Err(Error::Invalid(_)) => continue,
                        done => {
                            done?;
                        }
                    }
                    report.moved += 1;
                }
                continue;
            }
            if bud.place == Place::Trash {
                path = self.restore(&path)?;
                report.moved += 1;
                bud = self.bud(&path)?.ok_or(Error::NoSuchBud(path.clone()))?;
            }
            if let Some(name) = tree.name(node).filter(|name| *name != bud.title) {
                // A title that makes the same file name leaves the file where it is. A name another
                // bud here already has, as when a restore found it taken, leaves the bud under the
                // name the folder gave it.
                let renamed = match self.rename(&path, &name) {
                    Err(Error::Exists(_)) => path.clone(),
                    done => done?,
                };
                if renamed != path {
                    path = renamed;
                    report.moved += 1;
                    bud = self.bud(&path)?.ok_or(Error::NoSuchBud(path.clone()))?;
                }
            }
            let parent = match tree.parent(node) {
                Some(parent) => {
                    let parent_id = tree
                        .nodes()
                        .into_iter()
                        .find_map(|(id, n)| (n == parent).then_some(id));
                    match parent_id {
                        Some(parent_id) => Some(self.path_of(&parent_id)?),
                        None => continue,
                    }
                }
                None => None,
            };
            let settled = match &parent {
                Some(parent) => bud.parent.as_deref() == Some(parent.as_str()),
                None => {
                    let place = tree.place(node).unwrap_or(Place::Everything);
                    bud.parent.is_none() && bud.place == place
                }
            };
            let journal = parent.is_none() && tree.place(node) == Some(Place::Journal);
            if !settled && !journal {
                let target = match &parent {
                    Some(parent) => Some(parent.as_str()),
                    None => place_root(tree.place(node).unwrap_or(Place::Everything)),
                };
                match self.move_to(&path, target) {
                    // Never into a repository.
                    Err(Error::Invalid(_)) => continue,
                    done => done?,
                };
                report.moved += 1;
            }
        }
        Ok(())
    }

    /// Settle the buds whose node a peer deleted for good. One still in the trash here goes for
    /// good too: its file, its folder, its rows and its document. One that is not, because it was
    /// restored here before the deletion arrived, is kept: it takes a new identity, it and every
    /// bud under it, so the next sync records it as a new bud and the peers get it back. Every
    /// sync runs it too, so a purge that failed is tried again. Losing
    /// what someone just chose to keep is worse than seeing a deleted bud return.
    fn forget_gone(&mut self, tree: &Tree, report: &mut SyncReport) -> Result<()> {
        let gone = tree.gone();
        if gone.is_empty() {
            return Ok(());
        }
        let rows: Vec<(String, String)> = {
            let conn = lock(&self.conn);
            let mut stmt = conn.prepare("SELECT id, path FROM docs ORDER BY length(path), path")?;
            let found = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        for (id, path) in rows.into_iter().filter(|(id, _)| gone.contains(id)) {
            // Gone already with a bud above it.
            if self.path_of(&id).ok().as_deref() != Some(path.as_str()) {
                continue;
            }
            if path.starts_with(".trash/") {
                if self.bud(&path)?.is_some() {
                    // The rows stay for a failed one, so the next sync tries again.
                    if let Err(err) = self.purge(&path) {
                        eprintln!("bud-core: could not delete {path} for good: {err}");
                        continue;
                    }
                    report.moved += 1;
                }
                let dir = path.strip_suffix(".md").unwrap_or(&path);
                lock(&self.conn).execute(
                    "DELETE FROM docs WHERE path = ?1
                     OR substr(path, 1, length(?2) + 1) = ?2 || '/'",
                    params![path, dir],
                )?;
            } else if self.bud(&path)?.is_some() {
                // Derived from the old one, so every device that kept the bud gives it the same
                // identity and their copies keep syncing.
                let fresh =
                    blake3::hash(format!("kept:{id}").as_bytes()).to_hex()[..32].to_string();
                lock(&self.conn)
                    .execute("UPDATE docs SET id = ?1 WHERE id = ?2", params![fresh, id])?;
            }
        }
        Ok(())
    }

    fn path_of(&self, id: &str) -> Result<String> {
        lock(&self.conn)
            .query_row("SELECT path FROM docs WHERE id = ?1", params![id], |r| {
                r.get(0)
            })
            .optional()?
            .ok_or_else(|| Error::NoSuchBud(id.to_string()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use pretty_assertions::assert_eq;

    /// The file a replica writes from a document, over the text it had.
    fn written(doc: &LoroDoc, over: &str) -> String {
        let (props, layout) = read_doc(doc);
        frontmatter::write_layout(&frontmatter::write(over, &props), &layout)
    }

    #[test]
    fn an_emoji_an_older_replica_kept_as_an_unknown_key_is_written_once_and_stays() {
        let doc = LoroDoc::new();
        absorb(&doc, "---\nstate: open\n---\nBody\n").unwrap();
        // An older replica held `emoji` among the unknown keys.
        doc.get_map("extra").insert("emoji", "emoji: 🚀\n").unwrap();
        doc.get_map("layout")
            .insert("order", "state\nemoji")
            .unwrap();
        doc.commit();

        let (props, layout) = read_doc(&doc);
        assert_eq!(props.emoji.as_deref(), Some("🚀"));
        assert!(layout.extras.is_empty());
        let file = written(&doc, "---\nstate: open\n---\nBody\n");
        assert_eq!(file, "---\nstate: open\nemoji: 🚀\n---\nBody\n");
        assert_eq!(written(&doc, &file), file, "no second write");

        // The file absorbed back moves the key over, and writes the same file again.
        absorb(&doc, &file).unwrap();
        assert_eq!(text_of(doc.get_map("extra").get("emoji")), None);
        assert_eq!(read_doc(&doc).0, props);
        assert_eq!(written(&doc, &file), file);
    }

    #[test]
    fn a_value_that_does_not_read_travels_as_written() {
        let from = "---\nlength: 2h\nemoji: rocket\n---\nB\n";
        let doc = LoroDoc::new();
        absorb(&doc, from).unwrap();
        let (props, _) = read_doc(&doc);
        assert_eq!((props.emoji, props.length), (None, None));
        let file = written(&doc, "B\n");
        assert_eq!(file, from);
        assert_eq!(written(&doc, &file), file);
    }

    #[test]
    fn a_property_value_from_a_peer_that_does_not_read_is_kept_as_an_unknown_key() {
        let doc = LoroDoc::new();
        absorb(&doc, "B\n").unwrap();
        doc.get_map("props").insert("length", "0").unwrap();
        doc.commit();
        let (props, layout) = read_doc(&doc);
        assert_eq!(props.length, None);
        let file = written(&doc, "B\n");
        assert_eq!(file, "---\nlength: \"0\"\n---\nB\n");
        assert_eq!(written(&doc, &file), file);
        assert_eq!(layout.extras.len(), 1);
    }
}
