import AppKit
import ImageIO
import SwiftUI
@testable import NyaEHCore

@MainActor
extension SearchToolbarProbe {
    func checkRootTransitions() async throws {
        setAppearance(.light, false)
        try await resize(1160)
        try await input.activateSearchTestWindow()
        guard let root = window.contentView,
              let sidebar = input.views(root).compactMap({ $0 as? NSTableView }).first(where: { $0.numberOfRows >= 5 }) else {
            throw TestRuntime.failure("Missing root navigation")
        }
        func selectRow(_ row: Int) async throws {
            try await input.activateSearchTestWindow()
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        func command(_ menuKey: L10nKey, _ itemKey: L10nKey) async throws {
            try await input.activateSearchTestWindow()
            guard let menu = NSApp.mainMenu?.item(withTitle: localizer.string(menuKey))?.submenu else {
                throw TestRuntime.failure("Missing application menu " + localizer.string(menuKey))
            }
            // SwiftUI supplies current titles and command availability when AppKit tracks the menu.
            var performed = false
            var entries = ""
            let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                                                  object: menu, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard let tracked = note.object as? NSMenu else { return }
                    RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                        MainActor.assumeIsolated {
                            let title = localizer.string(itemKey)
                            let index = tracked.indexOfItem(withTitle: title)
                            entries = tracked.items.map { $0.title + "=" + String($0.isEnabled) }.joined(separator: ",")
                            if index >= 0, tracked.items[index].isEnabled {
                                tracked.performActionForItem(at: index)
                                performed = true
                            }
                            tracked.cancelTrackingWithoutAnimation()
                        }
                    }
                }
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            menu.popUp(positioning: nil, at: .init(x: 90, y: root.bounds.maxY - 12), in: root)
            try require(performed, "Unavailable application command " + localizer.string(itemKey) + ": " + entries)
        }
        func tasks() throws -> NSToolbarItem {
            let items = window.toolbar?.items.filter { $0.itemIdentifier.rawValue == "root-task-center" } ?? []
            guard items.count == 1, let item = items.first else { throw TestRuntime.failure("Lost shared task center") }
            return item
        }
        func anchor(_ item: NSToolbarItem) throws -> CGFloat {
            guard let view = item.view, view.window === window else { throw TestRuntime.failure("Detached shared task center") }
            return view.convert(view.bounds, to: nil).midX
        }
        let disclosure = sidebar.rect(ofRow: 3)
        input.click(at: sidebar.convert(.init(x: disclosure.midX, y: disclosure.midY), to: nil))
        try await Task.sleep(for: .milliseconds(420))
        try require(sidebar.numberOfRows >= 7, "Management disclosure failed")
        try await verifyHover(targetID: "root-task-center", neighborID: "home-shuffle", prefix: "root-tasks-")
        func responder() throws -> RootTaskButton {
            let item = try tasks()
            if let view = item.view, let button = input.views(view).compactMap({ $0 as? RootTaskButton }).first, button.window === window {
                return button
            }
            // AppKit can install the target item before reparenting the visible
            // host. Check the actual window responder during that interval.
            let attached = (window.contentView?.superview).map(input.views)?.compactMap { $0 as? RootTaskButton } ?? []
            guard attached.count == 1, let button = attached.first, button.window === window else {
                throw TestRuntime.failure("Expected a single window task responder; found " + String(attached.count)
                                          + ", visible item: " + String(describing: item.view?.window === window))
            }
            return button
        }
        let originalButton = try responder()
        let original = try tasks()
        let originalX = try anchor(original)
        func roundTrip(_ name: String, outward: Int, returning: Int) async throws {
            let capture = folder.appending(path: name)
            let movie = try WindowFrames(folder: capture)
            try await movie.start(window, framesPerSecond: 60)
            try await Task.sleep(for: .milliseconds(260))
            var sampleX: [CGFloat] = []
            var glassStrip: CGRect?
            var gapCenters: [CGFloat] = []
            for row in [outward, returning] {
                try await selectRow(row)
                for _ in 0..<12 {
                    try await Task.sleep(for: .milliseconds(25))
                    try require(try responder() === originalButton, "Native task center responder was replaced")
                }
                try require(sidebar.selectedRow == row,
                            "Expected sidebar row \(row), found \(sidebar.selectedRow); key window: \(window.isKeyWindow)")
                try await Task.sleep(for: .milliseconds(180))
                // Compare the native endpoint and check the rendered icon in every captured frame.
                sampleX.append(try anchor(tasks()))
                if row == 0, let task = try tasks().view,
                   let mode = window.toolbar?.visibleItems?.first(where: { $0.itemIdentifier.rawValue == "search-mode-broad" })?.view {
                    let modeFrame = mode.convert(mode.bounds, to: nil)
                    let center = task.convert(task.bounds, to: nil)
                    let left = floor(modeFrame.minX - 6)
                    glassStrip = CGRect(x: left, y: floor(window.frame.height - center.midY - 9),
                                        width: floor(center.midX - 18 - left), height: 1)
                    let items = window.toolbar?.visibleItems ?? []
                    for (last, next) in [("search-mode-exact", "search-sort-menu"), ("search-grouping", "search-layout-card"),
                                         ("search-layout-expandedRow", "search-help")] {
                        if let a = items.first(where: { $0.itemIdentifier.rawValue == last })?.view,
                           let b = items.first(where: { $0.itemIdentifier.rawValue == next })?.view {
                            gapCenters.append((a.convert(a.bounds, to: nil).maxX + b.convert(b.bounds, to: nil).minX) / 2)
                        }
                    }
                }
            }
            try await movie.stop()
            try require(sampleX.allSatisfy { abs($0 - originalX) < 3 },
                        "Task center moved from " + String(describing: originalX) + " to " + sampleX.description)
            guard let task = try tasks().view else { throw TestRuntime.failure("Missing retained task icon") }
            let center = task.convert(task.bounds, to: nil)
            let taskCrop = CGRect(x: floor(center.midX - 9), y: floor(window.frame.height - center.midY - 9), width: 18, height: 18)
            let checkTravel = outward == 0 && name != "favorites-search-light"
            if checkTravel { try require((glassStrip?.width ?? 0) > 100, "Missing visible search geometry") }
            try checkRenderedToolbar(in: capture, taskCrop: taskCrop, glassStrip: checkTravel ? glassStrip : nil,
                                     gapCenters: gapCenters, reduced: name == "reduced-favorites-search")
        }
        try await selectRow(4)
        for (page, row) in [("home", 1), ("search", 0)] {
            for scheme in [ColorScheme.light, .dark] {
                setAppearance(scheme, false)
                window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                try await Task.sleep(for: .milliseconds(550))
                let appearance = scheme == .dark ? "dark" : "light"
                try await roundTrip("favorites-" + page + "-" + appearance, outward: row, returning: 4)
            }
        }
        let taskButton = try responder()
        input.click(at: taskButton.convert(CGPoint(x: taskButton.bounds.midX, y: taskButton.bounds.midY), to: nil))
        try await Task.sleep(for: .milliseconds(250))
        try require(NSApp.windows.filter(\.isVisible).contains { WindowInput(window: $0).find("task-center-panel") != nil },
                    "Task center no longer opens after switching")
        try await press("task-center-button")

