//! The questions the views ask of the index: search, Today, the counts on a card, the Next step
//! pill, the Todos and Pinned lenses, the day page, Pull from and Projects. Every query reads the
//! index and nothing else.
//!
//! Trails are computed in SQL: a recursive CTE walks `parent` up from each result, and the titles
//! come back root first. The trail leaves out the bud itself and is empty at the top of a place.

use crate::{lock, read_bud, Bud, Result, Vault, SELECT};
use rusqlite::{params, Connection};
use std::collections::{HashMap, HashSet};

/// A search result: where the bud is, what it is called, what holds it and why it matched.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Hit {
    pub path: String,
    pub title: String,
    /// The titles of the ancestors, root first.
    pub trail: Vec<String>,
    /// A short piece of the body around the match, or its start when only the title matched.
    pub snippet: String,
}

/// A bud with the titles of the buds above it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Row {
    pub bud: Bud,
    /// The titles of the ancestors, root first.
    pub trail: Vec<String>,
}

/// What is under a bud: every descendant, and the open to-dos among them.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Counts {
    pub inside: usize,
    pub open_todos: usize,
}

/// A root area of Everything and the open to-do to do next in it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AreaNext {
    pub path: String,
    pub title: String,
    pub next: Row,
}

/// An open to-do that has to-dos inside: where it is, how far along and what comes next.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Project {
    pub row: Row,
    /// The root area of Everything it sits in, itself when it is at the root; None outside
    /// Everything.
    pub area: Option<String>,
    /// The to-dos inside it that are done, and all of them.
    pub done: usize,
    pub total: usize,
    /// The open to-do inside it to do next.
    pub next: Option<Row>,
}

/// A day as the device sees it: its date (`YYYY-MM-DD`) and the instants it starts and ends at,
/// in seconds since the epoch. A `when` written as a moment with an offset falls on the day when
/// it is in `[start, end)`; a date, or a time with no offset, when its date is the day.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Day {
    pub date: String,
    pub start: i64,
    pub end: i64,
}

impl Day {
    fn params(&self) -> (&str, i64, i64) {
        (self.date.as_str(), self.start, self.end)
    }
}

/// The lenses of the sidebar that are a plain list.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lens {
    /// Every open to-do, soonest due first.
    Todos,
    /// Every pinned bud.
    Pinned,
}

/// Soonest `due`, then soonest `when`, then oldest `created`; a bud with none of a key comes
/// after the buds that have it.
const BY_URGENCY: &str = "ORDER BY due IS NULL, due, when_date IS NULL, when_date,
     created IS NULL, created, path";

/// Templates in the Warehouse are not to-dos until a copy is stamped.
const OPEN_TODO: &str = concat!(
    "state = 'open' AND place NOT IN ",
    hidden_places!(warehouse)
);

/// Each open to-do and a to-do inside it, as `inside(parent, path)`, each pair once: its to-do
/// children, and the to-dos it links to from a list line of its body. A link resolves the way
/// `links::resolve` resolves it: the title as written, then in any case, then the path, and only
/// when one bud alone holds the best of those. A list line is one whose text before the link,
/// spaces and tabs dropped, starts with `- `, `* ` or `+ `. The CTEs, to follow a `WITH`.
const INSIDE: &str = concat!(
    "listed(source, position, target, holder) AS MATERIALIZED (
         SELECT source, position, target, holder FROM (
             SELECT l.source, l.position, l.target, h.path AS holder,
                    CAST(substr(CAST(h.body AS BLOB), 1, l.position) AS TEXT) AS head
             FROM links l JOIN buds h ON h.rowid = l.source
             WHERE l.kind = 'link' AND h.state = 'open'
         )
         WHERE substr(ltrim(substr(head, length(rtrim(head, replace(head, char(10), ''))) + 1),
                            ' ' || char(9)), 1, 2) IN ('- ', '* ', '+ ')
     ),
     named(source, position, holder, path, title, target) AS (
         SELECT l.source, l.position, l.holder, t.path, t.title, l.target
         FROM listed l JOIN buds t ON t.title = l.target COLLATE NOCASE
         UNION
         SELECT l.source, l.position, l.holder, t.path, t.title, l.target
         FROM listed l JOIN buds t ON t.path = l.target
         UNION
         SELECT l.source, l.position, l.holder, t.path, t.title, l.target
         FROM listed l JOIN buds t ON t.path = l.target || '.md'
     ),
     found(source, position, holder, path, rank) AS MATERIALIZED (
         SELECT n.source, n.position, n.holder, n.path,
                CASE WHEN n.title = n.target THEN 0
                     WHEN lower(n.title) = lower(n.target) THEN 1 ELSE 2 END
         FROM named n JOIN buds t ON t.path = n.path
         WHERE t.place NOT IN ",
    hidden_places!(),
    "
     ),
     best(source, position, rank) AS (
         SELECT source, position, min(rank) FROM found GROUP BY source, position
     ),
     linked(parent, path) AS (
         SELECT f.holder, f.path FROM found f
         JOIN best b ON b.source = f.source AND b.position = f.position AND b.rank = f.rank
         GROUP BY f.source, f.position HAVING count(*) = 1
     ),
     inside(parent, path) AS MATERIALIZED (
         SELECT parent, path FROM buds WHERE ",
    "state IS NOT NULL AND place NOT IN ",
    hidden_places!(warehouse),
    " AND parent IN (SELECT path FROM buds WHERE state = 'open')
         UNION
         SELECT l.parent, l.path FROM linked l JOIN buds t ON t.path = l.path
         WHERE t.state IS NOT NULL AND t.path != l.parent
     )"
);

