import AppKit
import SwiftData
import UsherKit

/// Keeps the folders sorted: waits for changes, lets the sorter do a round,
/// and writes down what happened. All work on files goes through one queue, so
/// a round, a preview that is applied and an undo never cross.
@Observable
final class Watcher {
    /// Folders that cannot be read right now, and why.
    private(set) var folderProblems: [UUID: Problem] = [:]
    private(set) var isWorking = false
    var isPaused: Bool {
        didSet {
            if !Store.isOverridden { UserDefaults.standard.set(isPaused, forKey: "watcher.paused") }
            if !isPaused { check(); claude.work() }
        }
    }

    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let claude: ClaudeDesk
    @ObservationIgnored private let sorter = Sorter()
    /// Which rules have had which file, from the activity log.
    @ObservationIgnored private var history: History = [:]
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var events: FolderEvents?
    @ObservationIgnored private var watched: [String] = []
    @ObservationIgnored private var due: Set<UUID> = []
    /// What this round left for Claude or the user.
    @ObservationIgnored private var pending: Set<UUID> = []
    @ObservationIgnored private var round: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isStarted = false

    private var context: ModelContext { container.mainContext }

    init(container: ModelContainer, claude: ClaudeDesk) {
        self.container = container
        self.claude = claude
        isPaused = !Store.isOverridden && UserDefaults.standard.bool(forKey: "watcher.paused")
        for entry in (try? container.mainContext.fetch(FetchDescriptor<ActivityEntry>())) ?? [] where entry.status != .failed || !entry.steps.isEmpty {
            history[entry.fileID, default: []].insert(entry.ruleID)
        }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        claude.isPaused = { [weak self] in self?.isPaused ?? true }
        claude.onAnswer = { [weak self] folder in self?.schedule([folder]) }
        // Rules about age come due without any change in the folder, and a
        // folder on a disk that was away gives no event when it returns.
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        reload()
    }

    /// Takes up added, removed or changed folders and rules.
    func reload() {
        guard isStarted else { return }
        let folders = activeFolders()
        let paths = folders.map { Self.realPath($0.path) }
        if paths != watched {
            events?.stop()
            watched = paths
            events = FolderEvents(paths: paths) { [weak self] changed in self?.changed(changed) }
        }
        let known = Set(folders.map(\.uid))
        // Nothing waits in a folder that is not watched.
        for folder in (try? context.fetch(FetchDescriptor<WatchedFolder>())) ?? [] where !folder.isActive { claude.settle(folderID: folder.uid) }
        folderProblems = folderProblems.filter { known.contains($0.key) }
        check()
    }

    /// Looks at all folders now.
    func check() { schedule(Set(activeFolders().map(\.uid))) }

    private func activeFolders() -> [WatchedFolder] {
        ((try? context.fetch(FetchDescriptor<WatchedFolder>(sortBy: [SortDescriptor(\.order)]))) ?? []).filter(\.isActive)
    }

    private func changed(_ paths: [String]) {
        let parents = Set(paths.map { ($0 as NSString).deletingLastPathComponent })
        let all = Set(paths)
        let hit = activeFolders().filter { folder in
            let top = Self.realPath(folder.path)
            return all.contains(top) || parents.contains(top)
                || folder.includesSubfolders && paths.contains { $0.hasPrefix(top + "/") }
        }
        schedule(Set(hit.map(\.uid)))
    }

