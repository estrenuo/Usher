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
}