/// Each bud under a root area of Everything, the area itself included, with that area. A
/// finished thread at the root is the Archive and has none.
const AREAS: &str = "WITH RECURSIVE areas(bud, area) AS (
         SELECT path, path FROM buds
         WHERE parent IS NULL AND place = 'everything' AND state IS NOT 'done'
         UNION ALL
         SELECT b.path, areas.area FROM buds b JOIN areas ON b.parent = areas.bud
     )";

/// Ties broken the same way everywhere: oldest `created`, then the title, then the path.
const TIE: &str = "created IS NULL, created, title COLLATE NOCASE, path";

/// Whether `column` is a moment with an offset (`...Z`, `...+01:00`), whose day depends on where
/// it is read.
fn moment(column: &str) -> String {
    format!("({column} GLOB '*[Zz]' OR {column} GLOB '*[+-][0-9][0-9]:[0-9][0-9]')")
}

/// `column` in seconds since the epoch: a moment as written, a date or a time with no offset in
/// the device's own zone.
fn at(column: &str) -> String {
    format!(
        "CASE WHEN {moment} THEN unixepoch({column}) ELSE unixepoch({column}, 'utc') END",
        moment = moment(column)
    )
}

/// Whether `column` falls on the day `?1`, which runs from `?2` to `?3`.
fn on(column: &str) -> String {
    format!(
        "CASE WHEN {moment} THEN unixepoch({column}) >= ?2 AND unixepoch({column}) < ?3
              ELSE substr({column}, 1, 10) = ?1 END",
        moment = moment(column)
    )
}

/// Whether `column` falls before the day `?1`, which starts at `?2`.
fn before(column: &str) -> String {
    format!(
        "CASE WHEN {moment} THEN unixepoch({column}) < ?2 ELSE substr({column}, 1, 10) < ?1 END",
        moment = moment(column)
    )
}

/// By `when`: the earliest first, a date before a time on the same day.
fn by_when() -> String {
    format!("{at}, length(when_date) > 10, {TIE}", at = at("when_date"))
}

/// Soonest `due`, then soonest `when`, a bud with none of a key after those that have it.
fn by_urgency() -> String {
    format!(
        "due IS NULL, {due}, when_date IS NULL, {when}, {TIE}",
        due = at("due"),
        when = at("when_date")
    )
}

/// The first `days` characters of a date, so `2026-11-02T09:00` counts as the day `2026-11-02`.
const DUE_DAY: &str = "substr(due, 1, 10)";
const WHEN_DAY: &str = "substr(when_date, 1, 10)";

/// Words of `query` as an FTS5 expression: each word quoted, so nothing in it is syntax, and a
/// prefix match on the last one. None when there is no word.
fn match_expression(query: &str) -> Option<String> {
    let words: Vec<&str> = query
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .collect();
    let (last, rest) = words.split_last()?;
    let mut expr = String::new();
    for word in rest {
        expr.push_str(&format!("\"{word}\" "));
    }
    expr.push_str(&format!("\"{last}\"*"));
    Some(expr)
}

