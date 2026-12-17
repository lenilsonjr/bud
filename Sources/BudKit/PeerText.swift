import Foundation

/// The words and numbers the pairing frames show, kept pure so they test on their own.
public enum PeerText {
    /// How many characters a ticket with no addresses has, as the core encodes it.
    public static let ticketLength = 136
    /// How much shorter than that a typed ticket may be and still look like one. There is no
    /// upper bound: a custom relay or direct addresses make a ticket longer.
    public static let ticketTolerance = 6

    /// Characters that chat and mail apps slip into copied text and that no one sees: zero width
    /// space, non-joiner and joiner, word joiner, and the byte order mark.
    private static let invisible: Set<Unicode.Scalar> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"]

    /// The text without spaces, line breaks or invisible characters, in the case it was typed.
    private static func stripped(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { !$0.properties.isWhitespace && !invisible.contains($0) })
        return String(scalars)
    }

    /// A ticket or join request as the core reads it: no spaces, line breaks or invisible
    /// characters, in lower case.
    public static func squeezed(_ text: String) -> String {
        stripped(text).lowercased()
    }

    /// Ticket text in groups of five with spaces.
    public static func grouped(_ text: String) -> String {
        let characters = Array(stripped(text))
        return stride(from: 0, to: characters.count, by: 5)
            .map { String(characters[$0..<min($0 + 5, characters.count)]) }
            .joined(separator: " ")
    }

    /// "37 of 136": the characters typed so far against the length of a ticket.
    public static func typedCount(_ text: String) -> String {
        "\(stripped(text).count) of \(ticketLength)"
    }

    /// Whether the text starts like a ticket, is long enough to be one and is all base32 after
    /// the start.
    public static func looksLikeTicket(_ text: String) -> Bool {
        let typed = squeezed(text)
        return typed.hasPrefix(ticketPrefix) && typed.count >= ticketLength - ticketTolerance
            && typed.dropFirst(ticketPrefix.count).allSatisfy(isBase32)
    }

    /// A ticket's code starts with this.
    public static let ticketPrefix = "bud1"

    /// A letter or digit of the lower case base32 alphabet: a to z and 2 to 7.
    private static func isBase32(_ character: Character) -> Bool {
        ("a"..."z").contains(character) || ("2"..."7").contains(character)
    }

    /// A join request's code starts with this; it is longer than a ticket and its length varies
    /// with the addresses it carries.
    public static let requestPrefix = "budr1"
    public static let requestMinimumLength = 120

    /// Whether the text starts like a join request and is long enough to be one.
    public static func looksLikeRequest(_ text: String) -> Bool {
        let typed = squeezed(text)
        return typed.hasPrefix(requestPrefix) && typed.count >= requestMinimumLength
            && typed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// "seen just now", "seen 4 minutes ago", "seen 2 hours ago".
    public static func seen(_ date: Date?, now: Date) -> String {
        guard let date else { return "not seen yet" }
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "seen just now" }
        if seconds < 3600 { return "seen " + ago(seconds / 60, "minute") }
        if seconds < 86400 { return "seen " + ago(seconds / 3600, "hour") }
        return "seen " + ago(seconds / 86400, "day")
    }

    private static func ago(_ count: Int, _ unit: String) -> String {
        "\(count) \(unit)\(count == 1 ? "" : "s") ago"
    }

    /// The time left on a ticket as "9:58"; it never goes below "0:00".
    public static func countdown(until expiresAt: Date, now: Date) -> String {
        let left = max(0, Int(expiresAt.timeIntervalSince(now).rounded(.up)))
        return "\(left / 60):" + (left % 60 < 10 ? "0" : "") + "\(left % 60)"
    }

    /// "k7f3…q2m9": the first four characters, an ellipsis and the last four.
    public static func shortID(_ id: String) -> String {
        guard id.count > 9 else { return id }
        return "\(id.prefix(4))…\(id.suffix(4))"
    }
}
