import SwiftData
import SwiftUI
import UsherKit

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \WatchedFolder.order) private var folders: [WatchedFolder]

    private var current: WatchedFolder? {
        if case .folder(let id) = model.page { folders.first { $0.uid == id } } else { nil }
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar(folders: folders)
                .navigationSplitViewColumnWidth(min: 180, ideal: 212)
        } content: {
            Group {
                if let current { FolderPage(folder: current).id(current.uid) } else if model.page == .review { ReviewPage() } else { ActivityPage() }
            }
            .navigationSplitViewColumnWidth(min: 300, ideal: 380)
        } detail: {
            if let current { RuleDetail(folder: current) } else if model.page == .review { ReviewDetail() } else { ActivityDetail() }
        }
        .isMainWindow()
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .describe(let folder): DescribeSheet(folderID: folder)
            case .editor(let folder, let rule, let isNew, let note): RuleEditor(folderID: folder, original: rule, isNew: isNew, note: note)
            case .preview(let folder, let rule): PreviewSheet(folderID: folder, rule: rule)
            }
        }
        .alert("Usher", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message ?? "")
        }
        .task {
            SeedData.insertIfRequested(into: model)
            SelfTest.runIfRequested(model: model)
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
        }
    }
}

private let reviewState = ClaudeItem.State.review.rawValue

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    let folders: [WatchedFolder]
    @State private var removing: WatchedFolder?
    @Query(filter: #Predicate<ClaudeItem> { $0.stateName == reviewState }) private var open: [ClaudeItem]

    var body: some View {
        @Bindable var model = model
        List(selection: $model.page) {
            Label("Activity", systemImage: "clock.arrow.circlepath")
                .tag(Page.activity)
            Label("To Review", systemImage: "questionmark.circle")
                .badge(open.count)
                .tag(Page.review)
            Section("Folders") {
                ForEach(folders) { folder in
                    Label(folder.name, systemImage: "folder")
                        .badge(badge(for: folder))
                        .opacity(folder.isActive ? 1 : 0.5)
                        .help(folder.path.shortPath)
                        .tag(Page.folder(folder.uid))
                        .contextMenu {
                            Button("Show in Finder") { AppModel.reveal(folder.path) }
                            Button("Stop Watching…") { removing = folder }
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: Space.sm) {
                if model.watcher.isPaused {
                    Button("Resume Watching", systemImage: "play.fill") { model.togglePause() }
                        .help("Usher is paused and leaves new files alone")
                }
                Button("Add Folder…", systemImage: "plus") { model.chooseFolders() }
                    .help("Watch another folder (Shift-Command-N)")
            }
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.lg)
        }
        .confirmationDialog("Stop watching “\(removing?.name ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Stop Watching", role: .destructive) { if let folder = removing { model.removeFolder(folder) } }
        } message: {
            Text("Its rules are removed from Usher. The folder and the files in it stay as they are.")
        }
    }

    private func badge(for folder: WatchedFolder) -> Text? {
        model.watcher.folderProblems[folder.uid] == nil ? nil : Text(Image(systemName: "exclamationmark.triangle"))
    }
}
