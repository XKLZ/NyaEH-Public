import AppKit
import SwiftUI
@testable import NyaEHCore

extension SearchToolbarProbe {
    func checkSearchCovers() async throws {
        var step = "enter search"
        func wait<T>(_ label: String, _ read: () -> T?) async throws -> T {
            for _ in 0..<60 {
                if let value = read() { return value }
                try await Task.sleep(for: .milliseconds(80))
            }
            throw TestRuntime.failure("Missing " + label + " during " + step)
        }
        func node(_ id: String, in owner: WindowInput) async throws -> NSObject {
            try await wait(id) { owner.find(id, role: "AXButton") }
        }
        func pointAt(_ element: NSObject, in owner: WindowInput) async throws {
            let prefixes = ["search.cover.book.", "unified.cover."]
            guard let id = owner.strings(element).compactMap({ value in
                prefixes.first(where: value.hasPrefix).map { String(value.dropFirst($0.count)) }
            }).first else { throw TestRuntime.failure("Missing cover identity") }
            let flipID = "search.cover.flip." + id
            try await hover(element, in: owner, revealing: flipID)
        }
        func move(_ sample: CGPoint, in owner: WindowInput) {
            owner.movePointer(to: sample)
            guard let root = owner.window.contentView else { return }
            let local = owner.window.convertPoint(fromScreen: sample)
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: local, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: owner.window.windowNumber,
                                           context: nil, eventNumber: 7513, clickCount: 0, pressure: 0)!
            var notified = Set<ObjectIdentifier>()
            for view in owner.views(root) where view.visibleRect.contains(view.convert(local, from: nil)) {
                for area in view.trackingAreas where area.options.contains(.mouseMoved) {
                    let region = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
                    guard region.contains(view.convert(local, from: nil)), let responder = area.owner as? NSResponder,
                          notified.insert(ObjectIdentifier(responder)).inserted else { continue }
                    responder.mouseMoved(with: event)
                }
            }
        }
        func click(_ button: NSObject, in owner: WindowInput) {
            let rect = owner.frame(button)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            move(point, in: owner)
            owner.click(at: owner.window.convertPoint(fromScreen: point), queued: true)
        }
        func quiet(_ bookID: String, in owner: WindowInput) -> Bool {
            owner.find("search.cover.flip." + bookID, role: "AXButton") == nil
                && owner.find("search.cover.favorite." + bookID, role: "AXButton") == nil
        }
        func hover(_ element: NSObject, in owner: WindowInput, revealing targetID: String) async throws {
            let rect = owner.frame(element)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            guard owner.window.frame.contains(point) else {
                throw TestRuntime.failure("Cover outside its window: " + String(describing: rect))
            }
            // Cross the edge even after a detail transition left the synthetic pointer
            // on this same tile. AppKit may attach its scroll hosting view a layout pass later.
            for n in 0..<12 {
                if n.isMultiple(of: 3) {
                    owner.movePointer(to: CGPoint(x: rect.minX - 8, y: rect.midY))
                    try await Task.sleep(for: .milliseconds(45))
                }
                let sample = CGPoint(x: point.x + CGFloat(n % 3), y: point.y)
                move(sample, in: owner)
                try await Task.sleep(for: .milliseconds(80))
                if owner.find(targetID) != nil { return }
            }
            throw TestRuntime.failure("Hover did not reveal " + targetID + " during " + step)
        }
        func submit(_ text: String) async throws {
            catalog.advancedSearchText = text
            catalog.submitAdvancedSearch(isTagTranslationEnabled: false)
            _ = try await wait("query " + text) { !catalog.isAdvancedSearchLoading && catalog.submittedSearchText == text ? true : nil }
        }
        func popup(_ label: String) async throws -> WindowInput {
            try await wait(label) {
                NSApp.windows.filter { $0.isVisible && $0 !== window }.map(WindowInput.init(window:)).first { $0.find(label) != nil }
            }
        }
        func returnFromBook() async throws {
            _ = input.press(try await node("detail.back", in: input))
            _ = try await wait("return to search") { input.find("detail.back") == nil && input.find("search-header") != nil ? true : nil }
        }
        try await resize(1300)
        guard let root = window.contentView,
              let sidebar = input.views(root).compactMap({ $0 as? NSTableView }).first(where: { $0.bounds.width < 400 && $0.numberOfRows >= 4 })
        else { throw TestRuntime.failure("Missing sidebar") }
        sidebar.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        _ = try await node("search-layout-cover", in: input)
        _ = try await wait("initial library query") { !catalog.isAdvancedSearchLoading && catalog.advancedSearchTotalCount > 1 ? true : nil }
        if preferences.isAdvancedSearchFacetPanelExpanded { try await press("search-tags-toggle") }
        try await submit("file:QA-12.cbz")
        _ = try await wait("single fixture result") { catalog.advancedSearchResults.map(\.id) == ["12"] ? true : nil }
        for layout in SearchResultLayout.allCases {
            try await press("search-layout-" + layout.rawValue)
            _ = try await wait("selected " + layout.rawValue + " with the single result") {
                catalog.advancedSearchResultLayout == layout && catalog.advancedSearchResults.map(\.id) == ["12"] ? true : nil
            }
            try await openFirstPinnedResult()
        }

