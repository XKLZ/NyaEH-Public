import AppKit
import SwiftUI
@testable import NyaEHCore

@MainActor
extension SearchToolbarProbe {
    func checkManagement() async throws {
        let management = [["management-create", "management-update"], ["management-more"], ["root-task-center"], ["management-candidates"]]
        let detail = [["book-more"], ["root-task-center"]]
        let favorites = [["favorites-layout-card", "favorites-layout-row"], ["root-task-center"]]
        let environmentName = try TestRuntime.current.get()?.name ?? ""
        let allActions = Set((management + detail + favorites).flatMap { $0 })

        func waitFor(_ name: String, _ condition: () -> Bool) async throws {
            for _ in 0..<60 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw TestRuntime.failure("Timed out waiting for " + name)
        }
        func layout(_ groups: [[String]]) throws {
            let items = window.toolbar?.items ?? []
            let ids = items.map { $0.itemIdentifier.rawValue }
            let expected = groups.flatMap { $0 }
            try require(ids.filter(allActions.contains) == expected && !ids.contains("global-actions")
                        && ids.contains("environment-title"), "Unexpected toolbar: " + ids.description)
            guard let start = ids.firstIndex(of: expected[0]), start > 0 else { throw TestRuntime.failure("Missing actions") }
            // AppKit may enumerate the navigation back item after the trailing actions.
            // Its on-screen position is in the leading part of the detail column.
            let backID = NSToolbarItem.Identifier("detail-navigation-back")
            if groups == detail {
                guard let back = items.first(where: { $0.itemIdentifier == backID })?.view,
                      let first = items[start].view,
                      back.convert(back.bounds, to: nil).maxX < first.convert(first.bounds, to: nil).minX
                else { throw TestRuntime.failure("Detail Back must be leading") }
            }
            let positions = items[start...].map(\.itemIdentifier).filter { $0 != backID }
            let spaces = groups.map { $0.map(NSToolbarItem.Identifier.init(rawValue:)) }
            try require(items[start - 1].itemIdentifier == .flexibleSpace
                        && positions == Array(spaces.joined(separator: [.space])), "Wrong toolbar separators: " + ids.description)
            let hasCombinedTitle = input.elements(window).contains {
                input.strings($0).contains { $0.hasPrefix(environmentName + " · ") }
                    && input.frame($0).height < 40 && input.frame($0).maxY > window.frame.maxY - 50
            }
            try require(!hasCombinedTitle, "Visible combined window title")
        }
        func taskCenter() async throws {
            try await press("task-center-button")
            func showing() -> Bool {
                NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:)).contains { $0.find("task-center-panel") != nil }
            }
            try await waitFor("task center", showing)
            try await press("task-center-button")
            try await waitFor("task center dismissal") { !showing() }
        }
        func appearance(_ dark: Bool) async throws {
            setAppearance(dark ? .dark : .light, true)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try await input.activateSearchTestWindow()
            // AppKit's toolbar transitions independently of the hosted SwiftUI content.
            try await Task.sleep(for: .milliseconds(800))
        }

        try await resize(1440)
        try await appearance(false)
        guard let root = window.contentView,
              let sidebar = input.views(root).compactMap({ $0 as? NSTableView }).first(where: { $0.numberOfRows == 4 })
        else { throw TestRuntime.failure("Missing sidebar") }
        let disclosure = sidebar.rect(ofRow: 3)
        input.click(at: sidebar.convert(.init(x: disclosure.midX, y: disclosure.midY), to: nil))
        try await waitFor("management sidebar rows") { sidebar.numberOfRows >= 7 }
        func visit(_ row: Int) async throws {
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            try await Task.sleep(for: .milliseconds(460))
        }
        func clickFirstRow(_ title: L10nKey) async throws {
            let text = localizer.string(title)
            guard let button = input.find(text, prefix: true) else { throw TestRuntime.failure("Missing first row control " + text) }
            let box = input.frame(button)
            try require(box.height > 0 && box.maxY < window.frame.maxY - 45, "First row overlaps the toolbar")
            input.click(at: window.convertPoint(fromScreen: .init(x: box.midX, y: box.midY)))
            try await Task.sleep(for: .milliseconds(230))
        }
        for (row, name) in [(7, "series"), (8, "versions")] {
            let series = row == 7
            try await visit(row)
            try layout(management)
            try await photo(name)
            try await clickFirstRow(.managementNewRecommendationsTab)
            try await waitFor("first row recommendations") { input.find(localizer.string(.managementNoRecommendations)) != nil }
            try await clickFirstRow(series ? .managementCollectionTab : .managementVersionTab)
            if series {
                // Only the seeded series member uses the large, clickable 72 x 100 cover.
                guard let cover = input.elements(window).first(where: { node in
                    let box = input.frame(node)
                    return input.isButton(node) && abs(box.width - 72) < 2 && abs(box.height - 100) < 2
                }) else {
                    throw TestRuntime.failure("Missing series member cover: " + input.elements(window).filter(input.isButton)
                        .map { input.strings($0).description + input.frame($0).debugDescription }.joined(separator: ", "))
                }
                _ = input.press(cover)
                try await waitFor("book from series") { input.find("detail.toolbar.more") != nil }
                try layout(detail)
                try await press("detail.back")
                try await waitFor("restored series") { input.find("management-create") != nil }
                try layout(management)
            }
            let originalCount = series ? catalog.collections.count : catalog.versionGroups.count
            try await press("management-create")
            try await waitFor("new " + name) { (series ? catalog.collections.count : catalog.versionGroups.count) == originalCount + 1 }
            try await press("management-update")
            try await waitFor(name + " recommendations") {
                series ? !catalog.isRefreshingCollectionRecommendations && catalog.collectionRecommendationMessage != nil
                    : !catalog.isRefreshingVersionRecommendations && catalog.versionRecommendationMessage != nil
            }
            try require(catalog.loadError == nil, "Recommendation refresh failed: " + (catalog.loadError ?? ""))
            try await taskCenter()
            func paneVisible() -> Bool { series ? preferences.isCollectionCandidateAreaVisible : preferences.isVersionCandidateAreaVisible }
            let initial = paneVisible()
            try await press("management-candidates")
            try require(paneVisible() != initial, "Wide toggle did not save " + name)
            if paneVisible() == series { try await press("management-candidates") }
            try require(input.strings(try control("management-candidates")).contains(localizer.string(series ? .showCandidateArea : .hideCandidateArea)),
                        "Incorrect wide pane action name")
            if series {
                for (target, neighbor) in [("management-create", "management-update"), ("management-update", "management-create"),
                                           ("root-task-center", "management-candidates"), ("management-candidates", "root-task-center")] {
                    try await verifyHover(targetID: target, neighborID: neighbor, prefix: target + "-")
                }
            }
            try await appearance(true)
            try await resize(920)
            try await photo(name + "-dark-compact")
            try await press("management-candidates")
            try await waitFor("compact candidate overlay") { input.find("management-candidate-search") != nil }
            try require(paneVisible() != series, "Temporary overlay changed wide preference")
            try await resize(1440)
            try await waitFor("wide layout restored after overlay") {
                input.find("management-group-search") != nil && (input.find("management-candidate-search") != nil) == paneVisible()
            }
            try await appearance(false)
        }
        try await visit(7)
        try require(!preferences.isCollectionCandidateAreaVisible && preferences.isVersionCandidateAreaVisible,
                    "Page changes mixed independent candidate preferences")
        let category = sidebar.rect(ofRow: 2)
        input.click(at: sidebar.convert(.init(x: category.midX, y: category.midY), to: nil))
        try await waitFor("category and management rows") { sidebar.numberOfRows == 13 }
        try await visit(6)
        try layout(favorites)
        try await taskCenter()
        try await verifyHover(targetID: "root-task-center", neighborID: "environment-title", prefix: "favorite-tasks-")
        try await photo("favorites")
        try await appearance(true)
        try await photo("favorites-dark")
        try checkDarkTaskIcon(in: "favorites-dark", id: "root-task-center")
        try await press("favorites-layout-row")
        try require(catalog.favoriteManagementLayout == .row, "Favorites layout picker did not switch to rows")
        try await press("favorites-layout-card")
        try require(catalog.favoriteManagementLayout == .card, "Favorites layout picker did not restore cards")
        guard let details = input.find(localizer.string(.details), role: "AXButton") else {
            throw TestRuntime.failure("Missing favorite book detail button")
        }
        let movie = try WindowFrames(folder: folder.appending(path: "favorites-book"), topStripHeight: 64)
        setAppearance(.dark, false)
        try await movie.start(window, framesPerSecond: 60)
        try await Task.sleep(for: .milliseconds(150))
        _ = input.press(details)
        try await waitFor("book from favorites") { input.find("detail.toolbar.more") != nil }
        try layout(detail)
        try require(input.isEnabled(try control("detail.toolbar.more")) == true, "Detail actions unavailable")
        try await Task.sleep(for: .milliseconds(480))
        try await press("detail.back")
        try await waitFor("restored favorite controls") { input.find("detail.toolbar.more") == nil }
        try await Task.sleep(for: .milliseconds(480))
        try await movie.stop()
        _ = input.press(try control(localizer.string(.details)))
        try await waitFor("book commands after reentry") { input.find("detail.toolbar.more") != nil }
        try await Task.sleep(for: .milliseconds(480))
        try await photo("book-dark")
        try checkDarkTaskIcon(in: "book-dark", id: "root-task-center")
        try await taskCenter()
        try await appearance(false)
        try await verifyHover(targetID: "book-more", neighborID: "root-task-center", prefix: "book-more-")
        let previous = NSApp.windows.filter(\.isVisible)
        let fetch = localizer.string(.fetchMetadata)
        let scan = localizer.string(.rescanCover)
        var correctAvailability = false
        try await select(localizer.string(.editMetadata), from: control("detail.toolbar.more")) { edit in
            correctAvailability = edit.isEnabled && edit.menu?.item(withTitle: fetch)?.isEnabled == false
                && edit.menu?.item(withTitle: scan)?.isEnabled == true
        }
        try require(correctAvailability, "Incorrect fixture detail command availability")
        try await waitFor("metadata editor window") {
            NSApp.windows.contains { $0.isVisible && $0.canBecomeKey && !previous.contains($0) }
        }
        NSApp.windows.first { $0.isVisible && $0.canBecomeKey && !previous.contains($0) }?.performClose(nil)
        try await input.activateSearchTestWindow()
        try await press("detail.back")
        try await waitFor("favorites restored") { input.find("detail.toolbar.more") == nil }
        try layout(favorites)

        try await visit(11)
        for width: CGFloat in [620, 460, 340] {
            try await resize(width)
            if overflowButton() != nil && window.toolbar?.visibleItems?.contains(where: { $0.itemIdentifier.rawValue == "management-candidates" }) == false { break }
        }
        guard let overflow = overflowButton() else { throw TestRuntime.failure("Missing native management overflow") }
        try await photo("management-overflow")
        try await select(localizer.string(.showCandidateArea), from: overflow)
        try await waitFor("overlay from overflow menu") { input.find("management-candidate-search") != nil }
        try await resize(1440)
        try await waitFor("return from overflow") { input.find("management-candidate-search") == nil }
        try require(!preferences.isCollectionCandidateAreaVisible, "Overflow changed saved series preference")
        try layout(management)

        // The series detail has its own root settings/task group. Push a member
        // above it, then pop twice to recover the same Search results.
        try await visit(0)
        catalog.advancedSearchResultLayout = .row
        catalog.advancedSearchText = "QA 1"
        catalog.submitAdvancedSearch(isTagTranslationEnabled: false)
        let seriesDetails = localizer.string(.searchSeriesDetails)
        try await waitFor("series search result") { input.find(seriesDetails) != nil }
        try await press(seriesDetails)
        try await waitFor("series detail") { input.find("detail.back") != nil }
        let ids = window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? []
        try require(ids.contains("root-settings") && ids.contains("root-task-center") && !ids.contains("book-more"),
                    "Series detail did not acquire its own controls")
        guard let member = input.find("QA 1,", prefix: true, role: "AXButton") else { throw TestRuntime.failure("Missing series detail member") }
        _ = input.press(member)
        try await waitFor("topmost series member") { input.find("detail.toolbar.more") != nil }
        try await press("detail.back")
        try await waitFor("series detail restored") { input.find("QA 1,", prefix: true, role: "AXButton") != nil && input.find("detail.toolbar.more") == nil }
        try await press("detail.back")
        try await waitFor("search restored") { input.find(seriesDetails) != nil && input.find("detail.back") == nil }
    }

    private func checkDarkTaskIcon(in capture: String, id: String) throws {
        let data = try Data(contentsOf: folder.appending(path: "toolbar-" + capture + ".png"))
        guard let view = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == id })?.view,
              let image = NSBitmapImageRep(data: data)?.cgImage else {
            throw TestRuntime.failure("Missing dark toolbar capture")
        }
        let center = view.convert(.init(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        // Restrict the sample to the SF Symbol, excluding the glass capsule border.
        let scale = CGFloat(image.width) / window.frame.width
        let box = CGRect(x: (center.x - 9) * scale, y: (window.frame.height - center.y - 9) * scale,
                         width: 18 * scale, height: 18 * scale)
        guard let crop = image.cropping(to: box) else { throw TestRuntime.failure("Missing task icon pixels") }
        let bitmap = NSBitmapImageRep(cgImage: crop)
        let bright = (0..<bitmap.pixelsHigh).contains { row in
            (0..<bitmap.pixelsWide).contains { column in
                (bitmap.colorAt(x: column, y: row)?.usingColorSpace(.deviceGray)?.whiteComponent ?? 0) > 0.55
            }
        }
        try require(bright, "Dark toolbar task symbol lacks a visible light stroke: " + capture)
    }

}
