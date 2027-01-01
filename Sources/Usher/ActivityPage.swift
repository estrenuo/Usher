import SwiftData
import SwiftUI
import UsherKit

private let hiddenStatus = ActivityEntry.Status.leftAlone.rawValue

/// Everything Usher did, newest first.
struct ActivityPage: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<ActivityEntry> { $0.statusName != hiddenStatus }, sort: \ActivityEntry.date, order: .reverse)
    private var entries: [ActivityEntry]
    @State private var search = ""

    private var visible: [ActivityEntry] {
        search.isEmpty ? entries : entries.filter {
            [$0.fromPath, $0.toPath, $0.ruleName].contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        @Bindable var model = model
        List(visible, id: \.uid, selection: $model.selectedEntry) { entry in
            HStack(alignment: .top, spacing: Space.md) {
                Image(systemName: entry.symbol)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.fileName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(entry.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Text(entry.date, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .contextMenu {
                if entry.canUndo { Button("Undo for This File") { model.undo(entry) } }
                Button("Show in Finder") { AppModel.reveal(entry.toPath) }
            }
        }
        .overlay {
            if visible.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView {
                        Label("No Activity Yet", systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text("Add a folder and a rule. Every file Usher touches shows up here, and you can undo it.")
                    } actions: {
                        Button("Add Folder…") { model.chooseFolders() }
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .navigationTitle("Activity")
        .searchable(text: $search, prompt: "File, folder or rule")
    }
}

struct ActivityDetail: View {
    @Environment(AppModel.self) private var model
    @Query private var entries: [ActivityEntry]

    private var entry: ActivityEntry? { entries.first { $0.uid == model.selectedEntry } }

    var body: some View {
        content.toolbar {
            ToolbarItemGroup {
                Button("Show in Finder", systemImage: "folder") { if let entry { AppModel.reveal(entry.toPath) } }
                    .disabled(entry == nil)
                    .help("Show the file in Finder")
                Button("Undo", systemImage: "arrow.uturn.backward") { if let entry { model.undo(entry) } }
                    .disabled(entry?.canUndo != true)
                    .help("Put this file back the way it was (Option-Command-Z)")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let entry {
            Form {
                Section {
                    LabeledContent("File", value: entry.fileName)
                    LabeledContent("Rule", value: entry.ruleName)
                    LabeledContent("When", value: entry.date.formatted(date: .long, time: .shortened))
                    LabeledContent("Was in", value: (entry.fromPath as NSString).deletingLastPathComponent.shortPath)
                    LabeledContent("Is now in", value: (entry.toPath as NSString).deletingLastPathComponent.shortPath)
                }
                if let problem = entry.problem {
                    Section("What went wrong") { Label(problem.text, systemImage: "exclamationmark.triangle") }
                }
                if !entry.steps.isEmpty {
                    Section(entry.status == .undone ? "Undone" : "What Usher did") {
                        ForEach(Array(entry.steps.enumerated()), id: \.offset) { Label($1.sentence, systemImage: $1.symbol) }
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("No File Selected", systemImage: "sidebar.right", description: Text("Select a file to see what happened to it."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
