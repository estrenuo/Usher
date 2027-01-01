import SwiftData
import SwiftUI
import UsherKit

private let reviewState = ClaudeItem.State.review.rawValue
private let waitingState = ClaudeItem.State.waiting.rawValue

/// The files Claude was not sure about, and those it has yet to look at.
struct ReviewPage: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<ClaudeItem> { $0.stateName == reviewState }, sort: \ClaudeItem.date) private var open: [ClaudeItem]
    @Query(filter: #Predicate<ClaudeItem> { $0.stateName == waitingState }, sort: \ClaudeItem.date) private var waiting: [ClaudeItem]

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedItem) {
            if !open.isEmpty {
                Section("For You to Decide") {
                    ForEach(open, id: \.uid) { item in
                        ItemRow(item: item, symbol: "questionmark.circle", caption: item.answer?.words ?? item.ruleName)
                            .tag(item.uid)
                            .contextMenu { Button("Show in Finder") { AppModel.reveal(item.path) } }
                    }
                }
            }
            if !waiting.isEmpty {
                Section("Waiting for Claude") {
                    if let wait = model.claude.gate.wait() {
                        HStack(alignment: .top, spacing: Space.md) {
                            Label(wait.reason.text, systemImage: "pause.circle")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if wait.reason != .maximum {
                                Button("Try Now") { model.claude.retry() }
                                    .help("Ask Claude again about the files that wait (Option-Command-R)")
                            }
                        }
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                    }
                    ForEach(waiting, id: \.uid) { item in
                        ItemRow(item: item, symbol: model.claude.busy == item.uid ? "sparkles" : "clock", caption: item.ruleName)
                            .tag(item.uid)
                            .contextMenu { Button("Show in Finder") { AppModel.reveal(item.path) } }
                    }
                }
            }
        }
        .overlay {
            if open.isEmpty, waiting.isEmpty {
                ContentUnavailableView("Nothing to Review", systemImage: "checkmark.circle",
                                       description: Text("When Claude is not sure about a file, it stays where it is and shows up here."))
            }
        }
        .navigationTitle("To Review")
    }
}

private struct ItemRow: View {
    let item: ClaudeItem
    let symbol: String
    let caption: String

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

/// What Claude made of the file, to approve, change or reject.
struct ReviewDetail: View {
    @Environment(AppModel.self) private var model
    @State private var outcome: Outcome?

    var body: some View {
        content.toolbar {
            ToolbarItem {
                Button("Show in Finder", systemImage: "folder") { if let item = model.currentItem { AppModel.reveal(item.path) } }
                    .disabled(model.currentItem == nil)
                    .help("Show the file in Finder")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let item = model.currentItem {
            form(item)
                .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
                .task(id: [item.uid.uuidString, "\(model.itemDetails)"]) { outcome = await model.proposal() }
        } else {
            ContentUnavailableView("No File Selected", systemImage: "sidebar.right", description: Text("Select a file to see what Claude proposes."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func form(_ item: ClaudeItem) -> some View {
        Form {
            Section {
                LabeledContent("File", value: item.fileName)
                LabeledContent("Rule", value: item.ruleName)
                LabeledContent("Is in", value: (item.path as NSString).deletingLastPathComponent.shortPath)
            }
            Section("What Claude says") {
                ForEach((item.answer?.verdicts ?? [:]).sorted { $0.key < $1.key }, id: \.key) { question, verdict in
                    LabeledContent("“\(question)”", value: verdict.title) // strings: ok the user's own words
                }
                Text(item.answer?.words ?? String(localized: "Claude has not looked at this file yet. You can wait, or decide yourself."))
                    .foregroundStyle(.secondary)
            }
            if !model.currentItemRule.details.isEmpty {
                Section {
                    ForEach(model.currentItemRule.details, id: \.self) { detail in
                        TextField(detail.title, text: Binding(get: { model.itemDetails[detail] ?? "" }, set: { model.itemDetails[detail] = $0 }),
                                  prompt: detail == .documentDate ? Text(verbatim: "2026-03-07") : nil)
                    }
                } header: {
                    Text("Details")
                } footer: {
                    Text("Change what is not right, and fill in what is missing.")
                        .foregroundStyle(.secondary)
                }
            }
            Section("What will happen") {
                Label(outlook, systemImage: model.canApprove ? "arrow.turn.down.right" : "info.circle")
            }
        }
        .formStyle(.grouped)
    }

    private var outlook: String {
        guard model.canApprove else { return String(localized: "Fill in every detail first. Write the date like 2026-03-07.") }
        guard let outcome else { return String(localized: "The file is no longer there.") }
        return outcome.runs.compactMap(\.problem).first?.text ?? outcome.changes
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Space.sm) {
                Spacer()
                Button("Leave It Alone") { model.rejectItem() }
                    .help("The file stays where it is, and this rule does not get it again (Option-Command-Return)")
                Button("Approve") { model.approveItem() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canApprove)
                    .help("Do this with the file (Command-Return)")
            }
            .padding(Space.margin)
        }
        .background(.bar)
    }
}

nonisolated extension Detail {
    var title: String {
        switch self {
        case .sender: String(localized: "Sender")
        case .documentDate: String(localized: "Document date")
        case .subject: String(localized: "Subject")
        }
    }
}

nonisolated extension Verdict {
    var title: String {
        switch self {
        case .yes: String(localized: "Yes")
        case .no: String(localized: "No")
        case .unsure: String(localized: "Not sure")
        }
    }
}

nonisolated extension ClaudeAnswer {
    /// Claude's own words. An answer that could not be used has none.
    var words: String { reason.isEmpty ? String(localized: "Claude gave no usable answer.") : reason }
}
