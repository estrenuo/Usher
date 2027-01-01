import AppKit
import SwiftData
import UsherKit

extension SelfTest {
    /// Stands in for the `claude` command, so the self-test costs no quota.
    struct FakeClaude {
        let root = URL(fileURLWithPath: "/tmp/Usher-selftest-claude-\(UUID().uuidString)", isDirectory: true)
        let command: ClaudeCommand

        init() {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let script = root.appending(path: "claude.sh")
            try? Data("""
                here=$(dirname "$0")
                echo x >> "$here/calls"
                cat > "$here/input"
                cat "$here/answer"
                """.utf8).write(to: script)
            command = ClaudeCommand(executable: URL(fileURLWithPath: "/bin/sh"), leading: [script.path], timeout: 10)
        }

        func answers(_ form: String) { write(#"{"is_error":false,"structured_output":\#(form)}"#) }
        func fails(_ text: String) { write(#"{"is_error":true,"api_error_status":null,"result":"\#(text)"}"#) }
        private func write(_ text: String) { try? Data(text.utf8).write(to: root.appending(path: "answer")) }

        var calls: Int { read("calls").split(separator: "\n").count }
        var input: String { read("input") }
        private func read(_ name: String) -> String { (try? String(contentsOf: root.appending(path: name), encoding: .utf8)) ?? "" }
        func end() { try? FileManager.default.removeItem(at: root) }
    }

    static func checkDescribe(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        let fake = FakeClaude(), before = model.claude.command
        model.claude.command = fake.command
        bench.write("a.txt")
        func answer(_ action: String) {
            fake.answers("""
                {"name":"Notes","match":"all","conditions":[{"field":"fileExtension","comparison":"equals","text":"txt","number":0,"kind":"other"}],
                 "actions":[{"kind":"\(action)","folder":"out","text":""}]}
                """)
        }
        answer("shred")
        model.describeRule()
        do throws(ClaudeTrouble) {
            try await model.draftRule(from: "Shred my notes", in: bench.folder.uid)
            check("a rule with an unknown action is refused", false)
        } catch {
            check("a rule with an unknown action is refused", error == .badAnswer && bench.folder.rules.count == 1)
        }
        answer("move")
        try? await model.draftRule(from: "Move my notes to out", in: bench.folder.uid)
        if case .editor(_, let rule, let isNew, let note)? = model.sheet {
            check("a sentence opens as a new rule in the editor", isNew && note == nil && rule.issues.isEmpty && rule.actions[0].folder == bench.root.appending(path: "out").path)
            model.store(rule, replacing: rule, in: bench.folder.uid)
            check("the drafted rule is kept, and off", bench.folder.rules.last?.name == "Notes" && bench.folder.rules.last?.isOn == false)
            check("its preview opens", await wait(3) { if case .preview = model.sheet { true } else { false } })
            try? await Task.sleep(for: .seconds(3))
            check("and it has moved nothing", bench.has("in/a.txt"))
        } else {
            check("a sentence opens as a new rule in the editor", false)
        }
        model.sheet = nil
        try? await Task.sleep(for: .seconds(1))
        model.claude.command = before
        bench.end()
        fake.end()
    }

    /// The bench with a rule that asks Claude, and a folder name from the sender.
    private static func askingRule(_ bench: Bench) -> Rule {
        Rule(name: "Invoices", conditions: [Condition(.fileExtension, .equals, text: "txt"), Condition(.claude, .saysYes, text: "an invoice")],
             actions: [Action(.move, folder: bench.root.appending(path: "out").path, text: "{sender}")])
    }

    private static func form(_ verdict: String, sender: String = "Northwind", sure: Bool = true) -> String {
        #"{"answer_1":"\#(verdict)","sender":"\#(sender)","details_sure":\#(sure),"reason":"Seen in the name."}"#
    }

    static func checkClaude(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        let fake = FakeClaude(), claude = model.claude, before = claude.command
        claude.command = fake.command
        let rule = askingRule(bench)
        bench.folder.rules = [rule]
        model.save()

        bench.write("a.txt")
        bench.write("b.md")
        guard let open = try? await model.watcher.preview(rule, in: bench.folder.plan) else { return check("the preview works", false) }
        check("the preview does not ask Claude by itself", open.count == 1 && open[0].undecided != nil && fake.calls == 0)
        fake.answers(form("yes"))
        let stopped = await claude.ask(about: open, folderID: bench.folder.uid, access: bench.folder.claudeAccess) {}
        let seen = try? await model.watcher.preview(rule, in: bench.folder.plan)
        check("asked from the preview, it shows where the file goes", stopped == nil && seen?.first?.final.url.path.hasSuffix("out/Northwind/a.txt") == true && bench.has("in/a.txt"))
        check("Claude sees no text when the folder says so", fake.input.contains("a.txt") && !fake.input.contains(#""text""#))
        model.turnOn(rule, in: bench.folder.uid, for: .allFiles(chosen: Set(open.map(\.id)), leaveAlone: []))
        check("the real run does the same and does not ask again", await wait { bench.has("out/Northwind/a.txt") } && fake.calls == 1)

        bench.write("c.txt")
        check("a new file is asked about and sorted", await wait { bench.has("out/Northwind/c.txt") } && fake.calls == 2)
        fake.answers(form("no"))
        bench.write("d.txt")
        _ = await wait { fake.calls == 3 }
        try? await Task.sleep(for: .seconds(3))
        check("after a no the file stays, and is not asked about again", bench.has("in/d.txt") && fake.calls == 3 && bench.has("in/b.md"))

        claude.command = before
        bench.end()
        fake.end()
    }

    static func checkQueue(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        let fake = FakeClaude(), claude = model.claude, before = claude.command
        claude.command = fake.command
        let rule = askingRule(bench)
        bench.folder.rules = [rule, Rule(name: "Rest", isOn: true, conditions: [Condition(.fileExtension, .equals, text: "txt")], actions: [Action(.trash)])]
        model.save()
        model.turnOn(rule, in: bench.folder.uid, for: .onlyNewFiles)
        try? await Task.sleep(for: .seconds(1.1))

        for (name, trouble) in [("offline", "API Error: Connection refused"), ("out of room", "You've hit your session limit")] {
            fake.fails(trouble)
            let calls = fake.calls
            bench.write("usher \(name).txt")
            _ = await wait { fake.calls > calls }
            bench.write("usher \(name) 2.txt")
            try? await Task.sleep(for: .seconds(3.5))
            check("\(name): both files wait, and Claude is not asked again", claude.items(.waiting).count == 2 && fake.calls == calls + 1
                  && bench.has("in/usher \(name).txt") && bench.has("in/usher \(name) 2.txt"), "\(claude.items(.waiting).count) wait, \(fake.calls - calls) calls")
            fake.answers(form("yes"))
            claude.retry()
            check("\(name): later they are sorted", await wait { bench.has("out/Northwind/usher \(name).txt") && bench.has("out/Northwind/usher \(name) 2.txt") })
        }

        let usual = claude.maximum, calls = fake.calls
        claude.maximum = claude.gate.used() + 1
        for index in 1...3 { bench.write("usher many \(index).txt") }
        _ = await wait { bench.has("out/Northwind/usher many 1.txt") }
        try? await Task.sleep(for: .seconds(1))
        check("over the daily maximum files wait", fake.calls == calls + 1 && claude.items(.waiting).count == 2 && claude.gate.wait()?.reason == .maximum)
        model.page = .review
        model.selectedItem = claude.items(.waiting).first { $0.fileName == "usher many 3.txt" }?.uid
        model.itemDetails[.sender] = "Fabrikam"
        model.approveItem()
        check("a waiting file can be decided without Claude", await wait { bench.has("out/Fabrikam/usher many 3.txt") } && fake.calls == calls + 1)
        claude.maximum = usual
        check("with a higher maximum the rest follows", await wait { bench.has("out/Northwind/usher many 2.txt") })

        claude.command = before
        bench.end()
        fake.end()
    }

    static func checkReview(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        let fake = FakeClaude(), claude = model.claude, before = claude.command
        claude.command = fake.command
        bench.folder.rules = [askingRule(bench), Rule(name: "Rest", isOn: true, conditions: [Condition(.name, .contains, text: "unsure")], actions: [Action(.trash)])]
        model.save()
        model.turnOn(bench.folder.rules[0], in: bench.folder.uid, for: .onlyNewFiles)
        try? await Task.sleep(for: .seconds(1.1))

        fake.answers(form("unsure", sender: "", sure: false))
        for name in ["usher unsure 1.txt", "usher unsure 2.txt"] { bench.write(name) }
        let isListed = await wait { claude.items(.review).count == 2 }
        try? await Task.sleep(for: .seconds(3))
        check("an unsure answer moves nothing, and no lower rule takes the file", isListed && bench.has("in/usher unsure 1.txt") && bench.has("in/usher unsure 2.txt"))
        check("and it is asked only once", fake.calls == 2)

        func select(_ name: String) { model.page = .review; model.selectedItem = claude.items(.review).first { $0.fileName == name }?.uid }
        select("usher unsure 1.txt")
        check("with a detail missing it cannot be approved", !model.canApprove)
        model.itemDetails[.sender] = "Fabrikam"
        let shown = await model.proposal()
        check("with the detail filled in, the proposal shows where it goes", model.canApprove && shown?.final.url.path.hasSuffix("out/Fabrikam/usher unsure 1.txt") == true && bench.has("in/usher unsure 1.txt"))
        model.approveItem()
        check("approved, it goes there", await wait { bench.has("out/Fabrikam/usher unsure 1.txt") })
        if let entry = entries(model).first(where: { $0.fileName == "usher unsure 1.txt" }) {
            model.undo(entry)
            check("an approved file can be put back", await wait { bench.has("in/usher unsure 1.txt") })
        } else {
            check("an approved file is in the activity", false)
        }
        select("usher unsure 2.txt")
        model.rejectItem()
        model.watcher.check()
        try? await Task.sleep(for: .seconds(4))
        check("a rejected file stays, off the list, and no other rule takes it", bench.has("in/usher unsure 2.txt") && claude.items(.review).isEmpty)
        check("nothing was asked again", fake.calls == 2)

        bench.write("usher unsure 3.txt")
        _ = await wait { claude.items(.review).count == 1 }
        try? FileManager.default.removeItem(at: bench.root.appending(path: "in/usher unsure 3.txt"))
        check("a file that is gone leaves the list", await wait { claude.items(.review).isEmpty })
        claude.command = before
        bench.end()
        fake.end()
    }

    static func checkScans(model: AppModel) async {
        guard let bench = Bench(model) else { return check("a folder can be added", false) }
        let rule = Rule(name: "Travel", conditions: [Condition(.contents, .contains, text: "boarding pass")],
                        actions: [Action(.move, folder: bench.root.appending(path: "out").path)])
        bench.folder.rules = [rule]
        model.save()
        func shoot(_ text: String, _ name: String) {
            let image = NSImage(size: NSSize(width: 900, height: 300), flipped: false) { box in
                NSColor.white.setFill()
                box.fill()
                NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black]).draw(at: NSPoint(x: 40, y: 120))
                return true
            }
            guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: bench.root.appending(path: "in/\(name)"))
        }
        shoot("Boarding pass to Lisbon", "shot 1.png")
        shoot("Shopping list", "shot 2.png")
        let seen = try? await model.watcher.preview(rule, in: bench.folder.plan)
        check("the preview finds a screenshot by its text", seen?.map(\.original.fileName) == ["shot 1.png"])
        model.turnOn(rule, in: bench.folder.uid, for: .allFiles(chosen: Set((seen ?? []).map(\.id)), leaveAlone: []))
        check("and the real run moves only that one", await wait { bench.has("out/shot 1.png") } && bench.has("in/shot 2.png"))
        bench.end()
    }
}
