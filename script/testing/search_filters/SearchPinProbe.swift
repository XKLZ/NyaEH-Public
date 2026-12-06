import AppKit
import SwiftUI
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
        let header = input.find("search-header").map(input.frame) ?? window.frame.divided(atDistance: 52, from: .maxYEdge).slice
        let nodes = input.elements(window).filter {
            input.strings($0).contains { $0 == title || $0.hasPrefix(title + ",") }
        }
        for node in nodes {
            let rect = input.frame(node)
            let visible = rect.intersection(window.frame)
            guard !visible.isEmpty else { continue }
            // The combined AX button contains the cover, title, metadata and reader
            // action. Aim at the visible cover itself when checking a grid card.
            let isCard = catalog.advancedSearchResultLayout == .card && rect.height > rect.width
            let point = CGPoint(x: visible.midX, y: isCard ? min(visible.maxY - 2, rect.maxY - rect.width / 2) : visible.midY)
            if point.x >= header.minX && point.x <= header.maxX && point.y < header.minY && point.y > window.frame.minY + 65 { return point }
        }
        throw TestRuntime.failure("No visible result for " + title + " in " + catalog.advancedSearchResultLayout.rawValue
            + "; header, window, candidates: " + ([header, window.frame] + nodes.map(input.frame)).description)
    }

    private func settledFirstBookPoint() async throws -> CGPoint {
        // AppKit can publish the outgoing accessibility frame while the filter panel
        // folds or the detail column finishes resizing. Wait for a visible live book.
        for _ in 0..<30 {
            if let point = try? firstBookPoint() { return point }
            try await Task.sleep(for: .milliseconds(40))
        }
        return try firstBookPoint()
    }

    func openFirstPinnedResult() async throws {
        try await input.activateSearchTestWindow()
        // Both the panel and the detail route animate. Resolve the final hit target after they settle.
        try await Task.sleep(for: .milliseconds(300))
        input.movePointer(to: try await settledFirstBookPoint())
        try await Task.sleep(for: .milliseconds(100))
        try await input.activateSearchTestWindow()
        let point = try await settledFirstBookPoint()
        let local = window.convertPoint(fromScreen: point)
        let responder = window.contentView.flatMap { root in root.superview.flatMap { root.hitTest($0.convert(local, from: nil)) } }
        let hitDescription = sequence(first: responder, next: { $0?.superview }).prefix(while: { $0 != nil }).compactMap {
            $0.map { String(describing: type(of: $0)) + String(describing: $0.frame) }
        }.joined(separator: " / ")
        input.click(at: local, queued: true)
        for _ in 0..<45 where input.find("detail.back") == nil { try await Task.sleep(for: .milliseconds(40)) }
        try require(input.find("detail.back") != nil, "Result click missed at " + String(describing: point)
                    + ", window point=" + String(describing: local) + ", responder=" + hitDescription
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

    // A wide band of saturated cover pixels distinguishes the artwork from labels and
    // control icons. Sample the same window columns in all three frames.
    private func firstCoverRow(in photo: String, from x: CGFloat) throws -> Int {
        let png = try Data(contentsOf: folder.appending(path: "toolbar-" + photo + ".png"))
        guard let bitmap = NSBitmapImageRep(data: png) else { throw TestRuntime.failure("Missing cover pixels") }
        let column = max(0, Int(x))
        for y in 0..<bitmap.pixelsHigh {
            var colored = 0
            for x in stride(from: column, to: min(column + 132, bitmap.pixelsWide), by: 3) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.saturationComponent > 0.55 && c.brightnessComponent > 0.55 { colored += 1 }
            }
            if colored >= 25 { return y }
        }
        throw TestRuntime.failure("No synthetic cover band in " + photo)
    }

    func checkDockedField() async throws {
        let wasPinned = preferences.isAdvancedSearchHeaderPinned
        let hadTags = preferences.isAdvancedSearchFacetPanelExpanded
        let originalLayout = catalog.advancedSearchResultLayout
        let query = catalog.submittedSearchText
        let ids = catalog.advancedSearchResults.map(\.id)
        catalog.advancedSearchResultLayout = .expandedRow
        if !hadTags { try await press("search-tags-toggle") }
        try await resize(1120)
        if !preferences.isAdvancedSearchHeaderPinned { try await togglePin() }
        guard let root = window.contentView,
              let pinnedField = input.views(root).compactMap({ $0 as? NSSearchField }).first(where: {
                  $0.delegate is NativeSearchField.Coordinator && !$0.isHiddenOrHasHiddenAncestor
              }) else { throw TestRuntime.failure("Missing native pinned query field") }
        let panelField = pinnedField.convert(pinnedField.bounds, to: nil)
        let pinnedPhoto = input.frame(try control(localizer.string(.coverImageSearchChoose)))
        try await togglePin()
        for _ in 0..<30 where pinnedField.window != nil { try await Task.sleep(for: .milliseconds(20)) }
        func unpinnedEditor() -> NSSearchField? {
            guard let frameView = window.contentView?.superview else { return nil }
            return input.views(frameView).compactMap { $0 as? NSSearchField }.first {
                $0.delegate is NativeSearchField.Coordinator && $0.window === window && $0 !== pinnedField && !$0.isHiddenOrHasHiddenAncestor
            }
        }
        for _ in 0..<30 where unpinnedEditor() == nil { try await Task.sleep(for: .milliseconds(20)) }
        guard let field = unpinnedEditor() else { throw TestRuntime.failure("Missing unpinned native query editor") }
        let first = try await settledFirstBookPoint()
        guard let scroll = input.hitScrollViews(at: first).first else {
            throw TestRuntime.failure("Search overlay intercepted a visible book at " + String(describing: first))
        }
        func rect() -> CGRect { field.convert(field.bounds, to: nil) }
        // Pin/unpin can leave a fractional scroll offset. Compare both controls at
        // the document's actual upper limit, including the native title-bar inset.
        var limit = scroll.contentView.bounds
        limit.origin.y = -100_000
        let scrollOrigin = scroll.contentView.constrainBoundsRect(limit).minY
        func offset(_ value: CGFloat) async throws {
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: scrollOrigin + value))
            scroll.reflectScrolledClipView(clip)
            try await Task.sleep(for: .milliseconds(120))
        }
        // A wheel gesture can begin over the editor while it is still inside the panel.
        let center = window.convertToScreen(rect())
        try input.wheel(at: CGPoint(x: center.midX, y: center.midY), vertical: -20)
        try await Task.sleep(for: .milliseconds(140))
        try require(scroll.contentView.bounds.minY > scrollOrigin + 1, "Wheel over the query field did not scroll the panel")
        try await offset(0)
        let top = rect()
        let original = panelField
        let topPhoto = input.frame(try control(localizer.string(.coverImageSearchChoose)))
        try input.wheel(at: CGPoint(x: topPhoto.midX, y: topPhoto.midY), vertical: -20)
        try await Task.sleep(for: .milliseconds(140))
        try require(scroll.contentView.bounds.minY > scrollOrigin + 1, "Wheel over a search panel button did not reach the results")
        try await offset(0)
        let topMatches = abs(top.midY - original.midY) <= 1 && abs(top.width - original.width) <= 1 && abs(top.height - original.height) <= 1
        let topEvidence = "Top input differs from pinned field: " + [original, top, pinnedPhoto, topPhoto].description + " scroll origin: " + String(describing: scrollOrigin)
        let task = try control("task-center-button")
        let toolbarCenter = window.convertFromScreen(input.frame(task)).midY
        try await offset(200)
        let dock = rect()
        try require(abs(dock.midY - toolbarCenter) < 4 && dock.height < top.height,
                    "Search did not reach toolbar: " + String(describing: dock))
        try await offset(0)
        var middleOffset: CGFloat?
        for distance in stride(from: CGFloat(4), through: 120, by: 4) {
            try await offset(distance)
            let ratio = (rect().minX - top.minX) / (dock.minX - top.minX)
            if (0.35...0.8).contains(ratio) { middleOffset = distance; break }
        }
        guard let middleOffset else { throw TestRuntime.failure("Missing intermediate docking frame") }
        let middle = rect()
        for appearance in [ColorScheme.light, .dark] {
            let prefix = appearance == .light ? "glass-light-" : "glass-dark-"
            setAppearance(appearance, false)
            try await Task.sleep(for: .milliseconds(210))
            var coverRows = [Int]()
            for (name, distance) in [("start", CGFloat.zero), ("middle", middleOffset), ("docked", CGFloat(115))] {
                try await offset(distance)
                try await photo(prefix + name)
                coverRows.append(try firstCoverRow(in: prefix + name, from: dock.minX + 12))
            }
            let toolbarBottom = Int(window.frame.height - window.contentLayoutRect.maxY)
            try require(coverRows[0] > coverRows[1] && coverRows[1] > coverRows[2] && coverRows[2] < toolbarBottom,
                        "Cover did not move continuously behind the toolbar: " + coverRows.description)
        }
        setAppearance(.light, false)
        try await offset(middleOffset - 6)
        let reverse = rect()
        try require(middle.midY > reverse.midY && reverse.midY > top.midY && middle.minX < reverse.minX,
                    "Input did not reverse partial scroll: " + [top, middle, reverse].description)
        try await offset(200)
        try require(catalog.advancedSearchResults.map(\.id) == ids && catalog.submittedSearchText == query,
                    "Scrolling changed the query")
        let accessibleFields = Set(input.elements(window).filter {
            input.strings($0).contains("search-query-field")
        }.map(ObjectIdentifier.init))
        try require(accessibleFields.count == 1, "Expected one accessible query field, found \(accessibleFields.count)")
        setAppearance(.light, true)
        try await Task.sleep(for: .milliseconds(180))
        try await offset(middleOffset)
        try require(abs(rect().minX - top.minX) < 1 || abs(rect().minX - dock.minX) < 1,
                    "Reduced motion retained an intermediate position")
        setAppearance(.light, false)
        try await offset(200)
        try await photo("docked-wide")
        try require(topMatches, topEvidence)
        try await resize(720)
        let narrow = rect()
        try require(narrow.width >= 100 && abs(narrow.midY - toolbarCenter) < 4,
                    "Narrow toolbar lost the search field: " + String(describing: narrow))
        input.click(at: .init(x: narrow.midX, y: narrow.midY))
        guard let editor = field.currentEditor() as? NSTextView, window.firstResponder === editor else {
            throw TestRuntime.failure("Toolbar search click did not reach its native editor")
        }
        editor.selectAll(nil)
        editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        try await offset(0)
        try await Task.sleep(for: .milliseconds(420))
        try require(editor.hasMarkedText() && field.currentEditor() === editor && rect() == narrow
                    && catalog.submittedSearchText == query, "Marked text or its dock moved during editing")
        editor.insertText("QA-15.cbz", replacementRange: editor.markedRange())
        for _ in 0..<60 where catalog.advancedSearchTotalCount != 1 { try await Task.sleep(for: .milliseconds(25)) }
        try require(catalog.advancedSearchResults.map(\.id) == ["15"] && rect() == narrow
                    && window.firstResponder === editor, "Toolbar edit returned " + catalog.advancedSearchResults.map(\.id).description
                    + "; responder retained: " + String(window.firstResponder === editor) + "; frames: " + [rect(), narrow].description)
        try await photo("docked-editing")
        editor.selectAll(nil)
        editor.insertText("f:pap", replacementRange: editor.selectedRange())
        for _ in 0..<45 where input.find("f:paper$") == nil { try await Task.sleep(for: .milliseconds(30)) }
        let suggestion = input.frame(try control("f:paper$"))
        try require(suggestion.maxY <= window.convertToScreen(narrow).minY + 1, "Suggestion covered the docked field")
        input.key(125, characters: "\u{f701}")
        input.key(36, characters: "\r")
        try await Task.sleep(for: .milliseconds(150))
        try require(catalog.submittedSearchText.contains("paper") && field.currentEditor() === editor,
                    "Docked suggestion did not commit from the keyboard")
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(200))
        try require(rect().midY < toolbarCenter - 20, "Search did not return after editing ended")
        catalog.advancedSearchText = query
        catalog.submitAdvancedSearch(isTagTranslationEnabled: false)
        for _ in 0..<60 where catalog.advancedSearchResults.map(\.id) != ids { try await Task.sleep(for: .milliseconds(25)) }
        try await offset(75)
        input.click(at: window.convertPoint(fromScreen: try firstBookPoint()))
        for _ in 0..<50 where input.find("detail.back") == nil { try await Task.sleep(for: .milliseconds(40)) }
        _ = try control("detail.back")
        try require(field.window == nil, "Docked query editor remained above book detail")
        try await press("detail.back")
        for _ in 0..<50 where input.find("search-query-field") == nil { try await Task.sleep(for: .milliseconds(40)) }
        _ = try control("search-query-field")
        try await offset(0)
        if !hadTags { try await press("search-tags-toggle") }
        if wasPinned { try await togglePin() }
        catalog.advancedSearchResultLayout = originalLayout
        try await resize(1120)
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
        let point = try await settledFirstBookPoint()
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
