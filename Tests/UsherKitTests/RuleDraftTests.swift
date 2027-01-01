import Foundation
import Testing
@testable import UsherKit

@Suite struct RuleDraftTests {
    let scratch: Scratch, folders: FolderFinder

    init() throws {
        scratch = try Scratch()
        _ = try scratch.folder("Documents/Invoices")
        folders = FolderFinder(known: [try scratch.folder("Work/Archive").path], home: scratch.url)
    }

    private func draft(field: String = #""field":"kind""#, comparison: String = "equals", action: String = "move", folder: String = "Documents/Invoices", extra: String = "") throws -> RuleDraft {
        try RuleDraft(from: Data("""
            {"name":"Invoices","match":"all","conditions":[{\(field),"comparison":"\(comparison)","text":"","number":0,"kind":"pdf"}],
             "actions":[{"kind":"\(action)","folder":"\(folder)","text":"{year}"}]\(extra)}
            """.utf8), folders: folders)
    }

    @Test func aSentenceBecomesARuleThatIsOff() throws {
        let draft = try draft()
        #expect(!draft.rule.isOn && draft.rule.issues.isEmpty && draft.unknownFolders.isEmpty)
        #expect(draft.rule.conditions.map(\.kind) == [.pdf] && draft.rule.actions[0].folder == scratch.url.appending(path: "Documents/Invoices").standardizedFileURL.path)
    }

    @Test func anythingUnknownIsRefused() {
        #expect(throws: ClaudeTrouble.badAnswer) { try draft(field: #""field":"owner""#) }
        #expect(throws: ClaudeTrouble.badAnswer) { try draft(comparison: "largerThan") }
        #expect(throws: ClaudeTrouble.badAnswer) { try draft(action: "runScript") }
        #expect(throws: ClaudeTrouble.badAnswer) { try draft(field: #""field":"kind","script":"x""#) }
        #expect(throws: ClaudeTrouble.badAnswer) { try draft(extra: #","isOn":true"#) }
        #expect(throws: ClaudeTrouble.badAnswer) { try RuleDraft(from: Data("{}".utf8), folders: folders) }
    }

    @Test func aFolderThatIsNotThereIsLeftToTheUser() throws {
        let draft = try draft(folder: "Documents/Taxes")
        #expect(draft.unknownFolders == ["Documents/Taxes"] && draft.rule.issues == [.noFolder])
    }

    @Test func foldersAreFoundByTheNamePeopleGiveThem() throws {
        let work = scratch.url.appending(path: "Work/Archive").standardizedFileURL.path
        #expect(folders.find("archive") == work && folders.find(" “Archive” ") == work && folders.find("~/Work/Archive") == work && folders.find(work) == work)
        #expect(folders.find("Work") == nil && folders.find("Archive/../..") == nil && folders.find("") == nil)
        let twice = FolderFinder(known: [work, try scratch.folder("Home/Archive").path], home: scratch.url)
        #expect(twice.find("Archive") == nil)
    }

    @Test func claudeGetsOnlyTheSentence() async throws {
        let fake = try FakeClaude()
        try fake.answers(#"{"name":"n","match":"any","conditions":[],"actions":[]}"#)
        _ = try await RuleDraft.ask(fake.command, for: "Move PDFs to Archive", folders: folders)
        #expect(fake.scratch.text("input") == "Move PDFs to Archive")
        #expect(fake.scratch.text("arguments")?.contains(scratch.url.path) == false)
    }

    /// The form and the explanation name everything a rule can hold.
    @Test func theFormIsComplete() {
        for name in Condition.Field.allCases.map(\.rawValue) + Condition.Comparison.allCases.map(\.rawValue) + Action.Kind.allCases.map(\.rawValue) {
            #expect(RuleDraft.form.contains("\"\(name)\"") && RuleDraft.instructions.contains(name), "\(name)")
        }
    }
}