        try await press("search-layout-cover")
        step = "secondary edition hit"
        try await submit("file:QA-14.cbz")
        _ = try await node("search.cover.book.13", in: input)
        try await press("search-grouping")
        let edition = try await node("search.cover.book.14", in: input)
        _ = input.press(edition)
        try await returnFromBook()
        try await press("search-grouping")

        step = "select primary from the cover back"
        let primary = try await node("search.cover.book.13", in: input)
        try await pointAt(primary, in: input)
        _ = input.press(try await node("search.cover.flip.13", in: input))
        let versionControl = try await node("cover.versions.13", in: input)
        try await hover(versionControl, in: input, revealing: "edition.deck.option.14")
        let alternative = try await node("edition.deck.option.14", in: input)
        _ = input.press(alternative)
        _ = try await wait("new primary still on its back") {
            catalog.book(id: "14")?.isPrimaryVersion == true
                && input.find("cover.versions.14") != nil && input.find("edition.deck.option.14") == nil ? true : nil
        }
        _ = try await node("search.cover.book.14", in: input)
        try await photo("cover-version-back")

        for count in [1, 2, 4] {
            let first = count == 1 ? 1 : (count == 2 ? 2 : 4)
            step = "series of " + String(count)
            CoverImageCache.shared.removeAllImages()
            try await submit("file:QA-" + String(first) + ".cbz")
            let series = try await wait("series of " + String(count)) {
                catalog.advancedSearchDisplayItems.compactMap { item -> BookCollectionDisplayItem? in
                    if case .collection(let value) = item.item, value.books.count == count { return value }
                    return nil
                }.first
            }
            let stack = try await node("search.collection." + series.id, in: input)
            let frontPath = try await wait("series artwork") { series.books.first?.coverPath }
            _ = try await wait("loaded first series cover") { CoverImageCache.shared.image(for: frontPath, pixelBucket: 128) }
            let otherPaths = series.books.dropFirst().compactMap(\.coverPath)
            try require(otherPaths.allSatisfy { CoverImageCache.shared.image(for: $0, pixelBucket: 128) == nil },
                        "Series loaded an image for a decorative backing sheet")
            click(stack, in: input)
            let members = try await popup(localizer.string(.searchSeriesDetails))
            if count == 1 {
                members.window.makeKeyAndOrderFront(nil)
                let flipID = "search.cover.flip." + series.books[0].id
                _ = try await node("search.cover.book." + series.books[0].id, in: members)
                // The popover is a separate AppKit window. Put its test pointer in the header,
                // away from the first cover, and let its initial focus settle.
                let monitor = members.isolatePointerPath {}
                defer { if let monitor { NSEvent.removeMonitor(monitor) } }
                move(CGPoint(x: members.window.frame.midX, y: members.window.frame.maxY - 30), in: members)
                try await Task.sleep(for: .milliseconds(250))
                try await WindowFrames.photograph(members.window, to: folder.appending(path: "series-initial.png"))
                try require(quiet(series.books[0].id, in: members), "Opening a series with the mouse revealed its first member's controls")
                members.key(48, characters: "\t", throughApplication: true)
                _ = try await node(flipID, in: members)
                members.key(49, characters: " ")
                _ = try await wait("Space flips the keyboard-focused member") { members.find(localizer.string(.showCoverFront)) }
            }
            let memberID = "search.cover.book." + series.books.last!.id
            let member = try await node(memberID, in: members)
            try await pointAt(member, in: members)
            _ = try await node("search.cover.flip." + series.books.last!.id, in: members)
            try await Task.sleep(for: .milliseconds(300))
            let memberRect = members.frame(try await node(memberID, in: members))
            members.click(at: members.window.convertPoint(fromScreen: .init(x: memberRect.midX, y: memberRect.midY)), queued: true)
            try await returnFromBook()
            let restored = try await popup(localizer.string(.searchSeriesDetails))
            _ = try await node(memberID, in: restored)
            restored.key(53, characters: "\u{1b}")
            _ = try await wait("closed popover") { !restored.window.isVisible ? true : nil }
        }
        try await submit("file:QA-12.cbz")
        step = "first hover and flip"
        preferences.advancedSearchCardWidth = BookCardMetrics.minimumWidth
        let id = "search.cover.book.12"
        let cover = try await node(id, in: input)
        _ = try await wait("small cover width") {
            abs(input.frame(cover).width - CGFloat(BookCardMetrics.minimumWidth)) < 1 ? true : nil
        }
        let rect = input.frame(cover)
        try require(rect.width > rect.height, "Landscape artwork lost its aspect ratio")
        guard let landscapeBook = catalog.book(id: "12") else { throw TestRuntime.failure("Missing landscape fixture") }
        let coverTitle = BookTitleFormatter.displayTitle(for: landscapeBook, mode: preferences.bookTitleDisplayMode)
        try require(input.help(cover) == coverTitle, "Cover is missing its native title tooltip")
        try await pointAt(cover, in: input)
        let flip = try await node("search.cover.flip.12", in: input)
        try require(input.strings(flip).contains(localizer.string(.showCoverInfo)), "Missing accessible flip label")
        let turn = try WindowFrames(folder: folder.appending(path: "cover-turn"))
        try await turn.start(window, framesPerSecond: 30)
        try await Task.sleep(for: .milliseconds(90))
        click(flip, in: input)
        let blank = CGPoint(x: rect.maxX + 24, y: rect.midY)
        try await Task.sleep(for: .milliseconds(65))
        move(blank, in: input)
        try await Task.sleep(for: .milliseconds(350))
        try await turn.stop()
        try require(quiet("12", in: input), "Leaving during the flip brought the buttons back on landing")
        let back = try await node(id, in: input)
        let backRect = input.frame(back)
        try require(abs(rect.width - backRect.width) <= 1 && abs(rect.height - backRect.height) <= 1
                    && abs(rect.midX - backRect.midX) <= 1 && abs(rect.midY - backRect.midY) <= 2.5, "Flip moved the grid")
        try await photo("cover-back-rest")
        try await pointAt(back, in: input)
        let returnFlip = try await node("search.cover.flip.12", in: input)
        try require(input.strings(returnFlip).contains(localizer.string(.showCoverFront)), "Mouse exit reset the face")
        move(CGPoint(x: rect.minX + 8, y: rect.midY + 14), in: input)
        try await Task.sleep(for: .milliseconds(180))
        try await photo("cover-back")
        move(blank, in: input)
        _ = try await wait("back controls hidden after moving into blank space") { quiet("12", in: input) ? true : nil }
        _ = input.press(back)
        try await returnFromBook()

