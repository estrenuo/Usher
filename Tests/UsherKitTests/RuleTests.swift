import Foundation
import Testing
@testable import UsherKit

extension Rule {
    /// Yes or no, or nil when it cannot be told yet.
    func matches(_ facts: FileFacts, now: Date) -> Bool? {
        switch decide(facts, now: now) {
        case .yes: true
        case .no: false
        default: nil
        }
    }
}

@Suite struct RuleTests {
    private func match(_ condition: Condition, _ facts: FileFacts) -> Bool? {
        Rule(name: "r", conditions: [condition]).matches(facts, now: .now)
    }

    @Test func conditions() {
        #expect(match(.init(.name, .contains, text: "FACTUUR"), facts("factuur 12.pdf")) == true)
        #expect(match(.init(.name, .contains, text: "cafe"), facts("Café.pdf")) == true)
        #expect(match(.init(.name, .endsWith, text: "pdf"), facts("x.pdf")) == false)
        #expect(match(.init(.fileExtension, .equals, text: "jpg, .PNG"), facts("a.png")) == true)
        #expect(match(.init(.fileExtension, .doesNotEqual, text: "jpg"), facts("a.png")) == true)
        #expect(match(.init(.kind, .equals, kind: .installer), facts("App.dmg")) == true)
        #expect(match(.init(.size, .largerThan, number: 1), facts("a", size: 1_000_001)) == true)
        #expect(match(.init(.added, .olderThan, number: 30), facts("a", age: 31)) == true)
        #expect(match(.init(.added, .newerThan, number: 30), facts("a", age: 31)) == false)
        #expect(match(.init(.tags, .contains, text: "work"), facts("a", tags: ["Work"])) == true)
        #expect(match(.init(.source, .contains, text: "example.com"), facts("a", sources: ["https://example.com/a"])) == true)
        #expect(match(.init(.source, .doesNotContain, text: "example.com"), facts("a")) == true)
        #expect(match(.init(.contents, .contains, text: "invoice"), facts("a", contents: "An Invoice")) == true)
    }

    @Test(arguments: [("a.pdf", FileKind.pdf), ("a.heic", .image), ("a.docx", .document), ("a.txt", .document), ("a.xlsx", .spreadsheet),
                      ("a.csv", .spreadsheet), ("a.zip", .archive), ("a.pkg", .installer), ("a.mp3", .audio), ("a.mov", .video), ("a", .other)])
    func kinds(_ name: String, _ kind: FileKind) { #expect(facts(name).kind == kind) }

    @Test func allAnyAndEmpty() {
        let yes = Condition(.name, .contains, text: "a"), no = Condition(.name, .contains, text: "zzz")
        #expect(Rule(match: .all, conditions: [yes, no]).matches(facts("a"), now: .now) == false)
        #expect(Rule(match: .any, conditions: [yes, no]).matches(facts("a"), now: .now) == true)
        #expect(Rule(match: .any, conditions: [no]).matches(facts("a"), now: .now) == false)
        #expect(Rule(match: .all, conditions: []).matches(facts("a"), now: .now) == false)
    }

    @Test func unreadableTextIsUnknownUnlessItDoesNotMatter() {
        let text = Condition(.contents, .contains, text: "x"), yes = Condition(.name, .contains, text: "a"), no = Condition(.name, .contains, text: "zzz")
        let locked = facts("a", contents: nil)
        #expect(Rule(match: .all, conditions: [text, yes]).matches(locked, now: .now) == nil)
        #expect(Rule(match: .all, conditions: [text, no]).matches(locked, now: .now) == false)
        #expect(Rule(match: .any, conditions: [text, yes]).matches(locked, now: .now) == true)
    }

    @Test func issues() {
        #expect(Rule().issues == [.noName, .noConditions, .noActions])
        let rule = Rule(name: "r", conditions: [.init(.name, text: " "), .init(.size, number: 0)],
                        actions: [.init(.trash), .init(.move), .init(.rename, text: "{nope}")])
        #expect(Set(rule.issues) == [.emptyValue, .badNumber, .noFolder, .unknownToken("nope"), .afterTrash])
        #expect(Rule(name: "r", conditions: [.init(.kind)], actions: [.init(.trash)]).issues.isEmpty)
    }

    @Test func anEditedRuleCountsAsNewOnlyWhenItDoesSomethingElse() {
        let old = Rule(name: "r", conditions: [.init(.kind)], actions: [.init(.trash)])
        var renamed = old; renamed.name = "other"
        #expect(renamed.replacing(old).id == old.id)
        var changed = old; changed.match = .any
        #expect(changed.replacing(old).id != old.id)
    }

    @Test func changingTheFieldKeepsTheComparisonValid() {
        var condition = Condition(.name, .beginsWith)
        condition.field = .size
        #expect(condition.comparison == .largerThan)
    }

    @Test func patterns() {
        var file = facts("Scan: 1.PDF")
        file.created = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        #expect(Pattern.fileName("{year}-{month}-{day} {name}", for: file) == "2026-03-07 Scan- 1.PDF")
        #expect(Pattern.subfolders("{year}/{month}", for: file) == ["2026", "03"])
        #expect(Pattern.subfolders("../../{ext}/./.hidden", for: file) == ["pdf", "hidden"])
        #expect(Pattern.fileName("../../etc", for: file) == "-..-etc.PDF")
        #expect(Pattern.fileName("...", for: file) == nil)
        #expect(Pattern.unknownTokens(in: "{name} {foo}") == ["foo"])
        // A file name that looks like a pattern is not filled in again.
        #expect(Pattern.fileName("{name}", for: facts("{year}.pdf")) == "{year}.pdf")
        let long = Pattern.fileName(String(repeating: "é", count: 300), for: file)!
        #expect(long.utf8.count <= 255 && long.hasSuffix(".PDF"))
    }
}