        // Type into the new search while the earlier visit can still be fading away.
        let interruptedCapture = folder.appending(path: "interrupted-search")
        let interruption = try WindowFrames(folder: interruptedCapture)
        try await interruption.start(window, framesPerSecond: 60)
        try await Task.sleep(for: .milliseconds(120))
        guard let taskView = try tasks().view else { throw TestRuntime.failure("Missing task anchor") }
        let sampleY = floor(window.frame.height - taskView.convert(taskView.bounds, to: nil).midY - 9)
        let bareToolbar = try await WindowFrames.image(window)
        func waitForGlass(distanceFromTask: CGFloat, covered: Bool) async throws {
            let patch = CGRect(x: floor(originalX - distanceFromTask), y: sampleY, width: 5, height: 1)
            let base = try brightness(bareToolbar, in: patch)
            var lastChecked: URL?
            for _ in 0..<120 {
                let files = try FileManager.default.contentsOfDirectory(at: interruptedCapture, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                if let file = files.dropLast().last, file != lastChecked {
                    lastChecked = file
                    let pixels = try brightness(image(file), in: patch)
                    let changed = zip(base, pixels).filter { abs(Int($0.0) - Int($0.1)) > 10 }.count >= 3
                    if changed == covered { return }
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw TestRuntime.failure("Interrupted search did not reach the requested visible glass position")
        }
        try await selectRow(0)
        try await waitForGlass(distanceFromTask: 205, covered: true)
        try await selectRow(4)
        try await waitForGlass(distanceFromTask: 125, covered: false)
        try await selectRow(0)
        func queryField() -> NSSearchField? {
            input.views(root).compactMap { $0 as? NSSearchField }.first { field in
                guard field.delegate is NativeSearchField.Coordinator, field.window === window,
                      !field.isHiddenOrHasHiddenAncestor, !field.visibleRect.isEmpty,
                      let frame = root.superview else { return false }
                let point = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: frame)
                guard let hit = root.hitTest(point) else { return false }
                return hit === field || hit.isDescendant(of: field)
            }
        }
        for _ in 0..<50 where queryField() == nil { try await Task.sleep(for: .milliseconds(10)) }
        guard let field = queryField() else { throw TestRuntime.failure("Search is missing after interrupted navigation") }
        input.click(at: field.convert(.init(x: field.bounds.midX, y: field.bounds.midY), to: nil))
        func activeEditor() -> NSTextView? {
            input.views(root.superview ?? root).compactMap { $0 as? NSSearchField }.compactMap { $0.currentEditor() as? NSTextView }
                .first { window.firstResponder === $0 }
        }
        for _ in 0..<25 where activeEditor() == nil { try await Task.sleep(for: .milliseconds(14)) }
        guard let editor = activeEditor() else { throw TestRuntime.failure("Click on the incoming search field did not focus the query: " + String(describing: window.firstResponder)) }
        editor.insertText("QA 12", replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(520))
        try require(catalog.advancedSearchText == "QA 12" && catalog.submittedSearchText == "QA 12"
                    && activeEditor() === editor, "Interrupted navigation cancelled the new visit's query or focus")
        try await interruption.stop()
        let grouped = catalog.advancedSearchShowsIndividualBooks
        try await press("search-grouping")
        try require(catalog.advancedSearchShowsIndividualBooks != grouped, "Search actions did not respond")
        // Restore Focus Search in both hosts, including a freshly mounted unpinned visit.
        let initiallyPinned = preferences.isAdvancedSearchHeaderPinned
        if initiallyPinned { try await togglePin() }
        for _ in 0..<2 {
            try await command(.commandMenuNavigate, .favoriteManagement)
            for _ in 0..<20 where sidebar.selectedRow != 4 { try await Task.sleep(for: .milliseconds(10)) }
            try require(sidebar.selectedRow == 4, "Application menu did not select favorites")
            try await command(.commandMenuAction, .focusSearch)
            for _ in 0..<40 where activeEditor()?.string != "QA 12" || sidebar.selectedRow != 0 {
                try await Task.sleep(for: .milliseconds(12))
            }
            try require(sidebar.selectedRow == 0 && activeEditor()?.string == "QA 12", "Focus Search did not restore the query")
        }
        if initiallyPinned { try await togglePin() }
        try await resize(940)
        let menuIDs = ["search-sort-menu", "search-layout-menu"]
        for id in menuIDs {
            try require(input.isEnabled(try control(id)) == true, "Search menu was unavailable before leaving: " + id)
        }
        try await selectRow(4)
        try await Task.sleep(for: .milliseconds(22))
        for id in menuIDs {
            if let outgoing = input.find(id) {
                try require(input.isEnabled(outgoing) == false, "Outgoing search menu still accepts input: " + id)
            }
        }
        // Reflow while the incoming search toolbar is still extending. The active
        // native layout menu must follow the new width and take a selection.
        try await selectRow(0)
        try await Task.sleep(for: .milliseconds(45))
        window.setContentSize(.init(width: 1160, height: 740))
        try await Task.sleep(for: .milliseconds(50))
        try await resize(940)
        try await select(localizer.string(.advancedSearchRows), from: control("search-layout-menu"))
        try require(catalog.advancedSearchResultLayout == .row, "Interrupted resize lost the native layout menu")
        try await select(localizer.string(.advancedSearchCards), from: control("search-layout-menu"))
        try await selectRow(4)
        try await resize(1160)
        setAppearance(.dark, true)
        try await Task.sleep(for: .milliseconds(250))
        // Preserve independent route recordings if the reduced-motion pixel check fails.
        var reducedMotionFailure: Error?
        do { try await roundTrip("reduced-favorites-search", outward: 0, returning: 4) }
        catch { reducedMotionFailure = error }
        try await selectRow(0)
        try await Task.sleep(for: .milliseconds(120))
        for width in [620, 550, 460, 390, 320] {
            try await resize(CGFloat(width))
            if overflowButton() != nil && !(window.toolbar?.visibleItems ?? []).contains(where: { $0.itemIdentifier.rawValue == "search-layout-menu" }) { break }
        }
        guard let overflow = overflowButton() else { throw TestRuntime.failure("Missing narrow toolbar overflow") }
        try await select(localizer.string(.advancedSearchRows), from: overflow)
        try require(catalog.advancedSearchResultLayout == .row, "Overflow layout selection failed")

        setAppearance(.dark, false)
        try await resize(1280)
        let categoryDisclosure = sidebar.rect(ofRow: 2)
        input.click(at: sidebar.convert(.init(x: categoryDisclosure.midX, y: categoryDisclosure.midY), to: nil))
        try await Task.sleep(for: .milliseconds(350))
        try require(sidebar.numberOfRows >= 10, "Category and management sections must both be open")
        func visit(_ row: Int) async throws {
            if row >= 0 { try await selectRow(row) }
            else { try await press("sidebar-import") }
        }
        let routes = [("home-search", 1, 0), ("search-category", 0, 3), ("category-category", 3, 4),
                      ("series-versions", 8, 9), ("management-import", 9, -1)]
        for (name, a, b) in routes {
            try await visit(a)
            try await Task.sleep(for: .milliseconds(420))
            let recording = try WindowFrames(folder: folder.appending(path: name))
            try await recording.start(window, framesPerSecond: 60)
            try await Task.sleep(for: .milliseconds(130))
            for row in [b, a] {
                try await visit(row)
                for _ in 0..<14 {
                    try await Task.sleep(for: .milliseconds(30))
                    try require(try responder() === originalButton, "Task center replaced during " + name + " at row " + String(row))
                }
                if row >= 0 { try require(sidebar.selectedRow == row, "Unexpected destination in " + name) }
                if row == -1 { _ = try control("import-history") }
                if row == 8 || row == 9 {
                    let item = try control("management-create")
                    try require(input.strings(item).contains(localizer.string(row == 8 ? .newCollection : .newVersionGroup)),
                                "Create action still belongs to outgoing page")
                }
            }
            try await recording.stop()
        }
        try await visit(0)
        try await Task.sleep(for: .milliseconds(70))
        try await visit(3)
        try await Task.sleep(for: .milliseconds(60))
        try await visit(8)
        try await Task.sleep(for: .milliseconds(420))
        try require(try responder() === originalButton && input.find("category-pages") == nil && input.find("search-grouping") == nil,
                    "Obsolete controls survived three-page navigation")
        // Walk every directed pair in a single tour, including repeated selection.
        // Each stop checks the real AppKit items after the target page has settled.
        let destinations: [Int: LibraryDestination] = [0: .search, 1: .home, 3: .tagCategory(.work),
            4: .tagCategory(.creator), 5: .tagCategory(.tags), 7: .favoriteManagement,
            8: .collectionManagement, 9: .versionManagement, -1: .importLibrary, sidebar.numberOfRows - 1: .developmentTools]
        let allIDs = Set(destinations.values.flatMap { RootToolbarLayout($0).items })
        var remaining = destinations.mapValues { _ in destinations.keys.sorted() }
        var path = [1]
        var visits: [Int] = []
        while let last = path.last {
            if let next = remaining[last]?.popLast() { path.append(next) }
            else { visits.append(path.removeLast()) }
        }
        for row in visits.reversed() {
            try await visit(row)
            try await Task.sleep(for: .milliseconds(380))
            let layout = RootToolbarLayout(destinations[row]!)
            // Window layout starts the morph once the target cells are measured.
            // A complex incoming page may settle later than the body crossfade.
            for _ in 0..<45 {
                if (try? checkNativeGlass(layout)) != nil { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            try checkNativeGlass(layout)
            let expected = layout.items
            let actual = Set(window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? []).intersection(allIDs)
            let sameTask = try responder() === originalButton
            try require(actual == expected && sameTask, "Root toolbar mismatch at row " + String(row)
                        + ": expected " + expected.sorted().description + ", got " + actual.sorted().description)
        }
        try await visit(7)
        try await Task.sleep(for: .milliseconds(450))
        _ = input.press(try control(localizer.string(.details)))
        for _ in 0..<50 where input.find("detail.back") == nil { try await Task.sleep(for: .milliseconds(30)) }
        _ = try control("detail.back")
        try await visit(0)
        try await Task.sleep(for: .milliseconds(500))
        try require(input.find("detail.back") == nil && input.find("search-grouping") != nil, "Sidebar did not leave book detail for Search")
        try await visit(sidebar.numberOfRows - 1)
        try await Task.sleep(for: .milliseconds(450))
        try await press("unified.entry.character")
        defer { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
        guard let picker = try await presentedPanel("unified.chooser.search") else { throw TestRuntime.failure("Missing debug character picker") }
        // This fixture has one character. Return in the initially focused field
        // selects it, including when AppKit exposes the sheet in its parent AX tree.
        let driver = WindowInput(window: window.attachedSheet ?? NSApp.keyWindow ?? picker.window)
        try await Task.sleep(for: .milliseconds(350))
        driver.key(36, characters: "\r")
        try await Task.sleep(for: .milliseconds(300))
        if input.find("unified.layout.menu") == nil, picker.find("unified.chooser.search") != nil {
            // Some hosts keep key events on the parent while presenting a
            // sheet. Click the sole visible result through its owning table.
            let tables = [driver, picker].compactMap { $0.window.contentView }.flatMap(input.views)
            if let table = tables.compactMap({ $0 as? NSTableView }).first(where: { $0.numberOfRows == 1 && !$0.isHiddenOrHasHiddenAncestor }),
               let owner = table.window {
                let row = table.rect(ofRow: 0)
                WindowInput(window: owner).click(at: table.convert(.init(x: row.minX + 40, y: row.midY), to: nil))
            }
        }
        for _ in 0..<50 where input.find("unified.layout.menu") == nil { try await Task.sleep(for: .milliseconds(25)) }
        try await select(localizer.string(.unifiedTopicCovers), from: control("unified.layout.menu"))
        try await press("unified.back")
        try require(input.find("unified.layout.menu") == nil && input.find("unified.entry.character") != nil,
                    "Debug topic toolbar did not return to its root layout")
        if let reducedMotionFailure { throw reducedMotionFailure }
    }

    private func image(_ file: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw TestRuntime.failure("Unreadable toolbar capture") }
        return frame
    }
    private func brightness(_ frame: CGImage, in rect: CGRect) throws -> [UInt8] {
        let width = Int(rect.width), height = Int(rect.height)
        guard let image = frame.cropping(to: rect),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let buffer = ctx.data else { throw TestRuntime.failure("Unreadable toolbar capture") }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Array(UnsafeBufferPointer(start: buffer.assumingMemoryBound(to: UInt8.self), count: width * height))
    }

    /// On the uniform dark search and favorites backdrops, follow the leading edge of the glass
    /// independently of the view model. A row of finished platters followed by fading glyphs
    /// jumps the entire distance in one frame, even if all the native item identities are stable.
    private func checkRenderedToolbar(in folder: URL, taskCrop: CGRect, glassStrip: CGRect?,
                                      gapCenters: [CGFloat], reduced: Bool) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard let first = files.first else { throw TestRuntime.failure("No toolbar captures") }
        let firstImage = try image(first)
        let template = try brightness(firstImage, in: taskCrop)
        let sorted = template.sorted()
        let light = template.indices.filter { template[$0] >= sorted[sorted.count * 4 / 5] }
        let dark = template.indices.filter { template[$0] <= sorted[sorted.count / 5] }
        func contrast(_ pixels: [UInt8]) -> Double {
            light.reduce(0) { $0 + Double(pixels[$1]) } / Double(light.count)
                - dark.reduce(0) { $0 + Double(pixels[$1]) } / Double(dark.count)
        }
        let reference = contrast(template)
        try require(reference > 15, "Missing visible task icon in initial frame")
        let background = try glassStrip.map { try brightness(firstImage, in: $0) }
        var edges: [Int] = []
        for file in files {
            let frame = try image(file)
            try require(contrast(try brightness(frame, in: taskCrop)) > reference * 0.4,
                        "Task-center glyph moved or disappeared in " + file.lastPathComponent)
            guard let glassStrip, let background else { continue }
            let row = try brightness(frame, in: glassStrip)
            var edge = row.count
            var span = 0
            for x in row.indices {
                span = abs(Int(row[x]) - Int(background[x])) > 10 ? span + 1 : 0
                if span == 5 { edge = x - 4; break }
            }
            edges.append(edge)
        }
        guard let glassStrip else { return }
        let width = Int(glassStrip.width)
        let nearLeft = width / 10
        guard let expanded = edges.firstIndex(where: { $0 < nearLeft }),
              let collapsing = edges.lastIndex(where: { $0 < nearLeft }),
              let end = edges.last, end > width - nearLeft else { throw TestRuntime.failure("Missing expanded or collapsed glass in recording") }
        let settled = try image(files[(expanded + collapsing) / 2])
        try require(gapCenters.count == 3, "Expected four visible search groups")
        for x in gapCenters {
            let gap = CGRect(x: floor(x) - 3, y: floor(taskCrop.midY), width: 7, height: 1)
            let bare = try brightness(firstImage, in: gap)
            let actual = try brightness(settled, in: gap)
            try require(zip(actual, bare).filter { abs(Int($0.0) - Int($0.1)) < 10 }.count >= 3,
                        "Adjacent search glass remained joined at rest near x=\(x)")
        }
        for segment in [edges[..<expanded], edges.suffix(from: collapsing)] {
            let middle = segment.filter { $0 > nearLeft && $0 < width - nearLeft }
            let stages = Set(middle.map { $0 / nearLeft })
            try require(reduced ? stages.isEmpty : stages.count >= 2,
                        "Unexpected visible glass positions during " + (reduced ? "reduced" : "animated") + " motion: " + segment.description)
        }
    }
}
