import Foundation

/// Whether a rule is for a file.
public enum Decision: Sendable, Equatable {
    case no
    /// With what Claude said, when the rule needed that.
    case yes(ClaudeAnswer?)
    /// A fact that decides it cannot be read right now.
    case unreadable
    /// Everything on this Mac says yes, and the rest is for Claude.
    case ask(ClaudeNeed)
    /// Claude answered without being sure.
    case unsure(ClaudeAnswer)
    /// It is for Claude, and the folder shows Claude nothing.
    case forbidden
}

extension Rule {
    /// The details of a document that the names and folders of this rule use.
    public var details: [Detail] {
        let patterns = actions.filter { [.move, .copy, .rename].contains($0.kind) }.map(\.text)
        return Detail.allCases.filter { detail in patterns.contains { Pattern.details(in: $0).contains(detail) } }
    }

    public var usesClaude: Bool { conditions.contains { $0.field == .claude } || !details.isEmpty }

    /// Goes over the conditions on this Mac first. `answer` looks up what Claude
    /// said before; it never asks. That is for whoever gets `.ask` back.
    public func decide(_ facts: FileFacts, now: Date, access: ClaudeAccess = .metadata, answer: (ClaudeNeed) -> ClaudeAnswer? = { _ in nil }) -> Decision {
        guard !conditions.isEmpty else { return .no }
        let isAny = match == .any
        let forClaude = conditions.filter { $0.field == .claude }
        // The text of a file is slow to read, so those conditions come last.
        let local = conditions.filter { $0.field != .claude && $0.field != .contents } + conditions.filter { $0.field == .contents }
        var isSettled = false, isUnknown = false
        for condition in local {
            guard let holds = condition.holds(for: facts, now: now) else { isUnknown = true; continue }
            if isAny, holds { isSettled = true; break }
            if !isAny, !holds { return .no }
        }
        if !isSettled {
            if isUnknown { return .unreadable }
            if forClaude.isEmpty {
                if isAny { return .no }
                isSettled = true
            }
        }
        let questions = isSettled ? [] : forClaude.map(\.trimmed).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let need = ClaudeNeed(questions: questions, details: details)
        if need.questions.isEmpty, need.details.isEmpty { return .yes(nil) }
        guard let answer = answer(need) else { return access == .nothing ? .forbidden : .ask(need) }

        if !isSettled {
            let verdicts = forClaude.map { condition -> Bool? in
                switch answer.verdicts[condition.trimmed] {
                case .yes: condition.comparison == .saysYes
                case .no: condition.comparison == .saysNo
                default: nil
                }
            }
            if isAny {
                if !verdicts.contains(true) { return verdicts.contains(nil) ? .unsure(answer) : .no }
            } else {
                if verdicts.contains(false) { return .no }
                if verdicts.contains(nil) { return .unsure(answer) }
            }
        }
        // A name with a hole in it, or with a guess, is not what the user asked for.
        let isComplete = need.details.allSatisfy { answer.details[$0] != nil }
        return need.details.isEmpty || isComplete && answer.isSureOfDetails ? .yes(answer) : .unsure(answer)
    }

    /// The answer that makes this rule act, after the user approved it.
    public func approved(_ details: [Detail: String], reason: String = "") -> ClaudeAnswer {
        let verdicts = conditions.filter { $0.field == .claude }.map { ($0.trimmed, $0.comparison == .saysYes ? Verdict.yes : .no) }
        var clean: [Detail: String] = [:]
        for (detail, text) in details { clean[detail] = detail.clean(text) }
        return ClaudeAnswer(verdicts: Dictionary(verdicts, uniquingKeysWith: { a, _ in a }), details: clean, asked: self.details, reason: reason)
    }
}

/// What Claude, or the user in Claude's place, said about a file as it was then.
public struct KnownAnswer: Sendable {
    public var size: Int64
    public var modified: Date
    /// What Claude could see.
    public var access: ClaudeAccess
    public var answer: ClaudeAnswer
    public var isFromUser: Bool

    public init(about facts: FileFacts, access: ClaudeAccess, answer: ClaudeAnswer, isFromUser: Bool = false) {
        self.init(size: facts.size, modified: facts.modified, access: access, answer: answer, isFromUser: isFromUser)
    }

    public init(size: Int64, modified: Date, access: ClaudeAccess, answer: ClaudeAnswer, isFromUser: Bool) {
        self.size = size
        self.modified = modified
        self.access = access
        self.answer = answer
        self.isFromUser = isFromUser
    }

    /// Still about this file, and given with at least as much to go on as Claude would get now.
    func holds(for facts: FileFacts, access now: ClaudeAccess) -> Bool {
        size == facts.size && abs(modified.timeIntervalSince(facts.modified)) < 0.001 && (isFromUser || access >= now)
    }
}

/// By file id, oldest first.
public typealias Answers = [String: [KnownAnswer]]

extension Answers {
    public func find(_ need: ClaudeNeed, for facts: FileFacts, access: ClaudeAccess) -> ClaudeAnswer? {
        let fitting = (self[facts.id] ?? []).filter { $0.holds(for: facts, access: access) && $0.answer.covers(need) }
        return (fitting.last { $0.isFromUser } ?? fitting.last)?.answer
    }
}
