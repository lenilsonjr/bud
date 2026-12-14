import Foundation

/// A vault's refusal as the person reads it: why, in a few plain words, and whether the vault no
/// longer knows the path it was asked about, so the store can look for the bud again.
public protocol VaultFailure: Error {
    var reason: String { get }
    var unknownPath: Bool { get }
}

extension VaultError: VaultFailure {
    public var reason: String {
        switch self {
        case .notFound: return "it is no longer where Bud last saw it"
        case .refused(let why): return why
        }
    }

    public var unknownPath: Bool {
        if case .notFound = self { return true }
        return false
    }
}

/// What the toast says when the vault refuses a write: the action, then the reason.
public enum WriteRefusal {
    /// "Couldn't trash Test: a file with that name is already in the trash." `action` is the
    /// write's own name, a verb and what it acts on.
    public static func message(_ action: String, _ error: Error) -> String {
        var why = (error as? VaultFailure)?.reason.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if why.isEmpty { why = "the vault refused it" }
        while let last = why.last, ".!".contains(last) { why.removeLast() }
        return "Couldn't \(action): \(lowered(why))."
    }

    /// Whether the error says the vault does not know the path it was given.
    public static func unknownPath(_ error: Error) -> Bool {
        (error as? VaultFailure)?.unknownPath ?? false
    }

    /// A sentence's first letter in lower case, to follow a colon; a word in capitals stays.
    private static func lowered(_ text: String) -> String {
        let letters = Array(text)
        guard let first = letters.first, first.isUppercase else { return text }
        if letters.count > 1, letters[1].isUppercase { return text }
        return first.lowercased() + String(letters.dropFirst())
    }
}
