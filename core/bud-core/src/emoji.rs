//! Whether a text is one emoji: what a bud's `emoji:` key may hold.
//!
//! One emoji is one grapheme a person picks from an emoji keyboard: a pictograph with its
//! presentation and skin tone marks, pictographs joined by zero-width joiners, a flag of two
//! regional indicators or of tag letters, or a keycap. Text around it, or a second emoji, is not.

const ZWJ: u32 = 0x200D;
const TEXT_STYLE: u32 = 0xFE0E;
const EMOJI_STYLE: u32 = 0xFE0F;
const KEYCAP: u32 = 0x20E3;
const BLACK_FLAG: u32 = 0x1F3F4;

fn is_regional(c: u32) -> bool {
    (0x1F1E6..=0x1F1FF).contains(&c)
}

fn is_skin_tone(c: u32) -> bool {
    (0x1F3FB..=0x1F3FF).contains(&c)
}

fn is_tag(c: u32) -> bool {
    (0xE0020..=0xE007E).contains(&c)
}

/// A pictograph an emoji starts with, or joins with after a zero-width joiner.
fn is_pictograph(c: u32) -> bool {
    matches!(
        c,
        0x00A9
            | 0x00AE
            | 0x203C
            | 0x2049
            | 0x2122
            | 0x2139
            | 0x2194..=0x2199
            | 0x21A9..=0x21AA
            | 0x231A..=0x231B
            | 0x2328
            | 0x23CF
            | 0x23E9..=0x23F3
            | 0x23F8..=0x23FA
            | 0x24C2
            | 0x25AA..=0x25AB
            | 0x25B6
            | 0x25C0
            | 0x25FB..=0x25FE
            | 0x2600..=0x27BF
            | 0x2934..=0x2935
            | 0x2B05..=0x2B07
            | 0x2B1B..=0x2B1C
            | 0x2B50
            | 0x2B55
            | 0x3030
            | 0x303D
            | 0x3297
            | 0x3299
            | 0x1F000..=0x1FAFF
    ) && !is_regional(c)
        && !is_skin_tone(c)
}

/// Whether `text` is exactly one emoji, with nothing before or after it.
pub fn is_emoji(text: &str) -> bool {
    let chars: Vec<u32> = text.chars().map(u32::from).collect();
    match chars.as_slice() {
        [] => false,
        // A flag: two regional indicators.
        [a, b] if is_regional(*a) && is_regional(*b) => true,
        // A keycap: a digit, `#` or `*`, perhaps the emoji style, then the keycap mark.
        [key, rest @ ..]
            if matches!(char::from_u32(*key), Some('0'..='9' | '#' | '*'))
                && (rest == [KEYCAP] || rest == [EMOJI_STYLE, KEYCAP]) =>
        {
            true
        }
        // A subdivision flag: the black flag, tag letters, then the cancel tag.
        [BLACK_FLAG, tags @ .., 0xE007F] if !tags.is_empty() => tags.iter().all(|c| is_tag(*c)),
        _ => joined(&chars),
    }
}

/// Pictographs, each with an optional style and skin tone, joined by zero-width joiners.
fn joined(chars: &[u32]) -> bool {
    let mut rest = chars;
    loop {
        let Some((first, after)) = rest.split_first() else {
            return false;
        };
        if !is_pictograph(*first) {
            return false;
        }
        rest = after;
        if let Some((mark, after)) = rest.split_first() {
            if *mark == EMOJI_STYLE || *mark == TEXT_STYLE || is_skin_tone(*mark) {
                rest = after;
            }
        }
        match rest.split_first() {
            None => return true,
            Some((&ZWJ, after)) => rest = after,
            Some(_) => return false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_emoji_of_every_shape_is_an_emoji() {
        for text in [
            "🚀",
            "🌱",
            "☀️",
            "✅",
            "❤",
            "👍🏽",
            "👩‍💻",
            "👨‍👩‍👧‍👦",
            "🏳️‍🌈",
            "🇧🇷",
            "#️⃣",
            "1⃣",
            "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}",
        ] {
            assert!(is_emoji(text), "{text} is one emoji");
        }
    }

    #[test]
    fn text_and_two_emoji_are_not() {
        for text in [
            "",
            "a",
            "1",
            "#",
            "🚀🚀",
            "🚀 ",
            " 🚀",
            "🚀a",
            "🇧",
            "🇧🇷🇧",
            "👩‍",
            "‍💻",
            "🏽",
            ":)",
        ] {
            assert!(!is_emoji(text), "{text:?} is not one emoji");
        }
    }
}
