import AppKit
import SwiftUI
import UsherKit

/// Makes or changes a rule. Nothing is kept until Continue or Save.
struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    let original: Rule
    let isNew: Bool
    /// Something to look at first, in a rule Claude wrote.
    let note: String?
    @State private var rule: Rule

    init(folderID: UUID, original: Rule, isNew: Bool, note: String? = nil) {
        self.folderID = folderID
        self.original = original
        self.isNew = isNew
        self.note = note
        _rule = State(initialValue: original)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let note {
                    Section { Label(note, systemImage: "folder.badge.questionmark") }
                }
                Section {
                    TextField("Name", text: $rule.name, prompt: Text("For example: Invoices"))
                }
                Section {
                    Picker("If", selection: $rule.match) {
                        ForEach(Rule.Match.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    ForEach(rule.conditions) { condition in
                        ConditionRow(condition: binding(condition, in: \.conditions)) {
                            rule.conditions.removeAll { $0.id == condition.id }
                        }
                    }
                    Button("Add Condition", systemImage: "plus") { rule.conditions.append(Condition()) }
                        .buttonStyle(.borderless)
                }
                Section {
                    ForEach(rule.actions) { action in
                        ActionRow(action: binding(action, in: \.actions)) {
                            rule.actions.removeAll { $0.id == action.id }
                        }
                    }
                    Button("Add Action", systemImage: "plus") { rule.actions.append(Action()) }
                        .buttonStyle(.borderless)
                } header: {
                    Text("Then")
                } footer: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("In names and subfolders you can use {name}, {ext}, {year}, {month} and {day}. The date is the day the file was created.")
                        Text("Claude can find {sender}, {document date} and {subject}.")
                    }
                    .foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Let rules below this one have the file too", isOn: $rule.keepsMatching)
                        .controlSize(.mini)
                }
            }
            .formStyle(.grouped)
            .fitsContent(max: 560)
            Divider()
            HStack(spacing: Space.sm) {
                if let issue = rule.issues.first?.text ?? blocked {
                    Label(issue, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(opensPreview ? "Continue" : "Save") { model.store(rule, replacing: original, in: folderID) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!rule.issues.isEmpty)
            }
            .padding(Space.margin)
        }
        .frame(width: 680)
        .noInitialFocus()
    }

    /// The rule asks Claude and the folder does not let it see anything.
    private var blocked: String? {
        guard rule.usesClaude, model.folder(folderID)?.claudeAccess == .nothing else { return nil }
        return String(localized: "Claude may see nothing in this folder, so this rule will not act.")
    }

    /// The next step is the preview, unless the change does not touch what the rule does.
    private var opensPreview: Bool { isNew || original.isOn && rule.replacing(original).id != original.id }

    /// Looks the item up by id, so a row that is on its way out cannot read past the end.
    private func binding<Item: Identifiable>(_ item: Item, in key: WritableKeyPath<Rule, [Item]>) -> Binding<Item> {
        Binding {
            rule[keyPath: key].first { $0.id == item.id } ?? item
        } set: { new in
            if let index = rule[keyPath: key].firstIndex(where: { $0.id == item.id }) { rule[keyPath: key][index] = new }
        }
    }
}

private struct RemoveButton: View {
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(label, systemImage: "minus.circle", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(label)
    }
}

private struct ConditionRow: View {
    @Binding var condition: Condition
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            Picker("Field", selection: $condition.field) {
                ForEach(Condition.Field.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .frame(width: 160, alignment: .leading)
            Picker("Comparison", selection: $condition.comparison) {
                ForEach(condition.field.comparisons, id: \.self) { Text($0.title).tag($0) }
            }
            .frame(width: 160, alignment: .leading)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
            RemoveButton(label: "Remove Condition", action: remove)
        }
        .labelsHidden()
    }

    @ViewBuilder private var value: some View {
        if condition.field == .kind {
            Picker("Kind", selection: $condition.kind) {
                ForEach(FileKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } else if condition.field.usesNumber {
            HStack(spacing: Space.sm) {
                TextField("Number", value: $condition.number, format: .number)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                Text(condition.field == .size ? "MB" : "days ago")
            }
        } else {
            TextField("Value", text: $condition.text, prompt: example)
                .textFieldStyle(.roundedBorder)
        }
    }
}

extension ConditionRow {
    private var example: Text? {
        switch condition.field {
        case .fileExtension: Text(verbatim: "pdf, docx")
        case .claude: Text("an invoice for my company")
        default: nil
        }
    }
}

private struct ActionRow: View {
    @Binding var action: Action
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            Picker("Action", selection: $action.kind) {
                ForEach(Action.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .frame(width: 160, alignment: .leading)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
            RemoveButton(label: "Remove Action", action: remove)
        }
        .labelsHidden()
    }

    @ViewBuilder private var value: some View {
        switch action.kind {
        case .move, .copy:
            HStack(spacing: Space.sm) {
                Button(action.folder.isEmpty ? String(localized: "Choose…") : FileManager.default.displayName(atPath: action.folder),
                       systemImage: "folder", action: choose)
                    .help(action.folder.shortPath)
                TextField("Subfolder", text: $action.text, prompt: Text("Subfolder, like {year}/{month}"))
                    .textFieldStyle(.roundedBorder)
            }
        case .rename:
            TextField("New name", text: $action.text, prompt: Text(verbatim: "{year}-{month}-{day} {name}"))
                .textFieldStyle(.roundedBorder)
        case .addTags:
            TextField("Tags", text: $action.text, prompt: Text("Work, Invoice"))
                .textFieldStyle(.roundedBorder)
        case .trash:
            EmptyView()
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        if !action.folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: action.folder) }
        if panel.runModal() == .OK, let url = panel.url { action.folder = url.path }
    }
}
