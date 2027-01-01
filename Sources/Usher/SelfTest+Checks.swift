import AppKit
import SwiftData
import UsherKit

extension SelfTest {
    /// A fresh watched folder and a destination in /tmp, with one rule: text files go to the destination.
    private struct Bench {
        let root = URL(fileURLWithPath: "/tmp/Usher-selftest-\(UUID().uuidString)", isDirectory: true)
        let model: AppModel
        let folder: WatchedFolder
        let rule: Rule

        init?(_ model: AppModel) {
            self.model = model
            for name in ["in", "out"] {
                try? FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true)
            }
            model.addFolder(root.appending(path: "in"))
            guard let folder = model.currentFolder else { return nil }
            self.folder = folder
            rule = Rule(name: "Texts", conditions: [Condition(.fileExtension, .equals, text: "txt")],
                        actions: [Action(.move, folder: root.appending(path: "out").path)])
            folder.rules = [rule]
            model.save()
        }

        func write(_ name: String) { try? Data("text".utf8).write(to: root.appending(path: "in/\(name)")) }
        func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appending(path: path).path) }

        func end() {
            model.removeFolder(folder)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func wait(_ seconds: Double = 12, until done: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return done()
    }

    private static func entries(_ model: AppModel) -> [ActivityEntry] {
        (try? model.container.mainContext.fetch(FetchDescriptor<ActivityEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
    }

    static func checkFolders(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        let count = model.folders().count
        model.addFolder(bench.root.appending(path: "in"))
        model.addFolder(URL(fileURLWithPath: bench.root.appending(path: "in").path + "/"))
        check("adding the same folder again keeps one", model.folders().count == count)
        check("the rules survive being saved", model.currentFolder?.rules == [bench.rule])
        check("Claude sees no text of a new folder", bench.folder.plan.claudeAccess == .metadata)
        bench.folder.claudeAccess = .contents
        model.save()
        check("what Claude may see is kept per folder", bench.folder.plan.claudeAccess == .contents
            && model.folders().filter { $0.claudeAccess == .contents }.count == 1)
        bench.end()
        check("a removed folder leaves the list", model.folders().count == count - 1)
    }

    static func checkSorting(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        bench.write("before.txt")
        model.turnOn(bench.rule, in: bench.folder.uid, for: .onlyNewFiles)
        try? await Task.sleep(for: .seconds(1.1))
        bench.write("after.txt")
        check("a new file is sorted without a click", await wait { bench.has("out/after.txt") })
        try? await Task.sleep(for: .seconds(3))
        check("Only New Files leaves an existing file alone", bench.has("in/before.txt"))

        if let entry = entries(model).first(where: { $0.fileName == "after.txt" }) {
            model.undo(entry)
            check("undo puts the file back", await wait { bench.has("in/after.txt") })
            try? await Task.sleep(for: .seconds(4))
            check("an undone file is not sorted again", bench.has("in/after.txt") && entry.status == .undone)
        } else {
            check("the file is in the activity", false)
        }

        model.togglePause()
        bench.write("paused.txt")
        try? await Task.sleep(for: .seconds(4))
        check("paused, a new file stays put", bench.has("in/paused.txt"))
        model.togglePause()
        check("after resuming it is sorted", await wait { bench.has("out/paused.txt") })

        // Started with `open`, the app has only its own rights here, also to the Trash.
        bench.folder.rules = [Rule(name: "Trash", isOn: true, conditions: [Condition(.fileExtension, .equals, text: "old")], actions: [Action(.trash)])]
            + bench.folder.rules
        model.save()
        bench.write("usher-selftest.old")
        check("a rule can trash a file", await wait { !bench.has("in/usher-selftest.old") })
        try? await Task.sleep(for: .seconds(1))
        if let entry = entries(model).first(where: { $0.fileName == "usher-selftest.old" }) {
            model.undo(entry)
            check("undo takes it out of the Trash again", await wait(5) { bench.has("in/usher-selftest.old") }, model.message ?? "")
            model.message = nil
        }

        MainWindow.find()?.performClose(nil)
        bench.write("closed.txt")
        check("with the window closed a new file is sorted", await wait { bench.has("out/closed.txt") })
        MainWindow.show()
        bench.end()
    }

    static func checkPreview(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        bench.write("a.txt")
        bench.write("b.txt")
        guard let outcomes = try? await model.watcher.preview(bench.rule, in: bench.folder.plan) else { return check("the preview works", false) }
        check("the preview lists both files and moves none", outcomes.count == 2 && bench.has("in/a.txt") && bench.has("in/b.txt"))
        let keep = outcomes.filter { $0.original.fileName == "b.txt" }.map(\.original)
        model.turnOn(bench.rule, in: bench.folder.uid, for: .allFiles(chosen: [outcomes[0].id], leaveAlone: keep))
        check("the checked file goes where the preview said", await wait { FileManager.default.fileExists(atPath: outcomes[0].final.url.path) })
        try? await Task.sleep(for: .seconds(4))
        check("the unchecked file is left alone afterwards", bench.has("in/b.txt"))

        var edited = bench.folder.rules[0]
        edited.actions = [Action(.trash)]
        model.store(edited, replacing: bench.folder.rules[0], in: bench.folder.uid)
        check("a rule that now does something else is off until its preview", bench.folder.rules[0].isOn == false && bench.has("in/b.txt"))
        check("and the preview opens", await wait(3) { if case .preview = model.sheet { true } else { false } })
        model.sheet = nil
        try? await Task.sleep(for: .seconds(1))
        bench.end()
        await checkEmptyPreview(model: model)
    }

    /// What the Turn On button does when the preview has no files.
    private static func checkEmptyPreview(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        bench.write("here.md")
        let outcomes = try? await model.watcher.preview(bench.rule, in: bench.folder.plan)
        check("the preview is empty when no file matches", outcomes?.isEmpty == true)
        model.turnOn(bench.rule, in: bench.folder.uid, for: .allFiles(chosen: [], leaveAlone: []))
        try? await Task.sleep(for: .seconds(3))
        check("turned on without files, the rule leaves the others alone", bench.has("in/here.md"))
        try? FileManager.default.moveItem(at: bench.root.appending(path: "in/here.md"), to: bench.root.appending(path: "in/here.txt"))
        check("and takes a file that matches later", await wait { bench.has("out/here.txt") })
        bench.end()
    }

    static func checkWindow(model: AppModel) async {
        guard let window = MainWindow.find() else { return check("the main window is found", false) }
        var worked = true
        for _ in 0..<20 {
            window.performClose(nil)
            worked = worked && !window.isVisible
            MainWindow.show()
            model.page = model.page == .activity ? model.folders().first.map { .folder($0.uid) } ?? .activity : .activity
            try? await Task.sleep(for: .milliseconds(50))
            worked = worked && window.isVisible
        }
        check("closing and reopening the window 20 times works", worked)
    }

    /// Every word of a rule has a Dutch text. Words that are the same in both languages are listed.
    static func checkWords() {
        let same: Set<String> = ["PDF", "Document", "Spreadsheet", "Audio", "Video", "Tags", "is"]
        guard let path = Bundle.main.path(forResource: "nl", ofType: "lproj"), let dutch = Bundle(path: path) else {
            return check("the Dutch texts are in the app", false)
        }
        guard Bundle.main.preferredLocalizations.first == "en" else { return print("SKIP words: run the self-test in English") }
        let words = Condition.Field.allCases.map(\.title) + Condition.Comparison.allCases.map(\.title) + FileKind.allCases.map(\.title)
            + Action.Kind.allCases.map(\.title) + Rule.Match.allCases.map(\.title) + ClaudeAccess.allCases.map(\.title)
        let missing = words.filter { !same.contains($0) && dutch.localizedString(forKey: $0, value: nil, table: nil) == $0 }
        check("every word of a rule has a Dutch text", missing.isEmpty, missing.joined(separator: ", "))
    }
}
