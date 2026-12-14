import SwiftUI

/// The native toolbar can retain these responders across both management pages.
/// Resolve the current destination and window preferences inside each live button.
struct ManagementToolbarButton: View {
    enum Action: String {
        case list = "management-list"
        case more = "management-more"
        case create = "management-create"
        case update = "management-update"
        case candidates = "management-candidates"
    }

    let action: Action
    @Binding var destination: LibraryDestination
    let store: CatalogStore
    let seriesBrowser: ManagementBrowserState
    let versionsBrowser: ManagementBrowserState
    private var browser: ManagementBrowserState { series ? seriesBrowser : versionsBrowser }
    private var preferences: AppPreferences { browser.preferences }
    let localizer: AppLocalizer

    private var series: Bool { destination == .collectionManagement }
    private var paneVisible: Bool {
        browser.rightVisible
    }
    private var title: String {
        let key: L10nKey = switch action {
        case .list: .managementGroupList
        case .more: .managementMoreActions
        case .create: series ? .newCollection : .newVersionGroup
        case .update: series ? .updateCollectionRecommendations : .updateVersionRecommendations
        case .candidates: paneVisible ? .hideCandidateArea : .showCandidateArea
        }
        return localizer.string(key)
    }
    private var symbol: String {
        switch action {
        case .list: "sidebar.left"
        case .more: "ellipsis"
        case .create: "plus"
        case .update: "sparkles"
        case .candidates: paneVisible ? "sidebar.right" : "sidebar.trailing"
        }
    }

    var body: some View {
        if action == .more {
            @Bindable var state = browser
            Menu {
                Picker(localizer.string(.managementListOrder), selection: $state.sort) {
                    Text(localizer.string(.managementOriginal)).tag(ManagementGroupSort.original)
                    Text(localizer.string(.filesName)).tag(ManagementGroupSort.name)
                    Text(localizer.string(.managementMemberCount)).tag(ManagementGroupSort.count)
                }.pickerStyle(.inline)
                Divider()
                Picker(localizer.string(.sortDirection), selection: $state.descending) {
                    Text(localizer.string(.sortAscending)).tag(false)
                    Text(localizer.string(.sortDescending)).tag(true)
                }.pickerStyle(.inline).labelsHidden()
                Toggle(localizer.string(.managementPinSuggestions), isOn: $state.pinRecommended)
                Divider()
                Button(localizer.string(.managementResetWidths)) { state.resetWidths() }
            } label: {
                RootToolbarMark.symbol(symbol).label(title, item: action.rawValue)
            }
            .menuStyle(.button).menuIndicator(.hidden)
            .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: action.rawValue))
            .tint(.primary).help(title).accessibilityLabel(title).accessibilityIdentifier(action.rawValue)
        } else if action == .candidates {
            StandaloneToolbarButton(id: action.rawValue, title: title, symbol: symbol, action: perform)
                .disabled(browser.hideCandidatesForReview)
        } else {
            Button(action: perform) { RootToolbarMark.symbol(symbol).label(title, item: action.rawValue) }
            .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: action.rawValue))
            .disabled((browser.reviewing && action == .create) || action == .update && (series ? store.isRefreshingCollectionRecommendations : store.isRefreshingVersionRecommendations))
            .help(title)
            .accessibilityIdentifier(action.rawValue)
        }
    }

    private func perform() {
        guard destination == .collectionManagement || destination == .versionManagement else { return }
        switch action {
        case .list: browser.overlay = browser.overlay == .left ? nil : .left
        case .more: break
        case .create:
            if series { store.createCollection(localizer: localizer) }
            else { store.createVersionGroup(with: nil) }
        case .update:
            if series {
                store.updateCollectionRecommendationsIncrementally(useSemanticSimilarity: preferences.isSemanticSeriesRecommendationEnabled,
                                                                  localizer: localizer)
            } else {
                store.updateVersionRecommendationsIncrementally(useCoverSimilarity: preferences.isCoverSimilarityVersionRecommendationEnabled,
                                                                maximumCoverDistance: preferences.coverSimilarityMaximumDistance, localizer: localizer)
            }
        case .candidates:
            browser.toggleCandidates()
        }
    }
}
