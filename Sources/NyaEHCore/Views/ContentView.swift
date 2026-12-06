// 本文件是主窗口导航组合层，维护侧边栏目的地、详情路由栈和全局工具栏动作。

import SwiftUI

enum TagCategoryToolbarVisibility {
    static func isVisible(baseDestination: LibraryDestination, detailPath: [LibraryRoute]) -> Bool {
        guard detailPath.isEmpty else { return false }
        if case .tagCategory = baseDestination { return true }
        return false
    }
}

private struct RootPageCrossfade: Transition {
    static let animation = Animation.easeInOut(duration: 0.18)

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .allowsHitTesting(phase != .didDisappear)
            .accessibilityHidden(phase == .didDisappear)
    }
}

private struct RootCrossfadeTransactionKey: TransactionKey {
    static let defaultValue = false
}

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let appModel: NyaEHAppModel
    @Bindable var preferences: AppPreferences
    let developmentConfiguration: NyaEHDevelopmentConfiguration?
    let environmentTitle: String?
    @State private var cardActions: BookCardActions
    @State private var initialSidebarWidth: CGFloat
    // 主导航拆成“侧边栏 base + 详情 overlay path”。这样从作品/合集进入书籍时，
    // 返回动画可以保留中间页面，不会闪回侧边栏基础页。
    @State private var baseDestination: LibraryDestination = SearchScrollBenchmarkConfiguration.isEnabled
        ? .search
        : .home
    @State private var detailPath: [LibraryRoute] = []
    @State private var routeScrollOffsetStore = WorkDetailRouteScrollOffsetStore()
    @State private var developmentTopic: UnifiedTopicVisit?
    @State private var advancedSearchFocusRequest = 0
    @State private var categorySelection = CategoryToolbarSelection()
    @State private var compactCategory = false
    @State private var categorySort: TagSortStrategy = .count
    @State private var categoryDirection: SortDirection = .descending
    @State private var compactCandidates = false
    @State private var compactManagement = false
    @State private var importHistory = false
    @State private var rootToolbarGlass = RootToolbarGlass()
    @State private var searchDockEditing = SearchDockEditing()
    @State private var searchToolbarSpace = SearchToolbarSpace.wide
    @State private var isSearchSyntaxHelpPresented = false
    @State private var routeStateResetToken = 0
    @State private var isTaskCenterPresented = false

    init(
        appModel: NyaEHAppModel,
        preferences: AppPreferences,
        developmentConfiguration: NyaEHDevelopmentConfiguration?,
        environmentTitle: String? = nil
    ) {
        _cardActions = State(initialValue: BookCardActions(store: appModel.catalog, preferences: preferences))
        self.appModel = appModel
        self.preferences = preferences
        self.environmentTitle = environmentTitle
        self.developmentConfiguration = developmentConfiguration
        // A window takes its initial width once. AppKit owns the divider after that.
        _initialSidebarWidth = State(
            initialValue: preferences.savedMainSidebarWidth() ?? MainWindowGeometry.defaultSidebarWidth
        )
    }

    private var localizer: AppLocalizer {
        preferences.localizer
    }

    private var store: CatalogStore {
        appModel.catalog
    }

    var body: some View {
        MainWindowSplitView {
            LibrarySidebarView(
                selection: sidebarSelection,
                localizer: localizer,
                showsDevelopmentTools: developmentConfiguration != nil,
                navigationRequest: routeStateResetToken
            )
            .background { MainSidebarWidthObserver(preferences: preferences).allowsHitTesting(false) }
            .navigationSplitViewColumnWidth(
                min: MainWindowGeometry.minimumSidebarWidth,
                ideal: initialSidebarWidth,
                max: MainWindowGeometry.maximumSidebarWidth
            )
        } detail: {
            LibraryContentView(
                categorySelection: categorySelection,
                baseDestination: baseDestination,
                navigateToRoot: navigate,
                categorySort: $categorySort, categoryDirection: $categoryDirection,
                compactCandidates: $compactCandidates, importHistory: $importHistory,
                detailPath: $detailPath,
                onOpenFavorites: { navigate(.favoriteManagement) },
                developmentTopic: $developmentTopic,
                appModel: appModel,
                preferences: preferences,
                metadataConfiguration: preferences.galleryMetadataFetchConfiguration,
                metadataBatchConfiguration: preferences.metadataBatchConfiguration,
                isTagTranslationEnabled: preferences.isTagTranslationEnabled,
                titleDisplayMode: preferences.bookTitleDisplayMode,
                advancedSearchPageSize: $preferences.advancedSearchPageSize,
                isAdvancedSearchFacetPanelExpanded: $preferences.isAdvancedSearchFacetPanelExpanded,
                isAdvancedSearchHeaderPinned: $preferences.isAdvancedSearchHeaderPinned,
                libraryCollectionPageSize: $preferences.libraryCollectionPageSize,
                tagCategoryPageSize: $preferences.tagCategoryPageSize,
                homeCardWidth: $preferences.homeCardWidth,
                advancedSearchCardWidth: $preferences.advancedSearchCardWidth,
                libraryShelfCardWidth: $preferences.libraryShelfCardWidth,
                collectionCandidatePageSize: $preferences.collectionCandidatePageSize,
                versionCandidatePageSize: $preferences.versionCandidatePageSize,
                readerInitialLoadLimit: preferences.readerInitialLoadLimit,
                readerHoverPreviewDelayMilliseconds: preferences.readerHoverPreviewDelayMilliseconds,
                advancedSearchFocusRequest: advancedSearchFocusRequest,
                routeStateResetToken: routeStateResetToken,
                isTaskCenterPresented: $isTaskCenterPresented,
                localizer: localizer,
                developmentConfiguration: developmentConfiguration,
                resolveLibraryRootURL: {
                    try preferences.resolvedLibraryRootURL()
                },
                routeScrollOffsetStore: routeScrollOffsetStore
            )
            .background {
                if showsTagCategoryToolbar {
                    Color.clear.frame(width: 0, height: 0)
                        .searchable(text: $categorySelection.searchText, placement: .toolbar,
                                    prompt: localizer.string(.tagCategorySearchPlaceholder))
                }
            }
            .onGeometryChange(for: Bool.self) { TagCategoryToolbarLayout.isCompact(detailWidth: $0.size.width) } action: {
                compactCategory = $0
            }
            .onGeometryChange(for: SearchToolbarSpace.self) { [reserve = !preferences.isAdvancedSearchHeaderPinned] geometry in
                SearchToolbarSpace(detailWidth: geometry.size.width, reservesQuerySpace: reserve)
            } action: { searchToolbarSpace = $0 }
            .onGeometryChange(for: Bool.self) { $0.size.width < 1_120 } action: { compactManagement = $0 }

        } actions: {
            mainWindowActions
        }
        .environment(searchDockEditing)
        .onChange(of: searchDockVisit, initial: true) { _, visit in searchDockEditing.activate(visit) }
        .environment(\.rootToolbarGlass, detailPath.isEmpty ? rootToolbarGlass : nil)
        .overlay {
            if detailPath.isEmpty {
                GeometryReader { geometry in
                    RootToolbarGlassSurface(glass: rootToolbarGlass, revision: routeStateResetToken,
                                            runningTask: appModel.taskCenter.catalog.hasRunningTasks,
                                            taskTitle: localizer.string(.taskCenter), openTasks: { isTaskCenterPresented = true },
                                            overflow: baseDestination == .search ? SearchToolbarOverflowMenus(store: appModel.search,
                                                localizer: localizer, glass: rootToolbarGlass) : nil)
                    let task = rootToolbarGlass.taskFrame
                    Color.clear.frame(width: 1, height: 1)
                        .popover(isPresented: $isTaskCenterPresented, arrowEdge: .bottom) {
                            TaskCenterView(store: appModel.taskCenter, localizer: localizer).buttonStyle(.automatic)
                        }
                        .position(x: task?.midX ?? geometry.size.width - 24, y: task?.maxY ?? 46)
                }
                .ignoresSafeArea()
            }
        }
        .onChange(of: rootLayout, initial: true) { _, layout in
            if rootToolbarGlass.layout != layout { rootToolbarGlass.select(layout, animated: false) }
        }
        .onChange(of: reduceMotion) { _, reduce in
            if reduce { rootToolbarGlass.select(rootLayout, animated: false) }
        }
        .environment(\.bookCardActions, cardActions)
        .overlay(alignment: .bottom) {
            if let message = cardActions.notice {
                Text(message).padding(10).background(.regularMaterial, in: Capsule()).padding()
            }
        }
        .task(id: cardActions.noticeID) {
            guard cardActions.notice != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { cardActions.notice = nil }
        }
        .onChange(of: store.deletingBookIDs) { _, ids in
            if let id = cardActions.readerBookID, ids.contains(id) { cardActions.closeReader() }
        }
        .onDisappear { cardActions.closeReader() }
        .onChange(of: baseDestination) { _, destination in
            if destination != .developmentTools { developmentTopic = nil }
        }
        .environment(\.bookCardCatalog, store)
        .environment(\.bookCardFields, preferences.bookCardFields)
        .toolbar(removing: usesImmersiveToolbar ? .title : nil)
        .toolbarBackgroundVisibility(usesImmersiveToolbar ? .hidden : .automatic, for: .windowToolbar)
        .focusedSceneValue(\.nyaehAppCommands, appCommandContext)
        .onExitCommand {
            guard !detailPath.isEmpty else {
                return
            }
            navigateBack()
        }
    }

    @ToolbarContentBuilder
    private var mainWindowActions: some ToolbarContent {
        if let environmentTitle {
            if showsTagCategoryToolbar {
                ToolbarItem(id: "category-environment", placement: .navigation) {
                    Text(environmentTitle).font(.caption)
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(id: "environment-title", placement: .principal) {
                    Text(environmentTitle).font(.caption)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        if showsTagCategoryToolbar, case .tagCategory(let category) = baseDestination {
            ToolbarItem(id: "category-pages", placement: .principal) {
                CategoryPageSwitcher(category: category, selection: categorySelection, compact: compactCategory, localizer: localizer)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if rootLayout?.reservesQuerySpace == true {
            // Reserve typing space even before scrolling so native overflow stays stable.
            ToolbarItem(id: "search-input-space", placement: .navigation) {
                Color.clear.frame(width: SearchToolbarSpace.queryReservation, height: 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if let layout = rootLayout, let task = layout.trailing.firstIndex(where: { $0.id == .task }) {
            MainWindowToolbarGroups(groups: layout.trailing, anchor: task, actions: rootGroupActions, anchoredActions: rootTaskActions)
            if layout.groups.contains(where: { $0.id.region == .systemSearch }) {
                ToolbarSpacer(.fixed, placement: MainWindowToolbarLayout.actionPlacement)
                DefaultToolbarItem(kind: .search, placement: MainWindowToolbarLayout.actionPlacement)
                    .sharedBackgroundVisibility(rootToolbarGlass.moving ? .hidden : .automatic)
            }
        } else if detailPath.last.map({ if case .bookDetail = $0 { false } else { true } }) == true {
            ToolbarSpacer(.flexible, placement: MainWindowToolbarLayout.actionPlacement)
            globalPageActions
        }
    }

    @ToolbarContentBuilder
    private func rootGroupActions(_ group: RootToolbarGroup) -> some ToolbarContent {
        if group.id == .shuffle { rootShuffleActions }
        if group.id == .mode { rootModeActions }
        if group.id == .sorting { rootSortingActions(group) }
        if group.id == .layout {
            SearchResultLayoutControl(store: appModel.search, localizer: localizer, expanded: !group.items.contains("search-layout-menu"))
        }
        otherRootGroupActions(group)
    }

    @ToolbarContentBuilder
    private func otherRootGroupActions(_ group: RootToolbarGroup) -> some ToolbarContent {
        if group.id == .categorySort { rootCategorySortActions }
        if group.id == .history {
            MainWindowActionItem(id: "import-history", title: localizer.string(.reviewHistory),
                                 systemImage: "clock.arrow.circlepath", drawsRootGlass: true) { importHistory = true }
        }
        if group.id == .topic {
            ToolbarItem(id: "unified-topic-layout", placement: MainWindowToolbarLayout.actionPlacement) {
                if let visit = developmentTopic {
                    UnifiedTopicLayoutMenu(visit: visit, localizer: localizer)
                        .modifier(RootToolbarLabelMask(item: "unified-topic-layout"))
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if group.id == .management || group.id == .candidates {
            ForEach(group.items, id: \.self) { item in
                ToolbarItem(id: item, placement: MainWindowToolbarLayout.actionPlacement) {
                    if let action = ManagementToolbarButton.Action(rawValue: item) {
                        ManagementToolbarButton(action: action, destination: $baseDestination, store: store,
                                                preferences: preferences, compact: $compactManagement,
                                                compactCandidates: $compactCandidates, localizer: localizer)
                    }
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
    }

    @ToolbarContentBuilder
    private func rootTaskActions(_ group: RootToolbarGroup) -> some ToolbarContent {
        if group.items.contains("search-help") {
            ToolbarItem(id: "search-help", placement: MainWindowToolbarLayout.actionPlacement) { searchHelpButton }
                .sharedBackgroundVisibility(.hidden)
        } else if group.items.contains("root-settings") {
            ToolbarItem(id: "root-settings", placement: MainWindowToolbarLayout.actionPlacement) {
                SettingsToolbarButton(localizer: localizer)
                    .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "root-settings"))
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItem(id: "root-task-center", placement: MainWindowToolbarLayout.actionPlacement) {
            TaskCenterToolbarButton(store: appModel.taskCenter, isPresented: $isTaskCenterPresented, localizer: localizer, ownsPopover: false)
                .buttonStyle(RootTaskButtonStyle(button: rootToolbarGlass.taskButton, title: localizer.string(.taskCenter)) { isTaskCenterPresented.toggle() })
                .frame(minHeight: 36)
                .padding(.leading, 4).padding(.trailing, 6)
        }
        .sharedBackgroundVisibility(.hidden)
    }

    @ToolbarContentBuilder
    private var rootShuffleActions: some ToolbarContent {
        ToolbarItem(id: "home-shuffle", placement: MainWindowToolbarLayout.actionPlacement) {
            Button {} label: { Label(localizer.string(.homeShuffle), systemImage: "shuffle") }
                .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "home-shuffle"))
                .help(localizer.string(.homeShufflePreview))
                .accessibilityLabel(localizer.string(.homeShufflePreview))
                .accessibilityIdentifier("home-shuffle")
        }
        .sharedBackgroundVisibility(.hidden)
    }

    @ToolbarContentBuilder
    private var rootModeActions: some ToolbarContent {
        SearchModeControl(selection: Binding(get: { store.advancedSearchMode }, set: {
            store.setAdvancedSearchMode($0, isTagTranslationEnabled: preferences.isTagTranslationEnabled)
        }), localizer: localizer)
    }

    @ToolbarContentBuilder
    private func rootSortingActions(_ group: RootToolbarGroup) -> some ToolbarContent {
        if group.items.contains("search-sort-menu") {
            ToolbarItem(id: "search-sort-menu", placement: MainWindowToolbarLayout.actionPlacement) {
                SearchResultSortToolbarMenu(store: appModel.search, localizer: localizer)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(id: "search-sort-direction", placement: MainWindowToolbarLayout.actionPlacement) {
                ToolbarSortDirectionButton(direction: Binding(get: { store.advancedSearchSortDirection },
                                                              set: { store.advancedSearchSortDirection = $0 }), localizer: localizer)
                    .accessibilityIdentifier("search-sort-direction")
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItem(id: "search-grouping", placement: MainWindowToolbarLayout.actionPlacement) {
            SearchGroupingToolbarButton(isIndividual: Binding(get: { store.advancedSearchShowsIndividualBooks }, set: {
                store.advancedSearchShowsIndividualBooks = $0
                preferences.isAdvancedSearchCollectionMembersExpanded = $0
            }), localizer: localizer)
        }
        .sharedBackgroundVisibility(.hidden)
    }

    @ToolbarContentBuilder
    private var rootCategorySortActions: some ToolbarContent {
        ToolbarItem(id: "category-sort", placement: MainWindowToolbarLayout.actionPlacement) {
            CategoryToolbarSortMenu(sortStrategy: $categorySort, localizer: localizer)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(id: "category-direction", placement: MainWindowToolbarLayout.actionPlacement) {
            ToolbarSortDirectionButton(rootItem: "category-direction", direction: $categoryDirection, localizer: localizer)
                .accessibilityIdentifier("category-direction")
        }
        .sharedBackgroundVisibility(.hidden)
    }

    @ToolbarContentBuilder
    private var globalPageActions: some ToolbarContent {
        if let visit = visibleTopicVisit {
            ToolbarItem(id: "unified-topic-layout", placement: MainWindowToolbarLayout.actionPlacement) {
                UnifiedTopicLayoutMenu(visit: visit, localizer: localizer)
            }
        }
        ToolbarItem(id: "global-actions", placement: MainWindowToolbarLayout.actionPlacement) {
            ControlGroup {
                SettingsToolbarButton(localizer: localizer)
                    .buttonStyle(SearchToolbarButtonStyle())
                TaskCenterToolbarButton(
                    store: appModel.taskCenter,
                    isPresented: $isTaskCenterPresented,
                    localizer: localizer
                )
                .buttonStyle(SearchToolbarButtonStyle())
            } label: {
                Label(localizer.string(.toolbarGlobalActions), systemImage: "ellipsis")
            }
            .controlGroupStyle(SearchToolbarGlassControlGroupStyle())
        }
        .sharedBackgroundVisibility(.hidden)
    }

    private var searchHelpButton: some View {
        Button {
            isSearchSyntaxHelpPresented.toggle()
        } label: {
            Label(localizer.string(.advancedSearchSyntaxHelp), systemImage: "questionmark.circle")
        }
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "search-help"))
        .help(localizer.string(.advancedSearchSyntaxHelp))
        .popover(isPresented: $isSearchSyntaxHelpPresented, arrowEdge: .bottom) {
            SearchSyntaxHelpPopover(localizer: localizer)
                .buttonStyle(.automatic)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("search-syntax-panel")
        }
    }

    private var visibleTopicVisit: UnifiedTopicVisit? {
        if let route = detailPath.last { return routeScrollOffsetStore.topicVisit(for: route) }
        return baseDestination == .developmentTools ? developmentTopic : nil
    }

    private var usesImmersiveToolbar: Bool {
        guard let route = detailPath.last else {
            switch baseDestination {
            case .home, .search, .tagCategory, .collectionManagement, .versionManagement, .favoriteManagement: return true
            default: return false
            }
        }
        switch route {
        case .workDetail, .characterDetail, .bookDetail:
            return true
        case .collectionDetail:
            return false
        }
    }

    private func toolbarLayout(for destination: LibraryDestination) -> RootToolbarLayout {
        let cover = store.isCoverImageSearchActive
        return RootToolbarLayout(destination, coverSearch: cover, expanded: searchToolbarSpace.expandsLayout(coverSearch: cover),
                                 topic: destination == .developmentTools && developmentTopic != nil,
                                 reservesQuerySpace: !preferences.isAdvancedSearchHeaderPinned)
    }

    private var searchDockVisit: Int? {
        baseDestination == .search && detailPath.isEmpty && !preferences.isAdvancedSearchHeaderPinned ? routeStateResetToken : nil
    }

    private var rootLayout: RootToolbarLayout? {
        detailPath.isEmpty ? toolbarLayout(for: baseDestination) : nil
    }

    private var showsTagCategoryToolbar: Bool {
        TagCategoryToolbarVisibility.isVisible(baseDestination: baseDestination, detailPath: detailPath)
    }

    private var sidebarSelection: Binding<LibraryDestination?> {
        Binding {
            baseDestination
        } set: { newValue in
            guard let newValue else {
                return
            }

            navigate(newValue)
        }
    }

    private var appCommandContext: NyaEHAppCommandContext {
        NyaEHAppCommandContext(
            canGoBack: !detailPath.isEmpty,
            goBack: navigateBack,
            navigate: navigate,
            refreshLibrary: { store.refresh() },
            focusSearch: focusAdvancedSearch
        )
    }

    private func navigate(_ nextDestination: LibraryDestination) {
        guard nextDestination != baseDestination || !detailPath.isEmpty else { return }
        var transaction = Transaction(animation: nil)
        transaction[RootCrossfadeTransactionKey.self] = !reduceMotion
        withTransaction(transaction) {
            rootToolbarGlass.select(toolbarLayout(for: nextDestination), animated: !reduceMotion)
            compactCandidates = false
            importHistory = false
            if !showsTagCategoryToolbar {
                categorySort = .count
                categoryDirection = .descending
            }
            if case .tagCategory(let category) = nextDestination {
                categorySelection = CategoryToolbarSelection(category: category)
            }
            baseDestination = nextDestination
            detailPath = LibraryNavigationPathReducer.pathAfterSelectingBaseDestination()
            routeStateResetToken += 1
        }

        if case .collection(let filter) = nextDestination {
            store.filter = filter
        }
    }

    private func navigateBack() {
        guard !detailPath.isEmpty else {
            return
        }

        withAnimation(.snappy(duration: 0.28)) {
            detailPath = LibraryNavigationPathReducer.pathAfterGoingBack(from: detailPath)
        }
    }

    private func focusAdvancedSearch() {
        navigate(.search)
        advancedSearchFocusRequest += 1
    }

}

struct SettingsToolbarButton: View {
    @Environment(\.openSettings) private var openSettings
    let localizer: AppLocalizer

    var body: some View {
        Button {
            openSettings()
        } label: {
            Label(localizer.string(.settings), systemImage: "gearshape")
        }
        .help(localizer.string(.openSettingsHelp))
    }
}

struct TaskCenterToolbarButton: View {
    let store: TaskCenterStore
    @Binding var isPresented: Bool
    let localizer: AppLocalizer

    var ownsPopover = true

    func toolbarItem(id: String) -> some ToolbarContent {
        ToolbarItem(id: id, placement: MainWindowToolbarLayout.actionPlacement) {
            self.buttonStyle(SearchToolbarButtonStyle(showsHover: true))
        }
    }

    var body: some View {
        if ownsPopover {
            button.popover(isPresented: $isPresented, arrowEdge: .bottom) {
                TaskCenterView(store: store, localizer: localizer).buttonStyle(.automatic)
            }
        } else { button }
    }

    private var button: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label(
                localizer.string(.taskCenter),
                systemImage: store.catalog.hasRunningTasks ? "progress.indicator" : "checkmark.circle"
            )
        }
        .help(localizer.string(.taskCenter))
        .accessibilityIdentifier("task-center-button")

    }
}

private struct LibraryContentTransientFeedback: Identifiable, Equatable {
    static let durationMilliseconds = 1_250

    let id = UUID()
    let message: String
}

private struct LibraryContentFeedbackOverlay: View {
    let loadError: String?
    let cleanupWarning: String?
    let transientFeedback: LibraryContentTransientFeedback?

    var body: some View {
        VStack(spacing: 8) {
            if let loadError {
                LibraryContentFeedbackPill(message: loadError, style: .error)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            if let cleanupWarning {
                LibraryContentFeedbackPill(message: cleanupWarning, style: .neutral)
            }
            if let transientFeedback {
                LibraryContentFeedbackPill(message: transientFeedback.message, style: .neutral)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.snappy(duration: 0.18), value: loadError)
        .animation(.snappy(duration: 0.18), value: transientFeedback)
    }
}

private struct LibraryContentFeedbackPill: View {
    enum Style {
        case error
        case neutral
    }

    let message: String
    let style: Style

    var body: some View {
        switch style {
        case .error:
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        case .neutral:
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)
        }
    }
}

private struct LibraryContentView: View {
    let categorySelection: CategoryToolbarSelection
    let baseDestination: LibraryDestination
    let navigateToRoot: (LibraryDestination) -> Void
    @Binding var categorySort: TagSortStrategy
    @Binding var categoryDirection: SortDirection
    @Binding var compactCandidates: Bool
    @Binding var importHistory: Bool
    @Binding var detailPath: [LibraryRoute]
    let onOpenFavorites: () -> Void
    @Binding var developmentTopic: UnifiedTopicVisit?
    let appModel: NyaEHAppModel
    @Bindable var preferences: AppPreferences
    let metadataConfiguration: GalleryMetadataFetchConfiguration
    let metadataBatchConfiguration: MetadataBatchConfiguration
    let isTagTranslationEnabled: Bool

    private var store: CatalogStore { appModel.catalog }
    let titleDisplayMode: BookTitleDisplayMode
    @Binding var advancedSearchPageSize: Int
    @Binding var isAdvancedSearchFacetPanelExpanded: Bool
    @Binding var isAdvancedSearchHeaderPinned: Bool
    @Binding var libraryCollectionPageSize: Int
    @Binding var tagCategoryPageSize: Int
    @Binding var homeCardWidth: Int
    @Binding var advancedSearchCardWidth: Int
    @Binding var libraryShelfCardWidth: Int
    @Binding var collectionCandidatePageSize: Int
    @Binding var versionCandidatePageSize: Int
    let readerInitialLoadLimit: Int
    let readerHoverPreviewDelayMilliseconds: Int
    let advancedSearchFocusRequest: Int
    let routeStateResetToken: Int
    @Binding var isTaskCenterPresented: Bool
    let localizer: AppLocalizer
    let developmentConfiguration: NyaEHDevelopmentConfiguration?
    let resolveLibraryRootURL: @MainActor () throws -> URL?
    @State private var requestedGroupID: String?
    @State private var advancedSearchPage = 1
    @State private var transitionBackingRouteIDs: Set<LibraryRoute.ID> = []
    @State private var transitionBackingClearTask: Task<Void, Never>?
    @State private var routeMountDeferralIDs: Set<LibraryRoute.ID> = []
    @State private var routeMountDeferralClearTask: Task<Void, Never>?
    let routeScrollOffsetStore: WorkDetailRouteScrollOffsetStore
    @State private var transientFeedback: LibraryContentTransientFeedback?
    @State private var transientFeedbackTask: Task<Void, Never>?
    @State private var pendingReaderBookID: LibraryBook.ID?

    private var taskCenterButton: TaskCenterToolbarButton {
        TaskCenterToolbarButton(store: appModel.taskCenter, isPresented: $isTaskCenterPresented, localizer: localizer)
    }

    private let routeTransitionDuration: TimeInterval = 0.35

    var body: some View {
        ZStack {
            navigationLayers
                .id(routeStateResetToken)
                .transition(RootPageCrossfade())
        }
        .transaction(value: routeStateResetToken) { transaction in
            transaction.animation = transaction[RootCrossfadeTransactionKey.self] ? RootPageCrossfade.animation : nil
        }
        .overlay(alignment: .bottom) {
            LibraryContentFeedbackOverlay(
                loadError: store.loadError,
                cleanupWarning: store.deletionCleanupWarning.map { "\(localizer.string(.deletionCleanupPending)) \($0)" },
                transientFeedback: transientFeedback
            )
            .padding()
        }
        .environment(\.navigateCardGroup, CardGroupNavigation(open: navigateCardGroup))
        .editionDeckHost(page: [baseDestination.id] + detailPath.map(\.id))
        .navigationTitle((try? TestRuntime.current.get()).map { $0.name + " · " + currentNavigationTitle } ?? currentNavigationTitle)
        .onChange(of: detailPath) { oldPath, newPath in
            #if DEBUG
            reportQANavigation("pathChanged", path: newPath)
            #endif
            retainTransitionBackingRoutes(from: oldPath, to: newPath)
            deferRouteMountIfNeeded(from: oldPath, to: newPath)
            pruneRouteScrollOffsets(from: oldPath, to: newPath)
            if let pendingReaderBookID {
                guard case .bookDetail(let visibleBookID) = newPath.last,
                      visibleBookID == pendingReaderBookID else {
                    self.pendingReaderBookID = nil
                    return
                }
            }
        }
        .onChange(of: store.derivedDataRevision) { _, _ in
            if let invalidIndex = detailPath.firstIndex(where: { route in
                switch route {
                case .bookDetail(let id): return store.book(id: id) == nil
                case .collectionDetail(let id): return store.collection(id: id) == nil
                default: return false
                }
            }) {
                updateDetailPath(Array(detailPath.prefix(invalidIndex)))
            }
        }
        .onChange(of: routeStateResetToken) { _, _ in
            routeScrollOffsetStore.clearAfterBaseDestinationChange()
        }
        .onDisappear {
            transitionBackingClearTask?.cancel()
            routeMountDeferralClearTask?.cancel()
            transientFeedbackTask?.cancel()
        }
    }

    private var navigationLayers: some View {
        ZStack {
            content(for: baseDestination)
                .environment(\.coverPrivacyRule, baseDestination.coverPrivacyPage.map { preferences.coverPrivacy.rule(for: $0) } ?? CoverPrivacyRule())
                .environment(\.coverPrivacyRevealAllowed, detailPath.isEmpty)
                .environment(\.tagVisualDropTargetsEnabled, detailPath.isEmpty)
                .allowsHitTesting(detailPath.isEmpty)
                .zIndex(0)

            ForEach(routeScrollOffsetStore.layers(for: detailPath)) { layer in
                routeLayer(for: layer.route, index: layer.index)
                    .zIndex(Double(layer.index + 1))
            }
        }
    }

    private var currentNavigationTitle: String {
        detailPath.last.map { title(for: $0) } ?? title(for: baseDestination)
    }

    private func routeLayer(for route: LibraryRoute, index: Int) -> some View {
        let layerState = LibraryRoutePresentation.layerState(
            routeID: route.id,
            index: index,
            pathCount: detailPath.count,
            transitionBackingRouteIDs: transitionBackingRouteIDs
        )
        let isTopRoute = layerState == .active

        return routeContent(for: route, layerState: layerState)
            .environment(\.coverPrivacyRule, route.coverPrivacyPage.map { preferences.coverPrivacy.rule(for: $0) } ?? CoverPrivacyRule())
            .environment(\.characterTopicRouteIsActive, isTopRoute)
            .environment(\.coverPrivacyRevealAllowed, isTopRoute)
            .environment(\.tagVisualDropTargetsEnabled, isTopRoute)
            .allowsHitTesting(LibraryRoutePresentation.allowsHitTesting(layerState: layerState))
            .transition(routeTransition(for: route))
            .toolbar {
                if isTopRoute {
                    ToolbarItem(placement: .navigation) {
                        Button(action: closeTopRoute) {
                            Label(backTitle(forRouteAt: index), systemImage: "chevron.left")
                        }
                        .accessibilityIdentifier(route.coverPrivacyPage == .topic ? "unified.back" : "detail.back")
                    }
                }
            }
    }

    @ViewBuilder
    private func content(for destination: LibraryDestination) -> some View {
        switch destination {
        case .home:
            LibraryHomeView(
                store: appModel.home,
                pageIsActive: detailPath.isEmpty,
                isTagTranslationEnabled: isTagTranslationEnabled,
                titleDisplayMode: titleDisplayMode,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .home) },
                onOpenFavorites: onOpenFavorites,
                onOpenRecentSearch: { openFilteredSearch(.arrivals(on: $0)) },
                onImport: {
                    navigateToRoot(.importLibrary)
                }
            )
        case .search:
            AdvancedSearchView(
                store: appModel.search,
                preferences: preferences,
                metadataBatchConfiguration: metadataBatchConfiguration,
                isTagTranslationEnabled: isTagTranslationEnabled,
                titleDisplayMode: titleDisplayMode,
                page: $advancedSearchPage,
                pageSize: $advancedSearchPageSize,
                isFacetPanelExpanded: $isAdvancedSearchFacetPanelExpanded,
                isHeaderPinned: $isAdvancedSearchHeaderPinned,
                isCollectionMembersExpanded: store.advancedSearchShowsIndividualBooks,
                cardWidth: $advancedSearchCardWidth,
                focusRequest: advancedSearchFocusRequest,
                visit: routeStateResetToken,
                isActive: detailPath.isEmpty,
                localizer: localizer,
                onFeedback: showTransientFeedback,
                onSelect: { item in openDisplayItem(item, source: .search) }
            )
        case .library:
            LibraryShelfView(
                store: store,
                titleDisplayMode: titleDisplayMode,
                pageSize: $libraryCollectionPageSize,
                cardWidth: $libraryShelfCardWidth,
                localizer: localizer,
                onSelect: { item in openDisplayItem(item, source: .library) }
            )
        case .tagCategory(let category):
            TagCategoryView(
                toolbarSelection: categorySelection,
                store: appModel.tagDiscovery,
                category: category,
                isActive: detailPath.isEmpty,
                isTagTranslationEnabled: isTagTranslationEnabled,
                pageSize: $tagCategoryPageSize,
                sortStrategy: $categorySort, sortDirection: $categoryDirection,
                localizer: localizer,
                onSelectTag: { tag in openTag(tag) }
            )
        case .collection(let filter):
            BookCollectionView(
                store: store,
                filter: filter,
                metadataBatchConfiguration: metadataBatchConfiguration,
                titleDisplayMode: titleDisplayMode,
                pageSize: $libraryCollectionPageSize,
                localizer: localizer,
                onSelect: { item in openDisplayItem(item, source: .library) }
            )
        case .collectionManagement:
            CollectionManagementView(
                requestedGroupID: $requestedGroupID,
                store: appModel.organization,
                titleDisplayMode: titleDisplayMode,
                isTagTranslationEnabled: isTagTranslationEnabled,
                isSemanticSeriesRecommendationEnabled: preferences.isSemanticSeriesRecommendationEnabled,
                candidatePageSize: $collectionCandidatePageSize,
                isCandidateAreaVisible: $preferences.isCollectionCandidateAreaVisible,
                isCompactCandidatePresented: $compactCandidates,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .management) }
            )
        case .favoriteManagement:
            FavoriteManagementView(
                store: store,
                titleDisplayMode: titleDisplayMode,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .management) }
            )
        case .versionManagement:
            VersionManagementView(
                requestedGroupID: $requestedGroupID,
                store: appModel.organization,
                titleDisplayMode: titleDisplayMode,
                isTagTranslationEnabled: isTagTranslationEnabled,
                candidatePageSize: $versionCandidatePageSize,
                isCandidateAreaVisible: $preferences.isVersionCandidateAreaVisible,
                isCompactCandidatePresented: $compactCandidates,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .management) },
                onOpenReader: { book in
                    pendingReaderBookID = book.id
                    openBook(book, source: .management)
                }
            )
        case .importLibrary:
            ImportLibraryView(
                store: appModel.taskCenter,
                preferences: preferences,
                metadataBatchConfiguration: metadataBatchConfiguration,
                titleDisplayMode: titleDisplayMode,
                pageSize: $libraryCollectionPageSize,
                localizer: localizer,
                onSelect: { item in openDisplayItem(item, source: .library) },
                onSearchArrivals: openFilteredSearch,
                onOpenVersionReview: {
                    navigateToRoot(.versionManagement)
                },
                onOpenCollectionReview: { navigateToRoot(.collectionManagement) },
                windowHistory: $importHistory
            )
        case .developmentTools:
            if let developmentConfiguration {
                DevelopmentToolsView(
                    catalog: store, titleDisplayMode: titleDisplayMode, initialCardWidth: homeCardWidth,
                    resolveLibraryRootURL: resolveLibraryRootURL,
                    topicVisit: $developmentTopic, topicStore: appModel.tagDiscovery, translatesTags: isTagTranslationEnabled,
                    topicPrivacy: preferences.coverPrivacy.rule(for: .topic), topicIsActive: detailPath.isEmpty,
                    onTopicBook: { openBook($0, source: .workDetail) },
                    onTopicSearch: { tag in
                        store.searchBooks(matching: tag, isTagTranslationEnabled: isTagTranslationEnabled)
                        navigateToRoot(.search)
                    },
                    onOpenRecentSearch: { openFilteredSearch(.arrivals(on: $0)) },
                    configuration: developmentConfiguration,
                    localizer: localizer,
                    readerDisplayPreferences: preferences.readerDisplayPreferences,
                    onReaderDisplayPreferencesChange: {
                        preferences.readerDisplayPreferences = $0
                    },
                    savedReaderWindowFrame: preferences.savedReaderWindowFrame(),
                    onReaderWindowFrameChange: preferences.saveReaderWindowFrame
                )
            } else {
                ContentUnavailableView(
                    localizer.string(.developmentToolsUnavailable),
                    systemImage: "hammer"
                )
            }
        }
    }

    @ViewBuilder
    private func routeContent(for route: LibraryRoute, layerState: LibraryRouteLayerState) -> some View {
        switch LibraryRoutePresentation.contentWeight(for: layerState) {
        case .full:
            routeMountedContent(for: route)
        case .frozenPlaceholder:
            frozenRouteContent(for: route)
        }
    }

    @ViewBuilder
    private func routeMountedContent(for route: LibraryRoute) -> some View {
        switch LibraryRouteMountDeferralPolicy.content(for: route, deferredRouteIDs: routeMountDeferralIDs) {
        case .transitionShell:
            switch route {
            case .workDetail, .characterDetail:
                topicTransitionShell(for: route)
            case .bookDetail(let bookID):
                BookDetailTransitionShell(
                    book: store.selectedBook ?? store.book(id: bookID),
                    titleDisplayMode: titleDisplayMode,
                    localizer: localizer
                )
                .background(.background)
            case .collectionDetail:
                routeContent(for: route)
            }
        case .full:
            routeContent(for: route)
        }
    }

    @ViewBuilder
    private func routeContent(for route: LibraryRoute) -> some View {
        switch route {
        case .bookDetail(let bookID):
            BookDetailView(
                store: appModel.reading,
                showsToolbar: detailPath.last == route,
                taskCenterButton: taskCenterButton,
                book: store.selectedBook ?? store.book(id: bookID),
                metadataConfiguration: metadataConfiguration,
                isTagTranslationEnabled: isTagTranslationEnabled,
                titleDisplayMode: titleDisplayMode,
                readerInitialLoadLimit: readerInitialLoadLimit,
                readerHoverPreviewDelayMilliseconds: readerHoverPreviewDelayMilliseconds,
                readerDisplayPreferences: preferences.readerDisplayPreferences,
                onReaderDisplayPreferencesChange: {
                    preferences.readerDisplayPreferences = $0
                },
                savedReaderWindowFrame: preferences.savedReaderWindowFrame(),
                onReaderWindowFrameChange: preferences.saveReaderWindowFrame,
                usesExternalTransitionShell: true,
                readerLaunchRequestBookID: pendingReaderBookID == bookID ? bookID : nil,
                onReaderLaunchRequestHandled: { pendingReaderBookID = nil },
                localizer: localizer,
                resolveLibraryRootURL: resolveLibraryRootURL,
                onSelectRelatedBook: { book in openBook(book, source: .bookDetail) },
                onSelectTag: { tag in
                    store.searchBooks(
                        matching: tag,
                        isTagTranslationEnabled: isTagTranslationEnabled
                    )
                    navigateToRoot(.search)
                },
                onTitleModeFeedback: showTransientFeedback
            )
            .background(.background)
        case .collectionDetail(let collectionID):
            CollectionDetailView(
                store: appModel.organization,
                collection: store.collection(id: collectionID),
                titleDisplayMode: titleDisplayMode,
                pageSize: $libraryCollectionPageSize,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .collectionDetail) }
            )
            .background(.background)
        case .workDetail, .characterDetail:
            if let visit = routeScrollOffsetStore.topicVisit(for: route) {
                UnifiedTopicPage(visit: visit, store: appModel.tagDiscovery, translatesTags: isTagTranslationEnabled,
                                 titleMode: titleDisplayMode, localizer: localizer, isActive: detailPath.last == route,
                                 onBook: { book in
                                     guard detailPath.last == route else { return }
                                     openBook(book, source: visit.location?.characterID == nil ? .workDetail : .characterDetail)
                                 }, onSearch: openSearch)
                    .background(.background)
            }
        }
    }

    @ViewBuilder
    private func topicTransitionShell(for route: LibraryRoute) -> some View {
        if let visit = routeScrollOffsetStore.topicVisit(for: route) {
            UnifiedTopicTransitionShell(visit: visit, catalog: store, localizer: localizer)
                .background(.background)
        }
    }

    @ViewBuilder
    private func frozenRouteContent(for route: LibraryRoute) -> some View {
        switch route {
        case .bookDetail(let bookID):
            FrozenBookRouteView(
                book: store.selectedBook ?? store.book(id: bookID),
                titleDisplayMode: titleDisplayMode,
                localizer: localizer
            )
        case .collectionDetail(let collectionID):
            let collection = store.collection(id: collectionID)
            FrozenCollectionRouteView(
                collection: collection,
                bookCount: collection.map { store.displayBooks(in: $0).count } ?? 0,
                localizer: localizer
            )
        case .workDetail, .characterDetail:
            topicTransitionShell(for: route)
        }
    }

    private func showTransientFeedback(_ message: String) {
        transientFeedbackTask?.cancel()
        let feedback = LibraryContentTransientFeedback(message: message)
        withAnimation(.snappy(duration: 0.18)) {
            transientFeedback = feedback
        }
        transientFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(LibraryContentTransientFeedback.durationMilliseconds))
            guard !Task.isCancelled, transientFeedback?.id == feedback.id else {
                return
            }
            withAnimation(.snappy(duration: 0.18)) {
                transientFeedback = nil
            }
            transientFeedbackTask = nil
        }
    }

    private func retainTransitionBackingRoutes(from oldPath: [LibraryRoute], to newPath: [LibraryRoute]) {
        let backingIDs = LibraryRouteTransitionBackingResolver.backingRouteIDs(from: oldPath, to: newPath)
        guard !backingIDs.isEmpty else {
            return
        }

        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            transitionBackingRouteIDs.formUnion(backingIDs)
        }
        transitionBackingClearTask?.cancel()
        transitionBackingClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(routeTransitionDuration))
            guard !Task.isCancelled else {
                return
            }
            transitionBackingRouteIDs.subtract(backingIDs)
        }
    }

    private func deferRouteMountIfNeeded(from oldPath: [LibraryRoute], to newPath: [LibraryRoute]) {
        let deferredIDs = LibraryRouteMountDeferralPolicy.deferredRouteIDs(from: oldPath, to: newPath)
        guard !deferredIDs.isEmpty else {
            return
        }

        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            routeMountDeferralIDs.formUnion(deferredIDs)
        }
        routeMountDeferralClearTask?.cancel()
        routeMountDeferralClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(routeTransitionDuration))
            guard !Task.isCancelled else {
                return
            }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                routeMountDeferralIDs.subtract(deferredIDs)
            }
        }
    }

    private func pruneRouteScrollOffsets(from oldPath: [LibraryRoute], to newPath: [LibraryRoute]) {
        routeScrollOffsetStore.pruneAfterPathChange(
            oldPath: oldPath,
            newPath: newPath
        )
    }

    private func closeTopRoute() {
        #if DEBUG
        reportQANavigation("closeTopRoute", path: detailPath)
        #endif
        guard !detailPath.isEmpty else {
            return
        }

        withAnimation(.snappy(duration: 0.28)) {
            updateDetailPath(LibraryNavigationPathReducer.pathAfterGoingBack(from: detailPath))
        }
    }

    #if DEBUG
    private func reportQANavigation(_ event: String, path: [LibraryRoute]) {
        guard Bundle.main.object(forInfoDictionaryKey: "NyaEHNativeTopicProbe") != nil,
              let runtime = try? TestRuntime.current.get(), runtime.profile == "qa" else { return }
        NotificationCenter.default.post(name: .init("NyaEHQA.topicNavigation"), object: nil,
                                        userInfo: ["event": event, "stack": [baseDestination.id] + path.map(\.id)])
    }
    #endif

    private func routeTransition(for route: LibraryRoute) -> AnyTransition {
        switch LibraryRoutePresentation.transitionStyle(for: route) {
        case .identity:
            return .identity
        case .trailingMoveOpacity:
            return .move(edge: .trailing).combined(with: .opacity)
        }
    }

    private func backTitle(forRouteAt index: Int) -> String {
        guard index > 0 else {
            return title(for: baseDestination)
        }
        return title(for: detailPath[index - 1])
    }

    private func title(for destination: LibraryDestination) -> String {
        switch destination {
        case .home:
            return localizer.string(.home)
        case .search:
            return localizer.string(.advancedSearch)
        case .library:
            return localizer.string(.libraryShelf)
        case .tagCategory(let category):
            return localizer.string(category.titleKey)
        case .collection(let filter):
            return localizer.string(filter.titleKey)
        case .favoriteManagement:
            return localizer.string(.favoriteManagement)
        case .collectionManagement:
            return localizer.string(.collectionManagement)
        case .versionManagement:
            return localizer.string(.versionManagement)
        case .importLibrary:
            return localizer.string(.importLibrary)
        case .developmentTools:
            return localizer.string(.developmentTools)
        }
    }

    private func title(for route: LibraryRoute) -> String {
        if let visit = routeScrollOffsetStore.topicVisit(for: route),
           let title = visit.displayTitle(in: store) { return title }
        switch route {
        case .bookDetail(let bookID):
            let book = store.selectedBook ?? store.book(id: bookID)
            return book.map { BookTitleFormatter.displayTitle(for: $0, mode: titleDisplayMode) }
                ?? localizer.string(.details)
        case .collectionDetail(let collectionID):
            return store.collection(id: collectionID)?.name ?? localizer.string(.selectCollection)
        case .workDetail(let tagID):
            return store.workDetail(tagID: tagID)?.work.displayText ?? localizer.string(.detailWorks)
        case .characterDetail(let tagID):
            return store.characterDetail(tagID: tagID)?.character.displayText ?? localizer.string(.tagNamespaceCharacter)
        }
    }

    private func openTag(_ tag: TagDisplaySummary) {
        switch TagOpenDestinationResolver.destination(for: tag) {
        case .search:
            openSearch(for: tag)
        case .workDetail:
            openWork(tag)
        case .characterDetail:
            openCharacter(tag)
        }
    }

    private func openFilteredSearch(_ filters: BookSearchFilters) {
        advancedSearchPage = 1
        store.advancedSearchPageSize = advancedSearchPageSize
        store.openFilteredBookSearch(filters, isTagTranslationEnabled: isTagTranslationEnabled)
        navigateToRoot(.search)
    }

    private func openSearch(for tag: TagDisplaySummary) {
        store.searchBooks(
            matching: tag,
            isTagTranslationEnabled: isTagTranslationEnabled
        )
        navigateToRoot(.search)
    }

    private func openWork(_ tag: TagDisplaySummary) {
        withAnimation(.snappy(duration: 0.35)) {
            updateDetailPath([.workDetail(tag.id)])
        }
    }

    private func openCharacter(_ tag: TagDisplaySummary) {
        withAnimation(.snappy(duration: 0.35)) {
            updateDetailPath([.characterDetail(tag.id)])
        }
    }

    private func openBook(_ book: LibraryBook, source: BookOpenSource) {
        let nextRoute = LibraryRoute.bookDetail(book.id)
        NavigationPerformanceTracer.openBookStarted(
            source: source,
            bookID: book.id,
            returnDestinationID: navigationReturnID(for: source)
        )
        store.selectedBookID = book.id
        NavigationPerformanceTracer.selectedBookDidSet(bookID: book.id)

        NavigationPerformanceTracer.destinationWillChange(bookID: book.id, destinationID: nextRoute.id)
        applyBookRoute(nextRoute, source: source)
        NavigationPerformanceTracer.destinationDidChange(bookID: book.id, destinationID: nextRoute.id)
    }

    private func applyBookRoute(_ route: LibraryRoute, source: BookOpenSource) {
        var transaction = Transaction(animation: source.usesAnimatedBookDetailTransition ? .snappy(duration: 0.22) : nil)
        transaction.disablesAnimations = !source.usesAnimatedBookDetailTransition
        withTransaction(transaction) {
            if case .bookDetail(let bookID) = route {
                updateDetailPath(LibraryNavigationPathReducer.pathAfterOpeningBook(
                    bookID,
                    source: source,
                    currentPath: detailPath
                ))
            }
        }
    }

    private func navigateCardGroup(_ destination: CardGroupDestination) {
        switch destination {
        case .series(let id):
            guard store.collection(id: id) != nil else { return }
            let route = LibraryRoute.collectionDetail(id)
            if let existing = detailPath.firstIndex(of: route) {
                updateDetailPath(Array(detailPath.prefix(through: existing)))
            } else {
                updateDetailPath(detailPath + [route])
            }
        case .manageSeries(let id):
            guard store.collection(id: id) != nil else { return }
            requestedGroupID = id
            navigateToRoot(.collectionManagement)
        case .manageVersions(let id):
            guard store.versionGroup(id: id) != nil else { return }
            requestedGroupID = id
            navigateToRoot(.versionManagement)
        }
    }

    private func openDisplayItem(_ item: LibraryDisplayItem, source: BookOpenSource) {
        switch item {
        case .book(let book):
            openBook(book, source: source)
        case .collection(let item):
            withAnimation(.snappy(duration: 0.35)) {
                updateDetailPath([.collectionDetail(item.collection.id)])
            }
        }
    }

    private func updateDetailPath(_ nextPath: [LibraryRoute]) {
        retainTransitionBackingRoutes(from: detailPath, to: nextPath)
        deferRouteMountIfNeeded(from: detailPath, to: nextPath)
        detailPath = nextPath
    }

    private func navigationReturnID(for source: BookOpenSource) -> String {
        switch source {
        case .bookDetail:
            return detailPath.dropLast().last?.id ?? baseDestination.id
        case .workDetail, .characterDetail, .collectionDetail:
            return detailPath.last?.id ?? baseDestination.id
        case .home, .search, .library, .management:
            return baseDestination.id
        }
    }
}
