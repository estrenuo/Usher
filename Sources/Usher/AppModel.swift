import AppKit
import SwiftData
import SwiftUI
import UsherKit

enum Page: Hashable {
    case activity
    case review
    case folder(UUID)
}

/// App-wide state and every action that menus, toolbars and views share.
@Observable
final class AppModel {
    enum Sheet: Identifiable {
        case describe(folder: UUID)
        case editor(folder: UUID, rule: Rule, isNew: Bool, note: String? = nil)
        case preview(folder: UUID, rule: Rule)

        var id: String {
            switch self {
            case .describe(let folder): "describe-\(folder)"
            case .editor(_, let rule, _, _): "editor-\(rule.id)"
            case .preview(_, let rule): "preview-\(rule.id)"
            }
        }
    }

    let container: ModelContainer
    let watcher: Watcher
    let claude: ClaudeDesk
    var page: Page? = .activity { didSet { selectedRule = nil; selectedItem = nil; syncMenus() } }
    var selectedRule: UUID? { didSet { syncMenus() } }
    var selectedEntry: UUID? { didSet { syncMenus() } }
    /// The file on the review page, and its details as the user has them now.
    var selectedItem: UUID? {
        didSet {
            if selectedItem != oldValue { itemDetails = currentItem?.answer?.details ?? [:] }
            syncMenus()
        }
    }
    var itemDetails: [Detail: String] = [:] { didSet { syncMenus() } }
    var sheet: Sheet? { didSet { syncMenus() } }
    /// Shown once in an alert.
    var message: String?
    /// Settings reopens on the last tab. Test and snapshot runs leave it alone.
    var settingsTab: SettingsTab = SettingsTab(rawValue: UserDefaults.standard.string(forKey: "settings.tab") ?? "") ?? .general {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(settingsTab.rawValue, forKey: "settings.tab") } }
    }

    private var context: ModelContext { container.mainContext }

    init(container: ModelContainer) {
        self.container = container
        claude = ClaudeDesk(container: container)
        watcher = Watcher(container: container, claude: claude)
        if let first = folders().first { page = .folder(first.uid) }
        syncMenus()
    }

    // MARK: Lookups

    func folders() -> [WatchedFolder] {
        (try? context.fetch(FetchDescriptor<WatchedFolder>(sortBy: [SortDescriptor(\.order)]))) ?? []
    }

    func folder(_ id: UUID) -> WatchedFolder? { folders().first { $0.uid == id } }

    var currentFolder: WatchedFolder? {
        if case .folder(let id) = page { folder(id) } else { nil }
    }

    var currentRule: Rule? { currentFolder?.rules.first { $0.id == selectedRule } }

    var currentEntry: ActivityEntry? {
        guard page == .activity, let id = selectedEntry else { return nil }
        return (try? context.fetch(FetchDescriptor<ActivityEntry>(predicate: #Predicate { $0.uid == id })))?.first
    }

    // MARK: Folders

    func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Watch")
        panel.message = String(localized: "Choose the folders Usher should watch. Nothing happens to your files until you turn on a rule.")
        if panel.runModal() == .OK { panel.urls.forEach { addFolder($0) } }
    }

    func addFolder(_ url: URL) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        let clean = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        let all = folders()
        if let known = all.first(where: { $0.path == clean }) {
            page = .folder(known.uid)
            return
        }
        let folder = WatchedFolder(path: clean, order: (all.last?.order ?? 0) + 1)
        context.insert(folder)
        save()
        page = .folder(folder.uid)
    }

    /// Stops watching. The files and the folder itself stay as they are.
    func removeFolder(_ folder: WatchedFolder) {
        if page == .folder(folder.uid) { page = .activity }
        claude.forget(folderID: folder.uid)
        context.delete(folder)
        save()
    }

    /// Saves, and lets the watcher take up the new situation.
    func save() {
        try? context.save()
        syncMenus()
        watcher.reload()
    }

    // MARK: Rules

    func newRule() {
        guard let folder = currentFolder else { return }
        sheet = .editor(folder: folder.uid, rule: Rule(conditions: [Condition()], actions: [Action()]), isNew: true)
    }

    func describeRule() {
        if let folder = currentFolder { sheet = .describe(folder: folder.uid) }
    }

    /// Lets Claude write a rule and opens it in the editor, as a new one that is off.
    func draftRule(from sentence: String, in folderID: UUID) async throws(ClaudeTrouble) {
        let known = folders().flatMap { folder in [folder.path] + folder.rules.flatMap(\.actions).map(\.folder) }.filter { !$0.isEmpty }
        let draft = try await RuleDraft.ask(claude.command, for: sentence, folders: FolderFinder(known: known))
        // The sheet may be gone by now.
        guard !Task.isCancelled, case .describe(folderID)? = sheet else { return }
        let missing = draft.unknownFolders.map { "“\($0)”" }.joined(separator: ", ")
        sheet = nil
        // Two sheets cannot trade places at once. Without `try`: closing the sheet cancels this task.
        await Task { try? await Task.sleep(for: .milliseconds(400)) }.value
        sheet = .editor(folder: folderID, rule: draft.rule, isNew: true,
                        note: missing.isEmpty ? nil : String(localized: "Usher cannot find the folder \(missing). Choose it below."))
    }

    func editRule(_ rule: Rule, in folder: WatchedFolder) {
        sheet = .editor(folder: folder.uid, rule: rule, isNew: false)
    }

    func duplicateRule(_ rule: Rule, in folder: WatchedFolder) {
        var copy = rule
        copy.id = UUID()
        copy.isOn = false
        copy.name = String(localized: "\(rule.name) copy")
        var rules = folder.rules
        rules.insert(copy, at: (rules.firstIndex { $0.id == rule.id } ?? rules.count - 1) + 1)
        folder.rules = rules
        save()
        selectedRule = copy.id
    }

    func deleteRule(_ id: UUID, in folder: WatchedFolder) {
        folder.rules.removeAll { $0.id == id }
        if selectedRule == id { selectedRule = nil }
        save()
    }

    func moveRules(in folder: WatchedFolder, from source: IndexSet, to target: Int) {
        folder.rules.move(fromOffsets: source, toOffset: target)
        save()
    }

    /// Keeps what was edited. A rule that is on and now does something else is
    /// turned off until the user has seen in the preview what that means.
    func store(_ edited: Rule, replacing old: Rule, in folderID: UUID) {
        guard let folder = folder(folderID) else { return }
        var rule = edited.replacing(old)
        let isKnown = folder.rules.contains { $0.id == old.id }
        let needsPreview = !isKnown || (old.isOn && rule.id != old.id)
        if needsPreview { rule.isOn = false }
        put(rule, replacing: old.id, in: folder)
        sheet = nil
        selectedRule = rule.id
        // The preview opens when the editor is gone; two sheets cannot trade places at once.
        if needsPreview { showPreview(of: rule, in: folderID, after: .milliseconds(400)) }
    }

    func showPreview(of rule: Rule, in folderID: UUID, after delay: Duration = .zero) {
        Task {
            try? await Task.sleep(for: delay)
            sheet = .preview(folder: folderID, rule: rule)
        }
    }

    func turnOff(_ rule: Rule, in folder: WatchedFolder) {
        var rule = rule
        rule.isOn = false
        put(rule, replacing: rule.id, in: folder)
    }

    enum Scope {
        /// Also files that are there now, apart from the ones unchecked in the preview.
        case allFiles(chosen: Set<String>, leaveAlone: [FileFacts])
        case onlyNewFiles
    }

    func turnOn(_ rule: Rule, in folderID: UUID, for scope: Scope) {
        guard let folder = folder(folderID) else { return }
        var rule = rule
        rule.isOn = true
        switch scope {
        case .onlyNewFiles:
            rule.activeSince = .now
            put(rule, replacing: rule.id, in: folder)
        case .allFiles(let chosen, let leaveAlone):
            rule.activeSince = .distantPast
            // First the exceptions, so the watcher cannot get to them before they are known.
            watcher.leaveAlone(leaveAlone, rule: rule, folderID: folderID)
            put(rule, replacing: rule.id, in: folder)
            watcher.apply(rule, in: folder.plan, to: chosen)
        }
    }

    private func put(_ rule: Rule, replacing id: UUID, in folder: WatchedFolder) {
        var rules = folder.rules
        if let index = rules.firstIndex(where: { $0.id == id }) { rules[index] = rule } else { rules.append(rule) }
        folder.rules = rules
        save()
    }

    // MARK: Review

    var currentItem: ClaudeItem? {
        guard page == .review, let id = selectedItem else { return nil }
        let review = ClaudeItem.State.review.rawValue
        return (try? context.fetch(FetchDescriptor<ClaudeItem>(predicate: #Predicate { $0.uid == id && $0.stateName == review })))?.first
    }

    /// The rule of that file. An empty one when it is gone.
    var currentItemRule: Rule {
        currentItem.flatMap { item in folder(item.folderID)?.rules.first { $0.id == item.ruleID } } ?? Rule()
    }

    /// Every detail the rule needs is there and can be used.
    var canApprove: Bool {
        guard currentItem != nil else { return false }
        let rule = currentItemRule
        return rule.usesClaude && rule.details.allSatisfy { $0.clean(itemDetails[$0] ?? "") != nil }
    }

    func proposal() async -> Outcome? {
        guard let item = currentItem, let folder = folder(item.folderID) else { return nil }
        return await watcher.proposal(currentItemRule, in: folder.plan, for: item.path, details: itemDetails)
    }

    func approveItem() {
        guard canApprove, let item = currentItem, let folder = folder(item.folderID) else { return }
        let rule = currentItemRule
        // Gone in the meantime: a round clears it from the list.
        guard let facts = FileFacts(at: URL(fileURLWithPath: item.path)) else { return watcher.check() }
        claude.approve(item, rule: rule, details: itemDetails, about: facts, access: folder.claudeAccess)
        watcher.apply(rule, in: folder.plan, to: [facts.id])
        selectedItem = nil
    }

    func rejectItem() {
        guard let item = currentItem else { return }
        if let facts = FileFacts(at: URL(fileURLWithPath: item.path)) { watcher.leaveAlone([facts], rule: currentItemRule, folderID: item.folderID) }
        claude.close(item)
        selectedItem = nil
    }

    // MARK: Activity

    func undo(_ entry: ActivityEntry) {
        watcher.undo(entry) { [weak self] message in self?.message = message }
    }

    static func reveal(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func syncMenus() {
        MenuState.shared.update(hasFolder: currentFolder != nil && sheet == nil, hasRule: currentRule != nil && sheet == nil,
                                canUndo: currentEntry?.canUndo == true && sheet == nil, isPaused: watcher.isPaused,
                                hasItem: currentItem != nil && sheet == nil, canApprove: canApprove && sheet == nil)
    }

    func togglePause() {
        watcher.isPaused.toggle()
        syncMenus()
    }
}

/// What the menu bar commands depend on. SwiftUI commands do not follow an
/// @Observable model, so the App observes this and passes the values in.
final class MenuState: ObservableObject {
    static let shared = MenuState()
    @Published private(set) var hasFolder = false
    @Published private(set) var hasRule = false
    @Published private(set) var canUndo = false
    @Published private(set) var isPaused = false
    @Published private(set) var hasItem = false
    @Published private(set) var canApprove = false

    func update(hasFolder: Bool, hasRule: Bool, canUndo: Bool, isPaused: Bool, hasItem: Bool, canApprove: Bool) {
        if self.hasItem != hasItem { self.hasItem = hasItem }
        if self.canApprove != canApprove { self.canApprove = canApprove }
        if self.hasFolder != hasFolder { self.hasFolder = hasFolder }
        if self.hasRule != hasRule { self.hasRule = hasRule }
        if self.canUndo != canUndo { self.canUndo = canUndo }
        if self.isPaused != isPaused { self.isPaused = isPaused }
    }
}
