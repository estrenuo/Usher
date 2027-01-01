import SwiftUI
import UsherKit

/// One sentence in, a rule to read and change out. The rule editor comes next.
struct DescribeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    @State private var sentence = ""
    @State private var problem: String?
    @State private var work: Task<Void, Never>?

    private var isEmpty: Bool { sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Describe a Rule")
                    .font(.headline)
                Text("Claude turns your sentence into a rule. You read and change it before it does anything.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Sentence", text: $sentence, prompt: Text("Move PDF invoices to Documents/Invoices and put the date in front of the name"), axis: .vertical)
                .labelsHidden()
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
                .disabled(work != nil)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Claude gets this sentence, and nothing about your files.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: Space.sm) {
                if work != nil {
                    ProgressView().controlSize(.small)
                    Text("Claude is writing the rule…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Write Rule", action: write)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isEmpty || work != nil)
            }
        }
        .padding(Space.margin)
        .frame(width: 520)
        .onDisappear { work?.cancel() }
    }

    private func write() {
        problem = nil
        work = Task {
            do throws(ClaudeTrouble) { try await model.draftRule(from: sentence, in: folderID) } catch {
                // Claude did answer, but not with a rule Usher can use.
                problem = error == .badAnswer ? String(localized: "Claude could not make a rule of this. Try it in other words.") : error.text
            }
            work = nil
        }
    }
}
