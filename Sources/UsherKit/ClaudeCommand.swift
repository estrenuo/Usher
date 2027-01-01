import Foundation

/// Whether Usher can ask Claude something.
public enum ClaudeState: Sendable, Equatable {
    case ready, missing, outdated, signedOut
    /// Signed in with something else than a Claude plan, which is billed apart.
    case noPlan
}

/// Why Claude gave no answer.
public enum ClaudeTrouble: Error, Sendable, Equatable {
    /// The command cannot be used as it is now.
    case notReady(ClaudeState)
    /// The plan has no room left for now.
    case limitReached
    case offline
    /// Claude answered, but not in the form that was asked.
    case badAnswer
}

/// The user's own `claude` command. Usher starts it, hands it text and reads a
/// filled-in form. It never sees a login: the command keeps that to itself.
public struct ClaudeCommand: Sendable {
    public static let model = "haiku"
    /// The options Usher cannot do without, all of them to keep Claude's hands off this Mac.
    static let neededOptions = ["--restricted", "--safe-mode", "--tools", "--strict-mcp-config", "--json-schema", "--no-session-persistence"]

    public var executable: URL?
    /// Put before the real arguments. Tests start a script with `/bin/sh` this way.
    public var leading: [String]
    public var timeout: TimeInterval

    public init(executable: URL?, leading: [String] = [], timeout: TimeInterval = 90) {
        self.executable = executable
        self.leading = leading
        self.timeout = timeout
    }

    /// Looks where the installers put it. An app does not get the PATH of the terminal.
    public static func installed(home: URL = .homeDirectory) -> ClaudeCommand {
        let places = [home.appending(path: ".local/bin/claude"), URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
                      URL(fileURLWithPath: "/usr/local/bin/claude"), home.appending(path: ".claude/local/claude"),
                      home.appending(path: ".npm-global/bin/claude")]
        return ClaudeCommand(executable: places.first { FileManager.default.isExecutableFile(atPath: $0.path) })
    }

    // MARK: Ready or not

    public func state() async -> ClaudeState {
        guard let help = await run(["--help"]) else { return .missing }
        let text = String(decoding: help.output, as: UTF8.self)
        guard Self.neededOptions.allSatisfy(text.contains) else { return .outdated }
        guard let status = await run(["auth", "status", "--json"]) else { return .missing }
        return Self.state(fromStatus: status.output)
    }

    /// Only these two fields are read. The answer also names the account, which is none of Usher's business.
    static func state(fromStatus data: Data) -> ClaudeState {
        struct Status: Decodable { var loggedIn: Bool; var authMethod: String? }
        guard let status = try? JSONDecoder().decode(Status.self, from: data) else { return .outdated }
        guard status.loggedIn else { return .signedOut }
        return status.authMethod == "claude.ai" ? .ready : .noPlan
    }

    // MARK: Asking

    /// Claude gets no tools, no settings, no memory and no servers. All it can do is fill in the form.
    static func arguments(instructions: String, form: String) -> [String] {
        ["-p", "--model", model, "--tools", "", "--restricted", "--strict-mcp-config", "--safe-mode", "--disable-slash-commands",
         "--no-session-persistence", "--output-format", "json", "--system-prompt", instructions, "--json-schema", form]
    }

    /// Returns the filled-in form as JSON. `input` goes in through standard
    /// input, so other programs cannot read it in the list of processes.
    public func ask(instructions: String, input: String, form: String) async throws(ClaudeTrouble) -> Data {
        guard let result = await run(Self.arguments(instructions: instructions, form: form), input: Data(input.utf8)) else {
            throw .notReady(.missing)
        }
        if result.timedOut { throw .offline }
        return try Self.form(in: result.output, errors: result.errors)
    }

    static func form(in output: Data, errors: String) throws(ClaudeTrouble) -> Data {
        guard let answer = (try? JSONSerialization.jsonObject(with: output)) as? [String: Any] else {
            throw errors.contains("unknown option") ? .notReady(.outdated) : .badAnswer
        }
        if answer["is_error"] as? Bool == true {
            throw trouble(status: answer["api_error_status"] as? Int, text: answer["result"] as? String ?? "")
        }
        guard let form = answer["structured_output"] as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: form) else {
            throw .badAnswer
        }
        return data
    }

    private static func trouble(status: Int?, text: String) -> ClaudeTrouble {
        let text = text.lowercased()
        func says(_ words: String...) -> Bool { words.contains(where: text.contains) }
        switch status {
        case 429?: return .limitReached
        case 401?, 403?: return .notReady(.signedOut)
        case let code? where code >= 500: return .offline
        default: break
        }
        if says("not logged in", "/login", "expired") { return .notReady(.signedOut) }
        if says("limit") { return .limitReached }
        if says("connect", "network", "internet", "enotfound", "timed out", "timeout", "overloaded") { return .offline }
        return .badAnswer
    }

    // MARK: Running

    struct Result: Sendable {
        var output: Data
        var errors: String
        var timedOut: Bool
    }

    /// Only what the command needs to find itself, its login and the network. An
    /// API key in the environment would send a bill, so it stays out.
    static func environment(from all: [String: String], home: URL = .homeDirectory) -> [String: String] {
        let passed = ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "CLAUDE_CONFIG_DIR", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY"]
        var some = all.filter { passed.contains($0.key) }
        some["PATH"] = "\(home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        return some
    }

    /// nil when the command cannot be started.
    private func run(_ arguments: [String], input: Data = Data()) async -> Result? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: self.runAndWait(arguments, input: input)) }
        }
    }

    private func runAndWait(_ arguments: [String], input: Data) -> Result? {
        guard let executable else { return nil }
        // An empty folder, so there is no project around for the command to read.
        let folder = FileManager.default.temporaryDirectory.appending(path: "Usher-claude", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process(), stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = executable
        process.arguments = leading + arguments
        process.environment = Self.environment(from: ProcessInfo.processInfo.environment)
        process.currentDirectoryURL = folder
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        // A command that quits early would otherwise take Usher down with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return nil }

        let late = Flag()
        let stop = DispatchWorkItem {
            late.raise()
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        // Both pipes are read while the input is written, so none of the three can fill up and block.
        let output = Collected(), errors = Collected(), reading = DispatchGroup()
        DispatchQueue.global().async(group: reading) { output.data = stdout.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async(group: reading) { errors.data = stderr.fileHandleForReading.readDataToEndOfFile() }
        try? stdin.fileHandleForWriting.write(contentsOf: input)
        try? stdin.fileHandleForWriting.close()
        reading.wait()
        process.waitUntilExit()
        stop.cancel()
        return Result(output: output.data, errors: String(decoding: errors.data, as: UTF8.self), timedOut: late.isRaised)
    }
}

/// Filled by one thread and read by another after a DispatchGroup says it is done.
private final class Collected: @unchecked Sendable { var data = Data() }

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isRaised: Bool { lock.withLock { value } }
    func raise() { lock.withLock { value = true } }
}
