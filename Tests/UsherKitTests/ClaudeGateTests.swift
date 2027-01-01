import Foundation
import Testing
@testable import UsherKit

@Suite struct ClaudeGateTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var noon: Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))! }

    @Test func overTheMaximumAFileWaitsUntilTheNextDay() throws {
        var gate = ClaudeGate(maximum: 2, day: noon)
        for _ in 1...2 {
            #expect(gate.wait(now: noon, calendar: calendar) == nil)
            gate.note(asked: noon, calendar: calendar)
        }
        let wait = try #require(gate.wait(now: noon, calendar: calendar))
        #expect(wait.reason == .maximum)
        #expect(wait.until == calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        #expect(gate.wait(now: wait.until, calendar: calendar) == nil && gate.used(now: wait.until, calendar: calendar) == 0)
    }

    @Test func aHigherMaximumOpensItAndZeroClosesIt() {
        var gate = ClaudeGate(maximum: 1, day: noon, used: 1)
        #expect(gate.wait(now: noon, calendar: calendar)?.reason == .maximum)
        gate.maximum = 2
        #expect(gate.wait(now: noon, calendar: calendar) == nil)
        gate.maximum = 0
        #expect(gate.wait(now: noon.addingTimeInterval(86_400), calendar: calendar)?.reason == .maximum)
    }

    @Test(arguments: [ClaudeTrouble.limitReached, .offline, .notReady(.signedOut)])
    func troubleMakesTheFileWaitAndCostsNothing(trouble: ClaudeTrouble) throws {
        var gate = ClaudeGate(maximum: 5, day: noon, used: 1)
        let mustWait = gate.note(trouble, now: noon, calendar: calendar)
        #expect(mustWait)
        let wait = try #require(gate.wait(now: noon, calendar: calendar))
        #expect(wait.reason == .trouble(trouble) && gate.used(now: noon, calendar: calendar) == 1)
        #expect(gate.wait(now: wait.until, calendar: calendar) == nil)
    }

    @Test func aBadAnswerCountsAndHoldsNothingUp() {
        var gate = ClaudeGate(maximum: 5, day: noon)
        let mustWait = gate.note(.badAnswer, now: noon, calendar: calendar)
        #expect(!mustWait)
        #expect(gate.wait(now: noon, calendar: calendar) == nil && gate.used(now: noon, calendar: calendar) == 1)
    }

    @Test func tryingAgainDoesNotGetAroundTheMaximum() {
        var gate = ClaudeGate(maximum: 1, day: noon)
        _ = gate.note(.offline, now: noon, calendar: calendar)
        gate.open()
        #expect(gate.wait(now: noon, calendar: calendar) == nil)
        gate.note(asked: noon, calendar: calendar)
        gate.open()
        #expect(gate.wait(now: noon, calendar: calendar)?.reason == .maximum)
    }
}
