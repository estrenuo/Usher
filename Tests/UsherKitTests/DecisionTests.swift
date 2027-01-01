import Foundation
import Testing
@testable import UsherKit

@Suite struct DecisionTests {
    private let invoice = Condition(.claude, .saysYes, text: "an invoice"), pdf = Condition(.kind, .equals, kind: .pdf), png = Condition(.fileExtension, .equals, text: "png")
    private let file = facts("scan.pdf")

    private func decide(_ rule: Rule, _ answer: ClaudeAnswer? = nil, access: ClaudeAccess = .metadata, about facts: FileFacts? = nil) -> (Decision, asked: Int) {
        var asked = 0
        let decision = rule.decide(facts ?? file, now: .now, access: access) { _ in asked += 1; return answer }
        return (decision, asked)
    }
    private func says(_ verdict: Verdict) -> ClaudeAnswer { ClaudeAnswer(verdicts: ["an invoice": verdict]) }

    @Test func claudeIsAskedOnlyWhenEverythingElseHolds() {
        #expect(decide(Rule(conditions: [invoice, png])) == (.no, 0))
        #expect(decide(Rule(conditions: [invoice, pdf])) == (.ask(ClaudeNeed(questions: ["an invoice"])), 1))
        // The text cannot be read, so it is not known yet whether the rest holds.
        #expect(decide(Rule(conditions: [invoice, .init(.contents, text: "x")]), about: facts("scan.pdf", contents: nil)) == (.unreadable, 0))
        // With "any", one that holds is enough.
        #expect(decide(Rule(match: .any, conditions: [invoice, pdf])) == (.yes(nil), 0))
        #expect(decide(Rule(match: .any, conditions: [invoice, png])).0 == .ask(ClaudeNeed(questions: ["an invoice"])))
        #expect(decide(Rule(conditions: [pdf])) == (.yes(nil), 0))
    }

    @Test func yesNoAndUnsure() {
        let no = Condition(.claude, .saysNo, text: " an invoice ")
        for (condition, verdict, decision) in [(invoice, Verdict.yes, Decision.yes(says(.yes))), (invoice, .no, .no), (invoice, .unsure, .unsure(says(.unsure))),
                                               (no, .no, .yes(says(.no))), (no, .yes, .no), (no, .unsure, .unsure(says(.unsure)))] {
            #expect(decide(Rule(match: .all, conditions: [pdf, condition]), says(verdict)).0 == decision)
            #expect(decide(Rule(match: .any, conditions: [png, condition]), says(verdict)).0 == decision)
        }
    }

    @Test func aFolderThatShowsNothingAsksNothing() {
        #expect(decide(Rule(conditions: [invoice]), access: .nothing).0 == .forbidden)
    }

    @Test func aDetailThatIsMissingOrGuessedIsForTheUser() {
        let rule = Rule(conditions: [pdf], actions: [.init(.rename, text: "{document date} {sender}"), .init(.addTags, text: "{subject}")])
        #expect(rule.details == [.sender, .documentDate] && rule.usesClaude)
        #expect(decide(rule).0 == .ask(ClaudeNeed(details: [.sender, .documentDate])))
        var answer = ClaudeAnswer(details: [.sender: "Northwind", .documentDate: "2026-03-07"], asked: [.sender, .documentDate])
        #expect(decide(rule, answer).0 == .yes(answer))
        answer.isSureOfDetails = false
        #expect(decide(rule, answer).0 == .unsure(answer))
        answer.isSureOfDetails = true
        answer.details[.sender] = nil
        #expect(decide(rule, answer).0 == .unsure(answer))
        // The user fills it in.
        let approved = rule.approved([.sender: "North/wind", .documentDate: "2026-03-07"])
        #expect(decide(rule, approved).0 == .yes(approved) && approved.details[.sender] == "North-wind")
    }

    @Test func anAnswerHoldsForTheFileAsItWas() {
        let need = ClaudeNeed(questions: ["an invoice"]), known = KnownAnswer(about: file, access: .metadata, answer: says(.yes))
        let answers: Answers = ["scan.pdf": [known]]
        #expect(answers.find(need, for: file, access: .metadata) == says(.yes))
        #expect(answers.find(ClaudeNeed(questions: ["a letter"]), for: file, access: .metadata) == nil)
        #expect(answers.find(ClaudeNeed(questions: ["an invoice"], details: [.sender]), for: file, access: .metadata) == nil)
        // Claude may see more now, so it gets to look again. What the user said stays.
        #expect(answers.find(need, for: file, access: .contents) == nil)
        let byUser: Answers = ["scan.pdf": [KnownAnswer(about: file, access: .metadata, answer: says(.no), isFromUser: true), known]]
        #expect(byUser.find(need, for: file, access: .contents) == says(.no))
        var changed = file
        changed.modified += 1
        #expect(answers.find(need, for: changed, access: .metadata) == nil)
    }

    // MARK: In a round

