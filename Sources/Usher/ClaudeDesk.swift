import Foundation
import UsherKit

/// Everything between Usher and the user's own `claude` command.
@Observable
final class ClaudeDesk {
    /// nil until it has been looked at.
    private(set) var state: ClaudeState?
    private(set) var isChecking = false

    /// A test store never gets the real command: tests and snapshots cost no quota.
    @ObservationIgnored var command = Store.isOverridden ? ClaudeCommand(executable: nil) : .installed()
    @ObservationIgnored private var isPretending = false

    /// Looks again, also for a command that was installed since.
    func refresh() async {
        guard !isPretending, !isChecking else { return }
        isChecking = true
        if !Store.isOverridden { command = .installed() }
        state = await command.state()
        isChecking = false
    }

    /// For snapshots: shows a state without a command behind it.
    func pretend(_ state: ClaudeState) {
        isPretending = true
        self.state = state
    }
}
