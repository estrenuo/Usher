import Foundation
import Synchronization

/// A watched folder, as the sorter needs it.
public struct FolderPlan: Sendable {
    public var id: UUID
    public var url: URL
    public var includesSubfolders: Bool
    public var rules: [Rule]
    public var claudeAccess: ClaudeAccess

    public init(id: UUID, url: URL, includesSubfolders: Bool = false, rules: [Rule], claudeAccess: ClaudeAccess = .metadata) {
        self.id = id
        self.url = url
        self.includesSubfolders = includesSubfolders
        self.rules = rules
        self.claudeAccess = claudeAccess
    }
}

/// Which rules have already had which file: file id to rule ids.
public typealias History = [String: Set<UUID>]

public struct Outcome: Sendable, Identifiable {
    public struct Run: Sendable {
        public var ruleID: UUID
        public var ruleName: String
        public var steps: [Step]
        public var problem: Problem?
        /// Where the file was and is, around this one rule.
        public var from: URL
        public var to: URL
        public var idBefore: String
        public var idAfter: String
    }

    /// The file before anything happened.
    public var original: FileFacts
    public var final: FileFacts
    public var runs: [Run] = []
    /// The rule that could not be decided, because the file's text cannot be read right now.
    public var undecided: String?
    public var id: String { original.id }
}

