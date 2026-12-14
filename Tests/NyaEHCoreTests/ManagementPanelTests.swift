import Foundation
import Testing
@testable import NyaEHCore

@MainActor
struct ManagementPanelTests {
    @Test func searchPositionsAreIndependentAndCursorIsProvisional() {
        let panel = ManagementPanelState()
        let ids = ["first", "second", "third"]
        panel.current.query = "regular"
        #expect(panel.current.move(.next, among: ids))
        #expect(panel.current.move(.next, among: ids))
        #expect(panel.current.selection(in: ids) == "second")
        panel.showingSuggestions = true
        #expect(panel.current.query.isEmpty && panel.current.anchor == nil)
        panel.current.query = "suggestions"
        #expect(panel.current.move(.previous, among: ids))
        #expect(panel.current.selection(in: ids) == "third")
        #expect(panel.current.selection(in: ["first"]) == "first")
        #expect(panel.current.selection(in: []) == nil)
        panel.showingSuggestions = false
        #expect(panel.current.anchor == "second")
        #expect(panel.current.query == "regular")
        panel.current.query = "filtered"
        #expect(panel.current.cursor == nil)
        #expect(panel.current.selection(in: ids) == "first")
        panel.page = 8
        panel.clearPosition()
        #expect(panel.page == 1 && panel.current.anchor == nil && panel.suggestions.anchor == nil)
        #expect(panel.suggestions.query == "suggestions")
    }

    @Test func groupsSortLocallyWithStablePriority() throws {
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let prefs = AppPreferences(userDefaults: defaults, credentialStore: InMemoryCredentialStore(),
                                   applicationLanguageDefaults: defaults, applicationLanguageDomain: domain)
        let browser = ManagementBrowserState(series: true, preferences: prefs)
        let names = ["B", "C", "D", "A"]
        func sorted() -> [String] {
            browser.orderedGroups(names, title: { $0 }, count: { $0 == "B" ? 2 : 1 }, recommendations: { $0 == "C" ? 1 : 0 })
        }
        #expect(sorted() == ["C", "B", "D", "A"])
        browser.sort = .name
        #expect(sorted() == ["C", "A", "B", "D"])
        browser.descending = true
        #expect(sorted() == ["C", "D", "B", "A"])
        browser.pinRecommended = false
        browser.sort = .count
        #expect(sorted() == ["B", "C", "D", "A"])
        browser.descending = false
        #expect(sorted() == ["C", "D", "A", "B"])
        let book = LibraryBook(title: "Café — １", hash: "qa", filepath: "/QA/a.cbz", titleJpn: "第二巻")
        #expect(managementMatchesTitle(book, mode: .originalTitle, token: "cafe1"))
        #expect(managementMatchesTitle(book, mode: .originalTitle, token: "第二"))
    }
}