        step = "favorite after detail return"
        let face = try await node(id, in: input)
        try await pointAt(face, in: input)
        let heart = try await node("search.cover.favorite.12", in: input)
        click(heart, in: input)
        _ = try await wait("favorite without navigation") { catalog.book(id: "12")?.mark == true && input.find(id) != nil ? true : nil }
        _ = try await node("search.cover.flip.12", in: input)
        move(blank, in: input)
        _ = try await wait("favorite button and flip button hidden after marking") { quiet("12", in: input) ? true : nil }
        try await photo("marked-cover-rest")
        try await pointAt(try await node(id, in: input), in: input)
        let favorite = try await node("search.cover.favorite.12", in: input)
        try require(input.strings(favorite).contains(localizer.string(.markedStatus)), "Missing accessible favorite state")
        click(favorite, in: input)
        _ = try await wait("unfavorite") { catalog.book(id: "12")?.mark == false ? true : nil }
        move(blank, in: input)
        _ = try await wait("buttons hidden after unmarking") { quiet("12", in: input) ? true : nil }
        setAppearance(.dark, true)
        try await Task.sleep(for: .milliseconds(220))
        step = "reduced-motion flip"
        try await pointAt(try await node(id, in: input), in: input)
        let flipAgain = try await node("search.cover.flip.12", in: input)
        let expected = input.strings(flipAgain).contains(localizer.string(.showCoverInfo)) ? L10nKey.showCoverFront : .showCoverInfo
        _ = input.press(flipAgain)
        _ = try await wait("flip under reduced motion") { input.find(localizer.string(expected)) }

