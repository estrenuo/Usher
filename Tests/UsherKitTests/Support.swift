import Foundation
@testable import UsherKit

/// A folder in the temporary directory that is removed afterwards.
final class Scratch: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "usher-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ path: String, _ text: String = "text") throws -> URL {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    func folder(_ path: String) throws -> URL {
        let folder = url.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url.appending(path: path).path) }
    func text(_ path: String) -> String? { try? String(contentsOf: url.appending(path: path), encoding: .utf8) }
}

func facts(_ name: String, size: Int64 = 0, age days: Double = 0, tags: [String] = [], sources: [String] = [],
           contents: String? = "") -> FileFacts {
    let date = Date.now.addingTimeInterval(-days * 86_400)
    return FileFacts(id: name, url: URL(fileURLWithPath: "/tmp/x/\(name)"), size: size, created: date, modified: date, added: date,
                     tags: tags, sources: sources, contents: { contents })
}

/// Collects what the sorter reports, and keeps the history the app would keep.
actor Log {
    private(set) var outcomes: [Outcome] = []
    private(set) var history: History = [:]

    func add(_ outcome: Outcome) {
        outcomes.append(outcome)
        for run in outcome.runs { history[run.idAfter, default: []].insert(run.ruleID) }
    }
}

extension Sorter {
    /// Two rounds, far enough apart for files to settle.
    func sortSettled(_ plan: FolderPlan, _ log: Log, from start: Date = .now) async throws {
        _ = try await sort(plan, history: await log.history, now: start) { await log.add($0) }
        _ = try await sort(plan, history: await log.history, now: start.addingTimeInterval(5)) { await log.add($0) }
    }
}
