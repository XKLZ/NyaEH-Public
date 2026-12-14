import Foundation
import Observation

enum SettingsSection: CaseIterable {
    case application, library, connections, other

    var title: L10nKey {
        switch self {
        case .application: .settingsApplication
        case .library: .library
        case .connections: .settingsConnections
        case .other: .settingsOther
        }
    }

    var pages: [SettingsPage] {
        switch self {
        case .application: [.general, .cards, .reading, .privacy, .shortcuts]
        case .library: [.location, .metadata, .recommendations, .backups]
        case .connections: [.network, .browser]
        case .other: [.advanced, .about]
        }
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, cards, reading, privacy, shortcuts
    case location, metadata, recommendations, backups
    case network, browser, advanced, about

    var id: Self { self }

    var title: L10nKey {
        switch self {
        case .general: .settingsGeneral
        case .cards: .cardDisplay
        case .reading: .settingsReadingPreview
        case .privacy: .coverPrivacy
        case .shortcuts: .settingsKeys
        case .location: .settingsLocation
        case .metadata: .settingsMetadata
        case .recommendations: .settingsRecommendations
        case .backups: .backupAndRestore
        case .network: .settingsNetwork
        case .browser: .settingsBrowser
        case .advanced: .settingsAdvanced
        case .about: .settingsAbout
        }
    }

    // Only stable labels and aliases belong here. Paths, credentials and diagnostic output never enter the index.
    func items(development: Bool, updates: Bool) -> [SettingsItem] {
        let labels: [L10nKey]
        switch self {
        case .general: labels = [.theme, .accentColor, .accentColorCustom, .artStyle, .appLanguage]
        case .cards:
            labels = [.settingsCardPreview, .bookTitleDisplayMode, .cardLanguage, .fullColor, .statusCensorshipShort,
                      .pages, .rating, .cardDirectRead, .cardReading, .cardReadingNumbers, .cardRestoreDefaults]
        case .reading:
            labels = [.readerLayoutMode, .readerFitMode, .readerCustomZoom, .readerShowThumbnails, .readerInitialLoadLimit, .readerHoverPreviewDelay]
        case .privacy:
            labels = [.coverPrivacyMode, .coverPrivacyStrength, .coverPrivacyReveal, .coverPrivacyPreview, .settingsPageOverrides]
        case .shortcuts: return SettingsShortcut.all.map { SettingsItem(page: self, key: $0.title, shortcut: $0) }
        case .location: labels = [.libraryLocation, .filesManager, .scanLibrary, .lastLibraryScan, .settingsMigrate]
        case .metadata:
            labels = [.gallerySearchSite, .settingsAccount, .igneous, .ipbPassHash, .ipbMemberID, .star,
                      .tagTranslationsEnabled, .tagTranslationsUpdate, .metadataBatchIntervalRange,
                      .metadataBatchRetryCount, .metadataBatchLimit]
        case .recommendations:
            labels = [.coverSimilarityRecommendationsEnabled, .coverSimilarityDistancePreset, .updateVersionRecommendations,
                      .settingsLanguageModel, .semanticSeriesEnabled, .updateCollectionRecommendations]
        case .backups:
            labels = [.backupAutoKind, .settingsBackupRecent, .backupLocation, .backupImages, .exportBackup, .settingsRestore, .settingsBackupHistory]
        case .network:
            labels = [.proxyEnabled, .proxyType, .proxyHost, .proxyPort, .testProxyConnectivity,
                      .testEHentaiConnectivity, .testGitHubConnectivity, .testUpdateFeedConnectivity]
        case .browser: labels = [.localHighlightServerEnabled, .localHighlightServerPort, .copyUserscript]
        case .advanced:
            labels = [.dataHealthCheck, .repairDerivedData, .versionGroupMarkedRepair, .settingsPrecision,
                      .settingsCoverIndex, .settingsClearIndex, .settingsTitleIndex, .settingsWorkIndex, .settingsCompactDatabase]
                + (development ? [.settingsDiagnostics, .coverDistanceReportGenerate] : [])
        case .about:
            labels = [.settingsBuild] + (updates ? [.checkForUpdates, .automaticallyCheckForUpdates, .automaticallyDownloadAndInstallUpdates] : [])
                + [.settingsGuide, .settingsProject, .settingsFeedback, .settingsChanges]
        }
        return labels.map { SettingsItem(page: self, key: $0) }
    }
}

struct SettingsItem: Identifiable {
    let page: SettingsPage
    let key: L10nKey
    var shortcut: SettingsShortcut?
    var id: String { page.rawValue + "." + (shortcut?.scope.rawValue ?? "") + "." + key.rawValue }