        step = "saved layout and narrow menu"
        let saved = SavedBookSearch(name: "QA covers", query: "QA 12", scope: .all, filters: .init(),
                                    mode: .exact, sortKey: .added, sortDirection: .descending, layout: .cover)
        preferences.saveSearch(saved)
        try await resize(790)
        let menu = try await wait("native layout menu") { input.find("search-layout-menu") }
        try await select(localizer.string(.advancedSearchCards), from: menu)
        try require(catalog.advancedSearchResultLayout == .card, "Narrow layout menu did not select cards")
        _ = input.press(try await node(localizer.string(.savedSearches), in: input))
        let savedList = try await popup(saved.name)
        _ = savedList.press(try await node(saved.name, in: savedList))
        _ = try await node(id, in: input)
        try require(catalog.advancedSearchResultLayout == .cover, "Saved search did not restore covers")
        try await resize(1300)
        step = "image search"
        guard let path = catalog.book(id: "1")?.coverPath else { throw TestRuntime.failure("Missing query cover") }
        catalog.searchByCoverImage(at: URL(filePath: path), localizer: localizer)
        _ = try await wait("cover-image results") {
            catalog.isCoverImageSearchActive && catalog.advancedSearchTotalCount == 1
                && input.find("search.collection.", prefix: true) != nil ? true : nil
        }
        try await press("search-grouping")
        _ = try await node("search.cover.book.1", in: input)

        step = "work and character pure covers"
        let disclosure = sidebar.rect(ofRow: 2)
        input.click(at: sidebar.convert(CGPoint(x: disclosure.midX, y: disclosure.midY), to: nil))
        _ = try await wait("category sidebar") { sidebar.numberOfRows >= 7 ? true : nil }
        sidebar.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        for (page, tag) in [("parody", "story,"), ("character", "hero,")] {
            let tab = try await wait("category " + page) { input.find("category-page-" + page) }
            _ = input.press(tab)
            let topic = try await wait(tag) { input.find(tag, prefix: true, role: "AXButton") }
            _ = input.press(topic)
            _ = try await wait("topic layout") { input.find("topic-layout-", prefix: true) }
            try await selectTopicLayout(.cover)
            let cover = try await node("unified.cover.1", in: input)
            try await pointAt(cover, in: input)
            _ = input.press(try await node("search.cover.flip.1", in: input))
            _ = try await wait(page + " back face") { input.find(localizer.string(.showCoverFront)) }
            _ = try await node("search.cover.favorite.1", in: input)
            _ = input.press(try await node("unified.back", in: input))
        }
    }
}
