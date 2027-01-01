import Foundation

/// A rule made from a sentence. It is off, and the user reads it before anything happens.
public struct RuleDraft: Sendable, Equatable {
    public var rule: Rule
    /// Folders in the sentence that Usher could not find on this Mac.
    public var unknownFolders: [String]

    // MARK: The question

    /// Claude gets the sentence and what Usher can do. No file, no folder name.
    static let instructions = """
        You turn a sentence of a user into one rule for an app that sorts files in a folder. Fill in the form and nothing else.
        Use only the fields, comparisons and actions of the form, and only what the sentence asks for. Write names, tags and questions in the language of the sentence.

        name: a short name for the rule.
        match: all when every condition has to be true, any when one is enough.
        conditions, each with a field and a comparison that goes with it. Put the value in text, in number or in kind, and leave the others as "", 0 and "other":
        \(Condition.Field.allCases.map { "- \($0.rawValue) (\($0.comparisons.map(\.rawValue).joined(separator: ", "))): \($0.meaning)" }.joined(separator: "\n"))

        actions, in order:
        - move, copy: folder is the destination as the user wrote it, or "" when the sentence names none. text holds subfolders to make in it, or "".
        - rename: text is the new name without extension.
        - addTags: text holds the tags, with commas between them.
        - trash: always the last one. Leave text and folder "".
        In the text of move, copy and rename these are filled in per file: \(Pattern.tokens.map { "{\($0)}" }.joined(separator: ", ")). {year}, {month} and {day} are of the day the file was made. \
        {sender}, {document date} (as 2026-03-07) and {subject} are found in the document itself. Use them when the sentence asks for who sent it, its own date or what it is about.
        """

    static let form: String = {
        func one(of names: [String]) -> [String: Any] { ["type": "string", "enum": names] }
        func object(_ fields: [String: Any]) -> [String: Any] {
            ["type": "object", "properties": fields, "required": fields.keys.sorted(), "additionalProperties": false]
        }
        let text = ["type": "string"]
        let condition = object(["field": one(of: Condition.Field.allCases.map(\.rawValue)), "comparison": one(of: Condition.Comparison.allCases.map(\.rawValue)),
                                "text": text, "number": ["type": "number"], "kind": one(of: FileKind.allCases.map(\.rawValue))])
        let action = object(["kind": one(of: Action.Kind.allCases.map(\.rawValue)), "folder": text, "text": text])
        let rule = object(["name": text, "match": one(of: Rule.Match.allCases.map(\.rawValue)),
                           "conditions": ["type": "array", "items": condition], "actions": ["type": "array", "items": action]])
        return (try? JSONSerialization.data(withJSONObject: rule, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }()

    public static func ask(_ command: ClaudeCommand, for sentence: String, folders: FolderFinder) async throws(ClaudeTrouble) -> RuleDraft {
        try RuleDraft(from: try await command.ask(instructions: instructions, input: sentence, form: form), folders: folders)
    }

    // MARK: The answer

    /// Checks every field again: a rule with something in it that Usher does not know is refused as a whole.
    init(from data: Data, folders: FolderFinder) throws(ClaudeTrouble) {
        guard let filled = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], Self.has(filled, only: ["name", "match", "conditions", "actions"]),
              let name = filled["name"] as? String, let match = (filled["match"] as? String).flatMap(Rule.Match.init),
              let conditions = filled["conditions"] as? [[String: Any]], let actions = filled["actions"] as? [[String: Any]] else { throw .badAnswer }
        var unknown: [String] = []
        rule = Rule(name: String(Pattern.clean(name).prefix(80)), isOn: false, match: match)
        for item in conditions {
            guard Self.has(item, only: ["field", "comparison", "text", "number", "kind"]),
                  let field = (item["field"] as? String).flatMap(Condition.Field.init),
                  let comparison = (item["comparison"] as? String).flatMap(Condition.Comparison.init), field.comparisons.contains(comparison),
                  let text = item["text"] as? String, let number = item["number"] as? Double,
                  let kind = (item["kind"] as? String).flatMap(FileKind.init) else { throw .badAnswer }
            rule.conditions.append(Condition(field, comparison, text: text, number: number, kind: kind))
        }
        for item in actions {
            guard Self.has(item, only: ["kind", "folder", "text"]), let kind = (item["kind"] as? String).flatMap(Action.Kind.init),
                  let folder = item["folder"] as? String, let text = item["text"] as? String else { throw .badAnswer }
            var action = Action(kind, text: kind == .trash ? "" : text)
            if kind == .move || kind == .copy, !folder.trimmingCharacters(in: .whitespaces).isEmpty {
                // Only a folder that is there. Claude cannot make one up.
                if let path = folders.find(folder) { action.folder = path } else { unknown.append(folder) }
            }
            rule.actions.append(action)
        }
        unknownFolders = unknown
    }

    private static func has(_ item: [String: Any], only keys: Set<String>) -> Bool { keys.isSuperset(of: item.keys) }
}

extension Condition.Field {
    /// For Claude. The interface has its own words.
    fileprivate var meaning: String {
        switch self {
        case .name: "the file name without extension. Value in text"
        case .fileExtension: "one or more extensions with commas between them. Value in text"
        case .kind: "the sort of file. Value in kind"
        case .size: "the size in megabytes. Value in number"
        case .added: "days since the file came into the folder. Value in number"
        case .created: "days since the file was made. Value in number"
        case .modified: "days since the file was changed. Value in number"
        case .tags: "one Finder tag. Value in text"
        case .source: "the web address it was downloaded from. Value in text"
        case .contents: "the literal text inside the file. Value in text"
        case .claude: "a question about what the file is, for when the other fields cannot tell, like “an invoice”. Value in text, short, so that “is this true of the file?” fits"
        }
    }
}

/// Finds a folder by the name people give it.
public struct FolderFinder: Sendable {
    /// Folders Usher already works with.
    public var known: [String]
    public var home: URL

    public init(known: [String] = [], home: URL = .homeDirectory) {
        self.known = known
        self.home = home
    }

    /// "~/Documents/Invoices", "Documents/Invoices" or just "Invoices", when a known folder has that name.
    public func find(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\"“”‘’'"))
        if text == "~" || text.hasPrefix("~/") { return existing(home.appending(path: String(text.dropFirst(2)))) }
        if text.hasPrefix("/") { return existing(URL(fileURLWithPath: text)) }
        let parts = text.split(separator: "/").map(String.init)
        guard let first = parts.first, !parts.contains("..") else { return nil }
        let own = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"].map { home.appending(path: $0).path }
        let hits = Set((known + own).filter { path in
            [(path as NSString).lastPathComponent, FileManager.default.displayName(atPath: path)]
                .contains { $0.compare(first, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        })
        // Two folders with that name: the user has to choose.
        guard hits.count == 1, let start = hits.first else { return nil }
        return existing(parts.dropFirst().reduce(URL(fileURLWithPath: start)) { $0.appending(path: $1) })
    }

    private func existing(_ url: URL) -> String? {
        var isFolder: ObjCBool = false
        let path = url.standardizedFileURL.path
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue ? path : nil
    }
}