    private var related: [L10nKey] {
        if let shortcut { return [shortcut.scope.title, shortcut.group] + [shortcut.hint].compactMap { $0 } }
        switch key {
        case .artStyle: return [.settingsAppearance, .resourceEditTheme, .resourceEditAuto] + ArtworkStyle.allCases.map(\.title)
        case .theme: return [.settingsAppearance] + ThemeMode.allCases.map(\.titleKey)
        case .accentColor: return [.accentColorSystem] + AppAccentColor.standardCases.map(\.titleKey)
        case .accentColorCustom: return [.accentColor, .settingsUseColor]
        case .appLanguage: return [.languageRestartNow] + AppLanguage.allCases.map(\.titleKey)
        case .bookTitleDisplayMode: return BookTitleDisplayMode.allCases.map(\.titleKey)
        case .cardLanguage, .fullColor, .statusCensorshipShort, .pages: return [.cardMetadata]
        case .rating, .cardDirectRead: return [.cardEvaluation]
        case .readerLayoutMode: return [.settingsReader, .readerSinglePage, .readerContinuous, .readerDoublePage]
        case .readerFitMode: return [.readerFitWidth, .readerFitHeight, .readerActualSize]
        case .readerInitialLoadLimit, .readerHoverPreviewDelay: return [.settingsDetailPreview]
        case .coverPrivacyMode: return [.coverPrivacyGlobal, .coverPrivacyBlur, .coverPrivacyConceal]
        case .coverPrivacyReveal: return [.coverPrivacySeconds, .coverPrivacyNever]
        case .settingsPageOverrides: return [.coverPrivacyScope, .home, .search, .coverPrivacyCategory, .coverPrivacyInherit, .coverPrivacyResetPage]
        case .libraryLocation: return [.selectLibrary, .settingsChangeFolder]
        case .lastLibraryScan: return [.scanResult, .neverScanned]
        case .settingsMigrate: return [.importLibraryData, .importExhentaiMangaManager]
        case .tagTranslationsUpdate: return [.tagTranslations, .tagTranslationsLastUpdated]
        case .metadataBatchIntervalRange: return [.metadataBatch, .metadataBatchMinDelay, .metadataBatchMaxDelay]
        case .settingsLanguageModel: return [.settingsSeriesMatch, .settingsDownloadModel, .settingsPrepareTitles]
        case .coverSimilarityDistancePreset: return [.settingsVersionMatch, .coverSimilarityDistanceStrict, .coverSimilarityDistanceBalanced, .coverSimilarityDistanceLoose]
        case .backupLocation: return [.backupChoose, .backupLocal]
        case .exportBackup: return [.settingsBackupManual]
        case .settingsBackupHistory: return [.backupManaged, .restore, .moveToTrash]
        case .settingsCoverIndex, .settingsTitleIndex, .settingsWorkIndex: return [.settingsRebuildIndex, .settingsUpdateIndex]
        case .settingsPrecision: return [.coverSimilarityMaximumDistance]
        case .settingsCompactDatabase: return [.databaseMaintenance]
        case .localHighlightServerEnabled: return [.localHighlightServer, .status]
        case .copyUserscript: return [.settingsScript]
        case .testProxyConnectivity, .testGitHubConnectivity, .testEHentaiConnectivity, .testUpdateFeedConnectivity: return [.connectivityTests]
        case .dataHealthCheck: return [.runCheck]
        case .checkForUpdates: return [.softwareUpdates]
        default: return []
        }
    }

    private var aliases: String {
        switch key {
        case .filesManager: "Finder ZIP CBZ 目录 文件夹 书库管理 書庫管理 Library management"
        case .settingsAccount: "Cookie Cookies ExHentai E-Hentai 账户 帳戶"
        case .readerCustomZoom: "缩放比例 縮放比例 Zoom"
        case .settingsBuild: "NyaEH Version 版本号 版本號 バージョン 버전"
        case .gallerySearchSite: "ExHentai E-Hentai"
        case .proxyType: "HTTP HTTPS SOCKS"
        case .tagTranslationsUpdate: "EhTagTranslation 词库 詞庫"
        case .settingsLanguageModel: "CJK"
        case .settingsProject: "GitHub"
        case .settingsDiagnostics: "L2 revision dimension"
        default: ""
        }
    }

    func matches(_ query: String, localizer: AppLocalizer) -> Bool {
        let labels = [page.title, key] + related
        if labels.contains(where: { localizer.string($0).localizedStandardContains(query) })
            || aliases.localizedStandardContains(query) { return true }
        return shortcut?.matches(query, localizer: localizer) == true
    }
}

/// The scene owns this session. Closing the window keeps the page without persisting a search or a user default.
@MainActor @Observable
final class SettingsNavigation {
    private(set) var page: SettingsPage = .general
    var query = ""
    var shortcutScope: ShortcutScope = .main
    var precisionExpanded = false
    var showDisabledProxy = false
    private(set) var target: L10nKey?

    var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    func open(_ page: SettingsPage, item: SettingsItem? = nil) {
        query = ""
        self.page = page
        target = item?.key
        if let shortcut = item?.shortcut { shortcutScope = shortcut.scope }
        if target == .settingsPrecision { precisionExpanded = true }
        showDisabledProxy = [.proxyType, .proxyHost, .proxyPort].contains(target)
    }

    func clearTarget() { target = nil }
}
