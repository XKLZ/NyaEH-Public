import AppKit
import SwiftUI

struct LibrarySettingsPane: View {
    @Bindable var preferences: AppPreferences
    @Bindable var store: MaintenanceStore
    let localizer: AppLocalizer
    var files: LibraryFileStore?

    var body: some View {
        Section(localizer.string(.libraryLocation)) {
            LabeledContent(localizer.string(.libraryLocation)) {
                Text(preferences.libraryRootPath ?? localizer.string(.libraryNotSelected))
                    .foregroundStyle(preferences.libraryRootPath == nil ? .secondary : .primary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            .setting(.libraryLocation)
            if let files {
                Button {
                    files.requestOpen = UUID()
                    files.mainWindow?.makeKeyAndOrderFront(nil)
                } label: {
                    Label(localizer.string(.filesManager), systemImage: "folder")
                }
                .setting(.filesManager)
            }
            LabeledContent(localizer.string(.lastLibraryScan), value: lastScan).setting(.lastLibraryScan)

            HStack {
                Button(action: chooseLibraryRoot) {
                    Label(localizer.string(preferences.libraryRootPath == nil ? .selectLibrary : .settingsChangeFolder), systemImage: "folder")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.catalog.canChooseLibraryRoot)
                if preferences.libraryRootPath != nil {
                    Button(action: scanLibrary) {
                        Label(localizer.string(.scanLibrary), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(store.isScanning)
                }
            }
            .setting(.scanLibrary)

            if store.isScanning {
                ProgressView(value: store.scanProgress.fractionCompleted) {
                    Text(store.scanProgress.phase)
                }
            }
            if let scanSummary = store.catalog.scanSummary {
                LabeledContent(localizer.string(.scanResult), value: scanSummary)
            }
        }

        Section(localizer.string(.settingsMigrate)) {
            Button {
                chooseImportFolder()
            } label: {
                Label(localizer.string(.importExhentaiMangaManager), systemImage: "square.and.arrow.down")
            }
            .disabled(store.catalog.isImporting)
            .setting(.settingsMigrate)

            if store.catalog.isImporting {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.catalog.importProgress.fractionCompleted)
                    Text(store.catalog.importProgress.phase)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let importSummary = store.catalog.importSummary {
                LabeledContent(localizer.string(.importProgress), value: importSummary)
            }

            if let importBackupPath = store.catalog.importBackupPath {
                LabeledContent(localizer.string(.importBackup)) {
                    Text(importBackupPath)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var lastScan: String {
        guard let stamp = preferences.lastLibraryScanCompletedAt else { return localizer.string(.neverScanned) }
        return Date(timeIntervalSince1970: Double(stamp) / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    private func chooseLibraryRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = localizer.string(.selectLibrary)

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            let previous = preferences.libraryRootPath
            try preferences.setLibraryRoot(url: url)
            if previous != preferences.libraryRootPath { preferences.lastLibraryScanCompletedAt = nil }
            store.catalog.scanSummary = nil
        } catch {
            store.catalog.loadError = error.localizedDescription
        }
    }

    private func scanLibrary() {
        guard let rootURL = preferences.libraryRootURL else {
            store.catalog.loadError = localizer.string(.libraryNotSelected)
            return
        }
        store.catalog.scanLibrary(rootURL: rootURL, localizer: localizer) { _ in
            preferences.lastLibraryScanCompletedAt = Timestamp.nowMilliseconds()
        }
    }

    private func chooseImportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = localizer.string(.importSelectFolder)

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        store.catalog.importExhentaiMangaManager(from: url, localizer: localizer)
    }
}
