import SwiftUI

/// One gesture has one confirmation, even when it also needs conflict resolution.
struct LibraryFileReviewView: View {
    let store: LibraryFileStore
    let review: LibraryFileReview
    let l: AppLocalizer
    @State private var removeRecords = false
    private var trash: Bool { review.plan.hasTrash }
    private var title: L10nKey {
        if trash { return .moveToTrash }
        return review.conflicts.isEmpty ? .filesReview : .filesConflict
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(l.string(title), systemImage: trash ? "trash" : "folder")
                .font(.title2.bold())
            let operations = review.plan.ordered
            let count = review.links.values.reduce(0) { $0 + $1.count }
            HStack {
                Text("\(l.string(.filesCount)) \(operations.count)")
                Text("\(l.string(.filesIndexed)) \(count)")
                Spacer()
                if store.working { ProgressView().controlSize(.small) }
                if !review.conflicts.isEmpty {
                    Label("\(l.string(.filesConflict)) \(review.conflicts.count)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }.foregroundStyle(.secondary)
            if trash {
                Text(l.string(.filesTrashHint)).fixedSize(horizontal: false, vertical: true)
                if count > 0 {
                    Toggle("\(l.string(.filesRemoveRecords)) (\(count))", isOn: $removeRecords)
                        .foregroundStyle(removeRecords ? Color.red : Color.primary)
                }
            }
            List(operations) { op in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(l.string(op.key)).fontWeight(.medium)
                        Spacer()
                        if op.bytes > 0 { Text(ByteCountFormatter.string(fromByteCount: op.bytes, countStyle: .file)) }
                    }
                    if let input = op.input { Text(input.source).foregroundStyle(.secondary).textSelection(.enabled) }
                    if !trash { Text("→ " + op.target).textSelection(.enabled) }
                    if !op.extras.isEmpty {
                        DisclosureGroup("\(l.string(.filesExtras)) (\(op.extras.count))") {
                            ForEach(op.extras) { file in Text(file.path).textSelection(.enabled) }
                        }.foregroundStyle(.orange)
                    }
                    if !op.contents.isEmpty {
                        DisclosureGroup("\(l.string(.files)) (\(op.contents.count))") {
                            ForEach(op.contents) { file in Text(file.path).textSelection(.enabled) }
                        }
                    }
                    if review.conflicts.contains(op.id) {
                        HStack {
                            Text(l.string(.filesConflict)).foregroundStyle(.orange)
                            Spacer()
                            Button(l.string(.filesSkip)) { store.resolve(op, keeping: false) }
                            Button(l.string(.filesKeep)) { store.resolve(op, keeping: true) }
                        }.buttonStyle(.bordered).controlSize(.small)
                    }
                }.padding(.vertical, 6)
            }.listStyle(.inset)
            HStack {
                Button(l.string(.cancel)) { store.cancelReview() }.keyboardShortcut(.cancelAction)
                Spacer()
                if trash {
                    Button(l.string(.moveToTrash), role: .destructive) { store.confirm(review, removeRecords: removeRecords) }
                } else {
                    Button(l.string(.filesApply)) { store.confirm(review, removeRecords: false) }
                        .disabled(!review.conflicts.isEmpty).buttonStyle(.borderedProminent)
                }
            }
        }.padding(20).frame(width: 610, height: 460)
            .disabled(store.working).interactiveDismissDisabled()
    }
}

struct LibraryFileReportView: View {
    let result: LibraryFileResult
    let l: AppLocalizer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            if let message = result.failure { Text(message).foregroundStyle(.orange) }
            List {
                section(.filesNeedsCheck, result.uncertain)
                section(.filesSkipped, result.skipped)
                section(.filesRemaining, result.remaining)
                section(.filesCompleted, result.completed)
            }
            Button(l.string(.close)) { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding().frame(width: 540, height: 380)
    }

    @ViewBuilder private func section(_ title: L10nKey, _ paths: [String]) -> some View {
        if !paths.isEmpty {
            Section("\(l.string(title)) (\(paths.count))") {
                ForEach(paths.indices, id: \.self) { i in Text(paths[i]).textSelection(.enabled) }
            }
        }
    }
}
