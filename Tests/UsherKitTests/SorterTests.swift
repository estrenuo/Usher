import Foundation
import Testing
@testable import UsherKit

@Suite struct SorterTests: Sendable {
    let scratch: Scratch, inbox: URL, out: URL, sorter = Sorter(), log = Log()

    init() throws {
        scratch = try Scratch()
        inbox = try scratch.folder("in")
        out = try scratch.folder("out")
    }

    private func plan(_ rules: Rule...) -> FolderPlan { FolderPlan(id: UUID(), url: inbox, rules: rules) }
    private func rule(_ name: String, _ condition: Condition = .init(.fileExtension, text: "txt"), _ actions: Action..., keeps: Bool = false) -> Rule {
        Rule(name: name, isOn: true, conditions: [condition], actions: actions, keepsMatching: keeps)
    }

    @Test func aGrowingFileWaits() async throws {
        try scratch.file("in/a.txt", "1")
        let plan = plan(rule("r", .init(.fileExtension, text: "txt"), .init(.move, folder: out.path))), start = Date.now
        #expect(try await sorter.sort(plan, history: [:], now: start) { await log.add($0) })
        try scratch.file("in/a.txt", "1 and more")
        #expect(try await sorter.sort(plan, history: [:], now: start.addingTimeInterval(5)) { await log.add($0) })
        #expect(scratch.exists("in/a.txt"))
        #expect(try await !sorter.sort(plan, history: [:], now: start.addingTimeInterval(10)) { await log.add($0) })
        #expect(scratch.exists("out/a.txt"))
    }

    @Test func unfinishedDownloadsWait() {
        func unfinished(_ name: String, _ others: String...) -> Bool {
            Sorter.isUnfinished(URL(fileURLWithPath: "/d/\(name)"), among: Set(others.map { "/d/\($0)" }))
        }
        #expect(unfinished("a.pdf.crdownload") && unfinished("~$a.docx") && unfinished("a.pdf", "a.pdf.part"))
        #expect(!unfinished("a.pdf", "b.pdf.part"))
    }

    @Test func aRenameRuleDoesNotRepeatItself() async throws {
        try scratch.file("in/a.txt")
        let plan = plan(rule("r", .init(.fileExtension, text: "txt"), .init(.rename, text: "x {name}")))
        for round in 0..<3 { try await sorter.sortSettled(plan, log, from: .now.addingTimeInterval(Double(round) * 60)) }
        #expect(scratch.exists("in/x a.txt"))
        #expect(await log.outcomes.count == 1)
    }

    @Test func firstMatchWinsUnlessItKeepsMatching() async throws {
        try scratch.file("in/a.txt")
        let second = rule("second", .init(.name, .beginsWith, text: "x"), .init(.move, folder: out.path))
        var first = rule("first", .init(.fileExtension, text: "txt"), .init(.rename, text: "x {name}"))
        try await sorter.sortSettled(plan(first, second), log)
        #expect(scratch.exists("in/x a.txt"))
        // The second rule sees the new name.
        first.keepsMatching = true
        try await sorter.sortSettled(plan(first, second), log, from: .now.addingTimeInterval(60))
        #expect(scratch.exists("out/x a.txt"))
    }

    @Test func olderFilesAreLeftAloneAndProtected() async throws {
        try scratch.file("in/a.txt")
        var new = rule("new", .init(.fileExtension, text: "txt"), .init(.move, folder: out.path))
        new.activeSince = .now.addingTimeInterval(60)
        let below = rule("below", .init(.name, .contains, text: "a"), .init(.trash))
        try await sorter.sortSettled(plan(new, below), log)
        #expect(scratch.exists("in/a.txt"))
        // Trying the lower rule does not set off the upper one either.
        #expect(try await sorter.preview(below, in: plan(new, below), history: [:]).isEmpty)
    }

    @Test func undecidedFilesAreNotPassedOn() {
        let text = rule("text", .init(.contents, .contains, text: "x"), .init(.trash)), rest = rule("rest", .init(.name, .contains, text: "a"), .init(.trash))
        var performer = Performer(isRehearsal: true)
        let outcome = Sorter.process(facts("a.pdf", contents: nil), rules: [text, rest], ran: [], now: .now, performer: &performer)
        #expect(outcome.runs.isEmpty && outcome.undecided?.ruleName == "text" && outcome.undecided?.reason == .unreadable)
    }

    @Test func previewTouchesNothingAndTellsTheTruth() async throws {
        for name in ["in/a 1.txt", "in/b/a 1.txt", "in/c/a 1.txt"] { try scratch.file(name) }
        try scratch.file("out/a 1.txt", "old")
        var off = rule("r", .init(.fileExtension, text: "txt"), .init(.rename, text: "same"), .init(.move, folder: out.path, text: "{ext}"))
        off.isOn = false
        var plan = plan(off)
        plan.includesSubfolders = true
        let before = try FileManager.default.subpathsOfDirectory(atPath: scratch.url.path).sorted()
        let preview = try await sorter.preview(off, in: plan, history: [:])
        #expect(try FileManager.default.subpathsOfDirectory(atPath: scratch.url.path).sorted() == before)
        #expect(preview.count == 3)
        try await sorter.apply(off, in: plan, to: Set(preview.map(\.id)), history: [:]) { await log.add($0) }
        #expect(await log.outcomes.map(\.final.url.path) == preview.map(\.final.url.path))
        #expect(scratch.exists("out/txt/same.txt") && scratch.exists("out/txt/same 2.txt") && scratch.exists("out/txt/same 3.txt"))
    }

    @Test func onlyChosenFilesAreApplied() async throws {
        try scratch.file("in/a.txt"); try scratch.file("in/b.txt")
        let rule = rule("r", .init(.fileExtension, text: "txt"), .init(.move, folder: out.path))
        let preview = try await sorter.preview(rule, in: plan(rule), history: [:])
        try await sorter.apply(rule, in: plan(rule), to: [preview[0].id], history: [:]) { await log.add($0) }
        #expect(scratch.exists("out/a.txt") && scratch.exists("in/b.txt"))
    }

    @Test func aFailureIsReportedOnceAndTriedAgainLater() async throws {
        try scratch.file("in/a.txt")
        let plan = plan(rule("r", .init(.fileExtension, text: "txt"), .init(.move, folder: scratch.url.appending(path: "gone").path))), start = Date.now
        // The app leaves failures without steps out of the history, so the file can be tried again.
        let failures = Log()
        for seconds in [0.0, 5, 10, 20] { _ = try await sorter.sort(plan, history: [:], now: start.addingTimeInterval(seconds)) { await failures.add($0) } }
        #expect(await failures.outcomes.count == 1)
        _ = try scratch.folder("gone")
        for seconds in [700.0, 705] { _ = try await sorter.sort(plan, history: [:], now: start.addingTimeInterval(seconds)) { await log.add($0) } }
        #expect(scratch.exists("gone/a.txt"))
    }

    @Test func aMissingFolderIsAnError() async {
        let gone = scratch.url.appending(path: "nothing").path
        await #expect(throws: Problem.folderMissing(gone)) {
            _ = try await sorter.sort(FolderPlan(id: UUID(), url: URL(fileURLWithPath: gone), rules: []), history: [:]) { _ in }
        }
    }
}
