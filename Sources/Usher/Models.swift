import Foundation
import SwiftData
import UsherKit

/// A folder Usher keeps an eye on, with its rules in order.
@Model
final class WatchedFolder {
    var uid: UUID = UUID()
    var path: String = ""
    var includesSubfolders: Bool = false
    var isActive: Bool = true
    var order: Int = 0
    var claudeAccessName: String = ClaudeAccess.metadata.rawValue
    /// The rules as JSON: they are always read and written together, in order.
    var rulesData: Data = Data()

    init(path: String, order: Int) {
        self.path = path
        self.order = order
    }

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var name: String { FileManager.default.displayName(atPath: path) }

    var rules: [Rule] {
        get { (try? JSONDecoder().decode([Rule].self, from: rulesData)) ?? [] }
        set { if let data = try? JSONEncoder().encode(newValue) { rulesData = data } }
    }

    /// What Claude may see of the files in this folder.
    var claudeAccess: ClaudeAccess {
        get { ClaudeAccess(rawValue: claudeAccessName) ?? .nothing }
        set { claudeAccessName = newValue.rawValue }
    }

    var plan: FolderPlan { FolderPlan(id: uid, url: url, includesSubfolders: includesSubfolders, rules: rules, claudeAccess: claudeAccess) }
}

/// One rule applied to one file.
@Model
final class ActivityEntry {
    enum Status: String {
        case done, failed, undone
        /// The user unchecked this file in a preview. Kept so the rule skips it, not shown.
        case leftAlone
    }

    var uid: UUID = UUID()
    var date: Date = Date.now
    var folderID: UUID = UUID()
    var ruleID: UUID = UUID()
    var ruleName: String = ""
    var fileID: String = ""
    var fromPath: String = ""
    var toPath: String = ""
    var statusName: String = Status.done.rawValue
    var stepsData: Data = Data()
    var problemData: Data?

    init(folderID: UUID, ruleID: UUID, ruleName: String, fileID: String, from: String, to: String, status: Status) {
        self.folderID = folderID
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.fileID = fileID
        fromPath = from
        toPath = to
        statusName = status.rawValue
    }

    var status: Status {
        get { Status(rawValue: statusName) ?? .done }
        set { statusName = newValue.rawValue }
    }

    var steps: [Step] {
        get { (try? JSONDecoder().decode([Step].self, from: stepsData)) ?? [] }
        set { stepsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var problem: Problem? {
        get { problemData.flatMap { try? JSONDecoder().decode(Problem.self, from: $0) } }
        set { problemData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var fileName: String { URL(fileURLWithPath: fromPath).lastPathComponent }
    var canUndo: Bool { status != .undone && !steps.isEmpty }
}

/// A file a rule asked Claude about: waiting for an answer, waiting for the user, or known.
@Model
final class ClaudeItem {
    enum State: String {
        case waiting, review
        /// Answered and dealt with. Kept so Claude is not asked the same thing twice.
        case known
    }

    var uid: UUID = UUID()
    var date: Date = Date.now
    var folderID: UUID = UUID()
    var ruleID: UUID = UUID()
    var ruleName: String = ""
    var fileID: String = ""
    var path: String = ""
    /// The file as it was when Claude looked at it.
    var size: Int64 = 0
    var modified: Date = Date.distantPast
    var accessName: String = ClaudeAccess.nothing.rawValue
    var stateName: String = State.waiting.rawValue
    var needData: Data = Data()
    var answerData: Data?
    var isFromUser: Bool = false
    var attempts: Int = 0

    init(folderID: UUID, ruleID: UUID, ruleName: String, fileID: String) {
        self.folderID = folderID
        self.ruleID = ruleID
        self.ruleName = ruleName
        self.fileID = fileID
    }

    var state: State {
        get { State(rawValue: stateName) ?? .known }
        set { stateName = newValue.rawValue }
    }

    var need: ClaudeNeed {
        get { (try? JSONDecoder().decode(ClaudeNeed.self, from: needData)) ?? ClaudeNeed() }
        set { needData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var answer: ClaudeAnswer? {
        get { answerData.flatMap { try? JSONDecoder().decode(ClaudeAnswer.self, from: $0) } }
        set { answerData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var known: KnownAnswer? {
        get {
            answer.map { KnownAnswer(size: size, modified: modified, access: ClaudeAccess(rawValue: accessName) ?? .nothing, answer: $0, isFromUser: isFromUser) }
        }
        set {
            answer = newValue?.answer
            guard let newValue else { return }
            size = newValue.size
            modified = newValue.modified
            accessName = newValue.access.rawValue
            isFromUser = newValue.isFromUser
        }
    }

    var fileName: String { URL(fileURLWithPath: path).lastPathComponent }
}
