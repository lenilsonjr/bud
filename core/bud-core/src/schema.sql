-- One row per bud. The index is derived from the folder and disposable (ADR-001).
CREATE TABLE IF NOT EXISTS buds (
    path      TEXT PRIMARY KEY NOT NULL,
    parent    TEXT,
    title     TEXT NOT NULL,
    kind      TEXT NOT NULL,
    state     TEXT,
    when_date TEXT,
    due       TEXT,
    pinned    INTEGER NOT NULL DEFAULT 0,
    created   TEXT,
    source    TEXT,
    body      TEXT NOT NULL DEFAULT '',
    mtime     INTEGER NOT NULL,
    place     TEXT NOT NULL,
    -- `from:` in the frontmatter: the source item a planted bud came from.
    planted_from TEXT,
    -- `from-state:`: how a planted bud stands with its source.
    from_state TEXT,
    -- `emoji:`: one emoji shown before the bud's name.
    emoji     TEXT,
    -- `length:`: how long the bud takes, in minutes.
    length    INTEGER,
    -- `closed:`: the day the bud was closed into the Archive.
    closed    TEXT,
    -- `closed-from:`: the path of the area it left for the Archive.
    closed_from TEXT,
    -- The arrangement, from the tree document (sync module), not from the file: where the bud
    -- stands among its siblings, numbered from 1 per level, none for one that sorts by name.
    sort_order INTEGER,
    -- How a folder sorts what it holds.
    sort      TEXT,
    -- The bud is a folder though it has a file of its own.
    folder    INTEGER,
    -- The arrangement keys an earlier build wrote into the file (`order:`, `sort:`,
    -- `folder: true`), until a scan has read them into the tree document once.
    file_order  INTEGER,
    file_sort   TEXT,
    file_folder INTEGER
);
CREATE INDEX IF NOT EXISTS buds_parent ON buds(parent);
CREATE INDEX IF NOT EXISTS buds_planted_from ON buds(planted_from);
CREATE INDEX IF NOT EXISTS buds_place ON buds(place);
-- Links resolve by title in any case (links module, Projects).
CREATE INDEX IF NOT EXISTS buds_title ON buds(title COLLATE NOCASE);

-- Full-text search over title and body. The text stays in `buds`; the triggers keep this index in
-- step with every insert, update and delete there, whoever makes it (a scan, a write, the watcher).
CREATE VIRTUAL TABLE IF NOT EXISTS buds_fts USING fts5(
    title, body, content='buds', content_rowid='rowid'
);
CREATE TRIGGER IF NOT EXISTS buds_fts_insert AFTER INSERT ON buds BEGIN
    INSERT INTO buds_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
END;
CREATE TRIGGER IF NOT EXISTS buds_fts_delete AFTER DELETE ON buds BEGIN
    INSERT INTO buds_fts(buds_fts, rowid, title, body)
    VALUES ('delete', old.rowid, old.title, old.body);
END;
CREATE TRIGGER IF NOT EXISTS buds_fts_update AFTER UPDATE OF title, body ON buds BEGIN
    INSERT INTO buds_fts(buds_fts, rowid, title, body)
    VALUES ('delete', old.rowid, old.title, old.body);
    INSERT INTO buds_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
END;

