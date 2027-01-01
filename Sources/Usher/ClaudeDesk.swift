import Foundation
import SwiftData
import UsherKit

/// Everything between Usher and the user's own `claude` command: whether it is
/// ready, which files wait for it, and what it said. It never touches a file.
/// With an answer it asks for a round over the folder, and that round acts.
@Observable
final class ClaudeDesk {
    /// nil until it has been looked at.
    private(set) var state: ClaudeState?
    private(set) var isChecking = false
    /// The file Claude looks at now.
    private(set) var busy: UUID?
    private(set) var gate: ClaudeGate { didSet { keepGate() } }

    /// A test store never gets the real command: tests and snapshots cost no quota.
    @ObservationIgnored var command = Store.isOverridden ? ClaudeCommand(executable: nil) : .installed()
    @ObservationIgnored var isPaused: () -> Bool = { false }
    /// There is an answer about a file in this folder.
    @ObservationIgnored var onAnswer: (UUID) -> Void = { _ in }
    /// For the rounds: what is known about every file.
    @ObservationIgnored private(set) var answers: Answers = [:]

    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var isPretending = false
    /// Files whose text could not be read, and when to try again.
    @ObservationIgnored private var notBefore: [UUID: Date] = [:]
    private var context: ModelContext { container.mainContext }

    init(container: ModelContainer) {
        self.container = container
        let saved = UserDefaults.standard
        gate = Store.isOverridden ? ClaudeGate() : ClaudeGate(
            maximum: saved.object(forKey: "claude.maximum") as? Int ?? ClaudeGate.usualMaximum,
            day: saved.object(forKey: "claude.day") as? Date ?? .distantPast, used: saved.integer(forKey: "claude.used"))
        forgetOld()
        for item in items() {
            if let known = item.known { answers[item.fileID, default: []].append(known) }
            if item.state != .known { list(item) }
        }
    }

    private func keepGate() {
        guard !Store.isOverridden else { return }
        UserDefaults.standard.set(gate.maximum, forKey: "claude.maximum")
        UserDefaults.standard.set(gate.day, forKey: "claude.day")
        UserDefaults.standard.set(gate.used(now: gate.day), forKey: "claude.used")
    }

    /// Answers about files that have long been filed somewhere else.
    private func forgetOld() {
        let limit = Date.now.addingTimeInterval(-30 * 86_400)
        for item in items(.known) where item.date < limit && !FileManager.default.fileExists(atPath: item.path) { context.delete(item) }
        try? context.save()
    }

    // MARK: Ready or not

    /// Looks again, also for a command that was installed since.
    func refresh() async {
        guard !isPretending, !isChecking else { return }
        isChecking = true
        if !Store.isOverridden { command = .installed() }
        state = await command.state()
        isChecking = false
        if state == .ready, case .trouble(.notReady)? = gate.wait()?.reason { retry() }
    }

    /// For snapshots: shows a state without a command behind it.
    func pretend(_ state: ClaudeState, used: Int = 0) {
        isPretending = true
        self.state = state
        gate = ClaudeGate(used: used)
    }

    func pretend(_ trouble: ClaudeTrouble) { _ = gate.note(trouble) }

    var maximum: Int {
        get { gate.maximum }
        set { gate.maximum = max(0, newValue); work() }
    }

    // MARK: The list

    func items(_ state: ClaudeItem.State? = nil) -> [ClaudeItem] {
        let all = (try? context.fetch(FetchDescriptor<ClaudeItem>(sortBy: [SortDescriptor(\.date)]))) ?? []
        return state.map { state in all.filter { $0.state == state } } ?? all
    }

    /// The items that wait, for Claude or for the user. Rounds come by often, so these are at hand.
    private struct Key: Hashable { var file: String; var rule: UUID }
    @ObservationIgnored private var listed: [UUID: ClaudeItem] = [:]
    @ObservationIgnored private var index: [Key: UUID] = [:]

    private func list(_ item: ClaudeItem) {
        listed[item.uid] = item
        index[Key(file: item.fileID, rule: item.ruleID)] = item.uid
    }

    private func unlist(_ item: ClaudeItem) {
        listed[item.uid] = nil
        index[Key(file: item.fileID, rule: item.ruleID)] = nil
    }

    /// Takes up what a round ran into. Returns the item it is about, if any.
    func note(_ outcome: Outcome, folderID: UUID, access: ClaudeAccess) -> UUID? {
        guard let undecided = outcome.undecided else { return nil }
        let facts = outcome.final, known = index[Key(file: facts.id, rule: undecided.ruleID)].flatMap { listed[$0] }
        func entry() -> ClaudeItem {
            if let known { return known }
            let new = ClaudeItem(folderID: folderID, ruleID: undecided.ruleID, ruleName: undecided.ruleName, fileID: facts.id)
            context.insert(new)
            list(new)
            return new
        }
        switch undecided.reason {
        case .ask(let need):
            if let known, known.state == .waiting, known.path == facts.url.path, known.need == need { return known.uid }
            let item = entry()
            item.need = need
            item.path = facts.url.path
            if item.state != .waiting {
                item.state = .waiting
                item.attempts = 0
            }
            return item.uid
        case .unsure(let answer):
            if let known, known.state == .review, known.path == facts.url.path, known.answer == answer { return known.uid }
            let item = entry()
            item.path = facts.url.path
            item.known = KnownAnswer(about: facts, access: access, answer: answer)
            item.state = .review
            return item.uid
        case .unreadable, .forbidden:
            return nil
        }
    }

