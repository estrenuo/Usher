import AppKit
import SwiftUI
import UsherKit

/// Settings > Claude: is it ready, and what to do when it is not.
struct ClaudeSettings: View {
    @Environment(AppModel.self) private var model

    private var maximum: Binding<Int> { Binding(get: { model.claude.maximum }, set: { model.claude.maximum = $0 }) }

    var body: some View {
        let claude = model.claude
        Section {
            LabeledContent("Claude Code") {
                if let state = claude.state {
                    Label(state.title, systemImage: state.symbol)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            if let advice = claude.state?.advice {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(advice)
                        .fixedSize(horizontal: false, vertical: true)
                    if let line = claude.state?.commandLine {
                        HStack(spacing: Space.sm) {
                            Text(verbatim: line).monospaced().textSelection(.enabled)
                            Button("Copy", systemImage: "doc.on.doc") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(line, forType: .string)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Copy the command")
                        }
                    }
                    if claude.state == .missing, let page = URL(string: "https://code.claude.com/docs/en/setup") {
                        Link("How to Install Claude Code", destination: page)
                    }
                }
            }
            Button("Check Again") { Task { await claude.refresh() } }
                .disabled(claude.isChecking)
        } footer: {
            Text("Usher runs your own Claude Code with your own plan, and is meant for your own use. It never sees or keeps your login. What you ask counts toward the limits of your plan.")
                .foregroundStyle(.secondary)
        }
        .task { await claude.refresh() }
        Section {
            LabeledContent("Files a day, at most") {
                HStack(spacing: Space.sm) {
                    TextField("Files a day, at most", value: maximum, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                    Stepper("Files a day, at most", value: maximum, in: 0...10_000, step: 10)
                        .labelsHidden()
                }
            }
            LabeledContent("Looked at today", value: claude.gate.used(), format: .number)
        } footer: {
            Text("Files over the maximum stay where they are and wait until the next day. When your plan has no room left or Claude cannot be reached, files wait until it works again.")
                .foregroundStyle(.secondary)
        }
    }
}

nonisolated extension ClaudeState {
    var title: String {
        switch self {
        case .ready: String(localized: "Ready")
        case .missing: String(localized: "Not installed")
        case .outdated: String(localized: "Too old")
        case .signedOut: String(localized: "Signed out")
        case .noPlan: String(localized: "Signed in without a plan")
        }
    }

    var symbol: String { self == .ready ? "checkmark.circle" : "exclamationmark.triangle" }

    /// What to do about it.
    var advice: String? {
        switch self {
        case .ready: nil
        case .missing: String(localized: "Usher cannot find the claude command. Install Claude Code and sign in. Rules that do not ask Claude work without it.")
        case .outdated: String(localized: "This version of Claude Code misses options Usher needs. Update it in Terminal:")
        case .signedOut: String(localized: "Sign in with your Claude plan in Terminal:")
        case .noPlan: String(localized: "Claude Code uses an API key or another service, which is billed apart from a plan. Sign in with your Claude plan in Terminal:")
        }
    }

    var commandLine: String? {
        switch self {
        case .ready, .missing: nil
        case .outdated: "claude update"
        case .signedOut, .noPlan: "claude auth login"
        }
    }
}