-- Every picture file in the folder: its path, its file name, its size in bytes and its
-- modification time. Derived from the folder like `buds` and never written back (ADR-001); a bud
-- that embeds one is found in `links` (attachments module).
CREATE TABLE IF NOT EXISTS attachments (
    path  TEXT PRIMARY KEY NOT NULL,
    name  TEXT NOT NULL,
    size  INTEGER NOT NULL,
    mtime INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS attachments_name ON attachments(name COLLATE NOCASE);

-- Every [[link]] and every embed (`![[photo.png]]`, `![](photo.png)`) written in a body, under
-- the rowid of the bud it is written in: an upsert keeps the rowid, and so does a rename or a
-- move, so the links follow their bud. `kind` is `link` or `embed`. The target is the text as
-- written, resolved when it is read (links module). `list_item` is whether the link sits on a list
-- line, where a to-do holds the to-do it links to.
CREATE TABLE IF NOT EXISTS links (
    source   INTEGER NOT NULL,
    target   TEXT NOT NULL,
    label    TEXT,
    position INTEGER NOT NULL,
    kind     TEXT NOT NULL DEFAULT 'link',
    list_item INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS links_source ON links(source);
CREATE INDEX IF NOT EXISTS links_target ON links(target COLLATE NOCASE);
CREATE TRIGGER IF NOT EXISTS links_delete AFTER DELETE ON buds BEGIN
    DELETE FROM links WHERE source = old.rowid;
END;

-- Each tag a bud carries, once, under its rowid like its links. `key` is the tag in lower case
-- (any script), so spellings of one tag meet; origin is `frontmatter` or `body`, and position
-- the order the file gives them in (tags module).
CREATE TABLE IF NOT EXISTS bud_tags (
    source   INTEGER NOT NULL,
    key      TEXT NOT NULL,
    tag      TEXT NOT NULL,
    origin   TEXT NOT NULL,
    position INTEGER NOT NULL,
    UNIQUE (source, key)
);
CREATE INDEX IF NOT EXISTS bud_tags_key ON bud_tags(key);
CREATE TRIGGER IF NOT EXISTS bud_tags_delete AFTER DELETE ON buds BEGIN
    DELETE FROM bud_tags WHERE source = old.rowid;
END;

-- Every path whose row in `buds` was made, changed or removed, in order: a sync and the apps ask
-- what changed since a revision they saw instead of reading every row. An update records the old
-- path too, so a rename or a move names both. Only the newest entries are kept (lib.rs).
CREATE TABLE IF NOT EXISTS changes (
    rev  INTEGER PRIMARY KEY AUTOINCREMENT,
    path TEXT NOT NULL
);
CREATE TRIGGER IF NOT EXISTS buds_changes_insert AFTER INSERT ON buds BEGIN
    INSERT INTO changes(path) VALUES (new.path);
END;
CREATE TRIGGER IF NOT EXISTS buds_changes_update AFTER UPDATE ON buds BEGIN
    INSERT INTO changes(path) SELECT old.path WHERE old.path IS NOT new.path;
    INSERT INTO changes(path) VALUES (new.path);
END;
CREATE TRIGGER IF NOT EXISTS buds_changes_delete AFTER DELETE ON buds BEGIN
    INSERT INTO changes(path) VALUES (old.path);
END;

-- One CRDT document per bud (sync module). Unlike `buds` this is not derived from the folder:
-- the document bytes carry history, so a schema change never drops these tables. `known_text` is
-- the last full file text the document knew; a file that differs from it was edited outside.
CREATE TABLE IF NOT EXISTS docs (
    path       TEXT PRIMARY KEY NOT NULL,
    id         TEXT NOT NULL UNIQUE,
    bytes      BLOB NOT NULL,
    known_text TEXT NOT NULL DEFAULT '',
    -- The document's version vector, encoded, so what a replica has is read without decoding
    -- the document. None for a document stored before the column was there; filled on first use.
    heads      BLOB,
    -- The modification time of the file when the document last took it in: a row of `buds`
    -- with another time holds an edit the next sync takes.
    known_mtime INTEGER
);
-- The tree document of all buds: names, parents, trashing and the arrangement (the order of
-- siblings, a folder's kind and sort), keyed by bud identity.
CREATE TABLE IF NOT EXISTS tree_doc (
    id    INTEGER PRIMARY KEY CHECK (id = 1),
    bytes BLOB NOT NULL
);

-- Peer transport. Like `docs`, these hold what cannot be derived from the folder, so a schema
-- change never drops them. The vault folder holds none of it.
-- The key every document and message is encrypted with, made on first use and replaced once by
-- the key of the first ticket accepted.
CREATE TABLE IF NOT EXISTS peer_key (
    id  INTEGER PRIMARY KEY CHECK (id = 1),
    key BLOB NOT NULL
);
-- The peers this vault remembers: node id in hex, the relay setting of the ticket, and the direct
-- addresses it carried, one per line.
CREATE TABLE IF NOT EXISTS peers (
    node  TEXT PRIMARY KEY NOT NULL,
    relay TEXT NOT NULL,
    addrs TEXT NOT NULL DEFAULT '',
    added INTEGER NOT NULL
);
-- Nodes this vault removed: they are turned away even when they prove the vault key.
CREATE TABLE IF NOT EXISTS peer_denied (
    node TEXT PRIMARY KEY NOT NULL
);
-- The tickets this vault issued and that nobody redeemed yet, with when each was made in
-- milliseconds since the epoch; a ticket leaves the table the first time it is redeemed, or when
-- it is older than its lifetime.
CREATE TABLE IF NOT EXISTS tickets_issued (
    id     BLOB PRIMARY KEY NOT NULL,
    issued INTEGER NOT NULL
);
-- Peers the last key rotation could not move: they hold the old key until a session with them
-- works again.
CREATE TABLE IF NOT EXISTS peer_missed (
    node TEXT PRIMARY KEY NOT NULL
);
-- The ticket this vault accepted from a peer, until the first session with that peer worked.
CREATE TABLE IF NOT EXISTS peer_ticket (
    node   TEXT PRIMARY KEY NOT NULL,
    ticket BLOB NOT NULL
);
-- When each peer last took part in a session, in seconds since the epoch.
CREATE TABLE IF NOT EXISTS peer_seen (
    node TEXT PRIMARY KEY NOT NULL,
    seen INTEGER NOT NULL
);
-- What each peer said it is in its last session: its kind (mac, iphone, ipad, tv) and the name
-- its system gives it. Either may be missing from a build that does not send them.
CREATE TABLE IF NOT EXISTS peer_identity (
    node TEXT PRIMARY KEY NOT NULL,
    kind TEXT,
    name TEXT
);
-- The label this vault gave a peer, kept apart from the name the peer sends.
CREATE TABLE IF NOT EXISTS peer_label (
    node  TEXT PRIMARY KEY NOT NULL,
    label TEXT NOT NULL
);

-- The name a bud had before the Trash gave it a number because the name was taken there, by its
-- path in the Trash, so a restore puts it back under that name when it is free.
CREATE TABLE IF NOT EXISTS trash_names (
    path TEXT PRIMARY KEY NOT NULL,
    name TEXT NOT NULL
);
