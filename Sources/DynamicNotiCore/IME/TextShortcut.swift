import Foundation

/// A user-defined abbreviation that expands while typing Vietnamese ("ko" → "không").
public struct TextShortcut: Sendable, Equatable, Codable, Identifiable {
    public var id: UUID
    public var abbreviation: String
    public var expansion: String

    public init(id: UUID = UUID(), abbreviation: String, expansion: String) {
        self.id = id
        self.abbreviation = abbreviation
        self.expansion = expansion
    }

    public static let starterSet: [TextShortcut] = [
        TextShortcut(abbreviation: "ko", expansion: "không"),
        TextShortcut(abbreviation: "dc", expansion: "được"),
        TextShortcut(abbreviation: "đc", expansion: "được"),
        TextShortcut(abbreviation: "ntn", expansion: "như thế nào")
    ]

    private var normalizedAbbreviation: String {
        abbreviation.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }

    private var normalizedExpansion: String {
        expansion.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    /// Only whole words made of letters can be recognised while typing.
    public var isValid: Bool {
        let key = normalizedAbbreviation
        return !key.isEmpty && key.allSatisfy(\.isLetter) && !normalizedExpansion.isEmpty
    }

    /// Lookup table for the typing engine. Incomplete rows are skipped; the first of two duplicates wins.
    public static func table(from shortcuts: [TextShortcut]) -> [String: String] {
        Dictionary(
            shortcuts.filter(\.isValid).map { ($0.normalizedAbbreviation, $0.normalizedExpansion) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Follows the capitalisation of what was typed: "Ko" → "Không", "KO" → "KHÔNG".
    static func matchCase(of typed: String, in expansion: String) -> String {
        let letters = typed.filter(\.isLetter)
        guard let first = letters.first, first.isUppercase else { return expansion }
        if letters.count > 1, letters.allSatisfy(\.isUppercase) { return expansion.uppercased() }
        return expansion.prefix(1).uppercased() + expansion.dropFirst()
    }
}
