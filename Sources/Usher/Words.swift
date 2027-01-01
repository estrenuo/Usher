import Foundation
import UsherKit

// Every word the interface uses for the parts of a rule. English is the key;
// Dutch is in Localization/nl.lproj.

nonisolated extension Condition.Field {
    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .fileExtension: String(localized: "Extension")
        case .kind: String(localized: "Kind")
        case .size: String(localized: "Size")
        case .added: String(localized: "Date added")
        case .created: String(localized: "Date created")
        case .modified: String(localized: "Date modified")
        case .tags: String(localized: "Tags")
        case .source: String(localized: "Downloaded from")
        case .contents: String(localized: "Text inside")
        case .claude: "Claude"
        }
    }
}

nonisolated extension Condition.Comparison {
    var title: String {
        switch self {
        case .contains: String(localized: "contains")
        case .doesNotContain: String(localized: "does not contain")
        case .beginsWith: String(localized: "begins with")
        case .endsWith: String(localized: "ends with")
        case .equals: String(localized: "is")
        case .doesNotEqual: String(localized: "is not")
        case .largerThan: String(localized: "is larger than")
        case .smallerThan: String(localized: "is smaller than")
        case .olderThan: String(localized: "is more than")
        case .newerThan: String(localized: "is less than")
        case .saysYes: String(localized: "says yes to")
        case .saysNo: String(localized: "says no to")
        }
    }
}

nonisolated extension FileKind {
    var title: String {
        switch self {
        case .pdf: String(localized: "PDF")
        case .image: String(localized: "Image")
        case .document: String(localized: "Document")
        case .spreadsheet: String(localized: "Spreadsheet")
        case .presentation: String(localized: "Presentation")
        case .archive: String(localized: "Archive")
        case .installer: String(localized: "Installer")
        case .audio: String(localized: "Audio")
        case .video: String(localized: "Video")
        case .other: String(localized: "Other")
        }
    }
}

nonisolated extension Condition {
    /// "Name contains “invoice”"
    var sentence: String {
        let start = "\(field.title) \(comparison.title)"
        let amount = number.formatted(.number.precision(.fractionLength(0...2)))
        return switch field {
        case .kind: "\(start) \(kind.title)"
        case .size: "\(start) \(amount) MB"
        case .added, .created, .modified: "\(start) \(amount) \(String(localized: "days ago"))"
        default: "\(start) “\(text)”"
        }
    }
}

nonisolated extension Rule.Match {
    var title: String {
        switch self {
        case .all: String(localized: "All of these are true")
        case .any: String(localized: "Any of these is true")
        }
    }
}

nonisolated extension Action.Kind {
    var title: String {
        switch self {
        case .move: String(localized: "Move to folder")
        case .copy: String(localized: "Copy to folder")
        case .rename: String(localized: "Rename")
        case .addTags: String(localized: "Add tags")
        case .trash: String(localized: "Move to Trash")
        }
    }

    var symbol: String {
        switch self {
        case .move: "folder"
        case .copy: "plus.square.on.square"
        case .rename: "pencil"
        case .addTags: "tag"
        case .trash: "trash"
        }
    }
}

nonisolated extension Action {
    var sentence: String {
        switch kind {
        case .move: String(localized: "Move to \(place)")
        case .copy: String(localized: "Copy to \(place)")
        case .rename: String(localized: "Rename to “\(text)”")
        case .addTags: String(localized: "Add tags: \(tagNames.joined(separator: ", "))")
        case .trash: kind.title
        }
    }

    private var place: String {
        folder.shortPath + (text.isEmpty ? "" : "/" + text)
    }
}

