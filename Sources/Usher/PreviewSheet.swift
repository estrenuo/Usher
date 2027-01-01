import SwiftUI
import UsherKit

/// What a rule would do to the files that are there now. The way to turn it on.
struct PreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    let rule: Rule
    @State private var outcomes: [Outcome]?
    @State private var problem: Problem?
    @State private var unchecked: Set<String> = []

    private var ready: [Outcome] { (outcomes ?? []).filter { outcome in outcome.undecided == nil && outcome.runs.allSatisfy { $0.problem == nil } } }
    /// The folder was read and no file matches, so there is nothing to uncheck or apply.
    private var nothingMatches: Bool { outcomes?.isEmpty == true }
    private var chosen: [Outcome] { ready.filter { !unchecked.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Preview of “\(rule.name)”")
                    .font(.headline)
                Group {
                    if nothingMatches || problem != nil {
                        Text("Nothing has been changed yet.")
                    } else {
                        Text("Nothing has been changed yet. Uncheck a file to leave it alone.")
                    }
                }
                .foregroundStyle(.secondary)
            }
            .padding(Space.margin)
            Divider()
            list
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: Space.sm) {
                if let outcomes, !outcomes.isEmpty { Text("\(chosen.count) of \(outcomes.count) files").foregroundStyle(.secondary) }
                Spacer()
                Button(rule.isOn ? "Close" : "Leave Rule Off", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !nothingMatches {
                    Button("Only New Files") { finish(.onlyNewFiles) }
                        .help("Turns the rule on for files that arrive from now on")
                    Button(rule.isOn ? "Apply" : "Turn On and Apply") {
                        let skipped = (outcomes ?? []).filter { unchecked.contains($0.id) }.map(\.original)
                        finish(.allFiles(chosen: Set(chosen.map(\.id)), leaveAlone: skipped))
                    }
                    .keyboardShortcut(.defaultAction)
                    .help("Turns the rule on and applies it to the checked files")
                } else if !rule.isOn {
                    Button("Turn On") { finish(.allFiles(chosen: [], leaveAlone: [])) }
                        .keyboardShortcut(.defaultAction)
                        .help("Turns the rule on for all files, also the ones that are here now")
                }
            }
            .disabled(outcomes == nil && problem == nil)
            .padding(Space.margin)
        }
        .frame(width: 680, height: 480)
        .noInitialFocus()
        .task {
            guard let folder = model.folder(folderID) else { return }
            do throws(Problem) { outcomes = try await model.watcher.preview(rule, in: folder.plan) } catch { problem = error }
        }
    }

    @ViewBuilder private var list: some View {
        if let problem {
            ContentUnavailableView("Cannot Read the Folder", systemImage: "exclamationmark.triangle", description: Text(problem.text))
        } else if let outcomes {
            if outcomes.isEmpty {
                ContentUnavailableView("No Files Match Now", systemImage: "checkmark.circle", description: rule.isOn
                    ? Text("The rule is on and waits for files that do.")
                    : Text("Turn the rule on and it waits for files that do. That includes files that are here now and match later."))
            } else {
                List(outcomes) { outcome in
                    PreviewRow(outcome: outcome, isOn: Binding(get: { !unchecked.contains(outcome.id) }, set: { isOn in
                        if isOn { unchecked.remove(outcome.id) } else { unchecked.insert(outcome.id) }
                    }))
                }
            }
        } else {
            ProgressView("Looking at the files…")
        }
    }

    private func finish(_ scope: AppModel.Scope) {
        model.turnOn(rule, in: folderID, for: scope)
        dismiss()
    }
}

private struct PreviewRow: View {
    let outcome: Outcome
    @Binding var isOn: Bool

    private var issue: String? {
        if outcome.undecided != nil { return String(localized: "The text in this file cannot be read now, so it is left alone.") }
        return outcome.runs.compactMap(\.problem).first?.text
    }

    var body: some View {
        Toggle(isOn: issue == nil ? $isOn : .constant(false)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(outcome.original.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Label(issue ?? steps, systemImage: issue == nil ? "arrow.turn.down.right" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(issue != nil)
        .padding(.vertical, 2)
    }

    private var steps: String {
        // Where the file ends up, not every stop on the way.
        let from = outcome.original.url, to = outcome.final.url
        var all: [String] = []
        if from.deletingLastPathComponent().path != to.deletingLastPathComponent().path {
            all.append(String(localized: "Move to \(to.path.shortPath)"))
        } else if from.path != to.path {
            all.append(String(localized: "Rename to “\(to.lastPathComponent)”"))
        }
        for step in outcome.runs.flatMap(\.steps) {
            switch step {
            case .tagged(let added, _): all.append(String(localized: "Add tags: \(added.joined(separator: ", "))"))
            case .copied(let copy, _, _): all.append(String(localized: "Copy to \(copy.shortPath)"))
            case .trashed: all.append(Action.Kind.trash.title)
            case .moved: break
            }
        }
        return all.isEmpty ? String(localized: "Nothing to change") : all.joined(separator: ", ")
    }
}
