import AppKit
import SwiftUI
@testable import NyaEHCore

/// Exercises the production toolbar through its own window and native tracking menus.
@MainActor
struct SearchToolbarProbe {
    let input: WindowInput
    let catalog: CatalogStore
    let preferences: AppPreferences
    let folder: URL
    let setAppearance: (ColorScheme?, Bool) -> Void

    var window: NSWindow { input.window }
    var localizer: AppLocalizer { preferences.localizer }

    func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw TestRuntime.failure(message) }
    }

    func resize(_ width: CGFloat) async throws {
        window.setContentSize(.init(width: width, height: 740))
        try await Task.sleep(for: .milliseconds(350))
    }

    func control(_ name: String) throws -> NSObject {
        guard let node = input.find(name) else { throw TestRuntime.failure("Missing toolbar control " + name) }
        return node
    }

    func press(_ id: String) async throws {
        let node = try control(id)
        // The native toolbar viewer forwards AXPress even when AppKit returns false.
        // Send it once; each caller checks the resulting state.
        _ = input.press(node)
        try await Task.sleep(for: .milliseconds(230))
    }

    func selectTopicLayout(_ layout: SearchResultLayout) async throws {
        let button = ResultLayoutToolbarScope.topic.buttonID(layout)
        if input.find(button) != nil {
            try await press(button)
        } else {
            try await select(localizer.string(layout.titleKey), from: control(ResultLayoutToolbarScope.topic.menuID))
        }
    }

    func photo(_ name: String) async throws {
        try await WindowFrames.photograph(window, to: folder.appending(path: "toolbar-" + name + ".png"))
    }

    private func brightness(of view: NSView, in photo: String) throws -> CGFloat {
        let box = view.convert(view.bounds, to: nil)
        let crop = CGRect(x: box.minX, y: window.frame.height - box.maxY, width: box.width, height: box.height)
        let data = try Data(contentsOf: folder.appending(path: "toolbar-" + photo + ".png"))
        guard let icon = NSBitmapImageRep(data: data)?.cgImage?.cropping(to: crop) else {
            throw TestRuntime.failure("Missing toolbar pixels in " + photo)
        }
        let bitmap = NSBitmapImageRep(cgImage: icon)
        var sum: CGFloat = 0
        var count = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceGray) {
                    sum += color.whiteComponent
                    count += 1
                }
            }
        }
        try require(count > 0, "Empty toolbar crop")
        return sum / CGFloat(count)
    }

    func overflowButton() -> NSObject? {
        for element in input.elements(window) {
            let selector = NSSelectorFromString("accessibilityOverflowButton")
            if element.responds(to: selector),
               let button = element.perform(selector)?.takeUnretainedValue() as? NSObject,
               !input.frame(button).isEmpty { return button }
        }
        return nil
    }

    func select(_ title: String, from button: NSObject, inspect: @escaping (NSMenuItem) -> Void = { _ in }) async throws {
        try await input.activateSearchTestWindow()
        func item(in menu: NSMenu) -> (NSMenu, Int)? {
            for (index, row) in menu.items.enumerated() {
                if row.title == title, row.submenu == nil { return (menu, index) }
                if let sub = row.submenu {
                    sub.update()
                    if let result = item(in: sub) { return result }
                }
            }
            return nil
        }
        var chosen = false
        var titles: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                                              object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu else { return }
                RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                    MainActor.assumeIsolated {
                        titles = menu.items.map { $0.title + " " + ($0.submenu?.items.map(\.title).joined(separator: "/") ?? "") }
                        if let (owner, index) = item(in: menu) {
                            inspect(owner.items[index])
                            owner.performActionForItem(at: index)
                            chosen = true
                        }
                        menu.cancelTrackingWithoutAnimation()
                    }
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let frame = input.frame(button)
        input.click(at: window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY)))
        try await Task.sleep(for: .milliseconds(240))
        try require(chosen, "Menu did not offer " + title + " from " + input.strings(button).description + ": " + titles.description)
    }

    func presentedPanel(_ id: String) async throws -> WindowInput? {
        for _ in 0..<20 {
            let windows = NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:))
            if let panel = windows.first(where: { $0.find(id) != nil }) { return panel }
            try await Task.sleep(for: .milliseconds(40))
        }
        return nil
    }

    func hover(_ inside: Bool, on target: NSView) {
        let point = target.convert(.init(x: target.bounds.midX, y: target.bounds.midY), to: nil)
        let eventType: NSEvent.EventType = inside ? .mouseEntered : .mouseExited
        guard let event = NSEvent.enterExitEvent(with: eventType, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, trackingNumber: 0, userData: nil) else { return }
        let selector = inside ? #selector(NSResponder.mouseEntered(with:)) : #selector(NSResponder.mouseExited(with:))
        var notified = Set<ObjectIdentifier>()
        for view in input.views(target) {
            let local = view.convert(point, from: nil)
            for area in view.trackingAreas where area.options.contains(.mouseEnteredAndExited) {
                let bounds = area.options.contains(.inVisibleRect) ? view.bounds : area.rect
                guard bounds.contains(local), let owner = area.owner as? NSObject, owner.responds(to: selector),
                      notified.insert(ObjectIdentifier(owner)).inserted else { continue }
                owner.perform(selector, with: event)
            }
            // A border-on-rollover NSButton uses its NSButtonCell for the
            // standard mouseEntered/mouseExited hooks. Cells aren't responders.
            if let button = view as? NSButton, button.showsBorderOnlyWhileMouseInside,
               let cell = button.cell as? NSButtonCell, notified.insert(ObjectIdentifier(cell)).inserted {
                if inside { cell.mouseEntered(with: event) } else { cell.mouseExited(with: event) }
            }
        }
    }

    func verifyHover(targetID: String, neighborID: String, prefix: String = "") async throws {
        try await input.activateSearchTestWindow()
        // AppKit animates the toolbar from inactive to key-window contrast after activation.
        // Let it finish before comparing a single button's rollover pixels.
        try await Task.sleep(for: .milliseconds(500))
        try await photo(prefix + "before-hover")
        guard let target = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == targetID })?.view,
              let neighbor = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == neighborID })?.view else {
            throw TestRuntime.failure("Missing hover controls " + targetID + " / " + neighborID)
        }
        hover(true, on: target)
        try await Task.sleep(for: .milliseconds(180))
        try await photo(prefix + "hover")
        hover(false, on: target)
        try await Task.sleep(for: .milliseconds(180))
        try await photo(prefix + "after-hover")
        let before = try brightness(of: target, in: prefix + "before-hover")
        let during = try brightness(of: target, in: prefix + "hover")
        let after = try brightness(of: target, in: prefix + "after-hover")
        try require(before - during > 0.015 && abs(after - before) < 0.01, "Hover must darken one button and clear on exit")
        let normal = try brightness(of: neighbor, in: prefix + "before-hover")
        let adjacent = try brightness(of: neighbor, in: prefix + "hover")
        try require(abs(normal - adjacent) < 0.01, "Hover affected the neighboring toolbar item")
    }

    func checkNativeGlass(_ layout: RootToolbarLayout, settled: Bool = true) throws {
        var surfaces: Set<ObjectIdentifier> = []
        for group in layout.groups {
            var groupSurface: NSGlassEffectView?
            for item in window.toolbar?.visibleItems ?? [] where group.items.contains(item.itemIdentifier.rawValue) {
                guard let view = item.view, view.window === window, !view.isHiddenOrHasHiddenAncestor,
                      !view.bounds.isEmpty else { continue }
                var ancestor = view.superview
                while ancestor != nil && !(ancestor is NSGlassEffectView) { ancestor = ancestor?.superview }
                guard let surface = ancestor as? NSGlassEffectView, surface.alphaValue > 0, !surface.isHiddenOrHasHiddenAncestor else {
                    throw TestRuntime.failure("Missing visible native glass for " + item.itemIdentifier.rawValue)
                }
                // A newly unoverflowed item can still be clipped by its growing
                // native group. Check ownership throughout, and alignment once revealed.
                if settled {
                    try require((surface.layer?.opacity ?? 1) > 0.95, "Native glass still transparent at rest: " + item.itemIdentifier.rawValue)
                    let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: surface)
                    try require(surface.bounds.contains(center), "Item outside settled native glass: " + item.itemIdentifier.rawValue)
                }
                if let groupSurface { try require(groupSurface === surface, "Native capsule split inside a toolbar group") }
                groupSurface = surface
            }
            if let groupSurface {
                try require(surfaces.insert(ObjectIdentifier(groupSurface)).inserted, "Independent capsules unexpectedly fused")
            }
        }
    }

    func checkCategories() async throws {
        setAppearance(.light, false)
        try await resize(1240)
        guard let root = window.contentView,
              let split = input.views(root).compactMap({ $0 as? NSSplitView }).first(where: { $0.isVertical && $0.arrangedSubviews.count == 2 }),
              let sidebar = input.views(split.arrangedSubviews[0]).compactMap({ $0 as? NSTableView }).first
        else { throw TestRuntime.failure("Missing sidebar or detail column") }
        func visit(_ row: Int) async throws {
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            try await Task.sleep(for: .milliseconds(450))
        }
        func itemView(_ id: String) throws -> NSView {
            guard let view = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == id })?.view
            else { throw TestRuntime.failure("Missing native toolbar item " + id) }
            return view
        }
        func checkLayout(_ name: String, centered: Bool = true) async throws {
            try checkNativeGlass(RootToolbarLayout(.tagCategory(.tags)))
            try await photo("category-" + name)
            let items = window.toolbar?.items ?? []
            let sidebarBox = sidebar.convert(sidebar.visibleRect, to: nil)
            let detailBox = CGRect(x: sidebarBox.maxX, y: 0, width: window.frame.width - sidebarBox.maxX, height: window.frame.height)
            let pages = try itemView("category-pages")
            let pagesBox = pages.convert(pages.bounds, to: nil)
            let frames = items.map { item in
                item.itemIdentifier.rawValue + "=" + String(describing: item.view.map { $0.convert($0.bounds, to: nil) })
            }
            let layout = "detail=\(detailBox), pages=\(pagesBox), items=\(frames)"
            try layout.write(to: folder.appending(path: "layout-" + name + ".txt"), atomically: true, encoding: .utf8)
            let identity = try itemView("category-environment")
            try require(identity.convert(identity.bounds, to: nil).maxX <= pagesBox.minX, "Environment title must be leading: " + layout)
            if centered { try require(abs(detailBox.midX - pagesBox.midX) < 8, "Page switcher off center: " + layout) }
            try require(!items.contains { $0.itemIdentifier.rawValue == "global-actions" }, "Settings leaked into category toolbar")
        }

        let disclosure = sidebar.rect(ofRow: 2)
        input.click(at: sidebar.convert(.init(x: disclosure.midX, y: disclosure.midY), to: nil))
        try await Task.sleep(for: .milliseconds(350))
        try require(sidebar.numberOfRows >= 7, "Category sidebar did not expand")
        try await visit(0)
        let entry = try WindowFrames(folder: folder.appending(path: "search-to-work"), topStripHeight: 58)
        try await entry.start(window, framesPerSecond: 60)
        try await Task.sleep(for: .milliseconds(120))
        try await visit(3)
        try await Task.sleep(for: .milliseconds(200))
        try await entry.stop()
        // Click the new native field while the outgoing row is still folding.
        try await visit(0)
        sidebar.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        var incomingField: NSSearchField?
        for _ in 0..<100 {
            if let field = window.toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first?.searchField,
               field.window === window, !field.bounds.isEmpty {
                let point = field.convert(.init(x: field.bounds.midX, y: field.bounds.midY), to: nil)
                input.click(at: point)
                incomingField = field
                break
            }
            try await Task.sleep(for: .milliseconds(8))
        }
        for _ in 0..<40 where incomingField?.currentEditor() == nil { try await Task.sleep(for: .milliseconds(12)) }
        try require(incomingField?.currentEditor() != nil, "Incoming category search did not accept its first click")
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(300))
        try await checkLayout("work")
        try await press("category-page-character")
        // AppKit does not move keyboard focus on a pointer click when keyboard navigation is off.
        // Enter the segment's real key view, then drive both directions via window-addressed events.
        let box = input.frame(try control("category-page-character"))
        let point = window.convertPoint(fromScreen: .init(x: box.midX, y: box.midY))
        let keyViews = input.views(try itemView("category-pages")).filter { $0.acceptsFirstResponder && $0.convert($0.bounds, to: nil).contains(point) }
        guard let keyView = keyViews.last, window.makeFirstResponder(keyView) else { throw TestRuntime.failure("Cannot focus category segments") }
        try await Task.sleep(for: .milliseconds(180))
        input.key(123, characters: "\u{f702}")
        try await Task.sleep(for: .milliseconds(160))
        try require(input.find("story,", prefix: true, role: "AXButton") != nil, "Left arrow did not switch to Works, key view: " + String(describing: window.firstResponder))
        input.key(124, characters: "\u{f703}")
        try await Task.sleep(for: .milliseconds(160))
        try require(input.find("hero,", prefix: true, role: "AXButton") != nil, "Right arrow did not switch to Characters")
        try await select(localizer.string(.tagSortRecentlyAdded), from: control("category-sort"))
        try require(input.strings(try control("category-sort")).contains(localizer.string(.tagSortRecentlyAdded)), "Missing selected sort name")
        try await press("category-direction")
        try require(input.strings(try control("category-direction")).contains(localizer.string(.sortAscending)), "Direction did not switch")
        try await verifyHover(targetID: "category-direction", neighborID: "category-sort", prefix: "category-direction-")
        try await press("task-center-button")
        try require(NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:)).contains { $0.find("task-center-panel") != nil },
                    "Missing category task center")
        try await press("task-center-button")
        try require(!NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:)).contains { $0.find("task-center-panel") != nil },
                    "Category task center did not close")

        try await visit(4)
        try await press("category-page-group")
        try require(input.strings(try control("category-page-group")).contains("社团"), "Missing localized circle name")
        try await checkLayout("creators")
        try await visit(5)
        try await press("category-page-grouped")
        for group in TagNamespaceGroup.allCases {
            let title = localizer.string(group.titleKey)
            try await select(title, from: control("category-namespace"))
            try require(input.strings(try control("category-namespace")).contains(title), "Missing namespace value " + title)
        }
        try await checkLayout("tags")
        split.setPosition(290, ofDividerAt: 0)
        try await Task.sleep(for: .milliseconds(300))
        try await checkLayout("wide-sidebar")
        try await resize(920)
        setAppearance(.dark, true)
        window.appearance = NSAppearance(named: .darkAqua)
        try await input.activateSearchTestWindow()
        try await Task.sleep(for: .milliseconds(650))
        try await checkLayout("dark-narrow")
        let ascending = input.strings(try control("category-direction")).contains(localizer.string(.sortAscending))
        try await press("category-page-flat")
        try require(input.find("category-namespace") == nil, "Namespace menu visible in All")
        // Exercise the actual AppKit search field and its scope change.
        guard let searchItem = window.toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first else {
            throw TestRuntime.failure("Missing native category search")
        }
        searchItem.beginSearchInteraction()
        try await Task.sleep(for: .milliseconds(300))
        let field = searchItem.searchField
        guard let editor = field.currentEditor() as? NSTextView else { throw TestRuntime.failure("Cannot focus category search") }
        editor.setMarkedText("搜", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        try await resize(1040)
        try require(field.currentEditor() === editor && editor.hasMarkedText() && editor.string == "搜",
                    "Resizing the category toolbar interrupted composition")
        editor.insertText("ink", replacementRange: editor.markedRange())
        try await Task.sleep(for: .milliseconds(220))
        try await select(localizer.string(.tagSortCount), from: control("category-sort"))
        try require(field.stringValue == "ink", "Changing sort cleared category search")
        try await press("category-page-grouped")
        try require(field.stringValue.isEmpty, "Changing subpage did not clear category search")
        searchItem.endSearchInteraction()
        try await resize(460)
        guard let overflow = overflowButton() else { throw TestRuntime.failure("Missing native category overflow") }
        try await photo("category-overflow")
        try await select(localizer.string(.tagSortRecentlyAdded), from: overflow)
        try await select(localizer.string(ascending ? .sortSwitchToDescending : .sortSwitchToAscending), from: overflow)
        var chosenTask = ""
        try await select(localizer.string(.taskCenter), from: overflow) { item in
            chosenTask = "id=\(item.identifier?.rawValue ?? "-") action=\(String(describing: item.action)) target=\(String(describing: item.target)) enabled=\(item.isEnabled)"
        }
        guard let panel = try await presentedPanel("task-center-panel")
        else { throw TestRuntime.failure("Category overflow did not present task center (\(chosenTask))") }
        panel.key(53, characters: "\u{1b}")
        try await resize(1240)
        window.appearance = NSAppearance(named: .aqua)
        setAppearance(.light, false)
        try require(input.strings(try control("category-sort")).contains(localizer.string(.tagSortRecentlyAdded)), "Lost overflow sort choice")
        try await visit(3)
        try await press("category-page-parody")
        guard let story = input.find("story,", prefix: true, role: "AXButton") else { throw TestRuntime.failure("Missing work card") }
        _ = input.press(story)
        try await Task.sleep(for: .milliseconds(400))
        try require(input.find("category-sort") == nil, "Category controls still present on details")
        try await selectTopicLayout(.cover)
        guard let cover = input.find("unified.cover.", prefix: true) else { throw TestRuntime.failure("Missing topic edition") }
        _ = input.press(cover)
        try await Task.sleep(for: .milliseconds(400))
        _ = try control("detail.toolbar.more")
        try require(input.find("topic-layout-", prefix: true) == nil, "Covered topic still owns a toolbar action")
        try await press("detail.back")
        try require(input.find("unified.cover.", prefix: true) != nil,
                    "Returning to the topic lost its layout")
        try await press("unified.back")
        _ = try control("category-sort")
        setAppearance(nil, false)
    }

    func checkHome() async throws {
        let originalFrame = window.frame
        setAppearance(.light, true)
        defer {
            window.setFrame(originalFrame, display: true)
            setAppearance(nil, false)
        }
        for width: CGFloat in [1120, 720] {
            try await resize(width)
            let ids = window.toolbar?.visibleItems?.map(\.itemIdentifier) ?? []
            guard let shuffle = ids.firstIndex(where: { $0.rawValue == "home-shuffle" }),
                  let tasks = ids.firstIndex(where: { $0.rawValue == "root-task-center" }) else {
                throw TestRuntime.failure("Missing Home toolbar items")
            }
            try require(shuffle + 2 == tasks && ids[shuffle + 1] == .space && !ids.contains(.init("global-actions")),
                        "Home toolbar must show Shuffle and Task Center in separate capsules")
            try await photo(width == 1120 ? "home-wide" : "home-narrow")
        }
        try await verifyHover(targetID: "home-shuffle", neighborID: "root-task-center", prefix: "home-shuffle-")
        try await verifyHover(targetID: "root-task-center", neighborID: "home-shuffle", prefix: "home-tasks-")
        func featuredCover() throws -> NSObject {
            guard let cover = input.elements(window).first(where: { node in
                input.isButton(node) && input.frame(node).height > 100 && input.strings(node).contains { $0.hasPrefix("QA ") }
            }) else { throw TestRuntime.failure("No featured Home cover") }
            return cover
        }
        let book = input.strings(try featuredCover())
        let button = try control("home-shuffle")
        try require(input.strings(button).contains(localizer.string(.homeShuffle)) && input.isEnabled(button) == true,
                    "Shuffle should announce its action and stay enabled")
        let frame = input.frame(button)
        input.click(at: window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY)))
        try await Task.sleep(for: .milliseconds(220))
        _ = try control("home.shuffle.close")
        try await press("home.shuffle.close")
        try require(input.strings(try featuredCover()) == book, "Shuffle changed the featured book")
        try await press("task-center-button")
        let panels = NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:))
        try require(panels.contains { $0.find("task-center-panel") != nil }, "Home task center did not open")
        input.click(at: .init(x: 96, y: window.frame.height - 24))
        try await Task.sleep(for: .milliseconds(200))

        _ = input.press(try featuredCover())
        try await Task.sleep(for: .milliseconds(400))
        try require(input.find("home-shuffle") == nil && input.find("detail.back") != nil, "Shuffle leaked into book details")
        try await press("detail.back")
        _ = try control("home-shuffle")
    }

    func run() async throws {
        let initialSort = catalog.advancedSearchSortKey
        let initialLayout = catalog.advancedSearchResultLayout
        let initialDirection = catalog.advancedSearchSortDirection
        let initialIndividual = catalog.advancedSearchShowsIndividualBooks
        try await resize(1160)
        try require(localizer.string(.advancedSearchSortTitle) == "标题", "Expected Simplified Chinese")
        try await select("标题", from: control("search-sort-menu"))
        try require(catalog.advancedSearchSortKey == .title && input.strings(try control("search-sort-menu")).contains("标题"),
                    "Wrong selected title or accessibility value")
        try await press("search-layout-expandedRow")
        try require(catalog.advancedSearchResultLayout == .expandedRow, "Wide layout did not select detailed list")
        let direction = catalog.advancedSearchSortDirection
        let individual = catalog.advancedSearchShowsIndividualBooks
        try await press("search-sort-direction")
        try await press("search-grouping")
        try require(catalog.advancedSearchSortDirection != direction && catalog.advancedSearchShowsIndividualBooks != individual,
                    "Direction or grouping toggle did not update results")
        for scheme in [ColorScheme.light, .dark] {
            setAppearance(scheme, scheme == .dark)
            try await Task.sleep(for: .milliseconds(400))
            try await press("search-sort-direction")
            try await photo(scheme == .light ? "light" : "dark")
        }
        setAppearance(.light, false)
        try await Task.sleep(for: .milliseconds(350))
        try await verifyHover(targetID: "search-sort-direction", neighborID: "search-grouping")
        let pin = preferences.isAdvancedSearchHeaderPinned
        try await press("search-pin-header")
        try require(pin != preferences.isAdvancedSearchHeaderPinned, "Pin did not update its preference")
        try await press("search-pin-header")
        try await resize(940)
        try await select(localizer.string(.advancedSearchRows), from: control("search-layout-menu"))
        try require(catalog.advancedSearchResultLayout == .row, "Compact layout did not select row")
        try await photo("compact")
        for width in [620, 550, 460, 390, 320] {
            try await resize(CGFloat(width))
            if overflowButton() != nil && !(window.toolbar?.visibleItems ?? []).contains(where: {
                $0.itemIdentifier.rawValue == "search-sort-menu"
            }) { break }
        }
        guard let overflow = overflowButton() else {
            throw TestRuntime.failure("Missing native overflow at width " + String(describing: window.frame.width)
                                      + ": " + (window.toolbar?.visibleItems ?? []).map { $0.itemIdentifier.rawValue }.description)
        }
        try await photo("overflow")
        let oldDirection = catalog.advancedSearchSortDirection
        let oldGrouping = catalog.advancedSearchShowsIndividualBooks
        try await select(localizer.string(oldDirection == .ascending ? .sortSwitchToDescending : .sortSwitchToAscending), from: overflow)
        try require(catalog.advancedSearchSortDirection != oldDirection, "Overflow direction did not change")
        try await select(localizer.string(oldGrouping ? .searchGroupedResults : .searchIndividualResults), from: overflow)
        try require(catalog.advancedSearchShowsIndividualBooks != oldGrouping, "Overflow grouping did not change")
        try await select(localizer.string(.rating), from: overflow)
        try require(catalog.advancedSearchSortKey == .rating, "Overflow sort choice did not apply")
        try await select(localizer.string(.advancedSearchCards), from: overflow)
        try require(catalog.advancedSearchResultLayout == .card, "Overflow layout choice did not apply")
        for (action, panel) in [(L10nKey.advancedSearchSyntaxHelp, "search-syntax-panel"),
                                (.taskCenter, "task-center-panel")] {
            var chosen = ""
            try await select(localizer.string(action), from: overflow) { item in
                chosen = "id=\(item.identifier?.rawValue ?? "-") action=\(String(describing: item.action)) target=\(String(describing: item.target)) enabled=\(item.isEnabled)"
            }
            try require(try await presentedPanel(panel) != nil, "Overflow did not present " + panel + ": " + chosen)
            input.click(at: .init(x: 96, y: window.frame.height - 24))
            try await Task.sleep(for: .milliseconds(180))
        }
        try await resize(1160)
        try require(input.find("search-layout-card") != nil && catalog.advancedSearchResultLayout == .card,
                    "Expanded controls lost the compact layout choice")
        try await checkModeKeyboard()
        catalog.advancedSearchSortKey = initialSort
        catalog.advancedSearchResultLayout = initialLayout
        catalog.advancedSearchSortDirection = initialDirection
        catalog.advancedSearchShowsIndividualBooks = initialIndividual
        preferences.isAdvancedSearchCollectionMembersExpanded = initialIndividual
        setAppearance(nil, false)
    }

    func checkModeKeyboard() async throws {
        let initialMode = catalog.advancedSearchMode
        try await input.activateSearchTestWindow()
        guard let modeView = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "search-mode-broad" })?.view,
              let focusTarget = input.views(modeView).last(where: { $0.acceptsFirstResponder }),
              window.makeFirstResponder(focusTarget) else { throw TestRuntime.failure("Cannot focus search mode") }
        try await Task.sleep(for: .milliseconds(200))
        for (code, char, expected) in [(UInt16(123), "\u{f702}", SearchMode.broad),
                                       (124, "\u{f703}", .exact), (49, " ", .exact)] {
            input.key(code, characters: char)
            try await Task.sleep(for: .milliseconds(150))
            let keyView = window.firstResponder as? NSView
            let focusedItem = window.toolbar?.items.first { item in
                guard let host = item.view, let keyView else { return false }
                return keyView === host || keyView.isDescendant(of: host)
            }?.itemIdentifier.rawValue
            try require(catalog.advancedSearchMode == expected, "Key \(code) expected \(expected); got \(catalog.advancedSearchMode), focus \(focusedItem ?? "none")")
        }
        if catalog.advancedSearchMode != initialMode { try await press("search-mode-" + initialMode.rawValue) }
    }
}

@MainActor
extension WindowInput {
    func activateSearchTestWindow() async throws {
        // Dismissal of an owned popover can complete after the first activation
        // request. Recheck the actual key window before sending any input.
        for _ in 0..<2 {
            if NSApp.isActive && window.isKeyWindow { return }
            if !NSApp.isActive {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
            }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            for _ in 0..<20 {
                if NSApp.isActive && window.isKeyWindow { return }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        throw TestRuntime.failure("Cannot activate toolbar test window")
    }
}
