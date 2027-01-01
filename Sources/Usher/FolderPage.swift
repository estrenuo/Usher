import SwiftUI
import UsherKit

/// The rules of one folder, in the order they are tried.
struct FolderPage: View {
    @Environment(AppModel.self) private var model
    @Bindable var folder: WatchedFolder
    @State private var deleting: Rule?

    var body: some View {
        @Bindable var model = model
        let rules = folder.rules
        List(selection: $model.selectedRule) {
            Section {
                if let problem = model.watcher.folderProblems[folder.uid] {
                    Label(problem.text, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Watch this folder", isOn: saved(\.isActive))
                Toggle("Include subfolders", isOn: saved(\.includesSubfolders))
                    .help("Also sorts files in the folders inside this one")
                VStack(alignment: .leading, spacing: 2) {
                    Picker("Claude may see", selection: saved(\.claudeAccess)) {
                        ForEach(ClaudeAccess.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                    Text(folder.claudeAccess.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)
            .selectionDisabled()
            if !rules.isEmpty {
                Section("Rules") {
                    ForEach(rules) { rule in
                        RuleRow(rule: rule) { isOn in
                            if isOn { model.showPreview(of: rule, in: folder.uid) } else { model.turnOff(rule, in: folder) }
                        }
                        .tag(rule.id)
                        .contextMenu {
                            Button("Edit…") { model.editRule(rule, in: folder) }
                            Button("Preview…") { model.showPreview(of: rule, in: folder.uid) }
                            Button("Duplicate") { model.duplicateRule(rule, in: folder) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = rule }
                        }
                    }
                    .onMove { model.moveRules(in: folder, from: $0, to: $1) }
                }
            }
        }
        .onDeleteCommand { deleting = model.currentRule }
        .overlay {
            if rules.isEmpty {
                ContentUnavailableView {
                    Label("No Rules", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("A rule says which files it is for and where they go.")
                } actions: {
                    Button("New Rule…") { model.newRule() }
                    Button("Describe Rule…") { model.describeRule() }
                }
            }
        }
        .navigationTitle(folder.name)
        .navigationSubtitle(folder.path.shortPath)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Describe Rule", systemImage: "sparkles") { model.describeRule() }
                    .help("Let Claude write a rule from a sentence (Option-Command-N)")
                Button("New Rule", systemImage: "plus") { model.newRule() }
                    .help("Add a rule to this folder (Command-N)")
            }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Rule", role: .destructive) { if let rule = deleting { model.deleteRule(rule.id, in: folder) } }
        } message: {
            Text("Files it has handled stay where they are and can still be put back from Activity.")
        }
    }

    private func saved<Value>(_ key: ReferenceWritableKeyPath<WatchedFolder, Value>) -> Binding<Value> {
        Binding(get: { folder[keyPath: key] }, set: { folder[keyPath: key] = $0; model.save() })
    }
}

private struct RuleRow: View {
    let rule: Rule
    let setOn: @MainActor (Bool) -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name)
                Text(rule.actions.map(\.sentence).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Toggle("Use “\(rule.name)”", isOn: Binding(get: { rule.isOn }, set: setOn))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.vertical, 2)
    }
}

/// What the selected rule says, in words.
struct RuleDetail: View {
    @Environment(AppModel.self) private var model
    let folder: WatchedFolder

    private var rule: Rule? { folder.rules.first { $0.id == model.selectedRule } }

    var body: some View {
        // Always there: without an item over this column, the one of the middle column slides into it.
        content.toolbar {
            ToolbarItemGroup {
                Button("Preview", systemImage: "eye") { if let rule { model.showPreview(of: rule, in: folder.uid) } }
                    .disabled(rule == nil)
                    .help("See what this rule would do now (Option-Command-P)")
                Button("Edit", systemImage: "slider.horizontal.3") { if let rule { model.editRule(rule, in: folder) } }
                    .disabled(rule == nil)
                    .help("Change this rule (Command-E)")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let rule {
            Form {
                Section {
                    LabeledContent("Status", value: status(of: rule))
                }
                Section(rule.match.title) {
                    ForEach(rule.conditions) { Text($0.sentence) }
                }
                Section("Then") {
                    ForEach(rule.actions) { Label($0.sentence, systemImage: $0.kind.symbol) }
                }
                Section {
                    Text(rule.keepsMatching
                        ? "Rules below this one also get the file."
                        : "Rules below this one do not get the file any more.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No Rule Selected", systemImage: "sidebar.right", description: Text("Select a rule to see what it does."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func status(of rule: Rule) -> String {
        if !rule.isOn { return String(localized: "Off") }
        return rule.activeSince == .distantPast
            ? String(localized: "On for all files")
            : String(localized: "On for files added since \(rule.activeSince.formatted(date: .abbreviated, time: .shortened))")
    }
}
