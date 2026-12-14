import Foundation
import Testing
@testable import NyaEHCore

struct ManagementBrowserTests {
    @Test func fitsAvailableWidthWithoutChangingSavedWidths() {
        for width in stride(from: 400, through: 1600, by: 7) {
            for compare in [false, true] {
                let options = ManagementDisplayOptions(left: 380, right: 480)
                let layout = ManagementPaneLayout(width: CGFloat(width), options: options, showRight: true, comparing: compare)
                let sides = (layout.leftPinned ? layout.left + 12 : 0) + (layout.rightPinned ? layout.right + 12 : 0)
                #expect(CGFloat(width) - sides - 24 >= min(CGFloat(width - 24), compare ? 508 : 440))
                #expect(!layout.rightPinned || layout.leftPinned)
                #expect(layout.leftWidthRange.contains(layout.left))
                #expect(layout.rightWidthRange.contains(layout.right))
            }
        }
    }

    @MainActor @Test func separateWindowControlsAndRestoration() throws {
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        func open() -> AppPreferences {
            AppPreferences(userDefaults: defaults, credentialStore: InMemoryCredentialStore(),
                           applicationLanguageDefaults: defaults, applicationLanguageDomain: domain)
        }
        let prefs = open()
        let series = ManagementBrowserState(series: true, preferences: prefs)
        let versions = ManagementBrowserState(series: false, preferences: prefs)
        series.width = 1450
        versions.width = 1450
        #expect(series.layout.left == 280 && series.layout.right == 360)
        series.resize(.left, to: 325)
        series.resize(.right, to: 392)
        series.sort = .count
        versions.pinRecommended = false
        versions.toggleCandidates()
        #expect(!versions.rightVisible && series.rightVisible)
        series.width = 800
        #expect(!series.rightVisible)
        series.focusSearch(candidates: true)
        #expect(series.overlay == .right)
        series.width = 1480
        #expect(series.overlay == nil && series.rightVisible)
        series.hideCandidatesForReview = true
        #expect(!series.rightVisible)
        series.width = 590
        series.focusSearch()
        #expect(series.overlay == .left)
        #expect(series.dismissOverlay())
        #expect(series.overlay == nil)
        #expect(!series.dismissOverlay())
        let saved = open()
        #expect(saved.seriesDisplay == ManagementDisplayOptions(left: 325, right: 392, sort: .count))
        #expect(saved.versionsDisplay == ManagementDisplayOptions(pinRecommended: false))
        #expect(saved.isCollectionCandidateAreaVisible && !saved.isVersionCandidateAreaVisible)
        series.resetWidths()
        #expect(prefs.seriesDisplay == ManagementDisplayOptions(sort: .count))
    }

    @Test func creatorsAndLegacyFields() {
        let book = LibraryBook(title: "Alpha", hash: "012abcdef", filepath: "/QA/English.cbz",
                               tags: #"["artist:kit","group:mint","character:ignore"]"#,
                               titleJpn: "月光", url: "https://example.org/gallery")
        for query in ["mint", "KIT", "作者", "english", "月光", "012abc", "gallery", "ALPHA"] {
            #expect(OrganizationDerivedSnapshot.filterCandidates([book], query: query, translations: ["artist:kit":"作者"]).count == 1)
        }
        #expect(OrganizationDerivedSnapshot.filterCandidates([book], query: "ignore").isEmpty)
        #expect(AppShortcutPreset.shortcut(.focusCandidates).titleKey == .managementFocusCandidates)
        #expect(RootToolbarLayout(.versionManagement, managementListHidden: true).items.contains("management-list"))
    }
}
