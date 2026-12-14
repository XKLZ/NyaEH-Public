import GRDB
import SwiftUI
import Testing
@testable import NyaEHCore

@Suite("Settings navigation and shortcuts")
struct SettingsNavigationTests {
    @Test @MainActor func artworkStyleUsesOnlyItsHostPreferences() throws {
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        func preferences() -> AppPreferences {
            AppPreferences(userDefaults: defaults, credentialStore: SettingsTestCredentials(),
                           applicationLanguageDefaults: defaults, applicationLanguageDomain: domain)
        }
        #expect(preferences().artworkStyle == .vivid)
        preferences().artworkStyle = .immersive
        #expect(preferences().artworkStyle == .immersive)
        defaults.set("unknown", forKey: "NyaEH.artworkStyle")
        #expect(preferences().artworkStyle == .vivid)
    }

    @Test @MainActor func paneSizesWithoutOpeningAWindow() throws {
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let db = try DatabaseQueue()
        try DatabaseMigrator.nyaeh.migrate(db)
        let service = BookLibraryService(bookRepository: SQLiteLibraryBookRepository(dbQueue: db),
                                         metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                                         tagVisualAssetService: nil, tagTranslationUpdateService: nil, coverCache: nil)
        let store = MaintenanceStore(catalog: CatalogStore(service: service))
        let server = LocalHighlightServerController()
        let size = CGSize(width: 730, height: 500)
        let updater = UpdateManager(checkActions: .init(startUpdater: {}, checkForUpdates: {}))
        for language in AppLanguage.concreteLanguages {
            defaults.set([language.localizationIdentifier!], forKey: "AppleLanguages")
            let prefs = AppPreferences(userDefaults: defaults, credentialStore: SettingsTestCredentials(),
                                       applicationLanguageDefaults: defaults, applicationLanguageDomain: domain)
            #expect(prefs.localizer.language == language)
            prefs.coverSimilarityMaximumDistance = 27
            prefs.isProxyEnabled = true
            prefs.coverPrivacy.global.mode = .blur
            for page in SettingsPage.allCases {
                let session = SettingsNavigation()
                session.open(page)
                session.precisionExpanded = true
                let view = SettingsView(preferences: prefs, store: store, localHighlightServer: server,
                                        updateManager: language == .en ? nil : updater,
                                        navigation: session, development: language == .en)
                    .environment(\.colorScheme, language == .en ? .dark : .light)
                let host = NSHostingController(rootView: view)
                let fit = host.sizeThatFits(in: size)
                #expect(host.view.window == nil)
                #expect(fit == size, "Unexpected size for \(page) in \(language): \(fit)")
            }
            #expect(prefs.coverSimilarityMaximumDistance == 27)
        }
        #expect(server.status == .disabled)
    }

    @Test @MainActor func connectivityIgnoresDuplicateAndLateRequests() async throws {
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let prefs = AppPreferences(userDefaults: defaults, credentialStore: SettingsTestCredentials(),
                                   applicationLanguageDefaults: defaults, applicationLanguageDomain: domain)
        let (requests, incoming) = AsyncStream<CheckedContinuation<Int, Never>>.makeStream()
        defer { incoming.finish() }
        var queue = requests.makeAsyncIterator()
        let checks = SettingsConnectionTests(service: .init(httpClient: DelayedConnectivityClient(incoming: incoming)))
        let old = try #require(checks.run(.updateFeed, preferences: prefs))
        let first = try #require(await queue.next())
        #expect(checks.run(.github, preferences: prefs) == nil)
        checks.cancel()
        let retry = try #require(checks.run(.updateFeed, preferences: prefs))
        let second = try #require(await queue.next())

        first.resume(returning: 503)
        await old.value
        #expect(checks.running == .updateFeed)
        #expect(checks.results.isEmpty)
        second.resume(returning: 200)
        await retry.value
        #expect(checks.running == nil)
        #expect(checks.results[.updateFeed]?.success == true)
        checks.cancel()
        #expect(checks.results.isEmpty)
    }

    private func items(dev: Bool = false, updates: Bool = true) -> [SettingsItem] {
        SettingsSection.allCases.flatMap(\.pages).flatMap { $0.items(development: dev, updates: updates) }
    }

    @Test func allPagesAreReachableOnce() {
        let pages = SettingsSection.allCases.flatMap(\.pages)
        #expect(SettingsSection.allCases.count == 4)
        #expect(pages.count == 13)
        #expect(pages == SettingsPage.allCases)
        for development in [true, false] {
            let entries = items(dev: development, updates: !development)
            #expect(Set(entries.map(\.id)).count == entries.count)
            #expect(Set(entries.map(\.page)) == Set(pages))
            #expect(entries.contains { $0.key == .settingsDiagnostics } == development)
            #expect(entries.contains { $0.key == .coverDistanceReportGenerate } == development)
            #expect(entries.contains { $0.key == .checkForUpdates } == !development)
            #expect(entries.contains { $0.key == .settingsBuild })
        }
    }

    @Test(arguments: AppLanguage.concreteLanguages)
    func localizedItems(language: AppLanguage) {
        let localizer = AppLocalizer(language: language)
        for style in ArtworkStyle.allCases {
            #expect(items().contains { $0.key == .artStyle && $0.matches(localizer.string(style.title), localizer: localizer) })
        }
        #expect(!items().contains { $0.key == .artLab })
        for item in items() {
            #expect(item.matches(localizer.string(item.key), localizer: localizer))
            #expect(item.matches(localizer.string(item.page.title), localizer: localizer))
        }
    }

