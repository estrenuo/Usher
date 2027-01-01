import Foundation
import Testing
@testable import UsherKit

@Suite struct ClaudeCommandTests {
    @Test func readyMissingSignedOutAndOutdatedAreToldApart() async throws {
        #expect(await ClaudeCommand(executable: nil).state() == .missing)
        #expect(await ClaudeCommand(executable: URL(fileURLWithPath: "/nothing/claude")).state() == .missing)
        let ready = try FakeClaude(), out = try FakeClaude(signedIn: #"{"loggedIn":false,"authMethod":"none"}"#)
        let old = try FakeClaude(options: "--print --model")
        // Anything but a plan sends a bill.
        let key = try FakeClaude(signedIn: #"{"loggedIn":true,"authMethod":"api_key"}"#)
        for (fake, state) in [(ready, ClaudeState.ready), (out, .signedOut), (old, .outdated), (key, .noPlan)] {
            #expect(await fake.command.state() == state)
            #expect(fake.calls == 0)
        }
    }

    @Test func noKeyAndNoOtherSettingReachesTheCommand() {
        let all = ["HOME": "/h", "ANTHROPIC_API_KEY": "k", "ANTHROPIC_BASE_URL": "u", "CLAUDE_CODE_USE_BEDROCK": "1", "PATH": "/evil"]
        let some = ClaudeCommand.environment(from: all, home: URL(fileURLWithPath: "/h"))
        #expect(Set(some.keys) == ["HOME", "PATH"] && some["PATH"]?.contains("/evil") == false)
    }

    @Test func claudeGetsNoTools() {
        let arguments = ClaudeCommand.arguments(instructions: "i", form: "{}")
        #expect(arguments[arguments.firstIndex(of: "--tools")! + 1] == "")
        #expect(ClaudeCommand.neededOptions.allSatisfy(arguments.contains))
    }

    @Test func theInputGoesInUnseenAndTheFormComesBack() async throws {
        let fake = try FakeClaude()
        try fake.answers(#"{"a":"b"}"#)
        let long = String(repeating: "secret text ", count: 20_000)
        let form = try await fake.command.ask(instructions: "judge", input: long, form: "{}")
        #expect(try JSONDecoder().decode([String: String].self, from: form) == ["a": "b"])
        #expect(fake.scratch.text("input") == long && fake.scratch.text("arguments")?.contains("secret") == false)
        #expect(fake.scratch.text("environment")?.contains("ANTHROPIC") == false)
    }

    @Test(arguments: [("You've hit your limit", "429", ClaudeTrouble.limitReached), ("You've hit your session limit", "null", .limitReached),
                      ("Not logged in · Please run /login", "null", .notReady(.signedOut)), ("Unauthorized", "401", .notReady(.signedOut)),
                      ("API Error: Connection refused (ECONNREFUSED)", "null", .offline), ("Overloaded", "529", .offline), ("Something odd", "null", .badAnswer)])
    func troublesAreToldApart(_ text: String, _ status: String, _ trouble: ClaudeTrouble) async throws {
        let fake = try FakeClaude()
        try fake.fails(text, status: status)
        await #expect(throws: trouble) { try await fake.command.ask(instructions: "", input: "x", form: "{}") }
    }

    @Test func anAnswerWithoutTheFormIsRefused() async throws {
        let fake = try FakeClaude()
        try fake.scratch.file("answer", #"{"is_error":false,"result":"Sure, I moved it."}"#)
        await #expect(throws: ClaudeTrouble.badAnswer) { try await fake.command.ask(instructions: "", input: "x", form: "{}") }
        try fake.scratch.file("answer", "")
        try fake.scratch.file("complaint", "error: unknown option '--restricted'")
        await #expect(throws: ClaudeTrouble.notReady(.outdated)) { try await fake.command.ask(instructions: "", input: "x", form: "{}") }
    }

    @Test func aCommandThatHangsIsStopped() async throws {
        let fake = try FakeClaude(timeout: 0.5)
        try fake.scratch.file("slow")
        await #expect(throws: ClaudeTrouble.offline) { try await fake.command.ask(instructions: "", input: "x", form: "{}") }
    }
}