    private func process(_ rules: [Rule], ran: Set<UUID> = [], answers: Answers = [:], facts: FileFacts? = nil, access: ClaudeAccess = .metadata) -> Outcome {
        var performer = Performer(isRehearsal: true)
        return Sorter.process(facts ?? file, rules: rules, ran: ran, answers: answers, access: access, now: .now, performer: &performer)
    }

    @Test func aFileThatWaitsIsNotPassedOn() {
        let first = Rule(name: "invoices", conditions: [invoice], actions: [.init(.rename, text: "invoice")]), rest = Rule(name: "rest", conditions: [pdf], actions: [.init(.trash)])
        func answers(_ verdict: Verdict) -> Answers { ["scan.pdf": [KnownAnswer(about: file, access: .metadata, answer: says(verdict))]] }
        #expect(process([first, rest]).undecided?.reason == .ask(ClaudeNeed(questions: ["an invoice"])) && process([first, rest]).runs.isEmpty)
        #expect(process([first, rest], answers: answers(.unsure)).undecided?.reason == .unsure(says(.unsure)))
        #expect(process([first, rest], access: .nothing).undecided?.reason == .forbidden)
        #expect(process([first, rest], answers: answers(.yes)).final.fileName == "invoice.pdf")
        #expect(process([first, rest], answers: answers(.no)).runs.map(\.ruleName) == ["rest"])
    }

    @Test func nothingIsAskedForARuleThatMayNotAct() {
        var first = Rule(name: "invoices", conditions: [invoice], actions: [.init(.trash)])
        let rest = Rule(name: "rest", conditions: [pdf], actions: [.init(.trash)])
        // The rule had it, or it was here before the rule: no question, and no lower rule either.
        for outcome in [process([first, rest], ran: [first.id]), { first.activeSince = .distantFuture; return process([first, rest]) }()] {
            #expect(outcome.undecided == nil && outcome.runs.isEmpty)
        }
    }

    @Test func detailsFillNamesAndCannotLeaveTheFolder() throws {
        let scratch = try Scratch(), out = try scratch.folder("out")
        let rule = Rule(name: "r", conditions: [pdf], actions: [.init(.rename, text: "{document date} {sender} {subject}"), .init(.move, folder: out.path, text: "{sender}/{subject}")])
        func end(_ sender: String, _ subject: String) -> String {
            let request = ClaudeRequest(ClaudeNeed(details: rule.details), about: file, access: .metadata)!
            let data = try! JSONSerialization.data(withJSONObject: ["sender": sender, "subject": subject, "document_date": "2026-03-07", "details_sure": true, "reason": ""])
            let answer = try! request.answer(from: data)
            return process([rule], answers: ["scan.pdf": [KnownAnswer(about: file, access: .metadata, answer: answer)]]).final.url.path
        }
        #expect(end("Northwind", "Chairs") == "\(out.path)/Northwind/Chairs/2026-03-07 Northwind Chairs.pdf")
        // What a file says about itself is filled in as one plain name.
        #expect(end("../../etc", "/a/b") == "\(out.path)/-..-etc/-a-b/2026-03-07 -..-etc -a-b.pdf")
        #expect(end("{name}", "x\u{0}y") == "\(out.path)/{name}/x y/2026-03-07 {name} x y.pdf")
        // Nothing left of it: the user decides, and the file stays.
        #expect(end("..", "b") == file.url.path)
    }

    @Test func thePreviewAndTheRealRunUseTheSameAnswer() async throws {
        let scratch = try Scratch(), out = try scratch.folder("out"), sorter = Sorter(), log = Log()
        let url = try scratch.file("in/a.txt")
        let first = Rule(name: "first", isOn: true, conditions: [.init(.fileExtension, text: "txt")], actions: [.init(.rename, text: "x {name}")], keepsMatching: true)
        let rule = Rule(name: "r", isOn: true, conditions: [invoice], actions: [.init(.move, folder: out.path, text: "{sender}")])
        let plan = FolderPlan(id: UUID(), url: url.deletingLastPathComponent(), rules: [first, rule])
        let answer = ClaudeAnswer(verdicts: ["an invoice": .yes], details: [.sender: "Northwind"], asked: [.sender])
        #expect(try await sorter.preview(rule, in: plan, history: [:]).first?.undecided?.reason == .ask(ClaudeNeed(questions: ["an invoice"], details: [.sender])))
        let facts = try #require(FileFacts(at: url))
        let answers: Answers = [facts.id: [KnownAnswer(about: facts, access: .metadata, answer: answer)]]
        let preview = try await sorter.preview(rule, in: plan, history: [:], answers: answers)
        try await sorter.apply(rule, in: plan, to: [facts.id], history: [:], answers: answers) { await log.add($0) }
        // The first rule gives the file another id on the way; the answer still counts.
        #expect(await log.outcomes.map(\.final.url.path) == preview.map(\.final.url.path) && scratch.exists("out/Northwind/x a.txt"))
    }
}
