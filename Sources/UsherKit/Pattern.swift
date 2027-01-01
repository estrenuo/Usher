import Foundation

/// Fills in names and subfolders like "{year}-{month}-{day} {name}".
/// The result is always a plain name inside the destination folder.
public enum Pattern {
    public static let tokens = ["name", "ext", "year", "month", "day"] + Detail.allCases.map(\.token)

    public static func unknownTokens(in pattern: String) -> [String] {
        pattern.matches(of: /\{([^{}]*)\}/).map { String($0.1) }.filter { !tokens.contains($0) }
    }

    /// What Claude has to find before this pattern can be filled in.
    static func details(in pattern: String) -> [Detail] {
        Detail.allCases.filter { pattern.contains("{\($0.token)}") }
    }

    /// The new file name, with the file's own extension. nil when nothing is left of it.
    public static func fileName(_ pattern: String, for facts: FileFacts) -> String? {
        let base = clean(fill(pattern, facts).replacing("/", with: "-"))
        guard !base.isEmpty else { return nil }
        return join(base, facts.fileExtension)
    }

    /// The subfolders, outermost first. Dots that would climb out are dropped.
    public static func subfolders(_ pattern: String, for facts: FileFacts) -> [String] {
        // Split first: a slash inside a file name never makes a folder.
        pattern.split(separator: "/").map { clean(fill(String($0), facts).replacing("/", with: "-")) }.filter { !$0.isEmpty }
    }

    /// Joins a name and an extension within the 255 bytes a file name may have.
    static func join(_ base: String, _ ext: String, number: Int? = nil) -> String {
        let tail = (number.map { " \($0)" } ?? "") + (ext.isEmpty ? "" : ".\(ext)")
        var base = base
        while base.utf8.count + tail.utf8.count > 255, !base.isEmpty { base.removeLast() }
        return base + tail
    }

    private static func fill(_ pattern: String, _ facts: FileFacts) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: facts.created)
        var values = [
            "name": facts.baseName,
            "ext": facts.fileExtension.lowercased(),
            "year": String(format: "%04d", parts.year ?? 0),
            "month": String(format: "%02d", parts.month ?? 0),
            "day": String(format: "%02d", parts.day ?? 0),
        ]
        for (detail, text) in facts.details { values[detail.token] = text }
        // One pass, so a file named "{year}.pdf" is not filled in a second time.
        return pattern.replacing(/\{([^{}]*)\}/) { match in values[String(match.1)] ?? "" }
    }

    /// No path separators, no control characters, no hidden names.
    static func clean(_ text: String) -> String {
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.map {
            $0 == ":" ? "-" : CharacterSet.controlCharacters.contains($0) ? " " : $0
        }))
        let trimmed = plain.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.drop { $0 == "." }).trimmingCharacters(in: .whitespaces)
    }
}
