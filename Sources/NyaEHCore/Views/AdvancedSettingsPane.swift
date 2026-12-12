import SwiftUI

struct AdvancedSettingsPane: View {
    @Bindable var preferences: AppPreferences
    let store: MaintenanceStore
    let localizer: AppLocalizer
    @Bindable var navigation: SettingsNavigation
    let development: Bool
    @State private var showingRepairConfirmation = false
    @State private var showingVacuumConfirmation = false
    @State private var showingFavoritesConfirmation = false
    @State private var showingClearConfirmation = false

    var body: some View {
        health
        Section {
            DisclosureGroup(isExpanded: $navigation.precisionExpanded) {
                LabeledContent(localizer.string(.coverSimilarityMaximumDistance)) {
                    Slider(value: $preferences.coverSimilarityMaximumDistance,
                           in: AppPreferences.coverSimilarityDistanceRange, step: 1)
                        .accessibilityLabel(localizer.string(.settingsPrecision))
                        .frame(maxWidth: 240)
                    Text(preferences.coverSimilarityMaximumDistance, format: .number)
                        .monospacedDigit()
                }
                Text(localizer.string(.settingsPrecisionHint)).font(.caption).foregroundStyle(.secondary)
            } label: {
                Text(localizer.string(.settingsPrecision))
            }.setting(.settingsPrecision)
        }
        indexes
        Section(localizer.string(.databaseMaintenance)) {
            Button(localizer.string(.settingsCompactDatabase)) { showingVacuumConfirmation = true }
                .disabled(store.isRunningDataHealthCheck)
                .setting(.settingsCompactDatabase)
                .confirmationDialog(localizer.string(.settingsCompactDatabase), isPresented: $showingVacuumConfirmation) {
                    Button(localizer.string(.settingsCompactDatabase)) { store.catalog.vacuumDatabase() }
                } message: {
                    Text(localizer.string(.settingsCompactHelp))
                }
            Text(localizer.string(.settingsCompactHelp)).font(.footnote).foregroundStyle(.secondary)
        }
        if development { diagnostics }
    }