nonisolated extension ClaudeAccess {
    var title: String {
        switch self {
        case .nothing: String(localized: "Nothing")
        case .metadata: String(localized: "Name and details")
        case .contents: String(localized: "Text inside too")
        }
    }

    var explanation: String {
        switch self {
        case .nothing: String(localized: "Rules in this folder cannot ask Claude about a file.")
        case .metadata: String(localized: "Only when a rule asks: name, kind, size, dates, tags and the site it came from.")
        case .contents: String(localized: "Only when a rule asks: name, details and the first 8,000 characters of the text.")
        }
    }
}

nonisolated extension ClaudeTrouble {
    var text: String {
        switch self {
        case .notReady(let state): String(localized: "Claude is not ready: \(state.title). See Settings > Claude.")
        case .limitReached: String(localized: "Your Claude plan has reached its limit for now.")
        case .offline: String(localized: "Claude cannot be reached right now.")
        case .badAnswer: String(localized: "Claude gave no usable answer.")
        }
    }
}

nonisolated extension ClaudeGate.Reason {
    var text: String {
        switch self {
        case .maximum: String(localized: "The daily maximum is reached. The other files wait until tomorrow.")
        case .trouble(let trouble): trouble.text
        }
    }
}

nonisolated extension RuleIssue {
    var text: String {
        switch self {
        case .noName: String(localized: "Give the rule a name.")
        case .noConditions: String(localized: "Add at least one condition.")
        case .noActions: String(localized: "Add at least one action.")
        case .emptyValue: String(localized: "Fill in every value.")
        case .badNumber: String(localized: "Use a number above zero.")
        case .noFolder: String(localized: "Choose a destination folder.")
        case .emptyPattern: String(localized: "Fill in the new name.")
        case .unknownToken(let token): String(localized: "{\(token)} is not something Usher can fill in.")
        case .afterTrash: String(localized: "Nothing can come after Move to Trash.")
        }
    }
}

nonisolated extension Problem {
    var text: String {
        switch self {
        case .folderMissing(let path): String(localized: "The folder \(path.shortPath) is not there. Connect the disk or choose another folder.")
        case .fileMissing: String(localized: "The file is no longer where Usher left it. If a later rule moved it, undo that first.")
        case .noAccess(let path): String(localized: "Usher may not use \(path.shortPath). Allow it in System Settings > Privacy & Security > Files & Folders.")
        case .changedSince: String(localized: "Another file is in its place now, so Usher leaves it alone.")
        case .noName: String(localized: "The new name would be empty.")
        case .other(let text): text
        }
    }
}

nonisolated extension Step {
    var sentence: String {
        switch self {
        case .moved(let from, let to, _):
            let a = URL(fileURLWithPath: from), b = URL(fileURLWithPath: to)
            return a.deletingLastPathComponent().path == b.deletingLastPathComponent().path
                ? String(localized: "Renamed to \(b.lastPathComponent)")
                : String(localized: "Moved to \(to.shortPath)")
        case .copied(let to, _, _): return String(localized: "Copied to \(to.shortPath)")
        case .tagged(let added, _): return String(localized: "Tagged \(added.joined(separator: ", "))")
        case .trashed: return String(localized: "Moved to the Trash")
        }
    }

    var symbol: String {
        switch self {
        case .moved(let from, let to, _):
            (from as NSString).deletingLastPathComponent == (to as NSString).deletingLastPathComponent ? "pencil" : "folder"
        case .copied: "plus.square.on.square"
        case .tagged: "tag"
        case .trashed: "trash"
        }
    }
}

extension ActivityEntry {
    var summary: String {
        if status == .undone { return String(localized: "Undone") }
        if let problem { return problem.text }
        return steps.isEmpty ? String(localized: "Nothing to change") : steps.map(\.sentence).joined(separator: ", ")
    }

    var symbol: String {
        switch status {
        case .undone: "arrow.uturn.backward"
        case .failed: "exclamationmark.triangle"
        default: steps.last?.symbol ?? "checkmark"
        }
    }
}

nonisolated extension String {
    /// The path with ~ for the home folder.
    var shortPath: String { (self as NSString).abbreviatingWithTildeInPath }
}
