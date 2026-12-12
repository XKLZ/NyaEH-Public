import SwiftUI

/// This inset belongs to the file scroller, keeping the last row within
/// reach even when a result expands or the side panels are being resized.
struct LibraryFileStatus: View {
    let store: LibraryFileStore
    let preferences: AppPreferences
    @Binding var showingReport: Bool
    let onImport: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var l: AppLocalizer { preferences.localizer }

    var body: some View {
        VStack(spacing: 8) {
            if !store.query.isEmpty && store.recursive && !store.working &&
                (!store.searchingSubfolders || store.loading) {
                HStack {
                    Text(l.string(store.searchingSubfolders ? .filesSearching : .filesSearchHint))
                        .font(.callout).foregroundStyle(.secondary)
                    if store.searchingSubfolders {
                        Button(l.string(.cancel)) { store.query = "" }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassEffect(.regular, in: .capsule)
            }
            if store.working {
                HStack {
                    ProgressView().controlSize(.small)
                    if store.total > 0 { Text("\(store.completed) / \(store.total)").monospacedDigit() }
                    Spacer()
                    Button(l.string(.cancel)) { store.stop() }
                }
                .padding(10)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
            } else if let result = store.outcome {
                report(result)
            }
            HStack(spacing: 6) {
                let total = store.entries.count
                let count = store.selection.count
                let summary = count == 0 ? "\(l.string(.filesCount)) \(total)" : "\(l.string(.filesSelected)) \(count) / \(total)"
                ViewThatFits(in: .horizontal) {
                    Text(summary).fixedSize()
                    Text(count == 0 ? "\(total)" : "\(count) / \(total)")
                }
                .font(.callout).monospacedDigit()
                .lineLimit(1).padding(.horizontal, 13).frame(height: 34)
                .glassEffect(.regular, in: .capsule)
                .accessibilityLabel(summary).accessibilityIdentifier("file-count")
                if store.filter != .all {
                    Button { store.filter = .all } label: {
                        HStack(spacing: 6) {
                            Text(l.string(store.filter.title)).lineLimit(1)
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .font(.callout).padding(.horizontal, 10).frame(height: 34)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule)
                    .help(l.string(.filesClearFilter)).accessibilityLabel(l.string(.filesClearFilter))
                    .accessibilityValue(l.string(store.filter.title)).accessibilityIdentifier("file-filter-clear")
                }
                Spacer(minLength: 0)
                if store.loading { ProgressView().controlSize(.small) }
                Button { store.refresh(preferences) } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 17))
                        .symbolEffect(.rotate, options: .nonRepeating, value: reduceMotion ? 0 : store.refreshCount)
                        .frame(width: 36, height: 36).contentShape(.circle)
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                .disabled(!store.canRefresh)
                .accessibilityLabel(l.string(.refresh)).help(l.string(.refresh))
                .accessibilityIdentifier("file-refresh")
            }
        }
    }

    private func report(_ result: LibraryFileResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { showingReport = true } label: {
                    HStack(spacing: 4) {
                        Text(reportTitle(result)).lineLimit(2).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right")
                    }
                }.buttonStyle(.link)
                Spacer(minLength: 0)
                if result.copied { Button(l.string(.importLibrary), action: onImport) }
                Button { store.clearOutcome() } label: {
                    Label(l.string(.close), systemImage: "xmark")
                }.labelStyle(.iconOnly).buttonStyle(.plain).help(l.string(.close))
            }
            if let failure = result.failure {
                Text(failure).foregroundStyle(.orange).lineLimit(2).help(failure)
            }
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func reportTitle(_ result: LibraryFileResult) -> String {
        var parts = ["\(l.string(.filesCompleted)) \(result.completed.count)"]
        if !result.remaining.isEmpty { parts.append("\(l.string(.filesRemaining)) \(result.remaining.count)") }
        if !result.uncertain.isEmpty { parts.append("\(l.string(.filesNeedsCheck)) \(result.uncertain.count)") }
        if !result.skipped.isEmpty { parts.append("\(l.string(.filesSkipped)) \(result.skipped.count)") }
        return parts.joined(separator: "  ")
    }
}
