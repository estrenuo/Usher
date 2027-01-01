import AppKit
import SwiftData

/// The menu bar icon: what Usher is doing, the latest files, and pause.
final class StatusMenu: NSObject, NSMenuDelegate {
    static let visibleKey = "menubar.visible"

    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var observer: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
        super.init()
        UserDefaults.standard.register(defaults: [Self.visibleKey: true])
        item.autosaveName = "Usher"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        follow()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateVisibility() }
        }
        updateVisibility()
    }

    private func updateVisibility() {
        let visible = UserDefaults.standard.bool(forKey: Self.visibleKey)
        if item.isVisible != visible { item.isVisible = visible }
    }

    /// Redraws the icon whenever the state it shows changes.
    private func follow() {
        withObservationTracking {
            let watcher = model.watcher
            let (symbol, label) = watcher.isPaused ? ("pause.rectangle", String(localized: "Usher, paused"))
                : watcher.folderProblems.isEmpty ? ("tray.and.arrow.down", "Usher")
                : ("exclamationmark.triangle", String(localized: "Usher, a folder needs attention"))
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            image?.isTemplate = true
            item.button?.image = image
            item.button?.toolTip = label
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.follow() }
        }
    }

    // MARK: The menu, filled each time it opens

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(text(state))
        for (id, problem) in model.watcher.folderProblems {
            menu.addItem(text("\(model.folder(id)?.name ?? ""): \(problem.text)"))
        }
        let waiting = model.claude.items(.review).count
        if waiting > 0 {
            menu.addItem(button(waiting == 1 ? String(localized: "1 file to review…") : String(localized: "\(waiting) files to review…"), #selector(review)))
        }
        let queued = model.claude.items(.waiting).count
        if queued > 0, let wait = model.claude.gate.wait() {
            menu.addItem(text(queued == 1 ? String(localized: "1 file waits for Claude") : String(localized: "\(queued) files wait for Claude")))
            menu.items.last?.subtitle = wait.reason.text
        }
        menu.addItem(.separator())
        let recent = latest()
        if !recent.isEmpty {
            menu.addItem(.sectionHeader(title: String(localized: "Latest")))
            for entry in recent {
                let line = button("\(entry.fileName)", #selector(reveal(_:)))
                line.subtitle = entry.summary
                line.representedObject = entry.toPath
                line.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)
                menu.addItem(line)
            }
            menu.addItem(.separator())
        }
        menu.addItem(button(model.watcher.isPaused ? String(localized: "Resume Watching") : String(localized: "Pause Watching"), #selector(togglePause)))
        let check = button(String(localized: "Check Folders Now"), #selector(checkNow))
        check.isEnabled = !model.watcher.isPaused
        menu.addItem(check)
        menu.addItem(.separator())
        menu.addItem(button(String(localized: "Open Usher"), #selector(open)))
        menu.addItem(button(String(localized: "Quit Usher"), #selector(quit)))
    }

    var state: String {
        if model.watcher.isPaused { return String(localized: "Paused") }
        let count = model.folders().filter(\.isActive).count
        return switch count {
        case 0: String(localized: "No folders to watch")
        case 1: String(localized: "Watching 1 folder")
        default: String(localized: "Watching \(count) folders")
        }
    }

    private func latest() -> [ActivityEntry] {
        let hidden = ActivityEntry.Status.leftAlone.rawValue
        var request = FetchDescriptor<ActivityEntry>(predicate: #Predicate { $0.statusName != hidden }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        request.fetchLimit = 5
        return (try? model.container.mainContext.fetch(request)) ?? []
    }

    private func text(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func button(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func togglePause() { model.togglePause() }
    @objc private func checkNow() { model.watcher.check() }
    @objc private func review() {
        MainWindow.show()
        model.page = .review
    }
    @objc private func open() { MainWindow.show() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func reveal(_ item: NSMenuItem) { if let path = item.representedObject as? String { AppModel.reveal(path) } }
}
