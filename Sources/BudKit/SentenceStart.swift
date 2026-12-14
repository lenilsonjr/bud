import Foundation

extension String {
    /// The text with its first letter in lower case, to follow other words in a sentence; a
    /// first word in capitals, such as "IO", stays as it is.
    public var loweringFirst: String {
        guard let first, first.isUppercase else { return self }
        if dropFirst().first?.isUppercase == true { return self }
        return first.lowercased() + dropFirst()
    }
}
