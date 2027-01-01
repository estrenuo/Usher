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
    @State private var asking: Task<Void, Never>?
    /// Why Claude stopped before the last file.
    @State private var stopped: String?
    @State private var saidNo = 0

    private var ready: [Outcome] { (outcomes ?? []).filter { $0.canBeChosen } }
    /// The files Claude has to look at first.
    private var open: [Outcome] { chosen.filter(\.isForClaude) }
    /// The folder was read and no file matches, so there is nothing to uncheck or apply.
    private var nothingMatches: Bool { outcomes?.isEmpty == true }
    private var chosen: [Outcome] { ready.filter { !unchecked.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.lg) {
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
                    if let stopped {
                        Label(stopped, systemImage: "exclamationmark.triangle")
                    } else if saidNo > 0 {
                        Text(saidNo == 1 ? "Claude said no to 1 file. It is not in the list." : "Claude said no to \(saidNo) files. They are not in the list.")
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if asking != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { asking?.cancel() }
                } else if !open.isEmpty {
                    Button(open.count == 1 ? "Ask Claude About 1 File" : "Ask Claude About \(open.count) Files", systemImage: "sparkles", action: ask)
                        .help("Claude looks at these files now, so the list shows what will happen")
                }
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
            await look()
        }
        .onDisappear { asking?.cancel() }
    }

    private func look() async {
        guard let folder = model.folder(folderID) else { return }
        do throws(Problem) { outcomes = try await model.watcher.preview(rule, in: folder.plan) } catch { problem = error }
    }

    private func ask() {
        guard let folder = model.folder(folderID) else { return }
        let files = open, before = outcomes?.count ?? 0
        stopped = nil
        asking = Task {
            let reason = await model.claude.ask(about: files, folderID: folderID, access: folder.claudeAccess) { Task { await look() } }
            await look()
            saidNo += max(0, before - (outcomes?.count ?? 0))
            stopped = reason?.text
            asking = nil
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
        switch outcome.undecided?.reason {
        case .unreadable: String(localized: "The text in this file cannot be read now, so it is left alone.")
        case .forbidden: String(localized: "Claude may see nothing in this folder, so this file is left alone.")
        case .unsure: String(localized: "Claude is not sure. Once the rule is on, you decide in To Review.")
        case .ask, nil: outcome.runs.compactMap(\.problem).first?.text
        }
    }

    var body: some View {
        Toggle(isOn: outcome.canBeChosen ? $isOn : .constant(false)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(outcome.original.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Label(issue ?? (outcome.isForClaude ? String(localized: "Claude has not looked at this file yet") : outcome.changes), systemImage: symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(!outcome.canBeChosen)
        .padding(.vertical, 2)
    }

    private var symbol: String {
        if case .unsure? = outcome.undecided?.reason { return "questionmark.circle" }
        return issue != nil ? "exclamationmark.triangle" : outcome.isForClaude ? "sparkles" : "arrow.turn.down.right"
    }
}

extension Outcome {
    /// Claude has not looked at it yet.
    fileprivate var isForClaude: Bool { if case .ask? = undecided?.reason { true } else { false } }
    /// The user has a say in it: it is ready, or it goes to Claude once the rule is on.
    fileprivate var canBeChosen: Bool { (undecided == nil || isForClaude) && runs.allSatisfy { $0.problem == nil } }

    /// What happens to the file, in one line.
    var changes: String {
        // Where the file ends up, not every stop on the way.
        let from = original.url, to = final.url
        var all: [String] = []
        if from.deletingLastPathComponent().path != to.deletingLastPathComponent().path {
            all.append(String(localized: "Move to \(to.path.shortPath)"))
        } else if from.path != to.path {
            all.append(String(localized: "Rename to “\(to.lastPathComponent)”"))
        }
        for step in runs.flatMap(\.steps) {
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
