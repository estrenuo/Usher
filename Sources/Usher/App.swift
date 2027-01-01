import AppKit
import SwiftData
import SwiftUI

// Usher
//   Usher                      the app
//   APP_STORE=<file> Usher     use another database (tests, experiments)
//   APP_SNAPSHOT=<dir> Usher   save a PNG of every page, sheet and Settings tab in light and dark mode, then quit
//   APP_SEED=1 Usher           fill an empty /tmp store with sample folders and rules (tools/snap.sh)
//   Usher --selftest           run the self-test on a /tmp store and quit with 0 or 1 (tools/selftest.sh)
//   APP_ACCENT=<id> Usher      run with another accent from Theme.all (UI/Theme.swift)
//   APP_GRID=1 Usher           draw the 8 pt grid and the layout probes over the window

@main
struct UsherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var menu = MenuState.shared
    private let model = AppDelegate.model

    var body: some Scene {
        Window("Usher", id: "main") {
            ContentView()
                .environment(model)
                .themed()
                .overlay { if GridOverlay.enabled { GridOverlay() } }
                .frame(minWidth: 860, minHeight: 480)
        }
        .modelContainer(model.container)
        .defaultSize(width: 1080, height: 680)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(replacing: .newItem) {
                Button("New Rule…") { model.newRule() }
                    .keyboardShortcut("n")
                    .disabled(!menu.hasFolder)
                Button("Describe Rule…") { model.describeRule() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .disabled(!menu.hasFolder)
                Button("Add Folder…") { model.chooseFolders() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu("Review") {
                Button("Files to Review") { MainWindow.show(); model.page = .review }
                    .keyboardShortcut("l", modifiers: [.command, .option])
                Divider()
                Button("Approve") { model.approveItem() }
                    .keyboardShortcut(.return)
                    .disabled(!menu.canApprove)
                Button("Leave It Alone") { model.rejectItem() }
                    .keyboardShortcut(.return, modifiers: [.command, .option])
                    .disabled(!menu.hasItem)
                Divider()
                Button("Ask Claude Again Now") { model.claude.retry() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
            }
            CommandMenu("Rules") {
                Button("Edit Rule…") { if let folder = model.currentFolder, let rule = model.currentRule { model.editRule(rule, in: folder) } }
                    .keyboardShortcut("e")
                    .disabled(!menu.hasRule)
                Button("Preview Rule…") { if let folder = model.currentFolder, let rule = model.currentRule { model.showPreview(of: rule, in: folder.uid) } }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    .disabled(!menu.hasRule)
                Button("Undo for This File") { if let entry = model.currentEntry { model.undo(entry) } }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(!menu.canUndo)
                Divider()
                Button("Check Folders Now") { model.watcher.check() }
                    .keyboardShortcut("r")
                    .disabled(menu.isPaused)
                Button(menu.isPaused ? "Resume Watching" : "Pause Watching") { model.togglePause() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// One model for the windows, the menus and the menu bar icon.
    static let model = AppModel(container: Store.makeContainer())
    private var statusMenu: StatusMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isLoginItem = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == keyAELaunchedAsLogInItem
        // Started from a terminal, the process is not a foreground app yet.
        NSApp.setActivationPolicy(.regular)
        statusMenu = StatusMenu(model: Self.model)
        if isLoginItem {
            // Start quietly. The window opens from the Dock or the menu bar.
            DispatchQueue.main.async { MainWindow.find()?.orderOut(nil) }
        } else {
            NSApp.activate()
        }
        // Snapshots show sample data and must not sort it.
        if ProcessInfo.processInfo.environment["APP_SNAPSHOT"] == nil { Self.model.watcher.start() }
    }

    /// Closing the window keeps the watching going.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, MainWindow.find() != nil else { return true }
        MainWindow.show()
        return false
    }

    /// The self-test's result becomes the exit code, after a normal quit.
    func applicationWillTerminate(_ notification: Notification) {
        if SelfTest.requested { exit(SelfTest.exitCode) }
    }
}

/// Where the data lives: ~/Library/Application Support/Usher/Usher.store
enum Store {
    /// True when APP_STORE points somewhere else (tests, snapshots, seed data).
    static var isOverridden: Bool {
        !(ProcessInfo.processInfo.environment["APP_STORE"] ?? "").isEmpty
    }

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        let dir = URL.applicationSupportDirectory.appending(path: "Usher", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "Usher.store")
    }

    /// The one way to open the store, with the one list of models. A second
    /// ModelContainer with fewer models migrates the store and drops the tables
    /// it does not list. A new @Model goes into this list.
    static func makeContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: WatchedFolder.self, ActivityEntry.self, ClaudeItem.self, configurations: ModelConfiguration(url: url))
        } catch {
            fatalError("Could not open the database at \(url.path): \(error)")
        }
    }
}
