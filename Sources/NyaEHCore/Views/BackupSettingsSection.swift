import AppKit
import SwiftUI

// Keep the snapshot and selection while searching or switching panes. Only inventory
// changes invalidate a loaded snapshot. Permission to restore or delete stays in the pane.
@MainActor @Observable
final class BackupSettingsState {
    private(set) var listing = BackupListing()
    private(set) var revision = 0
    private(set) var readError: String?
    private(set) var loaded = false
    var selected: Set<UUID> = []
    var includeImages = false

    func visit() {
        if revision == 0 || readError != nil { revision += 1 }
    }

    func inventoryChanged() {
        if revision > 0 { revision += 1 }
    }

    func reload(from backups: LibraryBackupService?) async {
        guard !Task.isCancelled, revision > 0, let backups else { return }
        let requested = revision
        do {
            let result = try await Task.detached(priority: .utility) { try backups.listing() }.value
            guard !Task.isCancelled, requested == revision else { return }
            listing = result
            selected.formIntersection(result.entries.map(\.id))
            readError = nil
        } catch {
            guard !Task.isCancelled, requested == revision else { return }
            readError = error.localizedDescription
        }
        loaded = true
    }
}

struct BackupSettingsSection: View {
    @Bindable var store: MaintenanceStore
    let localizer: AppLocalizer

    @Bindable var state: BackupSettingsState
    private var listing: BackupListing { state.listing }
    @State private var pendingRestore: BackupCommand?
    @State private var pendingDelete: [BackupEntry]?

    var body: some View {
        Section {
            LabeledContent(localizer.string(.status)) {
                if !state.loaded {
                    ProgressView().controlSize(.small)
                } else if let problem = state.readError ?? listing.issue {
                    Text(problem).foregroundStyle(.red).textSelection(.enabled)
                } else {
                    Text(localizer.string(listing.pending ? .backupDue : .settingsBackupOK))
                }
            }.setting(.backupAutoKind)
            LabeledContent(localizer.string(.settingsBackupRecent)) {
                if let latest = listing.entries.first {
                    Text(latest.createdAt.formatted(date: .abbreviated, time: .shortened))
                } else if state.loaded { Text(localizer.string(.backupEmpty)) }
            }.setting(.settingsBackupRecent)
            LabeledContent(localizer.string(.backupLocation)) {
                Text(listing.destination).font(.caption).textSelection(.enabled)
            }.setting(.backupLocation)
            HStack {
                Button(localizer.string(.backupChoose), action: chooseDestination)
                    .accessibilityIdentifier("backup.chooseLocation")
                Button(localizer.string(.backupLocal)) { run(.destination(nil)) }
            }
            if store.isManagingBackup { ProgressView().controlSize(.small) }
            if let message = store.backupMessage { Text(message).font(.footnote).textSelection(.enabled) }
        } header: {
            Text(localizer.string(.backupAutoKind))
        } footer: {
            Text(localizer.string(.backupDescription))
        }
        .disabled(store.isManagingBackup)

        Section(localizer.string(.settingsBackupManual)) {
            Toggle(localizer.string(.backupImages), isOn: $state.includeImages).setting(.backupImages)
            Button(localizer.string(.exportBackup), action: export).setting(.exportBackup)
        }.disabled(store.isManagingBackup)
        Section(localizer.string(.restore)) {
            Button(localizer.string(.settingsRestore), action: restoreFile).setting(.settingsRestore)
        }.disabled(store.isManagingBackup)

        Section(localizer.string(.settingsBackupHistory)) {
            LabeledContent(localizer.string(.backupTotal), value: size(listing.entries))
                .setting(.settingsBackupHistory)
            if state.loaded && listing.entries.isEmpty { Text(localizer.string(.backupEmpty)).foregroundStyle(.secondary) }
            rows(for: listing.entries.filter { !$0.legacy })
            if listing.entries.contains(where: \.legacy) {
                Text(localizer.string(.backupLegacy)).font(.subheadline.weight(.semibold))
                rows(for: listing.entries.filter(\.legacy))
            }
            HStack {
                Button(localizer.string(.restore)) {
                    if let id = state.selected.first { pendingRestore = .restoreEntry(id) }
                }
                .disabled(state.selected.count != 1)
                .accessibilityIdentifier("backup.restoreSelection")
                Button(localizer.string(.moveToTrash), role: .destructive) {
                    pendingDelete = listing.entries.filter { state.selected.contains($0.id) }
                }
                .disabled(state.selected.isEmpty)
                .accessibilityIdentifier("backup.trashSelection")
            }
        }
        .disabled(store.isManagingBackup)
        .confirmationDialog(localizer.string(.confirmRestore), isPresented: Binding(
            get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }
        ), presenting: pendingRestore) { command in
            Button(localizer.string(.restore), role: .destructive) { run(command) }
        } message: { _ in Text(localizer.string(.restoreWarning)) }
        .confirmationDialog(localizer.string(.moveToTrash), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { items in
            Button(localizer.string(.moveToTrash), role: .destructive) { run(.delete(Set(items.map(\.id)))) }
        } message: { items in
            Text(String(format: localizer.string(.backupDeleteFormat), items.count, size(items)))
        }
    }

    private func rows(for items: [BackupEntry]) -> some View {
        ForEach(items) { item in
            Toggle(isOn: Binding(get: { state.selected.contains(item.id) }, set: { value in
                if value { state.selected.insert(item.id) } else { state.selected.remove(item.id) }
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(localizer.string(item.kind.label))
                        Text(item.createdAt.formatted(date: .abbreviated, time: .standard))
                    }
                    Text([size([item]), localizer.string(item.includesImages ? .backupHasImages : .backupDBOnly),
                          listing.paths[item.id] ?? ""].joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if item.pendingRemoval { Text(localizer.string(.backupRemovePending)).font(.caption) }
                }
            }
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("backup.entry." + item.id.uuidString)
        }
    }

    private func size(_ entries: [BackupEntry]) -> String {
        ByteCountFormatter.string(fromByteCount: entries.reduce(0) { $0 + $1.bytes }, countStyle: .file)
    }

    private func run(_ command: BackupCommand) { store.catalog.manageBackup(command, localizer: localizer) }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { run(.destination(url)) }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "NyaEH-Backup.nyaehbackup"
        if panel.runModal() == .OK, let url = panel.url { run(.export(url, images: state.includeImages)) }
    }

    private func restoreFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url { pendingRestore = .restoreFile(url) }
    }
}

private extension LibraryBackupKind {
    var label: L10nKey {
        switch self {
        case .automatic: .backupAutoKind
        case .daily: .backupDaily
        case .weekly: .backupWeekly
        case .preImport: .backupImport
        case .preMigration: .backupMigration
        case .preRestore: .backupRestore
        case .preRepair: .backupRepair
        case .manual: .exportBackup
        }
    }
}