fn trail(conn: &Connection, path: &str) -> Result<Vec<String>> {
    let mut stmt = conn.prepare_cached(
        "WITH RECURSIVE up(parent, title, depth) AS (
             SELECT parent, title, 0 FROM buds WHERE path = ?1
             UNION ALL
             SELECT b.parent, b.title, up.depth + 1 FROM buds b JOIN up ON b.path = up.parent
         )
         SELECT title FROM up WHERE depth > 0 ORDER BY depth DESC",
    )?;
    let titles = stmt.query_map(params![path], |row| row.get(0))?;
    Ok(titles.collect::<std::result::Result<_, _>>()?)
}

fn rows(conn: &Connection, sql: &str, args: impl rusqlite::Params) -> Result<Vec<Row>> {
    let buds: Vec<Bud> = {
        let mut stmt = conn.prepare_cached(sql)?;
        let found = stmt.query_map(args, read_bud)?;
        found.collect::<std::result::Result<_, _>>()?
    };
    buds.into_iter()
        .map(|bud| {
            let trail = trail(conn, &bud.path)?;
            Ok(Row { bud, trail })
        })
        .collect()
}

/// The open to-do to do next anywhere under `path`, by urgency.
fn next_under(conn: &Connection, path: &str) -> Result<Option<Row>> {
    let found = rows(
        conn,
        &format!(
            "WITH RECURSIVE sub(path) AS (
                 SELECT path FROM buds WHERE parent = ?1
                 UNION ALL
                 SELECT b.path FROM buds b JOIN sub ON b.parent = sub.path
             )
             {SELECT} WHERE {OPEN_TODO} AND path IN (SELECT path FROM sub)
             {BY_URGENCY} LIMIT 1"
        ),
        params![path],
    )?;
    Ok(found.into_iter().next())
}

/// Matches of `expr` ranked best first, the title weighing more than the body, Trash left out.
fn matches(conn: &Connection, expr: &str, limit: usize) -> Result<Vec<(String, String, String)>> {
    let mut stmt = conn.prepare_cached(concat!(
        "SELECT b.path, b.title, snippet(buds_fts, 1, '', '', '...', 12)
         FROM buds_fts JOIN buds b ON b.rowid = buds_fts.rowid
         WHERE buds_fts MATCH ?1 AND b.place NOT IN ",
        hidden_places!(),
        "
         ORDER BY bm25(buds_fts, 10.0, 1.0), b.path
         LIMIT ?2"
    ))?;
    let found = stmt.query_map(params![expr, limit as i64], |row| {
        Ok((row.get(0)?, row.get(1)?, row.get(2)?))
    })?;
    Ok(found.collect::<std::result::Result<_, _>>()?)
}

impl Vault {
    /// Buds whose title or body has every word of `query`, the last word as a prefix. Hits in the
    /// title come first, then hits in the body, each best match first. Trash and the journal are
    /// left out; the Inbox and the Archive are in. At most `limit` hits.
    pub fn search(&self, query: &str, limit: usize) -> Result<Vec<Hit>> {
        let Some(expr) = match_expression(query) else {
            return Ok(Vec::new());
        };
        if limit == 0 {
            return Ok(Vec::new());
        }
        let conn = lock(&self.conn);
        let mut found = matches(&conn, &format!("title : ({expr})"), limit)?;
        if found.len() < limit {
            let seen: HashSet<String> = found.iter().map(|(path, _, _)| path.clone()).collect();
            let wider = matches(&conn, &expr, limit + seen.len())?;
            let rest = wider
                .into_iter()
                .filter(|(path, _, _)| !seen.contains(path));
            found.extend(rest.take(limit - seen.len()));
        }
        found
            .into_iter()
            .map(|(path, title, snippet)| {
                let trail = trail(&conn, &path)?;
                Ok(Hit {
                    path,
                    title,
                    trail,
                    snippet,
                })
            })
            .collect()
    }

    /// The open to-dos for `date` (`YYYY-MM-DD`): those with `due` on or before it, by `due`, then
    /// those with `when` on or before it, by `when`. A to-do is listed once.
    pub fn today(&self, date: &str) -> Result<Vec<Row>> {
        let due_now = format!("({DUE_DAY} <= ?1)");
        let when_now = format!("({WHEN_DAY} <= ?1)");
        let sql = format!(
            "{SELECT} WHERE {OPEN_TODO} AND ({due_now} OR {when_now})
             ORDER BY CASE WHEN {due_now} THEN 0 ELSE 1 END,
                      CASE WHEN {due_now} THEN due ELSE when_date END,
                      created IS NULL, created, path"
        );
        rows(&lock(&self.conn), &sql, params![date])
    }