    private var health: some View {
        Section(localizer.string(.dataHealthCheck)) {
            HStack {
                Button {
                    store.catalog.runDataHealthCheck()
                } label: {
                    Label(localizer.string(.runCheck), systemImage: "checkmark.shield")
                }
                .setting(.dataHealthCheck)
                Button {
                    showingRepairConfirmation = true
                } label: {
                    Label(localizer.string(.repairDerivedData), systemImage: "wrench.and.screwdriver")
                }
                .disabled(store.catalog.dataHealthReport?.issues.contains(where: \.repairable) != true)
                .setting(.repairDerivedData)
            }
            .disabled(store.catalog.isRunningDataHealthCheck)

            if store.catalog.isRunningDataHealthCheck {
                ProgressView()
                    .controlSize(.small)
            }
            if let report = store.catalog.dataHealthReport {
                if report.repairedIssueCount > 0 {
                    Text(String(format: localizer.string(.repairSummaryFormat), report.repairedIssueCount))
                        .foregroundStyle(.secondary)
                }
                if report.isHealthy {
                    Label(localizer.string(.dataHealthy), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    ForEach(report.issues) { issue in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(issue.title, systemImage: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                            Text(issue.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Button(localizer.string(.versionGroupMarkedRepair)) { showingFavoritesConfirmation = true }
                .disabled(store.isRepairingVersionGroupMarkedState)
                .setting(.versionGroupMarkedRepair)
                .confirmationDialog(localizer.string(.versionGroupMarkedRepair), isPresented: $showingFavoritesConfirmation) {
                    Button(localizer.string(.repair)) { store.catalog.repairVersionGroupMarkedState(localizer: localizer) }
                } message: { Text(localizer.string(.settingsRepairFavoritesWarning)) }
            if store.catalog.isRepairingVersionGroupMarkedState {
                ProgressView()
            }

            if let message = store.catalog.versionGroupMarkedRepairMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(localizer.string(.repairDerivedData), isPresented: $showingRepairConfirmation) {
            Button(localizer.string(.repair)) { store.catalog.repairDerivedData() }
            Button(localizer.string(.cancel), role: .cancel) {}
        } message: {
            Text(localizer.string(.repairBackupNotice))
        }
    }

    @ViewBuilder private var indexes: some View {
        Section(localizer.string(.settingsCoverIndex)) {
            HStack {
                Button(localizer.string(.settingsUpdateIndex)) { store.catalog.updateMissingCoverVectors(localizer: localizer) }
                Button(localizer.string(.settingsRebuildIndex)) { store.catalog.rebuildCoverVectorIndex(localizer: localizer) }
            }
            .disabled(store.isUpdatingCoverVectors)
            .setting(.settingsCoverIndex)
            Button(localizer.string(.settingsClearIndex), role: .destructive) { showingClearConfirmation = true }
                .disabled(store.isUpdatingCoverVectors)
                .setting(.settingsClearIndex)
                .confirmationDialog(localizer.string(.settingsClearIndex), isPresented: $showingClearConfirmation) {
                    Button(localizer.string(.settingsClearIndex), role: .destructive) {
                        if !store.isUpdatingCoverVectors { store.catalog.clearCoverVectorIndex(localizer: localizer) }
                    }
                } message: { Text(localizer.string(.settingsClearWarning)) }
            if store.catalog.isUpdatingCoverVectors {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.catalog.coverVectorProgress.fractionCompleted)
                    Text("\(store.catalog.coverVectorProgress.phase) \(store.catalog.coverVectorProgress.completed)/\(store.catalog.coverVectorProgress.total)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = store.catalog.coverVectorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        Section(localizer.string(.settingsTitleIndex)) {
            HStack {
                SettingsConfirmationButton(localizer: localizer, title: .settingsUpdateIndex, message: .settingsTitleIndexNotice) {
                    store.catalog.updateSemanticTitleVectorIndex(localizer: localizer)
                }
                SettingsConfirmationButton(localizer: localizer, title: .settingsRebuildIndex, message: .settingsTitleIndexNotice) {
                    store.catalog.rebuildSemanticTitleVectorIndex(localizer: localizer)
                }
                if store.isInspectingSemanticTitles || store.isDownloadingSemanticTitleAssets {
                    ProgressView().controlSize(.small)
                }
            }
            .disabled(store.isInspectingSemanticTitles || store.isUpdatingSemanticTitleVectors ||
                      store.isDownloadingSemanticTitleAssets || store.semanticTitleVectorStats.assetState.profile == nil)
            .setting(.settingsTitleIndex)
            if store.semanticTitleVectorStats.assetState.profile == nil {
                Button(localizer.string(.settingsRecommendations)) { navigation.open(.recommendations) }
            }
            TitlePreparationProgress(store: store)
        }
        Section(localizer.string(.settingsWorkIndex)) {
            HStack {
                Button(localizer.string(.settingsUpdateIndex)) { store.catalog.updateWorkCharacterIndexIncrementally(localizer: localizer) }
                Button(localizer.string(.settingsRebuildIndex)) { store.catalog.rebuildWorkCharacterIndex(localizer: localizer) }
            }
            .disabled(store.isUpdatingWorkCharacterIndex)
            .setting(.settingsWorkIndex)
            if store.catalog.isUpdatingWorkCharacterIndex {
                ProgressView()
                    .controlSize(.small)
            }

            if let message = store.catalog.workCharacterIndexMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var diagnostics: some View {
        let stats = store.semanticTitleVectorStats
        return Section(localizer.string(.settingsDiagnostics)) {
            LabeledContent(localizer.string(.coverVectors), value: coverVectorStatsText)
                .setting(.settingsDiagnostics)
            Text(String(format: "L2 %.2f", sqrt(preferences.coverSimilarityMaximumDistance))).monospacedDigit()
            Text(String(format: localizer.string(.semanticSeriesStats),
                        stats.vectorCount, stats.missingCount, stats.staleCount, stats.failureCount))
            if let profile = stats.assetState.profile {
                Text("revision \(profile.revision) · \(profile.dimension)D · \(profile.modelIdentifier)")
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
            Button {
                store.catalog.generateCoverDistanceReport(
                    referenceThreshold: preferences.coverSimilarityMaximumDistance,
                    localizer: localizer
                )
            } label: {
                Label(localizer.string(.coverDistanceReportGenerate), systemImage: "chart.xyaxis.line")
            }
            .disabled(store.catalog.isGeneratingCoverDistanceReport)
            .setting(.coverDistanceReportGenerate)
            if let report = store.catalog.coverDistanceReport {
                ScrollView {
                    Text(report)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(minHeight: 120, maxHeight: 260)
            }
        }
    }

    private var coverVectorStatsText: String {
        let stats = store.catalog.coverVectorStats
        return String(
            format: localizer.string(.coverVectorsStats),
            stats.vectorCount,
            stats.missingCount,
            stats.staleCount,
            stats.failureCount
        )
    }
}