    /// FSEvents reports real paths: /private/var, not /var.
    private static func realPath(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    // MARK: Rounds

    private func schedule(_ folders: Set<UUID>, after delay: TimeInterval = 0.3) {
        guard isStarted, !isPaused, !folders.isEmpty else { return }
        due.formUnion(folders)
        guard round == nil else { return }
        round = Task {
            try? await Task.sleep(for: .seconds(delay))
            round = nil
            let ids = due
            due = []
            enqueue { await self.sort(ids) }
        }
    }

    private func sort(_ ids: Set<UUID>) async {
        var waiting: Set<UUID> = []
        for id in ids {
            // Read again for every folder: the rules may have changed while an earlier one was sorted.
            guard !isPaused, let folder = activeFolders().first(where: { $0.uid == id }) else { continue }
            pending = []
            do throws(Problem) {
                let plan = folder.plan
                let isWaiting = try await sorter.sort(plan, history: history, answers: claude.answers) { await self.record($0, folderID: id, access: plan.claudeAccess) }
                // While a file settles the round has not seen everything.
                if isWaiting { waiting.insert(id) } else { claude.settle(folderID: id, except: pending) }
                if folderProblems[id] != nil { folderProblems[id] = nil }
            } catch {
                folderProblems[id] = error
            }
        }
        schedule(waiting, after: Sorter.settleTime + 0.2)
        claude.work()
    }

    private func enqueue(_ work: @escaping () async -> Void) {
        let before = queue
        isWorking = true
        let task = Task {
            await before?.value
            await work()
        }
        queue = task
        Task {
            await task.value
            if queue == task { isWorking = false }
        }
    }

    /// Waits until everything asked so far is done. For the self-test.
    func finish() async { await queue?.value }

    // MARK: The log

    private func record(_ outcome: Outcome, folderID: UUID, access: ClaudeAccess) {
        if let item = claude.note(outcome, folderID: folderID, access: access) { pending.insert(item) }
        for run in outcome.runs {
            let failedEmpty = run.problem != nil && run.steps.isEmpty
            let entry = failedEmpty ? earlierFailure(file: run.idAfter, rule: run.ruleID) : nil
            let current = entry ?? ActivityEntry(folderID: folderID, ruleID: run.ruleID, ruleName: run.ruleName, fileID: run.idAfter,
                                                 from: run.from.path, to: run.to.path, status: run.problem == nil ? .done : .failed)
            current.date = .now
            current.problem = run.problem
            current.steps = run.steps
            if entry == nil { context.insert(current) }
            // Nothing was done yet: the sorter tries again later.
            if !failedEmpty { remember(run.ruleID, file: run.idAfter, before: run.idBefore) }
        }
        try? context.save()
    }

    private func earlierFailure(file: String, rule: UUID) -> ActivityEntry? {
        let failed = ActivityEntry.Status.failed.rawValue
        return (try? context.fetch(FetchDescriptor<ActivityEntry>(predicate: #Predicate {
            $0.fileID == file && $0.ruleID == rule && $0.statusName == failed
        })))?.first { $0.steps.isEmpty }
    }

    /// A file that goes to another disk gets a new id and keeps its past.
    private func remember(_ rule: UUID, file: String, before: String) {
        history[file, default: []].formUnion(history[before] ?? [])
        history[file, default: []].insert(rule)
    }

    // MARK: Asked by the user

    func preview(_ rule: Rule, in plan: FolderPlan) async throws(Problem) -> [Outcome] {
        try await sorter.preview(rule, in: plan, history: history, answers: claude.answers)
    }

    func apply(_ rule: Rule, in plan: FolderPlan, to chosen: Set<String>) {
        guard !chosen.isEmpty else { return }
        enqueue {
            do throws(Problem) {
                try await self.sorter.apply(rule, in: plan, to: chosen, history: self.history, answers: self.claude.answers) { await self.record($0, folderID: plan.id, access: plan.claudeAccess) }
                self.claude.work()
            } catch {
                self.folderProblems[plan.id] = error
            }
        }
    }

    /// What would happen to a file once the user gives these details.
    func proposal(_ rule: Rule, in plan: FolderPlan, for path: String, details: [Detail: String]) async -> Outcome? {
        let url = URL(fileURLWithPath: path)
        guard let facts = FileFacts(at: url) else { return nil }
        var answers = claude.answers
        answers[facts.id, default: []].append(KnownAnswer(about: facts, access: plan.claudeAccess, answer: rule.approved(details), isFromUser: true))
        return await sorter.proposal(rule, in: plan, for: url, history: history, answers: answers)
    }

    func leaveAlone(_ files: [FileFacts], rule: Rule, folderID: UUID) {
        for file in files {
            let id = FileFacts.track(file.url) ?? file.id
            context.insert(ActivityEntry(folderID: folderID, ruleID: rule.id, ruleName: rule.name, fileID: id,
                                         from: file.url.path, to: file.url.path, status: .leftAlone))
            remember(rule.id, file: id, before: file.id)
        }
        try? context.save()
    }

    func undo(_ entry: ActivityEntry, report: @escaping (String) -> Void) {
        enqueue {
            guard entry.canUndo else { return }
            do throws(Problem) {
                let result = try await Self.undo(entry.steps, at: entry.toPath, id: entry.fileID)
                // Remember the file under its new id first, or the rule would take it right away.
                self.remember(entry.ruleID, file: result.id, before: entry.fileID)
                entry.fileID = result.id
                entry.toPath = result.url.path
                entry.status = .undone
                entry.problem = nil
                try? self.context.save()
                if !result.keptCopies.isEmpty {
                    report(String(localized: "The file is back. A copy that was changed since stays where it is: \(result.keptCopies.joined(separator: ", "))"))
                }
            } catch {
                report(error.text)
            }
        }
    }

    @concurrent private nonisolated static func undo(_ steps: [Step], at path: String, id: String) async throws(Problem) -> Undo.Result {
        try Undo.run(steps, at: path, id: id)
    }
}