/// Finds the files in a folder and applies the rules to them.
public actor Sorter {
    /// A file has to stay the same this long before a rule touches it.
    public static let settleTime: TimeInterval = 2
    /// A file that failed is tried again after this long.
    static let retryTime: TimeInterval = 600

    private struct Seen { var size: Int64; var modified: Date; var since: Date }
    private var seen: [String: Seen] = [:]
    private var retryAt: [String: Date] = [:]
    private let texts = TextCache()

    public init() {}

    // MARK: By itself

    /// One round over a folder. `report` runs after every file, so what was done
    /// is written down before the next file is touched. Returns true when files
    /// are still settling and a next round is needed soon.
    public func sort(_ plan: FolderPlan, history: History, now: Date = .now,
                     report: @Sendable (Outcome) async -> Void) async throws(Problem) -> Bool {
        let files = try files(in: plan)
        let rules = plan.rules.filter { $0.isOn && $0.issues.isEmpty }
        guard !rules.isEmpty else { return false }
        var waiting = false
        for facts in files {
            guard !Task.isCancelled else { break }
            if let time = retryAt[facts.id], time > now { continue }
            guard isSettled(facts, now: now) else { waiting = true; continue }
            var performer = Performer(isRehearsal: false)
            let outcome = Self.process(facts, rules: rules, ran: history[facts.id] ?? [], now: now, performer: &performer)
            guard !outcome.runs.isEmpty else { continue }
            seen[facts.id] = nil
            retryAt[outcome.final.id] = outcome.runs.contains { $0.problem != nil } ? now.addingTimeInterval(Self.retryTime) : nil
            await report(outcome)
        }
        if seen.count > 20_000 { seen = [:] }
        return waiting
    }

    private func isSettled(_ facts: FileFacts, now: Date) -> Bool {
        if let last = seen[facts.id], last.size == facts.size, last.modified == facts.modified {
            return now.timeIntervalSince(last.since) >= Self.settleTime
        }
        seen[facts.id] = Seen(size: facts.size, modified: facts.modified, since: now)
        return false
    }

    // MARK: Preview

    /// What one rule would do to the files that are there now. Touches nothing.
    /// Only files the rule reaches, given the rules above it, are listed.
    public func preview(_ rule: Rule, in plan: FolderPlan, history: History, now: Date = .now) throws(Problem) -> [Outcome] {
        let rules = Self.rules(of: plan, trying: rule)
        var performer = Performer(isRehearsal: true)
        return try files(in: plan).compactMap { facts in
            // A file the rule has had before is not listed: it would not get it again.
            guard history[facts.id]?.contains(rule.id) != true else { return nil }
            let outcome = Self.process(facts, rules: rules, ran: history[facts.id] ?? [], now: now, trying: rule.id, performer: &performer)
            return outcome.runs.contains { $0.ruleID == rule.id } || outcome.undecided == rule.name ? outcome : nil
        }
    }

    /// Does what the preview showed, for the chosen files only.
    public func apply(_ rule: Rule, in plan: FolderPlan, to chosen: Set<String>, history: History, now: Date = .now,
                      report: @Sendable (Outcome) async -> Void) async throws(Problem) {
        let rules = Self.rules(of: plan, trying: rule)
        for facts in try files(in: plan) where chosen.contains(facts.id) {
            var performer = Performer(isRehearsal: false)
            let outcome = Self.process(facts, rules: rules, ran: history[facts.id] ?? [], now: now, trying: rule.id, performer: &performer)
            if !outcome.runs.isEmpty { await report(outcome) }
        }
    }

    /// The rules that are on, with the one being tried in its place among them.
    private static func rules(of plan: FolderPlan, trying rule: Rule) -> [Rule] {
        var rules = plan.rules
        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule } else { rules.append(rule) }
        return rules.filter { ($0.isOn || $0.id == rule.id) && $0.issues.isEmpty }
    }

    // MARK: One file

    /// Takes a file past the rules, top to bottom. The first match wins, unless
    /// that rule says to keep matching; the next rules then see the result.
    static func process(_ facts: FileFacts, rules: [Rule], ran: Set<UUID>, now: Date, trying: UUID? = nil,
                        performer: inout Performer) -> Outcome {
        var outcome = Outcome(original: facts, final: facts)
        for rule in rules {
            guard let matches = rule.matches(outcome.final, now: now) else {
                // Going on could hand the file to a rule that was not meant for it.
                outcome.undecided = rule.name
                break
            }
            guard matches else { continue }
            // A file the rule has had, or one that was there before the rule, is
            // left alone. It still counts as matched, so no lower rule grabs it.
            let isOlder = facts.added < rule.activeSince && rule.id != trying
            if !ran.contains(rule.id), !isOlder {
                let before = outcome.final
                var run = Outcome.Run(ruleID: rule.id, ruleName: rule.name, steps: [], from: before.url, to: before.url,
                                      idBefore: before.id, idAfter: before.id)
                do throws(Problem) { try performer.perform(rule.actions, on: &outcome.final, steps: &run.steps) } catch { run.problem = error }
                run.to = outcome.final.url
                run.idAfter = outcome.final.id
                outcome.runs.append(run)
                if run.problem != nil { break }
                if case .trashed? = run.steps.last { break }
            }
            if !rule.keepsMatching { break }
        }
        return outcome
    }

    // MARK: Listing

    private func files(in plan: FolderPlan) throws(Problem) -> [FileFacts] {
        let manager = FileManager.default
        let urls: [URL]
        do {
            // Fails when the folder is gone or access is refused; the enumerator below would just be empty.
            let top = try manager.contentsOfDirectory(at: plan.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            if plan.includesSubfolders {
                let all = manager.enumerator(at: plan.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
                urls = all?.compactMap { $0 as? URL } ?? top
            } else {
                urls = top
            }
        } catch {
            throw manager.fileExists(atPath: plan.url.path) ? Problem(error, path: plan.url.path) : .folderMissing(plan.url.path)
        }
        let names = Set(urls.map(\.path))
        return urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            .filter { !Self.isUnfinished($0, among: names) }
            .compactMap { FileFacts(at: $0) }
            .map(withCachedText)
    }

    /// Files a browser or app is still writing.
    static func isUnfinished(_ url: URL, among names: Set<String>) -> Bool {
        let endings = ["download", "crdownload", "part", "partial", "opdownload", "tmp", "aria2"]
        if endings.contains(url.pathExtension.lowercased()) || url.lastPathComponent.hasPrefix("~$") { return true }
        // Firefox puts an empty file with the final name next to the partial one.
        return names.contains(url.path + ".part") || names.contains(url.path + ".aria2")
    }

    private func withCachedText(_ facts: FileFacts) -> FileFacts {
        var cached = facts
        cached.contents = { [texts] in texts.text(of: facts) }
        return cached
    }
}

/// Remembers the text of files, so a file that stays put is read once.
private final class TextCache: Sendable {
    private let texts = Mutex<[String: (modified: Date, text: String)]>([:])

    func text(of facts: FileFacts) -> String? {
        if let known = texts.withLock({ $0[facts.id] }), known.modified == facts.modified { return known.text }
        guard let text = facts.contents() else { return nil }
        texts.withLock {
            if $0.count > 200 { $0 = [:] }
            $0[facts.id] = (facts.modified, text)
        }
        return text
    }
}