    /// Everything under `path`, however deep, and how many of it are open to-dos.
    pub fn counts(&self, path: &str) -> Result<Counts> {
        let conn = lock(&self.conn);
        let (inside, open): (i64, i64) = conn.query_row(
            "WITH RECURSIVE sub(path, state) AS (
                 SELECT path, state FROM buds WHERE parent = ?1
                 UNION ALL
                 SELECT b.path, b.state FROM buds b JOIN sub ON b.parent = sub.path
             )
             SELECT count(*), coalesce(sum(state = 'open'), 0) FROM sub",
            params![path],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        Ok(Counts {
            inside: inside as usize,
            open_todos: open as usize,
        })
    }

    /// The open to-do to do next under the bud `under` (or in the whole vault): the soonest `due`,
    /// then the soonest `when`, then the oldest `created`. `date` is the day the pill is read on;
    /// an overdue to-do already sorts first, so the order does not depend on it.
    pub fn next_step(&self, under: Option<&str>, _date: &str) -> Result<Option<Row>> {
        let conn = lock(&self.conn);
        match under {
            Some(path) => next_under(&conn, path),
            None => Ok(rows(
                &conn,
                &format!("{SELECT} WHERE {OPEN_TODO} {BY_URGENCY} LIMIT 1"),
                [],
            )?
            .into_iter()
            .next()),
        }
    }

    /// The list of the day: the to-dos, open or done, whose `when` falls on it, and no other. An
    /// overdue to-do does not roll into it. Untimed first, then by time.
    pub fn day(&self, day: &Day) -> Result<Vec<Row>> {
        let sql = format!(
            "{SELECT} WHERE state IS NOT NULL AND place NOT IN {hidden}
               AND {on} ORDER BY {order}",
            hidden = hidden_places!(warehouse),
            on = on("when_date"),
            order = by_when(),
        );
        rows(&lock(&self.conn), &sql, day.params())
    }

    /// Left from: every open to-do whose `when` falls before the day, in any place, oldest
    /// first.
    pub fn left_from(&self, day: &Day) -> Result<Vec<Row>> {
        let sql = format!(
            "{SELECT} WHERE {OPEN_TODO} AND {before} ORDER BY {order}",
            before = before("when_date"),
            order = by_when(),
        );
        rows(&lock(&self.conn), &sql, (day.date.as_str(), day.start))
    }

    /// Due soon: every open to-do due no later than seven days after the day, the overdue ones
    /// included, soonest first.
    pub fn due_soon(&self, day: &Day) -> Result<Vec<Row>> {
        let sql = format!(
            "{SELECT} WHERE {OPEN_TODO} AND CASE WHEN {moment} THEN unixepoch(due) < ?3 + 7 * 86400
                 ELSE {DUE_DAY} <= date(?1, '+7 days') END
             ORDER BY {order}",
            moment = moment("due"),
            order = by_urgency(),
        );
        rows(&lock(&self.conn), &sql, day.params())
    }

