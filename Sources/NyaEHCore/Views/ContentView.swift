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
    @State private var rootSeriesBrowser: ManagementBrowserState
    @State private var rootVersionsBrowser: ManagementBrowserState
    private var managementVisit: BookDetailManagementVisit? { detailPath.last?.managementVisit }
    private var managementDestination: LibraryDestination? { detailPath.isEmpty ? baseDestination : managementVisit?.destination }
    private var seriesBrowser: ManagementBrowserState {
        managementDestination == .collectionManagement ? managementVisit?.browser ?? rootSeriesBrowser : rootSeriesBrowser
    }
    private var versionsBrowser: ManagementBrowserState {
        managementDestination == .versionManagement ? managementVisit?.browser ?? rootVersionsBrowser : rootVersionsBrowser
    }
    private var resources: ResourceManagementStore { managementVisit?.resources ?? rootResources }
    private var resourceBrowser: ResourceBrowserState { managementVisit?.resourceBrowser ?? rootResourceBrowser }
    private var relations: RelationshipManagementStore { managementVisit?.relations ?? rootRelations }
    private var managementBrowser: ManagementBrowserState? {
        if !detailPath.isEmpty { return managementVisit?.browser }
        return switch baseDestination {
        case .collectionManagement: seriesBrowser
        case .versionManagement: versionsBrowser
        default: nil
        }
    }
    @State private var importHistory = false
    @State private var homeShuffle = HomeShuffleSession()
    @State private var rootToolbarGlass = RootToolbarGlass()
    @State private var metadataEditor = BookMetadataEditorWindowPresenter()
    @State private var searchDockEditing = SearchDockEditing()
    @State private var fileDrag = LibraryFileDragSession()
    @State private var rootRelations: RelationshipManagementStore
    @State private var rootResources: ResourceManagementStore
    @State private var rootResourceBrowser = ResourceBrowserState()
    @State private var fileWindowWidth: CGFloat = 0
    @State private var fileDetailWidth: CGFloat = 1000
    private var fileSpace: LibraryToolbarSpace {
        LibraryToolbarSpace(width: max(0, fileDetailWidth - (managementVisit == nil ? 0 : 52)), title: environmentTitle != nil,
                            fullWindow: abs(fileWindowWidth - fileDetailWidth) < 12,
                            searching: appModel.files.searchExpanded)
    }
    private var resourceSpace: ResourceToolbarSpace {
        ResourceToolbarSpace(width: max(0, fileDetailWidth - (managementVisit == nil ? 0 : 52)), title: environmentTitle != nil,
                             fullWindow: abs(fileWindowWidth - fileDetailWidth) < 12,
                             searching: browsingRelations ? relations.browser.searchExpanded : resourceBrowser.searchExpanded)
    }
    @State private var searchToolbarSpace = SearchToolbarSpace.wide
    @State private var expandsTopicLayout = true
    @State private var isSearchSyntaxHelpPresented = false
    @State private var routeStateResetToken = 0
    @State private var sidebarNavigationRequest = 0
    @State private var isTaskCenterPresented = false

    init(
        appModel: NyaEHAppModel,
        preferences: AppPreferences,
        developmentConfiguration: NyaEHDevelopmentConfiguration?,
        environmentTitle: String? = nil
    ) {
        _rootSeriesBrowser = State(initialValue: ManagementBrowserState(series: true, preferences: preferences))
        _rootVersionsBrowser = State(initialValue: ManagementBrowserState(series: false, preferences: preferences))
        _cardActions = State(initialValue: BookCardActions(store: appModel.catalog, preferences: preferences))
        // Selection, draft and scroll memories belong to this main window, including visits away from it.
        _rootRelations = State(initialValue: RelationshipManagementStore(catalog: appModel.catalog))
        _rootResources = State(initialValue: ResourceManagementStore(catalog: appModel.catalog))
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
        // Read at the window boundary, before the toolbar builder captures its groups.
        let itemBackground: Visibility = rootToolbarGlass.usesNativeGlass ? .visible : .hidden
        MainWindowSplitView {
            LibrarySidebarView(
                selection: sidebarSelection,
                localizer: localizer,
                showsDevelopmentTools: developmentConfiguration != nil,
                navigationRequest: sidebarNavigationRequest
            )
            .background { MainSidebarWidthObserver(preferences: preferences).allowsHitTesting(false) }
            .navigationSplitViewColumnWidth(
                min: MainWindowGeometry.minimumSidebarWidth,
                ideal: initialSidebarWidth,
                max: MainWindowGeometry.maximumSidebarWidth
            )
        } detail: {
            LibraryContentView(
                readerLauncher: cardActions.launcher,
                categorySelection: categorySelection,
                resources: rootResources, resourceBrowser: rootResourceBrowser, relations: rootRelations,
                baseDestination: baseDestination,
                navigateToRoot: navigate, backFromManagement: navigateBack,
                categorySort: $categorySort, categoryDirection: $categoryDirection,
                seriesBrowser: rootSeriesBrowser, versionsBrowser: rootVersionsBrowser,
                importHistory: $importHistory,
                homeShuffle: homeShuffle,
                detailPath: Binding(get: { detailPath }, set: setDetailPath),
                onOpenFavorites: { navigate(.favoriteManagement) },
                developmentTopic: Binding(get: { developmentTopic }, set: setDevelopmentTopic),
                appModel: appModel,
                preferences: preferences,
                maintenance: bookMaintenance,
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
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fileDetailWidth = $0 }
            .onGeometryChange(for: Bool.self) { TagCategoryToolbarLayout.isCompact(detailWidth: $0.size.width) } action: {
                compactCategory = $0
            }
            .onGeometryChange(for: SearchToolbarSpace.self) { [reserve = !preferences.isAdvancedSearchHeaderPinned] geometry in
                SearchToolbarSpace(detailWidth: geometry.size.width, reservesQuerySpace: reserve)
            } action: { searchToolbarSpace = $0 }
            .onGeometryChange(for: Bool.self) { SearchToolbarSpace(detailWidth: $0.size.width) != .compact } action: {
                expandsTopicLayout = $0
            }

        } actions: {
            mainWindowActions(background: itemBackground)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fileWindowWidth = $0 }
        .environment(fileDrag)
        .environment(searchDockEditing)
        .onChange(of: searchDockVisit, initial: true) { _, visit in searchDockEditing.activate(visit) }
        .environment(\.rootToolbarGlass, rootToolbarGlass)
        .overlay {
            GeometryReader { geometry in
                RootToolbarGlassSurface(glass: rootToolbarGlass, revision: routeStateResetToken,
                                        taskTitle: localizer.string(.taskCenter), openTasks: { isTaskCenterPresented = true },
                                        overflow: toolbarOverflowMenus)
                let task = rootToolbarGlass.taskFrame
                Color.clear.frame(width: 1, height: 1)
                    .popover(isPresented: $isTaskCenterPresented, arrowEdge: .bottom) {
                        TaskCenterView(store: appModel.taskCenter, localizer: localizer).buttonStyle(.automatic)
                    }
                    .position(x: task?.midX ?? geometry.size.width - 24, y: task?.maxY ?? 46)
            }
            .ignoresSafeArea()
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
        .onChange(of: appModel.files.requestOpen) { _, _ in
            navigate(.fileManagement)
        }
        .onChange(of: store.deletingBookIDs) { _, ids in
            cardActions.launcher.closeForDeletion(ids)
        }
        .onDisappear { cardActions.closeReader() }
        .onChange(of: baseDestination) { _, destination in
            if destination != .developmentTools { developmentTopic = nil }
        }
        .environment(\.artworkStyle, preferences.artworkStyle)
        .environment(\.bookCardCatalog, store)
        .environment(\.bookCardFields, preferences.bookCardFields)
        .toolbar(removing: usesImmersiveToolbar ? .title : nil)
        .toolbarBackgroundVisibility(usesImmersiveToolbar ? .hidden : .automatic, for: .windowToolbar)
        .focusedSceneValue(\.nyaehAppCommands, appCommandContext)
        .focusedSceneValue(\.resourceEditing, browsingResources ? resources : nil)
        .resourceWindowProtection(store: resources)
        .onExitCommand {
            if shuffleVisible { homeShuffle.dismiss(); return }
            if managementBrowser?.dismissOverlay() == true { return }
            if browsingRelations, relations.escape() { return }
            if browsingResources {
                if appCommandContext.canGoBack, !(NSApp.keyWindow?.firstResponder is NSTextView) {
                    appCommandContext.goBack()
                }
                return
            }
            guard !detailPath.isEmpty else {
                return
            }
            navigateBack()
        }
    }

    @ToolbarContentBuilder
    private func mainWindowActions(background: Visibility) -> some ToolbarContent {
        let layout = rootLayout
        if browsingFiles {
            LibraryFileNavigationToolbar(files: appModel.files, preferences: preferences, pathWidth: fileSpace.pathWidth,
                                         background: background)
        }
        if browsingRelations {
            ResourceLeadingToolbar(layout: layout, background: background) { group, visibility in
                RelationshipToolbar(group: group, store: relations, background: visibility, l: localizer)
            }
        }
        if browsingResources {
            ResourceLeadingToolbar(layout: layout, background: background) { group, visibility in
                ResourceToolbar(group: group, store: resources, browser: resourceBrowser,
                                preferences: preferences, background: visibility)
            }
        }
        if let environmentTitle {
            if browsingFiles || browsingResources || browsingRelations {
                ToolbarItem(id: "file-environment", placement: MainWindowToolbarLayout.actionPlacement) {
                    if let runtime = try? TestRuntime.current.get(), runtime.profile == "qa" {
                        Text(verbatim: "QA · " + runtime.session.prefix(8)).font(.caption2).help(environmentTitle)
                    } else {
                        Text(environmentTitle).font(.caption)
                    }
                }
                .sharedBackgroundVisibility(.hidden)
            } else if showsTagCategoryToolbar {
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
            .sharedBackgroundVisibility(background)
        }
        if layout.reservesQuerySpace {
            // Reserve typing space even before scrolling so native overflow stays stable.
            ToolbarItem(id: "search-input-space", placement: .navigation) {
                Color.clear.frame(width: SearchToolbarSpace.queryReservation, height: 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if let task = layout.trailing.firstIndex(where: { $0.id == .task }) {
            // Distinct configurations let AppKit remove the material itself. The
            // task responder is retained while SwiftUI rehosts the native item.
            if background == .visible {
                trailingGroups(layout, task: task, background: .visible)
            } else {
                trailingGroups(layout, task: task, background: .hidden)
            }
            if layout.groups.last?.id == .nativeSearch {
                ToolbarSpacer(.fixed, placement: MainWindowToolbarLayout.actionPlacement)
                DefaultToolbarItem(kind: .search, placement: MainWindowToolbarLayout.actionPlacement)
                    .sharedBackgroundVisibility(.automatic)
            }
        }
    }

    /// Neighbouring topics share native item IDs, but their buttons bind to different visits.
    private struct ToolbarGroupOwner: Hashable {
        let group: RootToolbarGroup
        let visit: ObjectIdentifier?
    }

    private func trailingGroups(_ layout: RootToolbarLayout, task: Int, background: Visibility) -> some ToolbarContent {
        let topic = visibleTopicVisit
        let groups = layout.trailing.map { group in
            ToolbarGroupOwner(group: group, visit: group.id == .topic ? topic.map(ObjectIdentifier.init) : nil)
        }
        return MainWindowToolbarGroups(groups: groups, anchor: task) { item in
            rootGroupActions(item.group, background: background, topic: topic)
        } anchoredActions: { item in
            rootTaskActions(item.group, background: background)
        }
    }

    @ToolbarContentBuilder
    private func rootGroupActions(_ group: RootToolbarGroup, background: Visibility, topic: UnifiedTopicVisit?) -> some ToolbarContent {
        if group.id == .shuffle { rootShuffleActions(background: background) }
        if group.id == .mode { rootModeActions(background: background) }
        if group.id == .sorting { rootSortingActions(group, background: background) }
        if group.id == .layout {
            ResultLayoutToolbarControl(selection: Bindable(store).advancedSearchResultLayout, scope: .search,
                                      localizer: localizer, backgroundVisibility: background, expanded: group.items.count > 1)
        }
        if group.id == .favoritesLayout {
            ResultLayoutToolbarControl(selection: Bindable(store).favoriteToolbarLayout, scope: .favorites,
                                       localizer: localizer, backgroundVisibility: background, expanded: group.items.count > 1)
        }
        otherRootGroupActions(group, background: background, topic: topic)
    }

    @ToolbarContentBuilder
    private func otherRootGroupActions(_ group: RootToolbarGroup, background: Visibility, topic: UnifiedTopicVisit?) -> some ToolbarContent {
        if browsingFiles {
            LibraryFileToolbar(group: group, files: appModel.files, preferences: preferences, space: fileSpace, background: background)
        }
        if browsingRelations {
            RelationshipToolbar(group: group, store: relations, background: background, l: localizer)
        }
        if browsingResources {
            ResourceToolbar(group: group, store: resources, browser: resourceBrowser,
                            preferences: preferences, background: background)
        }
        if group.id == .categorySort { rootCategorySortActions(background: background) }
        if group.id == .history {
            MainWindowActionItem(id: "import-history", title: localizer.string(.reviewHistory),
                                 systemImage: "clock.arrow.circlepath", background: background, standalone: true) { importHistory = true }
        }
        if group.id == .topic, let visit = topic {
            ResultLayoutToolbarControl(selection: Bindable(visit).layout, scope: .topic,
                                       localizer: localizer, backgroundVisibility: background, expanded: group.items.count > 1)
        }
        if group.id == .book {
            ToolbarItem(id: "book-more", placement: MainWindowToolbarLayout.actionPlacement) {
                BookDetailToolbarMenu(path: $detailPath, visits: routeScrollOffsetStore, maintenance: bookMaintenance)
            }
            .sharedBackgroundVisibility(background)
        }
        if managementBrowser != nil, group.id == .management || group.id == .managementMore || group.id == .candidates {
            ForEach(group.items, id: \.self) { item in
                ToolbarItem(id: item, placement: MainWindowToolbarLayout.actionPlacement) {
                    if let action = ManagementToolbarButton.Action(rawValue: item) {
                        ManagementToolbarButton(action: action, destination: Binding(get: { managementDestination ?? baseDestination }, set: navigate), store: store,
                                                seriesBrowser: seriesBrowser, versionsBrowser: versionsBrowser, localizer: localizer)
                    }
                }
                .sharedBackgroundVisibility(background)
            }
        }
    }

    @ToolbarContentBuilder
    private func rootTaskActions(_ group: RootToolbarGroup, background: Visibility) -> some ToolbarContent {
        if group.items.contains("search-help") {
            ToolbarItem(id: "search-help", placement: MainWindowToolbarLayout.actionPlacement) { searchHelpButton }
                .sharedBackgroundVisibility(background)
        } else if group.items.contains("root-settings") {
            ToolbarItem(id: "root-settings", placement: MainWindowToolbarLayout.actionPlacement) {
                SettingsToolbarButton(localizer: localizer)
                    .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "root-settings"))
            }
            .sharedBackgroundVisibility(background)
        }
        ToolbarItem(id: "root-task-center", placement: MainWindowToolbarLayout.actionPlacement) {
            TaskCenterToolbarButton(store: appModel.taskCenter, isPresented: $isTaskCenterPresented, localizer: localizer)
                .buttonStyle(NativeRootToolbarButtonStyle(button: rootToolbarGlass.taskButton, item: "root-task-center",
                                                 title: localizer.string(.taskCenter),
                                                 symbol: store.hasRunningTasks ? "progress.indicator" : "checkmark.circle",
                                                 geometry: group.items.count == 1 ? .standalone : .trailingTask) {
                    isTaskCenterPresented.toggle()
                })
                .frame(minHeight: 36)
        }
        .sharedBackgroundVisibility(background)
    }

    @ToolbarContentBuilder
    private func rootShuffleActions(background: Visibility) -> some ToolbarContent {
        ToolbarItem(id: "home-shuffle", placement: MainWindowToolbarLayout.actionPlacement) {
            HomeShuffleButton(button: rootToolbarGlass.shuffleButton, title: localizer.string(.homeShuffle),
                              action: toggleShuffle)
        }
        .sharedBackgroundVisibility(background)
    }

    private var shuffleVisible: Bool {
        baseDestination == .home && detailPath.isEmpty && homeShuffle.isPresented
    }

    private func toggleShuffle() {
        guard baseDestination == .home, detailPath.isEmpty else { return }
        homeShuffle.toggle()
    }

    @ToolbarContentBuilder
    private func rootModeActions(background: Visibility) -> some ToolbarContent {
        SearchModeControl(selection: Binding(get: { store.advancedSearchMode }, set: {
            store.setAdvancedSearchMode($0, isTagTranslationEnabled: preferences.isTagTranslationEnabled)
        }), localizer: localizer, backgroundVisibility: background)
    }

    @ToolbarContentBuilder
    private func rootSortingActions(_ group: RootToolbarGroup, background: Visibility) -> some ToolbarContent {
        if group.items.contains("search-sort-menu") {
            ToolbarItem(id: "search-sort-menu", placement: MainWindowToolbarLayout.actionPlacement) {
                SearchResultSortToolbarMenu(store: appModel.search, localizer: localizer)
            }
            .sharedBackgroundVisibility(background)
            ToolbarItem(id: "search-sort-direction", placement: MainWindowToolbarLayout.actionPlacement) {
                ToolbarSortDirectionButton(direction: Binding(get: { store.advancedSearchSortDirection },
                                                              set: { store.advancedSearchSortDirection = $0 }), localizer: localizer)
                    .accessibilityIdentifier("search-sort-direction")
            }
            .sharedBackgroundVisibility(background)
        }
        ToolbarItem(id: "search-grouping", placement: MainWindowToolbarLayout.actionPlacement) {
            SearchGroupingToolbarButton(isIndividual: Binding(get: { store.advancedSearchShowsIndividualBooks }, set: {
                store.advancedSearchShowsIndividualBooks = $0
                preferences.isAdvancedSearchCollectionMembersExpanded = $0
            }), localizer: localizer)
        }
        .sharedBackgroundVisibility(background)
    }

    @ToolbarContentBuilder
    private func rootCategorySortActions(background: Visibility) -> some ToolbarContent {
        ToolbarItem(id: "category-sort", placement: MainWindowToolbarLayout.actionPlacement) {
            CategoryToolbarSortMenu(sortStrategy: $categorySort, localizer: localizer)
        }
        .sharedBackgroundVisibility(background)
        ToolbarItem(id: "category-direction", placement: MainWindowToolbarLayout.actionPlacement) {
            ToolbarSortDirectionButton(rootItem: "category-direction", direction: $categoryDirection, localizer: localizer)
                .accessibilityIdentifier("category-direction")
        }
        .sharedBackgroundVisibility(background)
    }

    private var searchHelpButton: some View {
        Button {
            isSearchSyntaxHelpPresented.toggle()
        } label: {
            RootToolbarMark.symbol("questionmark.circle").label(localizer.string(.advancedSearchSyntaxHelp), item: "search-help")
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

    private var toolbarOverflowMenus: SearchToolbarOverflowMenus? {
        let topic = visibleTopicVisit
        guard browsingFiles || browsingResources || browsingRelations || topic != nil || (detailPath.isEmpty && baseDestination == .search) else { return nil }
        return SearchToolbarOverflowMenus(store: appModel.search, localizer: localizer, glass: rootToolbarGlass, topicVisit: topic,
                                          files: browsingFiles ? appModel.files : nil, preferences: preferences,
                                          resources: browsingResources ? resources : nil, relations: browsingRelations ? relations : nil)
    }

    private var visibleTopicVisit: UnifiedTopicVisit? {
        if !detailPath.isEmpty { return routeScrollOffsetStore.topicVisit(in: detailPath, at: detailPath.count - 1) }
        return baseDestination == .developmentTools ? developmentTopic : nil
    }

    private var usesImmersiveToolbar: Bool {
        guard let route = detailPath.last else {
            switch baseDestination {
            case .home, .search, .tagCategory, .collectionManagement, .versionManagement, .favoriteManagement, .fileManagement, .resourceManagement, .relationshipManagement: return true
            default: return false
            }
        }
        switch route {
        case .workDetail, .characterDetail, .creatorDetail, .bookDetail, .relationships, .management:
            return true
        case .collectionDetail:
            return false
        }
    }

    private func toolbarLayout(for destination: LibraryDestination, route: LibraryRoute? = nil) -> RootToolbarLayout {
        let destination = route?.managementVisit?.destination ?? destination
        let cover = store.isCoverImageSearchActive
        let expanded = destination == .search && route == nil ? searchToolbarSpace.expandsLayout(coverSearch: cover) : expandsTopicLayout
        return RootToolbarLayout(destination, route: route, coverSearch: cover, expanded: expanded,
                                 topic: destination == .developmentTools && developmentTopic != nil,
                                 reservesQuerySpace: !preferences.isAdvancedSearchHeaderPinned,
                                 fileSpace: destination == .fileManagement ? fileSpace : .init(width: 1000),
                                 fileSearchOpen: destination == .fileManagement && appModel.files.searchExpanded,
                                 resourceSpace: destination == .resourceManagement || destination == .relationshipManagement || route == .relationships ? resourceSpace : .init(width: 1000),
                                 resourceBack: destination == .resourceManagement && resources.canGoBack,
                                 managementListHidden: destination == .collectionManagement ? !seriesBrowser.layout.leftPinned :
                                    (destination == .versionManagement && !versionsBrowser.layout.leftPinned))
    }

    private var bookMaintenance: BookDetailMaintenanceActions {
        BookDetailMaintenanceActions(store: appModel.reading, metadataConfiguration: preferences.galleryMetadataFetchConfiguration,
                                     localizer: localizer, metadataEditorPresenter: metadataEditor)
    }

    private func setDevelopmentTopic(_ visit: UnifiedTopicVisit?) {
        let changesLayout = (developmentTopic == nil) != (visit == nil)
        developmentTopic = visit
        if changesLayout, baseDestination == .developmentTools, detailPath.isEmpty {
            rootToolbarGlass.navigate(to: rootLayout, reduceMotion: reduceMotion)
        }
    }

    private func setDetailPath(_ path: [LibraryRoute]) {
        if detailPath.last != path.last {
            rootToolbarGlass.navigate(to: toolbarLayout(for: baseDestination, route: path.last), reduceMotion: reduceMotion)
        }
        finishRemovedVisits(keeping: path)
        detailPath = path
        if case .bookDetail(let id) = path.last, store.selectedBookID != id { store.selectedBookID = id }
    }

    private func finishRemovedVisits(keeping path: [LibraryRoute]) {
        for route in detailPath.reversed() where !path.contains(route) {
            route.managementVisit?.finish()
        }
    }

    private var searchDockVisit: Int? {
        baseDestination == .search && detailPath.isEmpty && !preferences.isAdvancedSearchHeaderPinned ? routeStateResetToken : nil
    }

    private var rootLayout: RootToolbarLayout {
        toolbarLayout(for: baseDestination, route: detailPath.last)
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

    private var browsingFiles: Bool { managementDestination == .fileManagement }
    private var browsingRelations: Bool {
        detailPath.last == .relationships || managementDestination == .relationshipManagement
    }
    private var browsingResources: Bool { managementDestination == .resourceManagement }

    private var candidateSearchCommand: (@MainActor () -> Void)? {
        guard let browser = managementBrowser, !browser.hideCandidatesForReview else { return nil }
        return { browser.focusSearch(candidates: true) }
    }

    private var appCommandContext: NyaEHAppCommandContext {
        let browsing = browsingFiles
        let editing = browsingResources
        return NyaEHAppCommandContext(
            canGoBack: !detailPath.isEmpty || shuffleVisible || (browsing && !appModel.files.editingName && !appModel.files.searchExpanded && !appModel.files.back.isEmpty)
                || (editing && !resourceBrowser.searchExpanded && (resourceBrowser.listOpen || resources.canGoBack) && !resources.busyEditing),
            goBack: {
                if shuffleVisible { homeShuffle.dismiss() }
                else if browsing, !appModel.files.back.isEmpty { appModel.files.travel(backwards: true) }
                else if editing {
                    if resourceBrowser.listOpen { resourceBrowser.listOpen = false }
                    else if resources.canGoBack { resources.goBack() }
                    else { navigateBack() }
                } else { navigateBack() }
            },
            navigate: navigate,
            refreshLibrary: {
                if browsing { appModel.files.refresh(preferences) }
                else if browsingRelations { relations.reload() }
                else if editing { resources.recheckImages() }
                else { store.refresh() }
            },
            focusSearch: {
                if browsing { appModel.files.requestSearch() }
                else if browsingRelations { relations.browser.requestSearch(compact: resourceSpace.compact) }
                else if editing { resourceBrowser.requestSearch(compact: resourceSpace.compact) }
                else if let browser = managementBrowser { browser.focusSearch() }
                else { focusAdvancedSearch() }
            },
            focusCandidates: candidateSearchCommand
        )
    }

    private func navigate(_ nextDestination: LibraryDestination) {
        guard nextDestination != baseDestination || !detailPath.isEmpty else {
            // A menu can reveal the current destination after its section was collapsed.
            sidebarNavigationRequest += 1
            return
        }
        leaveCurrentPage { showRoot(nextDestination) }
    }

    private func leaveCurrentPage(_ action: @escaping @MainActor () -> Void) {
        if browsingFiles, appModel.files.working || appModel.files.review != nil || appModel.files.editingName { return }
        if browsingRelations, relations.saving { return }
        if managementDestination == .collectionManagement { store.flushAllCollectionOrders() }
        if browsingResources { resources.leave(action) }
        else { action() }
    }

    private func showRoot(_ nextDestination: LibraryDestination) {
        homeShuffle.dismiss()
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = reduceMotion
        transaction[RootCrossfadeTransactionKey.self] = !reduceMotion
        withTransaction(transaction) {
            rootToolbarGlass.navigate(to: toolbarLayout(for: nextDestination), reduceMotion: reduceMotion)
            for browser in [seriesBrowser, versionsBrowser] {
                browser.overlay = nil
                browser.hideCandidatesForReview = false
                browser.reviewing = false
                browser.lastSide = nil
                browser.searchRequest = nil
            }
            importHistory = false
            if !showsTagCategoryToolbar {
                categorySort = .count
                categoryDirection = .descending
            }
            if case .tagCategory(let category) = nextDestination {
                categorySelection = CategoryToolbarSelection(category: category)
            }
            baseDestination = nextDestination
            finishRemovedVisits(keeping: [])
            detailPath = LibraryNavigationPathReducer.pathAfterSelectingBaseDestination()
            routeStateResetToken += 1
            sidebarNavigationRequest += 1
        }

        if case .collection(let filter) = nextDestination {
            store.filter = filter
        }
    }

    private func navigateBack() {
        guard !detailPath.isEmpty else {
            return
        }

        let source = detailPath
        leaveCurrentPage {
            guard source == detailPath else { return }
            var path = LibraryNavigationPathReducer.pathAfterGoingBack(from: source)
            if let lost = path.firstIndex(where: { route in
                if case .bookDetail(let id) = route { return store.book(id: id) == nil }
                return false
            }) {
                path = Array(path.prefix(lost))
                store.loadError = localizer.string(.detailBookRemoved)
            }
            withAnimation(.snappy(duration: 0.28)) { setDetailPath(path) }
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
            RootToolbarMark.symbol("gearshape").label(localizer.string(.settings), item: "root-settings")
        }
        .help(localizer.string(.openSettingsHelp))
    }
}

struct TaskCenterToolbarButton: View {
    let store: TaskCenterStore
    @Binding var isPresented: Bool
    let localizer: AppLocalizer

    var body: some View {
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
    let readerLauncher: BookReaderLauncher
    let categorySelection: CategoryToolbarSelection
    let resources: ResourceManagementStore
    let resourceBrowser: ResourceBrowserState
    let relations: RelationshipManagementStore
    let baseDestination: LibraryDestination
    let navigateToRoot: (LibraryDestination) -> Void
    let backFromManagement: () -> Void
    @Binding var categorySort: TagSortStrategy
    @Binding var categoryDirection: SortDirection
    let seriesBrowser: ManagementBrowserState
    let versionsBrowser: ManagementBrowserState
    @Binding var importHistory: Bool
    let homeShuffle: HomeShuffleSession
    @Binding var detailPath: [LibraryRoute]
    let onOpenFavorites: () -> Void
    @Binding var developmentTopic: UnifiedTopicVisit?
    let appModel: NyaEHAppModel
    @Bindable var preferences: AppPreferences
    let maintenance: BookDetailMaintenanceActions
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
    @State private var managementRequest: BookDetailManagementRequest?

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
        .environment(\.bookDetailManagement, BookDetailManagementNavigation(open: requestManagement))
        .task(id: managementRequest?.id) {
            if let request = managementRequest { await openManagement(request) }
        }
        .environment(\.relationNavigation, RelationshipNavigation(open: showRelationships))
        .environment(\.navigateCardGroup, CardGroupNavigation(open: navigateCardGroup))
        .editionDeckHost(page: [baseDestination.id] + detailPath.map(\.id))
        .navigationTitle((try? TestRuntime.current.get()).map { $0.name + " · " + currentNavigationTitle } ?? currentNavigationTitle)
        .onChange(of: detailPath) { oldPath, newPath in
            #if DEBUG
            reportQANavigation("pathChanged", path: newPath)
            #endif
            if managementRequest?.path != newPath { managementRequest = nil }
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
                // Keep a live draft attached until its ordinary leave guard succeeds.
                if detailPath.last?.managementVisit != nil { return }
                if case .bookDetail = detailPath[invalidIndex] { store.loadError = localizer.string(.detailBookRemoved) }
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
                .accessibilityHidden(!detailPath.isEmpty)
                .zIndex(0)

            ForEach(routeScrollOffsetStore.layers(for: detailPath)) { layer in
                routeLayer(for: layer.route, index: layer.index)
                    .zIndex(Double(layer.index + 1))
            }
        }
    }

    private var currentNavigationTitle: String {
        detailPath.last.map { title(for: $0, at: detailPath.count - 1) } ?? title(for: baseDestination)
    }

    private func routeLayer(for route: LibraryRoute, index: Int) -> some View {
        let layerState = LibraryRoutePresentation.layerState(
            routeID: route.id,
            index: index,
            pathCount: detailPath.count,
            transitionBackingRouteIDs: transitionBackingRouteIDs
        )
        let isTopRoute = layerState == .active

        return routeContent(for: route, at: index, layerState: layerState)
            .environment(\.coverPrivacyRule, route.coverPrivacyPage.map { preferences.coverPrivacy.rule(for: $0) } ?? CoverPrivacyRule())
            .environment(\.characterTopicRouteIsActive, isTopRoute)
            .environment(\.coverPrivacyRevealAllowed, isTopRoute)
            .environment(\.tagVisualDropTargetsEnabled, isTopRoute)
            .allowsHitTesting(LibraryRoutePresentation.allowsHitTesting(layerState: layerState))
            .accessibilityHidden(!isTopRoute)
            .transition(routeTransition(for: route))
            .toolbar {
                if isTopRoute, route.managementVisit != nil {
                    ToolbarItem(id: "detail-management-back", placement: .navigation) {
                        Button(action: backFromManagement) {
                            Label(localizer.string(.detailBackToBook), systemImage: "chevron.left")
                        }
                        .labelStyle(.iconOnly)
                        .help(localizer.string(.detailBackToBook))
                        .accessibilityIdentifier("detail.management.back")
                    }
                } else if isTopRoute {
                    ToolbarItem(id: "detail-navigation-back", placement: .navigation) {
                        Button { closeTopRoute(route) } label: {
                            Label(backTitle(forRouteAt: index), systemImage: "chevron.left")
                        }
                        .accessibilityIdentifier(route.coverPrivacyPage == .topic ? "unified.back" : "detail.back")
                    }
                }
            }
    }

    @ViewBuilder
    private func content(for destination: LibraryDestination, visit: BookDetailManagementVisit? = nil) -> some View {
        let active = visit.map { detailPath.last == .management($0) } ?? detailPath.isEmpty
        switch destination {
        case .home:
            LibraryHomeView(
                store: appModel.home,
                shuffle: homeShuffle,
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
                requestedGroupID: visit == nil ? $requestedGroupID : .constant(nil),
                detailMemberID: visit?.bookID,
                store: appModel.organization,
                titleDisplayMode: titleDisplayMode,
                isTagTranslationEnabled: isTagTranslationEnabled,
                isSemanticSeriesRecommendationEnabled: preferences.isSemanticSeriesRecommendationEnabled,
                candidatePageSize: $collectionCandidatePageSize,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .management) },
                browser: visit?.browser ?? seriesBrowser,
                onOpenSeries: { navigateCardGroup(.series($0.id)) },
                onOpenVersions: { navigateCardGroup(.manageVersions($0)) }
            )
        case .fileManagement:
            LibraryFileManagementView(store: appModel.files, preferences: preferences, isVisible: active,
                onSelect: { openBook($0, source: .management) },
                onRead: { book in
                    pendingReaderBookID = book.id
                    openBook(book, source: .management)
                }, onImport: { navigateToRoot(.importLibrary) })
        case .relationshipManagement:
            relationshipPage(active: active, visit: visit)
        case .resourceManagement:
            let editor = visit?.resources ?? resources
            ResourceManagementView(store: editor, browser: visit?.resourceBrowser ?? resourceBrowser, preferences: preferences,
                                   isVisible: active, openTopic: { tag in
                editor.leave {
                    if visit != nil { openDetailTag(tag, workID: nil) }
                    else { openTag(tag) }
                }
            })
        case .favoriteManagement:
            FavoriteManagementView(
                store: store,
                titleDisplayMode: titleDisplayMode,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .management) }
            )
        case .versionManagement:
            VersionManagementView(
                requestedGroupID: visit == nil ? $requestedGroupID : .constant(nil),
                detailMemberID: visit?.bookID,
                store: appModel.organization,
                titleDisplayMode: titleDisplayMode,
                isTagTranslationEnabled: isTagTranslationEnabled,
                candidatePageSize: $versionCandidatePageSize,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .management) },
                onOpenReader: { book in
                    pendingReaderBookID = book.id
                    openBook(book, source: .management)
                },
                browser: visit?.browser ?? versionsBrowser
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
                    onTopicDestination: openTag,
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
    private func routeContent(for route: LibraryRoute, at index: Int, layerState: LibraryRouteLayerState) -> some View {
        switch LibraryRoutePresentation.contentWeight(for: layerState) {
        case .full:
            routeMountedContent(for: route, at: index)
        case .frozenPlaceholder:
            frozenRouteContent(for: route, at: index)
        }
    }

    @ViewBuilder
    private func routeMountedContent(for route: LibraryRoute, at index: Int) -> some View {
        switch LibraryRouteMountDeferralPolicy.content(for: route, deferredRouteIDs: routeMountDeferralIDs) {
        case .transitionShell:
            switch route {
            case .workDetail, .characterDetail, .creatorDetail:
                topicTransitionShell(at: index)
            case .bookDetail(let bookID):
                BookDetailTransitionShell(
                    book: store.book(id: bookID),
                    titleDisplayMode: titleDisplayMode,
                    localizer: localizer
                )
                .background(.background)
            case .management, .relationships, .collectionDetail:
                routeContent(for: route, at: index)
            }
        case .full:
            routeContent(for: route, at: index)
        }
    }

    @ViewBuilder
    private func routeContent(for route: LibraryRoute, at index: Int) -> some View {
        switch route {
        case .management(let visit):
            content(for: visit.destination, visit: visit).background(.background)
        case .relationships:
            relationshipPage(active: detailPath.last == .relationships)
        case .bookDetail(let bookID):
            let active = index == detailPath.count - 1 && detailPath.last == route
            BookDetailView(
                store: appModel.reading,
                visit: routeScrollOffsetStore.bookVisit(in: detailPath, at: index),
                isActive: active,
                maintenance: maintenance,
                book: store.book(id: bookID),
                isTagTranslationEnabled: isTagTranslationEnabled,
                titleDisplayMode: titleDisplayMode,
                readerInitialLoadLimit: readerInitialLoadLimit,
                readerHoverPreviewDelayMilliseconds: readerHoverPreviewDelayMilliseconds,
                readerLauncher: readerLauncher,
                usesExternalTransitionShell: true,
                readerLaunchRequestBookID: active && pendingReaderBookID == bookID ? bookID : nil,
                onReaderLaunchRequestHandled: { pendingReaderBookID = nil },
                localizer: localizer,
                resolveLibraryRootURL: resolveLibraryRootURL,
                onSelectRelatedBook: { book, read in
                    guard index == detailPath.count - 1, detailPath.last == route,
                          let source = store.book(id: bookID), let current = store.book(id: book.id),
                          current.isUserHidden == source.isUserHidden else { return }
                    if read { pendingReaderBookID = current.id }
                    if current.id != bookID { openBook(current, source: .bookDetail) }
                },
                onOpenSeries: {
                    guard index == detailPath.count - 1, detailPath.last == route,
                          let id = store.book(id: bookID)?.collectionID, store.collection(id: String(id)) != nil else { return }
                    withAnimation(.snappy(duration: 0.28)) {
                        updateDetailPath(detailPath + [.collectionDetail(String(id))])
                    }
                },
                onSelectTag: { tag in
                    guard active, detailPath.last == route else { return }
                    openDetailTag(tag, workID: nil)
                },
                onSelectArtwork: { tag, workID in
                    guard active, detailPath.last == route else { return }
                    openDetailTag(tag, workID: workID)
                },
                onSearchTag: openSearch,
                onTitleModeFeedback: showTransientFeedback
            )
            .background(.background)
        case .collectionDetail(let collectionID):
            CollectionDetailView(
                store: appModel.organization,
                collection: store.collection(id: collectionID),
                sourceBookID: seriesSource(at: index),
                titleDisplayMode: titleDisplayMode,
                pageSize: $libraryCollectionPageSize,
                localizer: localizer,
                onSelect: { book in openBook(book, source: .collectionDetail) }
            )
            .background(.background)
        case .workDetail, .characterDetail, .creatorDetail:
            if let visit = routeScrollOffsetStore.topicVisit(in: detailPath, at: index) {
                UnifiedTopicPage(visit: visit, store: appModel.tagDiscovery, translatesTags: isTagTranslationEnabled,
                                 titleMode: titleDisplayMode, localizer: localizer, isActive: index == detailPath.count - 1 && detailPath.last == route,
                                 onBook: { book in
                                     guard index == detailPath.count - 1, detailPath.last == route else { return }
                                     openBook(book, source: visit.bookOpenSource)
                                 }, onSearch: openSearch, onDestination: openTag)
                    .background(.background)
            }
        }
    }

    @ViewBuilder
    private func topicTransitionShell(at index: Int) -> some View {
        if let visit = routeScrollOffsetStore.topicVisit(in: detailPath, at: index) {
            UnifiedTopicTransitionShell(visit: visit, catalog: store, localizer: localizer)
                .background(.background)
        }
    }

    @ViewBuilder
    private func frozenRouteContent(for route: LibraryRoute, at index: Int) -> some View {
        switch route {
        case .management, .relationships: Color(nsColor: .windowBackgroundColor)
        case .bookDetail(let bookID):
            FrozenBookRouteView(
                book: store.book(id: bookID),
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
        case .workDetail, .characterDetail, .creatorDetail:
            topicTransitionShell(at: index)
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
            transitionBackingRouteIDs = backingIDs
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
            routeMountDeferralIDs = deferredIDs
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

    private func seriesSource(at index: Int) -> LibraryBook.ID? {
        guard case .bookDetail(let id) = detailPath.prefix(index).last else { return nil }
        return id
    }

    private func closeTopRoute(_ route: LibraryRoute) {
        guard detailPath.last == route else { return }
        if route == .relationships, relations.saving { return }
        #if DEBUG
        reportQANavigation("closeTopRoute", path: detailPath)
        #endif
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
        return title(for: detailPath[index - 1], at: index - 1)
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
        case .fileManagement:
            return localizer.string(.filesManager)
        case .relationshipManagement: return localizer.string(.relPage)
        case .resourceManagement:
            return localizer.string(.resourceUIPage)
        case .favoriteManagement:
            return localizer.string(.favorites)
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

    private func title(for route: LibraryRoute, at index: Int) -> String {
        if let visit = routeScrollOffsetStore.topicVisit(in: detailPath, at: index),
           let title = visit.displayTitle(in: store) { return title }
        switch route {
        case .management(let visit): return title(for: visit.destination)
        case .relationships: return localizer.string(.relPage)
        case .bookDetail(let bookID):
            let book = store.book(id: bookID)
            return book.map { BookTitleFormatter.displayTitle(for: $0, mode: titleDisplayMode) }
                ?? localizer.string(.details)
        case .collectionDetail(let collectionID):
            return store.collection(id: collectionID)?.name ?? localizer.string(.selectCollection)
        case .creatorDetail(let kind, _):
            return localizer.string(kind == .artist ? .tagNamespaceArtist : .tagNamespaceGroup)
        case .workDetail(let tagID):
            return store.workDetail(tagID: tagID)?.work.displayText ?? localizer.string(.detailWorks)
        case .characterDetail(let tagID):
            return store.characterDetail(tagID: tagID)?.character.displayText ?? localizer.string(.tagNamespaceCharacter)
        }
    }

    private func requestManagement(_ bookID: LibraryBook.ID, _ target: BookDetailManagementTarget) {
        guard detailPath.last == .bookDetail(bookID) else { return }
        managementRequest = .init(bookID: bookID, target: target, path: detailPath)
    }

    private func openManagement(_ request: BookDetailManagementRequest) async {
        func current() -> Bool {
            !Task.isCancelled && managementRequest?.id == request.id && detailPath == request.path
        }
        guard current(), let book = store.book(id: request.bookID) else { return }
        defer { if managementRequest?.id == request.id { managementRequest = nil } }
        let target = request.target
        do {
            var restore: @MainActor () -> Void = {}
            var tag: TagDisplaySummary?
            var peer: Tag.DatabaseID?
            switch target {
            case .file:
                let access = preferences.libraryAccess
                let location = try await Task.detached(priority: .userInitiated) {
                    try LibraryFileStore.DetailLocation.resolve(path: book.filepath, access: access)
                }.cancellableValue
                guard current() else { return }
                guard store.book(id: book.id)?.filepath == book.filepath else { throw LibraryFileIssue.changed }
                restore = try appModel.files.locate(location, preferences: preferences)
            case .resource(let id), .relationship(let id, _):
                let revision = store.tagSummaryRevision
                let snapshot = try await store.detailArtwork(for: book, translated: isTagTranslationEnabled)
                guard current() else { return }
                guard store.book(id: book.id) != nil, revision == store.tagSummaryRevision,
                      let matching = snapshot.tags.first(where: { $0.id == id }) else {
                    showTransientFeedback(localizer.string(.detailTargetUnavailable))
                    return
                }
                tag = matching
                if case .relationship(_, let requestedPeer) = target {
                    peer = requestedPeer
                    if peer == nil {
                        let opposite = ["artist": "group", "group": "artist", "parody": "character", "character": "parody"]
                        let other = snapshot.tags.filter { $0.namespace == opposite[matching.namespace] }
                        if other.count == 1 { peer = other.first?.id }
                    }
                    if let peer, !snapshot.tags.contains(where: { $0.id == peer }) {
                        showTransientFeedback(localizer.string(.detailTargetUnavailable))
                        return
                    }
                }
            case .series(let id):
                guard target.matchesGroup(of: book), store.collection(id: id) != nil else {
                    showTransientFeedback(localizer.string(.detailTargetUnavailable))
                    return
                }
            case .versions(let id):
                guard target.matchesGroup(of: book), store.versionGroup(id: id) != nil else {
                    showTransientFeedback(localizer.string(.detailTargetUnavailable))
                    return
                }
            }
            let visit = BookDetailManagementVisit(bookID: book.id, target: target, catalog: store,
                                                  preferences: preferences, restoreFiles: restore)
            if let tag {
                visit.resources?.locateFromDetail(tag)
                visit.relations?.locate(tag, book: book.databaseID, peer: peer)
            }
            withAnimation(.snappy(duration: 0.28)) { updateDetailPath(detailPath + [.management(visit)]) }
        } catch {
            guard current() else { return }
            showTransientFeedback(LibraryFileIssue.message(error, localizer))
        }
    }

    private func showRelationships(_ tag: TagDisplaySummary, _ book: Int64?, _ peer: Int64?) {
        guard !relations.saving else { return }
        let present: @MainActor () -> Void = {
            relations.locate(tag, book: book, peer: peer)
            if baseDestination == .relationshipManagement, detailPath.isEmpty { updateDetailPath([]) }
            else { pushRelationshipRoute(.relationships) }
        }
        if let editor = detailPath.last?.managementVisit?.resources { editor.leave(present) }
        else if baseDestination == .resourceManagement, detailPath.isEmpty { resources.leave(present) }
        else { present() }
    }

    private func pushRelationshipRoute(_ route: LibraryRoute) {
        withAnimation(.snappy(duration: 0.35)) {
            if detailPath.last?.managementVisit == nil, let i = detailPath.firstIndex(of: route) { updateDetailPath(Array(detailPath.prefix(through: i))) }
            else { updateDetailPath(detailPath + [route]) }
        }
    }

    private func relationshipPage(active: Bool, visit: BookDetailManagementVisit? = nil) -> some View {
        RelationshipManagementView(store: visit?.relations ?? relations, preferences: preferences, active: active,
            openBook: { pushRelationshipRoute(.bookDetail($0.id)) }, openTopic: { tag in
                switch TagOpenDestinationResolver.destination(for: tag) {
                case .workDetail: pushRelationshipRoute(.workDetail(tag.id))
                case .characterDetail: pushRelationshipRoute(.characterDetail(tag.id))
                case .creatorDetail(let kind): pushRelationshipRoute(.creatorDetail(kind, tag.id))
                case .search: openSearch(for: tag)
                }
            })
            .background(.background)
    }

    private func openDetailTag(_ tag: TagDisplaySummary, workID: Tag.DatabaseID?) {
        let target: LibraryRoute
        guard tag.id > 0 else { openSearch(for: tag); return }
        switch TagOpenDestinationResolver.destination(for: tag) {
        case .search: openSearch(for: tag); return
        case .workDetail: target = .workDetail(tag.id)
        case .characterDetail: target = .characterDetail(tag.id)
        case .creatorDetail(let kind): target = .creatorDetail(kind, tag.id)
        }
        let path = detailPath + [target]
        routeScrollOffsetStore.topicVisit(in: path, at: path.count - 1)?.preferredWorkID = workID
        withAnimation(.snappy(duration: 0.28)) { updateDetailPath(path) }
    }

    private func openTag(_ tag: TagDisplaySummary) {
        switch TagOpenDestinationResolver.destination(for: tag) {
        case .search:
            openSearch(for: tag)
        case .workDetail:
            openWork(tag)
        case .creatorDetail(let kind):
            let target = LibraryRoute.creatorDetail(kind, tag.id)
            // Following a reciprocal link opens the subject's home. Back still restores the saved subpage.
            if case .creatorDetail = detailPath.last, detailPath.contains(target),
               let visit = routeScrollOffsetStore.topicVisit(for: target), let detail = visit.creatorDetail {
                visit.selectProfilePage(.overview, in: detail)
            }
            withAnimation(.snappy(duration: 0.35)) {
                updateDetailPath(LibraryNavigationPathReducer.pathAfterOpeningTopic(target, currentPath: detailPath))
            }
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
        // A replacement has no route animation, but the existing detail still
        // supplies its own short content and palette transitions.
        let transaction = Transaction(animation: source.usesAnimatedBookDetailTransition ? .snappy(duration: 0.22) : nil)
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
        case .workDetail, .characterDetail, .creatorDetail, .collectionDetail:
            return detailPath.last?.id ?? baseDestination.id
        case .home, .search, .library, .management:
            return baseDestination.id
        }
    }
}
