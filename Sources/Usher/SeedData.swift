import Foundation
import SwiftData
import UsherKit

/// Sample data for snapshots: APP_SEED=1 with APP_STORE in /tmp fills an empty
/// store with folders, rules and activity, and makes sample files in
/// /tmp/Usher-sample. Only what a person can create in the app.
@MainActor
enum SeedData {
    private static let root = URL(fileURLWithPath: "/tmp/Usher-sample", isDirectory: true)

    static func insertIfRequested(into model: AppModel) {
        guard ProcessInfo.processInfo.environment["APP_SEED"] == "1" else { return }
        guard Store.isOverridden else {
            print("APP_SEED ignored: APP_STORE must be a file in /tmp")
            return
        }
        guard model.folders().isEmpty else { return }
        try? FileManager.default.removeItem(at: root)
        for folder in ["Downloads", "Desktop", "Archive", "Pictures"] {
            try? FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        for name in ["Invoice 2026-118 Northwind.pdf", "invoice_march.pdf", "Boarding pass.pdf", "Setup Assistant 4.2.dmg",
                     "Annual report with a rather long title that does not fit on one line of the list, final version 3.pdf", "holiday.heic"] {
            try? Data("sample".utf8).write(to: root.appending(path: "Downloads/\(name)"))
        }
        let archive = root.appending(path: "Archive").path, pictures = root.appending(path: "Pictures").path
        model.addFolder(root.appending(path: "Downloads"))
        model.currentFolder?.rules = [
            Rule(name: "Invoices", isOn: true, conditions: [Condition(.kind, .equals, kind: .pdf), Condition(.name, .contains, text: "invoice")],
                 actions: [Action(.rename, text: "{year}-{month}-{day} {name}"), Action(.addTags, text: "Invoice"), Action(.move, folder: archive, text: "{year}/{month}")],
                 activeSince: .distantPast),
            Rule(name: "Photos", isOn: true, conditions: [Condition(.kind, .equals, kind: .image)],
                 actions: [Action(.move, folder: pictures)], activeSince: Date(timeIntervalSince1970: 1_790_000_000)),
            Rule(name: "Old installers", conditions: [Condition(.kind, .equals, kind: .installer), Condition(.added, .olderThan, number: 30)],
                 actions: [Action(.trash)]),
            Rule(name: "Contracts", conditions: [Condition(.kind, .equals, kind: .pdf), Condition(.claude, .saysYes, text: "a signed contract")],
                 actions: [Action(.rename, text: "{document date} {sender} {subject}"), Action(.move, folder: archive, text: "{sender}")]),
        ]
        model.addFolder(root.appending(path: "Desktop"))
        let downloads = model.folders()[0], context = model.container.mainContext
        func add(_ name: String, _ rule: Int, _ steps: [Step], to: String, hours: Double, status: ActivityEntry.Status = .done, problem: Problem? = nil) {
            let rule = downloads.rules[rule]
            let entry = ActivityEntry(folderID: downloads.uid, ruleID: rule.id, ruleName: rule.name, fileID: UUID().uuidString,
                                      from: root.appending(path: "Downloads/\(name)").path, to: to, status: status)
            entry.date = .now.addingTimeInterval(-hours * 3_600)
            entry.steps = steps
            entry.problem = problem
            context.insert(entry)
        }
        let old = root.appending(path: "Downloads/Invoice 117.pdf").path, renamed = root.appending(path: "Downloads/2026-12-30 Invoice 117.pdf").path
        let filed = "\(archive)/2026/12/2026-12-30 Invoice 117.pdf"
        add("Invoice 117.pdf", 0, [.moved(from: old, to: renamed, madeFolders: []), .tagged(added: ["Invoice"], before: nil),
                                   .moved(from: renamed, to: filed, madeFolders: [])], to: filed, hours: 1)
        add("sunset.jpg", 1, [], to: root.appending(path: "Downloads/sunset.jpg").path, hours: 3, status: .failed, problem: .folderMissing("/Volumes/Photos"))
        add("Editor 9.dmg", 2, [.trashed(from: old, to: "/tmp/Usher-sample/Trash/Editor 9.dmg")], to: "/tmp/Usher-sample/Trash/Editor 9.dmg", hours: 27)
        add("cat.png", 1, [.moved(from: old, to: "\(pictures)/cat.png", madeFolders: [])], to: root.appending(path: "Downloads/cat.png").path, hours: 50, status: .undone)
        model.claude.pretend(.ready, used: 12)
        let contracts = downloads.rules[3]
        func ask(_ name: String, _ answer: ClaudeAnswer?) {
            let item = ClaudeItem(folderID: downloads.uid, ruleID: contracts.id, ruleName: contracts.name, fileID: UUID().uuidString)
            item.path = root.appending(path: "Downloads/\(name)").path
            item.need = ClaudeNeed(questions: ["a signed contract"], details: contracts.details)
            item.answer = answer
            item.state = answer == nil ? .waiting : .review
            context.insert(item)
        }
        ask("Boarding pass.pdf", ClaudeAnswer(verdicts: ["a signed contract": .unsure], details: [.sender: "Northwind", .documentDate: "2026-12-29"],
                                              asked: contracts.details, isSureOfDetails: false, reason: "The name says boarding pass, but it mentions an agreement."))
        ask("invoice_march.pdf", .unsure(of: ClaudeNeed(questions: ["a signed contract"], details: contracts.details)))
        ask("scan_0042.pdf", nil)
        ask("Agreement draft.pdf", nil)
        model.claude.pretend(.limitReached)
        model.save()
        model.page = .folder(downloads.uid)
    }

    /// Every page and sheet, by the name its snapshot gets.
    static func pages(_ model: AppModel) -> [(String, () -> Void)] {
        let folders = model.folders()
        guard let first = folders.first, let last = folders.last, let rule = first.rules.first else {
            return [("no-folders", { model.page = .activity }), ("review-empty", { model.page = .review })]
        }
        return [
            ("folder", { model.page = .folder(first.uid); model.selectedRule = rule.id }),
            ("folder-empty", { model.page = .folder(last.uid) }),
            ("activity", {
                model.page = .activity
                let all = try? model.container.mainContext.fetch(FetchDescriptor<ActivityEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)]))
                model.selectedEntry = all?.first?.uid
            }),
            ("review", {
                model.page = .review
                model.selectedItem = model.claude.items(.review).first?.uid
                model.itemDetails[.subject] = "Flight to Lisbon"
            }),
            ("review-open", { model.page = .review; model.selectedItem = model.claude.items(.review).last?.uid }),
            ("review-waiting", { model.page = .review; model.selectedItem = model.claude.items(.waiting).first?.uid }),
            ("editor", { model.page = .folder(first.uid); model.editRule(rule, in: first) }),
            ("editor-new", { model.page = .folder(first.uid); model.newRule() }),
            ("editor-claude", { model.page = .folder(first.uid); model.editRule(first.rules[3], in: first) }),
            ("preview-claude", { model.page = .folder(first.uid); model.showPreview(of: first.rules[3], in: first.uid) }),
            ("describe", { model.page = .folder(first.uid); model.describeRule() }),
            ("editor-drafted", {
                let drafted = Rule(name: "Receipts", conditions: [Condition(.kind, .equals, kind: .pdf), Condition(.contents, .contains, text: "receipt")],
                                   actions: [Action(.rename, text: "{year}-{month}-{day} {name}"), Action(.move)])
                let missing = "“Receipts”"
                model.page = .folder(first.uid)
                model.sheet = .editor(folder: first.uid, rule: drafted, isNew: true,
                                      note: String(localized: "Usher cannot find the folder \(missing). Choose it below."))
            }),
            ("preview", { model.page = .folder(first.uid); model.showPreview(of: rule, in: first.uid) }),
            ("preview-empty", { model.page = .folder(first.uid); model.showPreview(of: first.rules[2], in: first.uid) }),
            ("preview-empty-on", {
                var rule = first.rules[2]
                rule.isOn = true
                model.page = .folder(first.uid)
                model.showPreview(of: rule, in: first.uid)
            }),
        ]
    }
}
