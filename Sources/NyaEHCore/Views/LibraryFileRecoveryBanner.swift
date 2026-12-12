import SwiftUI

struct LibraryFileRecoveryBanner: View {
    let store: LibraryFileStore
    let l: AppLocalizer
    let visible: Bool
    @State private var acknowledging = false
    @State private var confirming = false
    @State private var partial: LibraryPartialCopy?
    @State private var failed = false

    private struct Check: Equatable {
        let operation: UUID?
        let refresh: UUID
        let connected: Bool
    }

    var body: some View {
        let check = Check(operation: store.pending?.operation.id, refresh: store.previewRevision,
                          connected: store.rootURL != nil && visible && !store.working)
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Label(l.string(.filesRecovery), systemImage: "exclamationmark.triangle")
                    .font(.headline)
                if let op = store.pending?.operation {
                    Text(verbatim: [op.input?.source, op.target].compactMap { $0 }.joined(separator: " → "))
                        .font(.caption).textSelection(.enabled).lineLimit(3)
                }
                if let partial {
                    Text(l.string(.filesPartial) + " · " + ByteCountFormatter.string(
                        fromByteCount: partial.identity.bytes, countStyle: .file))
                    Text(verbatim: partial.path).font(.caption).textSelection(.enabled).lineLimit(3)
                }
                if failed || partial?.verified == false { Text(l.string(.filesUnverified)).font(.callout) }
            }
            Spacer()
            VStack {
                if partial?.verified == true {
                    Button(l.string(.filesCleanup)) { confirming = true }.disabled(!check.connected)
                } else {
                    Button(l.string(.filesSync)) { store.recover() }.disabled(!check.connected || partial != nil)
                }
                if store.pending != nil {
                    Button(l.string(partial == nil ? .filesAcknowledge : .filesKeepPartial)) { acknowledging = true }
                }
            }.disabled(store.working)
        }
        .padding(12).background(.orange.opacity(0.12))
        .task(id: check) {
            partial = nil
            failed = false
            guard check.connected else { return }
            do {
                let value = try await store.partialCopy()
                guard !Task.isCancelled, value?.id == check.operation else { return }
                partial = value
            } catch { if !Task.isCancelled { failed = true } }
        }
        .alert(l.string(.filesCleanup), isPresented: $confirming, presenting: partial) { copy in
            Button(l.string(.filesCleanup), role: .destructive) { store.discardPartial(copy) }
            Button(l.string(.cancel), role: .cancel) {}
        } message: { copy in Text(verbatim: copy.path) }
        .alert(l.string(.filesAcknowledge), isPresented: $acknowledging, presenting: store.pending) { receipt in
            Button(l.string(.filesAcknowledge), role: .destructive) { store.acknowledge(receipt.operation.id) }
            Button(l.string(.cancel), role: .cancel) {}
        } message: { _ in Text(l.string(.filesAcknowledgeHint)) }
    }
}