    /// After a whole round: what it did not run into is settled, gone, or no longer asked for.
    func settle(folderID: UUID, except current: Set<UUID> = []) {
        for item in listed.values where item.folderID == folderID && !current.contains(item.uid) {
            unlist(item)
            if item.answer == nil { context.delete(item) } else { item.state = .known }
        }
        if context.hasChanges { try? context.save() }
    }

    func forget(folderID: UUID) {
        for item in items() where item.folderID == folderID {
            unlist(item)
            context.delete(item)
        }
        try? context.save()
    }

    // MARK: The user decides

    /// The user's word counts as a sure answer about the file as it is now.
    func approve(_ item: ClaudeItem, rule: Rule, details: [Detail: String], about facts: FileFacts, access: ClaudeAccess) {
        keep(KnownAnswer(about: facts, access: access, answer: rule.approved(details, reason: item.answer?.reason ?? ""), isFromUser: true), in: item)
    }

    /// Off the list. What Claude said about it stays known.
    func close(_ item: ClaudeItem) {
        unlist(item)
        if item.answer == nil { context.delete(item) } else { item.state = .known }
        try? context.save()
    }

    // MARK: Asking

    /// Goes through the waiting files, one at a time, until none is left or the gate closes.
    func work() {
        guard loop == nil, !isPretending else { return }
        loop = Task {
            while let item = next() { await ask(item.uid) }
            loop = nil
        }
    }

    /// The user wants to try now.
    func retry() {
        gate.open()
        notBefore = [:]
        work()
    }

    private func next() -> ClaudeItem? {
        guard !isPaused(), gate.wait() == nil else { return nil }
        return listed.values.filter { $0.state == .waiting && (notBefore[$0.uid] ?? .distantPast) <= .now && folder($0.folderID)?.isActive == true }
            .min { $0.date < $1.date }
    }

    private func folder(_ id: UUID) -> WatchedFolder? {
        (try? context.fetch(FetchDescriptor<WatchedFolder>(predicate: #Predicate { $0.uid == id })))?.first
    }

    private func ask(_ id: UUID) async {
        guard let waiting = listed[id] else { return }
        let folderID = waiting.folderID, need = waiting.need
        // The file may be gone or changed, and the folder may show less than before: a new round finds out.
        guard let folder = folder(folderID), folder.claudeAccess != .nothing, let facts = FileFacts(at: URL(fileURLWithPath: waiting.path)), facts.id == waiting.fileID else {
            unlist(waiting)
            context.delete(waiting)
            try? context.save()
            onAnswer(folderID)
            return
        }
        let access = folder.claudeAccess
        busy = id
        defer { busy = nil }
        do throws(ClaudeTrouble) {
            guard let answer = try await Self.ask(command, need, about: facts, access: access) else {
                notBefore[id] = .now.addingTimeInterval(600)
                return
            }
            gate.note(asked: .now)
            finish(id, with: answer, about: facts, access: access)
        } catch {
            if case .notReady(let state) = error { self.state = state }
            if gate.note(error) { return }
            guard let item = listed[id] else { return }
            item.attempts += 1
            try? context.save()
            // Twice nothing usable: the user decides.
            if item.attempts >= 2 { finish(id, with: .unsure(of: need), about: facts, access: access) }
        }
    }

    /// The item may have gone in the meantime. Then the answer waits for the next round that needs it.
    private func finish(_ id: UUID, with answer: ClaudeAnswer, about facts: FileFacts, access: ClaudeAccess) {
        guard let item = listed[id] else { return }
        keep(KnownAnswer(about: facts, access: access, answer: answer), in: item)
        onAnswer(item.folderID)
    }

    private func keep(_ known: KnownAnswer, in item: ClaudeItem) {
        // The next round puts it back on the list when it is for the user.
        unlist(item)
        item.known = known
        item.state = .known
        try? context.save()
        answers[item.fileID, default: []].append(known)
    }

    /// Reads the file and waits for Claude, both away from the main thread. nil when the text cannot be read now.
    @concurrent private nonisolated static func ask(_ command: ClaudeCommand, _ need: ClaudeNeed, about facts: FileFacts, access: ClaudeAccess) async throws(ClaudeTrouble) -> ClaudeAnswer? {
        let language = Bundle.main.preferredLocalizations.first == "nl" ? "Dutch" : "English"
        return try await ClaudeRequest(need, about: facts, access: access, language: language)?.ask(command)
    }

    /// Asks about the files in a preview. What Claude says counts for the real run too.
    /// Returns why it stopped, when it could not go through all of them.
    func ask(about outcomes: [Outcome], folderID: UUID, access: ClaudeAccess, progress: () -> Void) async -> ClaudeGate.Reason? {
        for outcome in outcomes {
            guard !Task.isCancelled, case .ask(let need)? = outcome.undecided?.reason, let undecided = outcome.undecided else { continue }
            if let wait = gate.wait() { return wait.reason }
            var answer: ClaudeAnswer?
            do throws(ClaudeTrouble) {
                answer = try await Self.ask(command, need, about: outcome.original, access: access)
                if answer != nil { gate.note(asked: .now) }
            } catch {
                if case .notReady(let state) = error { self.state = state }
                if gate.note(error) { return .trouble(error) }
                answer = .unsure(of: need)
            }
            if let answer {
                let item = ClaudeItem(folderID: folderID, ruleID: undecided.ruleID, ruleName: undecided.ruleName, fileID: outcome.original.id)
                item.need = need
                item.path = outcome.original.url.path
                context.insert(item)
                keep(KnownAnswer(about: outcome.original, access: access, answer: answer), in: item)
            }
            progress()
        }
        return nil
    }
}
