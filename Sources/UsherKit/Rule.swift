import Foundation

/// One rule of a watched folder: which files it is for, and what happens to them.
public struct Rule: Codable, Sendable, Identifiable, Hashable {
    public enum Match: String, Codable, Sendable, CaseIterable { case all, any }

    public var id: UUID
    public var name: String
    public var isOn: Bool
    public var match: Match
    public var conditions: [Condition]
    public var actions: [Action]
    /// Off: the first matching rule wins. On: later rules get the file too.
    public var keepsMatching: Bool
    /// By itself, the rule handles only files added to the folder from this moment on.
    public var activeSince: Date

    public init(id: UUID = UUID(), name: String = "", isOn: Bool = false, match: Match = .all,
                conditions: [Condition] = [], actions: [Action] = [],
                keepsMatching: Bool = false, activeSince: Date = .distantPast) {
        self.id = id
        self.name = name
        self.isOn = isOn
        self.match = match
        self.conditions = conditions
        self.actions = actions
        self.keepsMatching = keepsMatching
        self.activeSince = activeSince
    }

    /// True or false, or nil when a fact that decides it cannot be read right now.
    public func matches(_ facts: FileFacts, now: Date) -> Bool? {
        guard !conditions.isEmpty else { return false }
        // The text of a file is slow to read, so those conditions come last.
        let ordered = conditions.filter { $0.field != .contents } + conditions.filter { $0.field == .contents }
        let decisive = match == .any
        var unknown = false
        for condition in ordered {
            switch condition.holds(for: facts, now: now) {
            case decisive?: return decisive
            case nil: unknown = true
            default: break
            }
        }
        return unknown ? nil : !decisive
    }
}

public struct Condition: Codable, Sendable, Identifiable, Hashable {
    public enum Field: String, Codable, Sendable, CaseIterable {
        case name, fileExtension, kind, size, added, created, modified, tags, source, contents

        public var comparisons: [Comparison] {
            switch self {
            case .name, .source, .contents: [.contains, .doesNotContain, .beginsWith, .endsWith, .equals]
            case .tags: [.contains, .doesNotContain]
            case .fileExtension, .kind: [.equals, .doesNotEqual]
            case .size: [.largerThan, .smallerThan]
            case .added, .created, .modified: [.olderThan, .newerThan]
            }
        }

        /// The comparison value is a number: megabytes for a size, days for a date.
        public var usesNumber: Bool {
            switch self {
            case .size, .added, .created, .modified: true
            default: false
            }
        }
    }

    public enum Comparison: String, Codable, Sendable, CaseIterable {
        case contains, doesNotContain, beginsWith, endsWith, equals, doesNotEqual
        case largerThan, smallerThan, olderThan, newerThan
    }

    public var id: UUID
    public var field: Field { didSet { if !field.comparisons.contains(comparison) { comparison = field.comparisons[0] } } }
    public var comparison: Comparison
    public var text: String
    public var number: Double
    public var kind: FileKind

    public init(id: UUID = UUID(), _ field: Field = .name, _ comparison: Comparison? = nil,
                text: String = "", number: Double = 30, kind: FileKind = .pdf) {
        self.id = id
        self.field = field
        self.comparison = comparison ?? field.comparisons[0]
        self.text = text
        self.number = number
        self.kind = kind
    }

    func holds(for facts: FileFacts, now: Date) -> Bool? {
        switch field {
        case .name: compare(facts.baseName)
        case .contents: facts.contents().map(compare)
        case .source:
            comparison == .doesNotContain
                ? facts.sources.allSatisfy(compare)
                : facts.sources.contains(where: compare)
        case .tags:
            facts.tags.contains { $0.localizedCaseInsensitiveCompare(trimmed) == .orderedSame } == (comparison == .contains)
        case .fileExtension:
            extensions.contains(facts.fileExtension.lowercased()) == (comparison == .equals)
        case .kind: (facts.kind == kind) == (comparison == .equals)
        case .size:
            comparison == .largerThan ? Double(facts.size) > number * 1_000_000 : Double(facts.size) < number * 1_000_000
        case .added: compare(facts.added, now)
        case .created: compare(facts.created, now)
        case .modified: compare(facts.modified, now)
        }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// "jpg, .PNG" means either one.
    private var extensions: [String] {
        text.split(whereSeparator: { ", ;".contains($0) })
            .map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
    }

    private func compare(_ value: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let found = value.range(of: trimmed, options: options)
        return switch comparison {
        case .contains: found != nil
        case .doesNotContain: found == nil
        case .beginsWith: value.range(of: trimmed, options: options.union(.anchored)) != nil
        case .endsWith: value.range(of: trimmed, options: options.union([.anchored, .backwards])) != nil
        default: value.compare(trimmed, options: options) == .orderedSame
        }
    }

    private func compare(_ date: Date, _ now: Date) -> Bool {
        let limit = now.addingTimeInterval(-number * 86_400)
        return comparison == .olderThan ? date < limit : date >= limit
    }
}

public struct Action: Codable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case move, copy, rename, addTags, trash }

    public var id: UUID
    public var kind: Kind
    /// Move and copy: the destination folder, which must exist.
    public var folder: String
    /// Move and copy: subfolders to make, like "{year}/{month}". Rename: the new
    /// name without extension. Tags: names separated by commas.
    public var text: String

    public init(id: UUID = UUID(), _ kind: Kind = .move, folder: String = "", text: String = "") {
        self.id = id
        self.kind = kind
        self.folder = folder
        self.text = text
    }

    public var tagNames: [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

/// Why a rule cannot be saved yet.
public enum RuleIssue: Hashable, Sendable {
    case noName, noConditions, noActions, emptyValue, badNumber, noFolder, emptyPattern
    case unknownToken(String), afterTrash
}

extension Rule {
    /// The rule after an edit. When it now does something else it counts as a new
    /// rule, so files the old version had can be handled again.
    public func replacing(_ old: Rule) -> Rule {
        var new = self
        if match != old.match || conditions != old.conditions || actions != old.actions { new.id = UUID() }
        return new
    }

    public var issues: [RuleIssue] {
        var found: [RuleIssue] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { found.append(.noName) }
        if conditions.isEmpty { found.append(.noConditions) }
        for condition in conditions {
            if condition.field.usesNumber {
                if !(condition.number > 0 && condition.number.isFinite) { found.append(.badNumber) }
            } else if condition.field != .kind, condition.text.trimmingCharacters(in: CharacterSet(charactersIn: " .,;\n\t")).isEmpty {
                found.append(.emptyValue)
            }
        }
        if actions.isEmpty { found.append(.noActions) }
        for action in actions {
            switch action.kind {
            case .move, .copy:
                if action.folder.isEmpty { found.append(.noFolder) }
                found += Pattern.unknownTokens(in: action.text).map { .unknownToken($0) }
            case .rename:
                if action.text.trimmingCharacters(in: .whitespaces).isEmpty { found.append(.emptyPattern) }
                found += Pattern.unknownTokens(in: action.text).map { .unknownToken($0) }
            case .addTags:
                if action.tagNames.isEmpty { found.append(.emptyValue) }
            case .trash: break
            }
        }
        if let trash = actions.firstIndex(where: { $0.kind == .trash }), trash != actions.count - 1 {
            found.append(.afterTrash)
        }
        var seen = Set<RuleIssue>()
        return found.filter { seen.insert($0).inserted }
    }
}
