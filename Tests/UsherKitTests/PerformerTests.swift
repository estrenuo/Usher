import Foundation
import Testing
@testable import UsherKit

@Suite struct PerformerTests {
    let scratch: Scratch
    init() throws { scratch = try Scratch() }

    private func run(_ actions: [Action], on url: URL) throws -> (FileFacts, [Step]) {
        var facts = try #require(FileFacts(at: url)), steps: [Step] = []
        var performer = Performer(isRehearsal: false)
        try performer.perform(actions, on: &facts, steps: &steps)
        return (facts, steps)
    }

    @Test func movesWithoutOverwriting() throws {
        let file = try scratch.file("in/a.txt", "new"), out = try scratch.folder("out")
        try scratch.file("out/a.txt", "old")
        let (facts, steps) = try run([.init(.move, folder: out.path)], on: file)
        #expect(facts.fileName == "a 2.txt")
        #expect(scratch.text("out/a.txt") == "old" && scratch.text("out/a 2.txt") == "new")
        let back = try Undo.run(steps, at: facts.url.path, id: facts.id)
        #expect(back.url.path == file.path && scratch.text("in/a.txt") == "new" && scratch.text("out/a.txt") == "old")
    }

    @Test func renameNeverReplacesAFileThatJustAppeared() throws {
        let a = try scratch.file("a.txt", "a"), b = try scratch.file("b.txt", "b")
        #expect(throws: Problem.self) { try Performer.rename(a, to: b) }
        #expect(scratch.text("a.txt") == "a" && scratch.text("b.txt") == "b")
    }

    @Test func missingDestinationIsAnError() throws {
        let file = try scratch.file("a.txt"), missing = scratch.url.appending(path: "Disk").path
        #expect(throws: Problem.folderMissing(missing)) { try run([.init(.move, folder: missing)], on: file) }
        #expect(!scratch.exists("Disk") && scratch.exists("a.txt"))
    }

    @Test func subfoldersAreMadeAndRemovedByUndo() throws {
        let file = try scratch.file("a.txt"), out = try scratch.folder("out")
        let (facts, steps) = try run([.init(.move, folder: out.path, text: "x/{ext}")], on: file)
        #expect(scratch.exists("out/x/txt/a.txt"))
        _ = try Undo.run(steps, at: facts.url.path, id: facts.id)
        #expect(scratch.exists("a.txt") && !scratch.exists("out/x") && scratch.exists("out"))
    }

    @Test func chainAndUndoRestoresEverything() throws {
        let file = try scratch.file("a.txt", "x"), out = try scratch.folder("out"), copies = try scratch.folder("copies")
        try Performer.setTags(["Red", "Home"], at: file)
        let (facts, steps) = try run([.init(.addTags, text: "Usher, home"), .init(.rename, text: "b {name}"),
                                      .init(.copy, folder: copies.path), .init(.move, folder: out.path)], on: file)
        #expect(scratch.exists("out/b a.txt") && scratch.exists("copies/b a.txt"))
        #expect(FileFacts(at: facts.url)?.tags.sorted() == ["Home", "Red", "Usher"])
        let back = try Undo.run(steps, at: facts.url.path, id: facts.id)
        #expect(back.url.path == file.path && back.keptCopies.isEmpty && !scratch.exists("copies/b a.txt"))
        #expect(FileFacts(at: file)?.tags.sorted() == ["Home", "Red"])
    }

    @Test func undoKeepsAChangedCopy() throws {
        let file = try scratch.file("a.txt"), out = try scratch.folder("out")
        let (facts, steps) = try run([.init(.copy, folder: out.path)], on: file)
        try scratch.file("out/a.txt", "changed by hand")
        let back = try Undo.run(steps, at: facts.url.path, id: facts.id)
        #expect(back.keptCopies.count == 1 && scratch.text("out/a.txt") == "changed by hand")
    }

    @Test func trashAndBack() throws {
        let file = try scratch.file("usher-test-\(UUID().uuidString).txt", "keep")
        let (facts, steps) = try run([.init(.trash)], on: file)
        #expect(!FileManager.default.fileExists(atPath: file.path) && facts.url.path.contains(".Trash"))
        _ = try Undo.run(steps, at: facts.url.path, id: facts.id)
        #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
    }

    @Test func undoRefusesAnotherFile() throws {
        let file = try scratch.file("a.txt"), out = try scratch.folder("out")
        let (facts, steps) = try run([.init(.move, folder: out.path)], on: file)
        try FileManager.default.moveItem(at: facts.url, to: scratch.url.appending(path: "elsewhere.txt"))
        #expect(throws: Problem.fileMissing) { try Undo.run(steps, at: facts.url.path, id: facts.id) }
        // From another process: macOS takes a file that the same thread puts in the
        // place of one it just moved away for a new version of the same document.
        let other = try scratch.file("other.txt", "another")
        try Process.run(URL(fileURLWithPath: "/bin/cp"), arguments: [other.path, scratch.url.appending(path: "out/a.txt").path]).waitUntilExit()
        #expect(throws: Problem.changedSince) { try Undo.run(steps, at: facts.url.path, id: facts.id) }
        #expect(scratch.text("out/a.txt") == "another")
    }

    @Test func changingOnlyCapitals() throws {
        let file = try scratch.file("photo.txt")
        let (facts, _) = try run([.init(.rename, text: "Photo")], on: file)
        #expect(facts.fileName == "Photo.txt")
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.path) == ["Photo.txt"])
    }

    @Test func theIdentifierSurvivesMovingAndSafeSaving() throws {
        let file = try scratch.file("a.txt"), id = try #require(FileFacts.track(file))
        let moved = scratch.url.appending(path: "b.txt")
        try FileManager.default.moveItem(at: file, to: moved)
        #expect(FileFacts.identifier(of: moved) == id)
        let fresh = try scratch.file("fresh.txt", "saved again")
        _ = try FileManager.default.replaceItemAt(moved, withItemAt: fresh)
        #expect(FileFacts.identifier(of: moved) == id)
        try Data("atomic".utf8).write(to: moved, options: .atomic)
        #expect(FileFacts.identifier(of: moved) == id)
    }
}