    @Test func publicSearchUsesOnlyLabelsAndAliases() {
        let localizer = AppLocalizer(language: .zhHans)
        func results(_ query: String) -> [L10nKey] {
            items().filter { $0.matches(query, localizer: localizer) }.map(\.key)
        }
        #expect(results("cookie").contains(.settingsAccount))
        #expect(results("代理").contains(.proxyPort))
        #expect(results("封面").contains(.coverPrivacyMode))
        #expect(results("备份").contains(.settingsBackupHistory))
        #expect(results("精确匹配阈值") == [.settingsPrecision])
        #expect(results("L2").isEmpty)
        #expect(results("开发者诊断").isEmpty)
        #expect(results("not-a-real-private-path").isEmpty)
    }

    @Test func shortcutSearchDistinguishesScopesAndModifiers() {
        let localizer = AppLocalizer(language: .zhHans)
        func results(_ query: String) -> [SettingsShortcut] {
            SettingsShortcut.all.filter { $0.matches(query, localizer: localizer) }
        }
        let focus = AppShortcutPreset.shortcut(.focusSearch).titleKey
        for query in ["⌘F", "Cmd+F", "command + f"] {
            #expect(results(query).map(\.title) == [focus, .relSearch, .resourceUISearch])
        }
        #expect(results("Option+Cmd+F").map(\.title) == [.managementFocusCandidates])
        #expect(results("Cmd+Shift+G").map(\.title) == [.fetchMetadata])
        #expect(results("⇧⌘R").map(\.title) == [.rescanCover])
        #expect(results("Cmd++").map(\.title) == [.increaseCardSize])
        #expect(results("Option+Cmd+S").map(\.title) == [.readerThumbnails])
        #expect(results("Shift+Space").map(\.title) == [.previousPage])
        #expect(Set(results("空格").map(\.title)) == [.settingsFlip, .advancedSearchPreview, .previousPage, .nextPage, .filesInspector, .resourceUIQuickLook, .relExpand, .homeShuffleSkip, .homeShuffleAgain])
        #expect(Set(results("回车").map(\.title)) == [.cardViewDetails, .filesRename, .resourceUISaveNext, .homeShuffleRead])
        #expect(results("Cmd+Return").map(\.title) == [.resourceUISaveNext])
        #expect(results("Cmd+S").map(\.title) == [.resourceUISave])
        #expect(results("Cmd+V").map(\.title) == [.resourceUIPaste])
        #expect(results("Cmd+Z").map(\.title) == [.filesUndo, .relUndo, .resourceUIUndo])
        #expect(results("Cmd+Shift+N").map(\.title) == [.filesNew])
        for preset in AppShortcutPreset.builtIn where preset.key != nil {
            #expect(SettingsShortcut.all.contains { $0.scope != .reader && $0.title == preset.titleKey })
        }
    }

    @Test @MainActor func navigationSurvivesSearchAndOpensHiddenControls() throws {
        let session = SettingsNavigation()
        session.open(.reading)
        session.query = "Cookie"
        session.query = ""
        #expect(session.page == .reading)
        let advanced = try #require(items().first { $0.key == .settingsPrecision })
        session.open(advanced.page, item: advanced)
        #expect(session.precisionExpanded && session.target == .settingsPrecision)
        let proxy = try #require(items().first { $0.key == .proxyPort })
        session.open(proxy.page, item: proxy)
        #expect(session.showDisabledProxy)
        let reader = try #require(items().first { $0.shortcut?.scope == .reader && $0.key == .nextPage })
        session.query = "空格"
        session.open(reader.page, item: reader)
        #expect(session.query.isEmpty && !session.showDisabledProxy)
        #expect(session.page == .shortcuts && session.shortcutScope == .reader)
        session.clearTarget()
        #expect(session.page == .shortcuts && session.target == nil)
        #expect(SettingsNavigation().page == .general)
    }

    @Test func existingCustomDistanceRemainsCustom() {
        for choice in [CoverMatchPreset.strict, .balanced, .loose] {
            #expect(choice.distance.map(CoverMatchPreset.init(distance:)) == choice)
        }
        #expect(CoverMatchPreset(distance: 27) == .custom)
        #expect(CoverMatchPreset.custom.distance == nil)
    }

    @Test func titleSetupFollowsCompatibleIndexState() {
        var stats = SemanticTitleVectorIndexStats.empty
        #expect(TitlePreparation(stats: stats) == .download)
        let profile = SemanticEmbeddingProfile(modelIdentifier: "cjk", revision: 1, dimension: 512, maximumSequenceLength: 256,
                                               preprocessingVersion: 3, poolingVersion: 1)
        stats.assetState = .available(profile)
        #expect(TitlePreparation(stats: stats) == .noTitles)
        stats.eligibleBookCount = 2
        #expect(TitlePreparation(stats: stats) == .prepare)
        stats.activeProfile = profile
        stats.vectorCount = 2
        #expect(TitlePreparation(stats: stats) == .ready)
        stats.activeProfile?.preprocessingVersion = 1
        #expect(TitlePreparation(stats: stats) == .prepare)
    }
}

private struct SettingsTestCredentials: CredentialStore {
    func string(forKey key: String) -> String { "" }
    func set(_ value: String, forKey key: String) {}
    func removeValue(forKey key: String) {}
}

// The request can complete even after cancellation, just like an already received HTTP response.
private struct DelayedConnectivityClient: NetworkConnectivityHTTPClient {
    let incoming: AsyncStream<CheckedContinuation<Int, Never>>.Continuation

    func statusCode(for request: URLRequest, proxySettings: NetworkProxySettings) async throws -> Int {
        await withCheckedContinuation { continuation in
            incoming.yield(continuation)
        }
    }
}
