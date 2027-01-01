import Foundation

/// Decides whether a file may go to Claude now. Files that may not stay where
/// they are, in the queue, and nothing about them is lost.
public struct ClaudeGate: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// The daily maximum is used up.
        case maximum
        case trouble(ClaudeTrouble)
    }

    public static let usualMaximum = 100

    /// Files a day.
    public var maximum: Int
    public private(set) var day: Date
    private var count: Int
    private var trouble: ClaudeTrouble?
    private var closedUntil: Date = .distantPast

    public init(maximum: Int = usualMaximum, day: Date = .now, used: Int = 0) {
        self.maximum = maximum
        self.day = day
        count = used
    }

    public func used(now: Date = .now, calendar: Calendar = .current) -> Int {
        calendar.isDate(day, inSameDayAs: now) ? count : 0
    }

    /// nil when a file may go, otherwise why not and when to try again.
    public func wait(now: Date = .now, calendar: Calendar = .current) -> (reason: Reason, until: Date)? {
        if let trouble, closedUntil > now { return (.trouble(trouble), closedUntil) }
        if used(now: now, calendar: calendar) >= maximum {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
            return (.maximum, tomorrow)
        }
        return nil
    }

    /// Claude looked at a file.
    public mutating func note(asked now: Date = .now, calendar: Calendar = .current) {
        count = used(now: now, calendar: calendar) + 1
        day = now
        trouble = nil
    }

    /// True when the file has to wait for a better moment. False when only this answer was bad.
    public mutating func note(_ trouble: ClaudeTrouble, now: Date = .now, calendar: Calendar = .current) -> Bool {
        let pause: TimeInterval
        switch trouble {
        case .badAnswer:
            // It did cost something.
            note(asked: now, calendar: calendar)
            return false
        case .limitReached: pause = 1_800
        case .offline: pause = 300
        case .notReady: pause = 600
        }
        self.trouble = trouble
        closedUntil = now.addingTimeInterval(pause)
        return true
    }

    /// The user wants to try now. The daily maximum still counts.
    public mutating func open() { trouble = nil }
}
