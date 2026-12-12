import SwiftUI

enum CoverMatchPreset: CaseIterable {
    case strict, balanced, loose, custom

    init(distance: Double) {
        self = Self.allCases.first { $0.distance == distance } ?? .custom
    }

    var distance: Double? {
        switch self {
        case .strict: AppPreferences.coverSimilarityStrictDistance
        case .balanced: AppPreferences.coverSimilarityBalancedDistance
        case .loose: AppPreferences.coverSimilarityLooseDistance
        case .custom: nil
        }
    }

    var title: L10nKey {
        switch self {
        case .strict: .coverSimilarityDistanceStrict
        case .balanced: .coverSimilarityDistanceBalanced
        case .loose: .coverSimilarityDistanceLoose
        case .custom: .settingsCustom
        }
    }
}

enum TitlePreparation: Equatable {
    case download, prepare, noTitles, ready

    init(stats: SemanticTitleVectorIndexStats) {
        if stats.isReady { self = .ready }
        else if stats.assetState.profile == nil { self = .download }
        else if stats.eligibleBookCount == 0 { self = .noTitles }
        else { self = .prepare }
    }
}

struct RecommendationSettingsPane: View {
    @Bindable var preferences: AppPreferences
    let store: MaintenanceStore
    let localizer: AppLocalizer

    private var preset: Binding<CoverMatchPreset> {
        Binding {
            CoverMatchPreset(distance: preferences.coverSimilarityMaximumDistance)
        } set: { choice in
            if let distance = choice.distance { preferences.coverSimilarityMaximumDistance = distance }
        }
    }

    var body: some View {
        Section(localizer.string(.settingsVersionMatch)) {
            Toggle(
                localizer.string(.coverSimilarityRecommendationsEnabled),
                isOn: $preferences.isCoverSimilarityVersionRecommendationEnabled
            )
            .setting(.coverSimilarityRecommendationsEnabled)
            Picker(localizer.string(.coverSimilarityDistancePreset), selection: preset) {
                ForEach(CoverMatchPreset.allCases, id: \.self) { option in
                    if option != .custom || preset.wrappedValue == .custom {
                        Text(localizer.string(option.title)).tag(option)
                    }
                }
            }
            .pickerStyle(.segmented)
            .setting(.coverSimilarityDistancePreset)
            Text(localizer.string(.settingsMatchHelp)).font(.caption).foregroundStyle(.secondary)
            Button {
                store.catalog.refreshVersionRecommendations(
                    useCoverSimilarity: preferences.isCoverSimilarityVersionRecommendationEnabled,
                    maximumCoverDistance: preferences.coverSimilarityMaximumDistance,
                    localizer: localizer
                )
            } label: {
                Label(localizer.string(.updateVersionRecommendations), systemImage: "sparkles")
            }
            .disabled(store.catalog.isRefreshingVersionRecommendations)
            .setting(.updateVersionRecommendations)

            if store.catalog.isRefreshingVersionRecommendations {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.catalog.versionRecommendationRefreshProgress.fractionCompleted)
                    Text(store.catalog.versionRecommendationRefreshProgress.phase)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = store.catalog.versionRecommendationMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        Section(localizer.string(.settingsSeriesMatch)) {
            Text(localizer.string(.settingsSemanticHelp)).font(.caption).foregroundStyle(.secondary)
            LabeledContent(localizer.string(.settingsLanguageModel)) {
                preparation
            }.setting(.settingsLanguageModel)
            TitlePreparationProgress(store: store)

            Toggle(
                localizer.string(.semanticSeriesEnabled),
                isOn: Binding {
                    preferences.isSemanticSeriesRecommendationEnabled
                } set: { isEnabled in
                    preferences.isSemanticSeriesRecommendationEnabled = isEnabled
                    store.catalog.refreshCollectionRecommendations(
                        useSemanticSimilarity: isEnabled,
                        localizer: localizer
                    )
                }
            )
            .disabled(
                !store.catalog.semanticTitleVectorStats.isReady
                    && !preferences.isSemanticSeriesRecommendationEnabled
            )
            .setting(.semanticSeriesEnabled)
            Button {
                store.catalog.refreshCollectionRecommendations(
                    useSemanticSimilarity: preferences.isSemanticSeriesRecommendationEnabled,
                    localizer: localizer
                )
            } label: {
                Label(localizer.string(.updateCollectionRecommendations), systemImage: "rectangle.stack.badge.plus")
            }
            .disabled(store.catalog.isRefreshingCollectionRecommendations)
            .setting(.updateCollectionRecommendations)

            if store.catalog.isRefreshingCollectionRecommendations {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.catalog.collectionRecommendationRefreshProgress.fractionCompleted)
                    Text(store.catalog.collectionRecommendationRefreshProgress.phase)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = store.catalog.collectionRecommendationMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var preparation: some View {
        if store.isInspectingSemanticTitles || store.isDownloadingSemanticTitleAssets || store.isUpdatingSemanticTitleVectors {
            ProgressView().controlSize(.small)
        } else {
            switch TitlePreparation(stats: store.semanticTitleVectorStats) {
            case .download:
                SettingsConfirmationButton(localizer: localizer, title: .settingsDownloadModel, message: .settingsModelDownloadNotice) {
                    store.catalog.requestSemanticTitleAssets(localizer: localizer)
                }
            case .prepare:
                SettingsConfirmationButton(localizer: localizer, title: .settingsPrepareTitles, message: .settingsTitleIndexNotice) {
                    store.catalog.rebuildSemanticTitleVectorIndex(localizer: localizer)
                }
            case .noTitles:
                Text(localizer.string(.settingsNoTitles))
            case .ready:
                Label(localizer.string(.settingsReady), systemImage: "checkmark.circle")
            }
        }
    }
}

struct SettingsConfirmationButton: View {
    let localizer: AppLocalizer
    let title: L10nKey
    let message: L10nKey
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Button(localizer.string(title)) { confirming = true }
            .confirmationDialog(localizer.string(title), isPresented: $confirming) {
                Button(localizer.string(title), action: action)
                Button(localizer.string(.cancel), role: .cancel) {}
            } message: {
                Text(localizer.string(message))
            }
    }
}

struct TitlePreparationProgress: View {
    let store: MaintenanceStore

    var body: some View {
        if store.isUpdatingSemanticTitleVectors {
            ProgressView(value: store.semanticTitleVectorProgress.fractionCompleted) {
                Text(store.semanticTitleVectorProgress.phase).font(.caption)
            }
        } else if let message = store.semanticTitleVectorMessage {
            Text(message).font(.footnote).foregroundStyle(.secondary)
        } else if case .failed(let error) = store.semanticTitleVectorStats.assetState {
            Text(error).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