    /// Each root area of Everything that has an open to-do under it, with the one to do next,
    /// areas oldest first. A finished thread at the root is the Archive, not an area.
    pub fn area_next_steps(&self) -> Result<Vec<AreaNext>> {
        let conn = lock(&self.conn);
        let ranked = format!(
            "{AREAS}, ranked(area, path, n) AS (
                 SELECT areas.area, path,
                        row_number() OVER (PARTITION BY areas.area ORDER BY {order})
                 FROM buds JOIN areas ON areas.bud = buds.path
                 WHERE {OPEN_TODO} AND areas.bud != areas.area
             )",
            order = by_urgency(),
        );
        let next: HashMap<String, Row> = rows(
            &conn,
            &format!("{ranked} {SELECT} WHERE path IN (SELECT path FROM ranked WHERE n = 1)"),
            [],
        )?
        .into_iter()
        .map(|row| (row.bud.path.clone(), row))
        .collect();
        let mut stmt = conn.prepare_cached(&format!(
            "{ranked} SELECT a.path, a.title, r.path FROM ranked r JOIN buds a ON a.path = r.area
             WHERE r.n = 1
             ORDER BY a.created IS NULL, a.created, a.title COLLATE NOCASE, a.path"
        ))?;
        let found = stmt.query_map([], |row| {
            Ok((row.get(0)?, row.get(1)?, row.get::<_, String>(2)?))
        })?;
        let mut out = Vec::new();
        for area in found {
            let (path, title, next_path) = area?;
            if let Some(next) = next.get(&next_path) {
                out.push(AreaNext {
                    path,
                    title,
                    next: next.clone(),
                });
            }
        }
        Ok(out)
    }

    /// Every open to-do that has to-dos inside, children or linked, with its area, its progress
    /// and its next to-do among them. Those whose `when` falls on the day come first and those a
    /// trigger stamped (`from: tpl/...`) last, then by urgency. The link index is read in one
    /// pass for every project.
    pub fn projects(&self, day: &Day) -> Result<Vec<Project>> {
        let conn = lock(&self.conn);
        // The pairs are worked out once and kept for the questions below, on this connection
        // alone.
        conn.execute_batch(
            "CREATE TEMP TABLE IF NOT EXISTS projects_inside(parent TEXT NOT NULL, path TEXT NOT NULL);
             DELETE FROM temp.projects_inside;",
        )?;
        conn.prepare_cached(&format!(
            "WITH {INSIDE} INSERT INTO temp.projects_inside SELECT parent, path FROM inside"
        ))?
        .execute([])?;
        let projects = rows(
            &conn,
            &format!(
                "{SELECT} WHERE {OPEN_TODO} AND path IN (SELECT parent FROM temp.projects_inside)
                 ORDER BY coalesce({on}, 0) DESC, coalesce(planted_from GLOB 'tpl/*', 0), {order}",
                on = on("when_date"),
                order = by_urgency(),
            ),
            day.params(),
        )?;
        let progress: HashMap<String, (i64, i64)> = {
            let mut stmt = conn.prepare_cached(
                "SELECT i.parent, coalesce(sum(b.state = 'done'), 0), count(*)
                 FROM temp.projects_inside i JOIN buds b ON b.path = i.path GROUP BY i.parent",
            )?;
            let found = stmt.query_map([], |row| Ok((row.get(0)?, (row.get(1)?, row.get(2)?))))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        let areas: HashMap<String, String> = {
            let mut stmt = conn.prepare_cached(&format!(
                "{AREAS} SELECT bud, area FROM areas
                 WHERE bud IN (SELECT parent FROM temp.projects_inside)"
            ))?;
            let found = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
            found.collect::<std::result::Result<_, _>>()?
        };
        // A linked to-do can be next in more than one project, so the pairs come apart from the
        // rows.
        let ranked = format!(
            "WITH ranked(holder, path, n) AS MATERIALIZED (
                 SELECT holder, path, row_number() OVER (PARTITION BY holder ORDER BY {order})
                 FROM (SELECT i.parent AS holder, b.path, b.title, b.due, b.when_date, b.created
                       FROM temp.projects_inside i JOIN buds b ON b.path = i.path WHERE b.state = 'open')
             )",
            order = by_urgency(),
        );
        let found: HashMap<String, Row> = rows(
            &conn,
            &format!("{ranked} {SELECT} WHERE path IN (SELECT path FROM ranked WHERE n = 1)"),
            [],
        )?
        .into_iter()
        .map(|row| (row.bud.path.clone(), row))
        .collect();
        let next: HashMap<String, String> = {
            let mut stmt = conn.prepare_cached(&format!(
                "{ranked} SELECT holder, path FROM ranked WHERE n = 1"
            ))?;
            let pairs = stmt.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
            pairs.collect::<std::result::Result<_, _>>()?
        };
        Ok(projects
            .into_iter()
            .map(|row| {
                let path = &row.bud.path;
                let (done, total) = progress.get(path).copied().unwrap_or_default();
                Project {
                    area: areas.get(path).cloned(),
                    done: done as usize,
                    total: total as usize,
                    next: next.get(path).and_then(|p| found.get(p)).cloned(),
                    row,
                }
            })
            .collect())
    }

    /// A lens that is a plain list: every open to-do, or every pinned bud. Trash is left out.
    pub fn lens(&self, lens: Lens) -> Result<Vec<Row>> {
        let sql = match lens {
            Lens::Todos => format!("{SELECT} WHERE {OPEN_TODO} {BY_URGENCY}"),
            Lens::Pinned => format!(
                "{SELECT} WHERE pinned = 1 AND place NOT IN {}
                 ORDER BY created IS NULL, created, title COLLATE NOCASE, path",
                hidden_places!(warehouse)
            ),
        };
        rows(&lock(&self.conn), &sql, [])
    }
}
