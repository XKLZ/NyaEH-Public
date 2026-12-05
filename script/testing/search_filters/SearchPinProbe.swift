import AppKit
@testable import NyaEHCore

@MainActor
extension SearchToolbarProbe {
    func togglePin() async throws {
        let expected = !preferences.isAdvancedSearchHeaderPinned
        try await press("search-pin-header")
        try require(preferences.isAdvancedSearchHeaderPinned == expected, "Pin did not toggle")
    }

    private func firstBookPoint() throws -> CGPoint {
        guard let book = catalog.advancedSearchResults.first else { throw TestRuntime.failure("Missing fixture result") }
        let title = book.title
        let header = input.frame(try control("search-header"))
        let nodes = input.elements(window).filter {
            input.strings($0).contains { $0 == title || $0.hasPrefix(title + ",") }
        }
        for node in nodes {
            let rect = input.frame(node)
            let visible = rect.intersection(window.frame)
            guard !visible.isEmpty else { continue }
            let point = CGPoint(x: visible.midX, y: visible.midY)
            if point.x >= header.minX && point.x <= header.maxX && point.y < header.minY && point.y > window.frame.minY + 65 { return point }
        }
        throw TestRuntime.failure("No visible result for " + title + " in " + catalog.advancedSearchResultLayout.rawValue)
    }

    func openFirstPinnedResult() async throws {
        try await input.activateSearchTestWindow()
        // Both the panel and the detail route animate. Resolve the final hit target after they settle.
        try await Task.sleep(for: .milliseconds(300))
        input.movePointer(to: try firstBookPoint())
        try await Task.sleep(for: .milliseconds(100))
        let point = try firstBookPoint()
        input.click(at: window.convertPoint(fromScreen: point))
        for _ in 0..<45 where input.find("detail.back") == nil { try await Task.sleep(for: .milliseconds(40)) }
        try require(input.find("detail.back") != nil, "Result click missed at " + String(describing: point)
                    + ", pinned=" + String(preferences.isAdvancedSearchHeaderPinned)
                    + ", layout=" + catalog.advancedSearchResultLayout.rawValue
                    + ", IDs=" + catalog.advancedSearchResults.map(\.id).description)
        try await press("detail.back")
        for _ in 0..<45 where input.find("detail.back") != nil || input.find("search-pin-header") == nil { try await Task.sleep(for: .milliseconds(40)) }
        _ = try control("search-pin-header")
    }

    private func checkSelectedCardAcrossPinChanges() async throws {
        // Dispatch to the window's card selection responder. AppKit's window.currentEvent
        // can differ from a posted synthetic click when hit-testing a modifier gesture.
        func selectVisibleCard() throws {
            let header = input.frame(try control("search-header"))
            guard let root = window.contentView,
                  let card = input.views(root).compactMap({ $0 as? SearchSecondaryClickBridge.SecondaryClickView }).first(where: {
                      let rect = window.convertToScreen($0.convert($0.bounds, to: nil))
                      return $0.commandClickOnly && window.frame.contains(CGPoint(x: rect.midX, y: rect.midY))
                          && rect.midY < header.minY && rect.midY > window.frame.minY + 65
                  }),
                  let event = NSEvent.mouseEvent(with: .leftMouseDown,
                      location: card.convert(CGPoint(x: card.bounds.midX, y: card.bounds.midY), to: nil), modifierFlags: .command,
                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { throw TestRuntime.failure("Missing visible card selection responder") }
            card.mouseDown(with: event)
        }
        let selectedCount = localizer.selectedBookCount(1)
        try selectVisibleCard()
        try await Task.sleep(for: .milliseconds(250))
        _ = try control(selectedCount)
        for _ in 0..<2 {
            try await togglePin()
            _ = try control(selectedCount)
        }
        try selectVisibleCard()
        try await Task.sleep(for: .milliseconds(250))
        try require(input.find(selectedCount) == nil, "Selection did not clear")
    }

    func checkPinnedResultLayouts() async throws {
        let initialLayout = catalog.advancedSearchResultLayout
        let initialPin = preferences.isAdvancedSearchHeaderPinned
        let initialFacets = preferences.isAdvancedSearchFacetPanelExpanded
        let ids = catalog.advancedSearchResults.map(\.id)
        let count = catalog.advancedSearchTotalCount
        let page = catalog.advancedSearchPage
        let filters = catalog.advancedSearchFilters
        let query = catalog.submittedSearchText
        if initialFacets { try await press("search-tags-toggle") }
        catalog.advancedSearchResultLayout = .card
        try await Task.sleep(for: .milliseconds(300))
        try await checkSelectedCardAcrossPinChanges()
        for layout in SearchResultLayout.allCases {
            catalog.advancedSearchResultLayout = layout
            try await Task.sleep(for: .milliseconds(250))
            for step in 0..<10 {
                try await togglePin()
                try require(catalog.advancedSearchResults.map(\.id) == ids && catalog.advancedSearchTotalCount == count
                            && catalog.advancedSearchPage == page && catalog.advancedSearchFilters == filters
                            && catalog.submittedSearchText == query, "Pin changed search results")
                if step < 2 && preferences.isAdvancedSearchHeaderPinned { try await photo("pinned-" + layout.rawValue) }
                try await openFirstPinnedResult()
            }
        }
        // Each press lands before the preceding pin animation finishes.
        for _ in 0..<4 {
            let expected = !preferences.isAdvancedSearchHeaderPinned
            _ = input.press(try control("search-pin-header"))
            try await Task.sleep(for: .milliseconds(50))
            try require(preferences.isAdvancedSearchHeaderPinned == expected, "Fast pin press was lost")
        }
        try await Task.sleep(for: .milliseconds(300))
        try await openFirstPinnedResult()
        try await resize(720)
        if !preferences.isAdvancedSearchHeaderPinned { try await togglePin() }
        _ = try control("search-date-from")
        for _ in 0..<2 {
            try await press("search-tags-toggle")
            try await openFirstPinnedResult()
        }
        try await togglePin()
        let before = input.frame(try control("search-header"))
        let point = try firstBookPoint()
        guard let scroll = input.hitScrollViews(at: point).first else { throw TestRuntime.failure("Missing result scroll view") }
        input.scroll(scroll, vertical: -280)
        try await Task.sleep(for: .milliseconds(300))
        let after = input.find("search-header").map(input.frame)
        try require(after.map { $0.midY > before.midY + 20 } ?? true, "Unpinned panel did not scroll with results")
        input.scroll(scroll, vertical: 2000)
        try await Task.sleep(for: .milliseconds(300))
        if initialPin { try await togglePin() }
        if initialFacets { try await press("search-tags-toggle") }
        catalog.advancedSearchResultLayout = initialLayout
        try await resize(1120)
    }
}
