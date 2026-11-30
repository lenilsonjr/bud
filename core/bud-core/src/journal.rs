//! The journal: one Markdown file per date in `Journal/` at the vault root, a line for each
//! thing written that day with the time it was written, as in `- 09:10 Slept well.`
//!
//! A day's file is a list any Markdown editor shows as one; lines that are not journal lines,
//! such as a heading written by hand, stay where they are. The day files sync like any bud and
//! are indexed in the journal place, which no listing of buds shows. Anything else in `Journal/`
//! is an ordinary bud.

use crate::{edit, index_found, lock, scan, Error, Result, Vault};
use std::path::Path;

/// The reserved place at the vault root that holds the journal.
pub const JOURNAL: &str = "Journal";

/// One line of a day's journal: the local time it was written, `HH:MM`, and its text.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JournalLine {
    pub time: String,
    pub text: String,
}

impl JournalLine {
    /// The line as the file has it.
    fn written(&self) -> String {
        format!("- {} {}", self.time, self.text)
    }

    /// A journal line in the file, or none for any other line.
    fn read(line: &str) -> Option<JournalLine> {
        let rest = line.strip_prefix("- ")?;
        let time = rest.get(..5)?;
        let text = rest.get(5..)?.strip_prefix(' ')?.trim();
        (is_time(time) && !text.is_empty()).then(|| JournalLine {
            time: time.to_string(),
            text: text.to_string(),
        })
    }
}

/// `2026-11-30`.
pub(crate) fn is_date(date: &str) -> bool {
    let b = date.as_bytes();
    b.len() == 10
        && b.iter().enumerate().all(|(i, c)| {
            if i == 4 || i == 7 {
                *c == b'-'
            } else {
                c.is_ascii_digit()
            }
        })
}

/// `09:10`, a time of day.
fn is_time(time: &str) -> bool {
    let b = time.as_bytes();
    b.len() == 5
        && b[2] == b':'
        && [b[0], b[1], b[3], b[4]].iter().all(u8::is_ascii_digit)
        && time[..2] < *"24"
        && time[3..] < *"60"
}

/// The path of a day's file, relative to the vault root.
fn day_path(date: &str) -> Result<String> {
    if !is_date(date) {
        return Err(Error::Invalid(format!("not a date: {date}")));
    }
    Ok(format!("{JOURNAL}/{date}.md"))
}

impl Vault {
    /// The lines of the day `date` (`2026-11-30`), earliest first; lines written at the same
    /// minute keep the order of the file. A day with no file has none.
    pub fn journal(&self, date: &str) -> Result<Vec<JournalLine>> {
        let path = day_path(date)?;
        let text = match std::fs::read_to_string(self.root.join(&path)) {
            Ok(text) => text,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
            Err(err) => return Err(err.into()),
        };
        let mut lines: Vec<JournalLine> = text.lines().filter_map(JournalLine::read).collect();
        lines.sort_by(|a, b| a.time.cmp(&b.time));
        Ok(lines)
    }

    /// Write `text` into the day `date` at `time` (`09:10`, local), after the lines written at
    /// or before that minute. Line breaks in the text become spaces. Returns the line.
    pub fn add_journal_line(&mut self, date: &str, time: &str, text: &str) -> Result<JournalLine> {
        let path = day_path(date)?;
        if !is_time(time) {
            return Err(Error::Invalid(format!("not a time: {time}")));
        }
        let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
        if text.is_empty() {
            return Err(Error::Invalid("an empty journal line".to_string()));
        }
        let line = JournalLine {
            time: time.to_string(),
            text,
        };
        let old = match std::fs::read_to_string(self.root.join(&path)) {
            Ok(text) => text,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => String::new(),
            Err(err) => return Err(err.into()),
        };
        let mut lines: Vec<&str> = old.lines().collect();
        let parsed: Vec<Option<JournalLine>> = lines.iter().map(|l| JournalLine::read(l)).collect();
        let at = parsed
            .iter()
            .rposition(|l| l.as_ref().is_some_and(|l| l.time <= line.time))
            .map(|i| i + 1)
            .or_else(|| parsed.iter().position(Option::is_some))
            .unwrap_or(lines.len());
        let written = line.written();
        lines.insert(at, &written);
        self.write_day(&path, &lines)?;
        Ok(line)
    }

    /// Take the first line of the day `date` that is `line` out of its file. Returns whether
    /// there was one.
    pub fn remove_journal_line(&mut self, date: &str, line: &JournalLine) -> Result<bool> {
        let path = day_path(date)?;
        let old = match std::fs::read_to_string(self.root.join(&path)) {
            Ok(text) => text,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(false),
            Err(err) => return Err(err.into()),
        };
        let mut lines: Vec<&str> = old.lines().collect();
        let Some(at) = lines
            .iter()
            .position(|l| JournalLine::read(l).as_ref() == Some(line))
        else {
            return Ok(false);
        };
        lines.remove(at);
        self.write_day(&path, &lines)?;
        Ok(true)
    }

    /// Write a day's file and let its row follow, so the next sync takes the change.
    pub(crate) fn write_day(&mut self, path: &str, lines: &[&str]) -> Result<()> {
        let absolute = self.root.join(path);
        std::fs::create_dir_all(self.root.join(JOURNAL))?;
        let mut text = lines.join("\n");
        if !text.is_empty() {
            text.push('\n');
        }
        edit::write_atomic(&absolute, &text)?;
        let found = scan::probe(&self.root, Path::new(path))
            .ok_or_else(|| Error::NoSuchBud(path.to_string()))?;
        lock(&self.written).insert(path.to_string(), edit::mtime_of(&absolute));
        index_found(&lock(&self.conn), &found)
    }
}
