import Foundation
@testable import UsherKit

/// Stands in for the `claude` command, so tests cost no quota. It answers with
/// what is in `answer`, and keeps what it was asked.
struct FakeClaude {
    let scratch: Scratch
    let command: ClaudeCommand

    init(signedIn: String = #"{"loggedIn":true,"authMethod":"claude.ai"}"#, options: String = ClaudeCommand.neededOptions.joined(separator: " "),
         timeout: TimeInterval = 10) throws {
        scratch = try Scratch()
        try scratch.file("status", signedIn)
        try scratch.file("help", options)
        let script = try scratch.file("claude.sh", #"""
        here=$(dirname "$0")
        case "$1" in
          --help) cat "$here/help"; exit;;
          auth) cat "$here/status"; exit;;
        esac
        echo x >> "$here/calls"
        printf '%s\n' "$@" > "$here/arguments"
        env > "$here/environment"
        cat > "$here/input"
        [ -f "$here/slow" ] && exec sleep 30
        [ -f "$here/complaint" ] && cat "$here/complaint" >&2
        cat "$here/answer"
        """#)
        command = ClaudeCommand(executable: URL(fileURLWithPath: "/bin/sh"), leading: [script.path], timeout: timeout)
    }

    func answers(_ form: String) throws { try scratch.file("answer", #"{"is_error":false,"structured_output":\#(form)}"#) }
    func fails(_ text: String, status: String = "null") throws {
        try scratch.file("answer", #"{"is_error":true,"api_error_status":\#(status),"result":"\#(text)"}"#)
    }

    var calls: Int { (scratch.text("calls") ?? "").split(separator: "\n").count }
}
