import AppKit
import GRDB
@testable import NyaEHCore

@MainActor
final class HeroProbe {
    private let runtime: TestRuntime
    private let database: DatabaseQueue
    private let catalog: CatalogStore
    private let localizer: AppLocalizer
    private var checks: [String] = []
    private var actions: [String] = []
    private var hoverFallbacks: [String] = []
    private var input: WindowInput!
    private var captures: URL { runtime.dataRoot.appending(path: "character-hero") }

    init(runtime: TestRuntime, database: DatabaseQueue, catalog: CatalogStore, localizer: AppLocalizer) {
        self.runtime = runtime
        self.database = database
        self.catalog = catalog
        self.localizer = localizer
    }

    func run() async {
        var report: [String: Any] = ["session": runtime.session, "bundleID": runtime.bundleID,
            "input": "in-process AppKit", "capture": "own window"]
        do {
            try FileManager.default.createDirectory(at: captures, withIntermediateDirectories: true)
            let win: NSWindow = try await waitFor("native character verification window") {
                NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.canBecomeKey }
            }
            input = WindowInput(window: win)
            var otherPointerEvents = 0
            let pointerMonitor = input.isolatePointerPath { otherPointerEvents += 1 }
            defer {
                if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
                report["otherWindowPointerEvents"] = otherPointerEvents
            }
            // Ask AppKit on this NSApplication object to materialize its SwiftUI elements,
            // as it does for assistive clients. This is an in-process message to our own host.
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXManualAccessibility"))
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
            win.center()
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try runtime.writeReady()
            try await inspect()
        } catch {
            report["error"] = error.localizedDescription
            if let input {
                report["loadedAtlasPeers"] = catalog.workDetail(tagID: HeroFixture.atlas)?.characters.map(\.id)
                report["loadedHarborPeers"] = catalog.workDetail(tagID: HeroFixture.harbor)?.characters.map(\.id)
                report["visibleControls"] = input.elements(input.window).flatMap { input.strings($0) }.filter { !$0.isEmpty }.prefix(180).map { $0 }
                report["panelControls"] = input.elements(input.window).compactMap { item -> String? in
                    let labels = input.strings(item)
                    guard labels.contains(where: { $0.hasPrefix("character.panel.") || $0.hasPrefix("character.work.") }) else { return nil }
                    return labels.joined(separator: " ") + " " + String(describing: input.frame(item))
                }
                report["trackingRegions"] = input.views(input.window.contentView!).compactMap { view -> String? in
                    let name = String(reflecting: type(of: view))
                    guard name.contains("CharacterPeerHoverArea") || name.hasSuffix(".Region") else { return nil }
                    return name + " bounds \(view.bounds), visible \(view.visibleRect), screen \(input.window.convertToScreen(view.convert(view.bounds, to: nil)))"
                }
                report["scrollViews"] = input.views(input.window.contentView!).compactMap { view -> String? in
                    guard let s = view as? NSScrollView else { return nil }
                    return "\(s === input.mainScroll ? "*" : "")\(s.contentView.bounds), document \(s.documentView?.bounds.size ?? .zero)"
                }
                try? await photo("failure")
            }
        }
        report["checks"] = checks
        report["actions"] = actions
        report["hoverFallbacks"] = hoverFallbacks
        do {
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: captures.appending(path: "result.json"), options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("Unable to record character QA: \(error)\n".utf8))
        }
    }

    private func pause(_ ms: Int = 160) async { try? await Task.sleep(for: .milliseconds(ms)) }

    private func waitFor<T>(_ description: String, _ resolve: () -> T?) async throws -> T {
        for _ in 0..<48 {
            if let result = resolve() { return result }
            await pause(90)
        }
        throw TestRuntime.failure("Missing \(description)")
    }

    private func check(_ value: Bool, _ description: String) throws {
        guard value else { throw TestRuntime.failure(description) }
        checks.append(description)
    }

    private func button(_ key: String, prefix: Bool = false) async throws -> NSObject {
        try await waitFor(key) { input.find(key, prefix: prefix, role: "AXButton") }
    }

    private func activate(_ node: NSObject) async throws {
        if !input.press(node) {
            let rect = input.frame(node)
            guard !rect.isEmpty else { throw TestRuntime.failure("Control has no action or visible frame") }
            input.click(at: input.window.convertPoint(fromScreen: CGPoint(x: rect.midX, y: rect.midY)))
        }
        await pause(260)
    }

    private func photo(_ name: String) async throws {
        try await WindowFrames.photograph(input.window, to: captures.appending(path: name + ".png"))
    }

    private func category() async throws {
        let window = input.window
        let table: NSTableView = try await waitFor("category sidebar") {
            self.input.views(window.contentView!).compactMap { $0 as? NSTableView }.first
        }
        if table.numberOfRows == 4 {
            let frame = table.rect(ofRow: 2)
            input.click(at: table.convert(CGPoint(x: frame.minX + 54, y: frame.midY), to: nil))
            await pause(300)
        }
        guard table.numberOfRows >= 7 else { throw TestRuntime.failure("Category did not expand") }
        table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        let frame = table.rect(ofRow: 3)
        input.click(at: table.convert(CGPoint(x: frame.minX + 54, y: frame.midY), to: nil))
        await pause(450)
    }

    private func back(to destination: String) async throws {
        // A SwiftUI destination publishes its accessibility tree before the slide
        // finishes. The toolbar is still tracking the previous route during that interval.
        await pause(450)
        let node: NSObject = try await waitFor("toolbar Back to " + destination) {
            self.input.elements(self.input.window).filter {
                self.input.strings($0).contains(destination) && self.input.isButton($0)
                    && self.input.frame($0).midY > self.input.window.frame.maxY - 56
            }.max { self.input.frame($0).midY < self.input.frame($1).midY }
        }
        let frame = input.frame(node)
        input.click(at: input.window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)))
        await pause(550)
    }

    private func openCategoryCharacter(_ name: String) async throws {
        try await category()
        let selector: NSObject = try await waitFor("character category selector") {
            self.input.find(self.localizer.string(.tagNamespaceCharacter), role: "AXCheckBox")
        }
        try await activate(selector)
        try await activate(button(name + ",", prefix: true))
        // The destination exposes the compact button before navigation finishes sliding
        // the new panel into the physical hit-test position.
        await pause(450)
    }

    private let atlas = String(HeroFixture.atlas)
    private let harbor = String(HeroFixture.harbor)

    private func node(_ section: String, _ suffix: String) -> NSObject? {
        input.find("character.panel.\(section).\(suffix)", role: "AXButton")
    }

    private func panelButton(_ section: String, _ suffix: String) async throws -> NSObject {
        try await button("character.panel.\(section).\(suffix)")
    }

    private func portrait(_ section: String) async throws -> CGRect {
        input.frame(try await panelButton(section, "portrait"))
    }

    private func plate(_ work: String) async throws -> CGRect {
        input.frame(try await button("character.work." + work))
    }

    private func click(_ node: NSObject) {
        let r = input.frame(node)
        actions.append("Click " + input.strings(node).joined(separator: " ") + " " + String(describing: r))
        let point = CGPoint(x: r.midX, y: r.midY)
        input.click(at: input.window.convertPoint(fromScreen: point))
    }

    private func hoverStack(_ section: String, expect id: Int64) async throws {
        if node(section, "peer.\(id)") != nil { return }
        var rect = input.frame(try await panelButton(section, "peers"))
        var unchanged = 0
        for _ in 0..<12 {
            await pause(50)
            if node(section, "peer.\(id)") != nil { return }
            guard let stack = node(section, "peers") else { continue }
            let next = input.frame(stack)
            unchanged = abs(next.minX - rect.minX) + abs(next.minY - rect.minY) + abs(next.width - rect.width) < 0.5 ? unchanged + 1 : 0
            rect = next
            if unchanged >= 3 { break }
        }
        // Cross the exposed rear portrait from outside the entire list. Its folded
        // accessibility frame also covers the front portrait and its name.
        let origin = CGPoint(x: rect.minX - 12, y: rect.minY - 16)
        let point = CGPoint(x: rect.minX + min(rect.width * 0.77, rect.height * 0.93), y: rect.midY)
        recordHoverRegions(at: point, event: "Entering")
        for step in 0...5 {
            let progress = CGFloat(step) / 5
            input.movePointer(to: CGPoint(x: origin.x + (point.x - origin.x) * progress,
                                          y: origin.y + (point.y - origin.y) * progress))
            await pause(20)
        }
        // The native accessibility tree can publish a new scroll view after its first
        // rendered frame. Require the button to remain present past the entire close delay.
        var stableSince: ContinuousClock.Instant?
        for _ in 0..<24 {
            if node(section, "peer.\(id)") != nil {
                if let start = stableSince, start.duration(to: .now) >= .milliseconds(480) { break }
                if stableSince == nil { stableSince = .now }
            } else { stableSince = nil }
            await pause(70)
        }
        if stableSince.map({ $0.duration(to: .now) >= .milliseconds(480) }) != true {
            // Continue testing independent actions and report hover as a separate failure.
            hoverFallbacks.append(section)
            actions.append("Pointer did not reveal \(section), activeApp=\(NSApp.isActive), keyWindow=\(input.window.isKeyWindow), registered=\(input.window.contentView?.trackingAreas.count ?? 0)")
            try await activate(panelButton(section, "peers"))
            _ = try await panelButton(section, "peer.\(id)")
        }
        actions.append("Hover " + section + " at " + String(describing: point))
    }

    private func select(_ id: Int64, in section: String) async throws {
        try await hoverStack(section, expect: id)
        // Keyboard navigation can leave the list open with the window-local pointer
        // still over the plaque. Move onto the actual button before the mouse-down.
        let target = input.frame(try await panelButton(section, "peer.\(id)"))
        input.movePointer(to: CGPoint(x: target.midX, y: target.midY))
        await pause(220)
        let button: NSObject = try await waitFor("clickable peer \(id) in section \(section)") {
            guard let candidate = node(section, "peer.\(id)") else { return nil }
            let bounds = input.frame(candidate)
            let point = CGPoint(x: bounds.midX, y: bounds.midY)
            guard let hit = input.window.contentView?.accessibilityHitTest(point) as? NSObject,
                  input.strings(hit).contains("character.panel.\(section).peer.\(id)") else { return nil }
            return candidate
        }
        click(button)
    }

    private func leaveStack(_ section: String, to point: CGPoint) async throws {
        recordHoverRegions(at: point, event: "Exiting")
        input.movePointer(to: point)
        await pause(480)
        if node(section, "peers") == nil && !hoverFallbacks.isEmpty {
            // A list explicitly opened with the keyboard keeps focus after the mouse leaves.
            // Escape outside a focused list is the application's Back shortcut.
            input.key(53, characters: "\u{1b}")
        }
        _ = try await panelButton(section, "peers")
    }

    private func recordHoverRegions(at point: CGPoint, event: String) {
        for view in input.views(input.window.contentView!) {
            guard String(reflecting: type(of: view)).contains("CharacterPeerHoverArea") else { continue }
            let local = view.convert(input.window.convertPoint(fromScreen: point), from: nil)
            actions.append("\(event) point \(point), region \(input.window.convertToScreen(view.convert(view.bounds, to: nil))), local \(view.bounds.contains(local)), visible \(view.visibleRect.contains(local))")
        }
    }

    private func waitCurrent(_ name: String, in section: String) async throws {
        _ = try await waitFor("current portrait of " + name) {
            input.find("character.panel.\(section).title").flatMap {
                input.strings($0).contains(name) ? true : nil
            }
        }
        await pause(350)
    }

    private func inspect() async throws {
        try await category()
        try await activate(button(HeroFixture.atlasName + ",", prefix: true))
        try await activate(button(localizer.string(.workDetailOpenCharacter)))
        let compact = try await portrait(atlas)
        let nameplate = try await plate(atlas)
        try check(compact.midX > nameplate.maxX && compact.intersects(
            CGRect(x: compact.minX, y: nameplate.minY, width: compact.width, height: nameplate.height)),
            "First current avatar sits beside the work plaque")
        try check(node(atlas, "search") == nil && node(atlas, "peer.102") == nil,
                  "Compact panel has no search and the peer list starts folded")
        var showsArt = false
        for _ in 0..<30 {
            showsArt = try await WindowFrames.showsFixturePortrait(input.window, portrait: compact)
            if showsArt { break }
            await pause(90)
        }
        try check(showsArt, "Compact avatar displays the loaded head-and-shoulders artwork")
        try await photo("compact")

        let scroll: NSScrollView = try await waitFor("native topic scroll") { input.mainScroll }
        let motion = try WindowFrames(folder: captures.appending(path: "scroll-frames"))
        try await motion.start(input.window)
        for _ in 0..<25 {
            input.scroll(scroll, vertical: 18)
            await pause(60)
            if try await portrait(atlas).height > compact.height + 85 { break }
        }
        let opening = try await portrait(atlas)
        try check(opening.height > compact.height + 35 && node(atlas, "search") == nil,
                  "Upward scrolling opens the first portrait part way")
        for _ in 0..<4 { input.scroll(scroll, vertical: -12); await pause(65) }
        let reversed = try await portrait(atlas)
        try check(reversed.height < opening.height - 3, "Reversing scroll shrinks the same portrait")
        for _ in 0..<4 { input.scroll(scroll, vertical: 12); await pause(65) }
        try await motion.stop()
        try await photo("intermediate")

        try await hoverStack(atlas, expect: HeroFixture.b)
        try await failuresAndRetry()
        let plaque = try await plate(atlas)
        try await leaveStack(atlas, to: CGPoint(x: plaque.minX, y: plaque.minY - 12))
        let swap = try WindowFrames(folder: captures.appending(path: "swap-frames"))
        try await swap.start(input.window)
        try await hoverStack(atlas, expect: HeroFixture.b)
        try await waitCurrent(HeroFixture.longName, in: atlas)
        try check(node(atlas, "peer.102") != nil, "Half-open peer list remains available for selection")
        try await photo("intermediate-peers")
        let old = try await portrait(atlas)
        let oldPlate = try await plate(atlas)
        click(try await panelButton(atlas, "peer.102"))
        try await waitCurrent("凛", in: atlas)
        let arrived = try await portrait(atlas)
        let newPlate = try await plate(atlas)
        try check(abs(arrived.height - old.height) < 3 && abs(oldPlate.midY - newPlate.midY) < 4,
                  "Half-open switch keeps introduction progress and work plaque position")
        try await swap.stop()

        click(try await button("rune 15", prefix: true))
        _ = try await button(localizer.string(.fetchMetadata))
        try await back(to: "凛")
        try await waitCurrent("凛", in: atlas)
        let restored = try await portrait(atlas)
        try check(abs(restored.height - arrived.height) < 3 && node(atlas, "search") == nil,
                  "Returning from a book restores the partially expanded work panel")
        let resumedScroll: NSScrollView = try await waitFor("restored topic scroll") { input.mainScroll }
        for _ in 0..<40 where node(atlas, "search") == nil {
            input.scroll(resumedScroll, vertical: 30)
            await pause(70)
        }
        _ = try await panelButton(atlas, "search")
        let full = try await portrait(atlas)
        let below = try await plate(atlas)
        try await leaveStack(atlas, to: CGPoint(x: below.minX, y: below.minY - 8))
        let dock = input.frame(try await panelButton(atlas, "peers"))
        try check(full.height > compact.height * 2 && full.contains(dock) && dock.midY < full.midY && dock.midX < full.midX,
                  "At full expansion the peer stack overlays the lower-left of the large portrait")
        try await photo("expanded")
        try await select(HeroFixture.a, in: atlas)
        try await waitCurrent(HeroFixture.longName, in: atlas)
        let stillFull = try await portrait(atlas)
        try check(abs(stillFull.height - full.height) < 3 && node(atlas, "search") != nil,
                  "Switching a fully expanded introduction keeps the glass frame")
        click(try await panelButton(atlas, "portrait"))
        await pause(600)
        let closed = try await portrait(atlas)
        try check(abs(closed.height - compact.height) < 2 && node(atlas, "search") == nil, "Large portrait click collapses the card")
        try await navigationAndKeyboard()
        try await secondPanel()
        try await smallLibraries()
        try check(hoverFallbacks.isEmpty, "Window-local pointer opens the list and keeps it open without a keyboard fallback")
    }

    private func failuresAndRetry() async throws {
        func waitForRetry() async throws {
            for _ in 0..<32 {
                if let peer = node(atlas, "peer.102"), input.strings(peer).joined().contains(localizer.string(.characterTopicRetry)) {
                    try await waitCurrent(HeroFixture.longName, in: atlas)
                    return
                }
                if node(atlas, "peer.102") == nil, node(atlas, "peers") != nil {
                    try await hoverStack(atlas, expect: HeroFixture.b)
                }
                await pause(100)
            }
            throw TestRuntime.failure("Missing retry badge on the peer avatar")
        }
        try await database.write { db in try db.execute(sql: "ALTER TABLE book_work_character_links RENAME TO qa_held_links") }
        do {
            click(try await panelButton(atlas, "peer.102"))
            try await waitForRetry()
        } catch {
            try await database.write { db in try db.execute(sql: "ALTER TABLE qa_held_links RENAME TO book_work_character_links") }
            throw error
        }
        try await database.write { db in try db.execute(sql: "ALTER TABLE qa_held_links RENAME TO book_work_character_links") }
        let file = runtime.dataRoot.appending(path: "TagAssets/CharacterHero/rune.png")
        let held = file.appendingPathExtension("held")
        try FileManager.default.moveItem(at: file, to: held)
        do {
            try await hoverStack(atlas, expect: HeroFixture.b)
            click(try await panelButton(atlas, "peer.102"))
            try await waitForRetry()
        } catch {
            try FileManager.default.moveItem(at: held, to: file)
            throw error
        }
        try FileManager.default.moveItem(at: held, to: file)
        checks.append("Failed data and artwork reads keep the previous character and offer retry")
    }

    private func navigationAndKeyboard() async throws {
        try await hoverStack(atlas, expect: HeroFixture.b)
        let first = try await panelButton(atlas, "peer.102")
        let latest = try await panelButton(atlas, "peer.103")
        try check(input.press(first) && input.press(latest), "Rapid selection dispatches two distinct requests")
        try await waitCurrent("空", in: atlas)
        try await photo("no-art")
        let book = try await button("sora ", prefix: true)
        click(book)
        _ = try await button(localizer.string(.fetchMetadata))
        try await back(to: "空")
        try await waitCurrent("空", in: atlas)
        try await back(to: HeroFixture.atlasName)
        let source = try await button(localizer.string(.workDetailOpenCharacter))
        try check(input.strings(source).contains("空"), "Book and source work restore the last successful character")
        try await activate(source)
        try await waitCurrent("空", in: atlas)
        try await select(HeroFixture.a, in: atlas)
        try await waitCurrent(HeroFixture.longName, in: atlas)
        let workRect = try await plate(atlas)
        try await leaveStack(atlas, to: CGPoint(x: workRect.minX, y: workRect.minY - 8))
        try await activate(panelButton(atlas, "peers"))
        if node(atlas, "peer.102") == nil {
            input.key(49, characters: " ")
        }
        _ = try await panelButton(atlas, "peer.102")
        let peers = [HeroFixture.b, HeroFixture.c].compactMap { id in node(atlas, "peer.\(id)").map { (id, input.frame($0).midX) } }.sorted { $0.1 < $1.1 }
        guard let position = peers.firstIndex(where: { $0.0 == HeroFixture.b }) else { throw TestRuntime.failure("Missing keyboard target") }
        for _ in 0..<4 { input.key(123, characters: "\u{f702}") }
        for _ in 0..<position { input.key(124, characters: "\u{f703}") }
        input.key(36, characters: "\r")
        try await waitCurrent("凛", in: atlas)
        checks.append("Arrow keys and Return select the focused peer")
        try await select(HeroFixture.a, in: atlas)
        try await waitCurrent(HeroFixture.longName, in: atlas)
    }

    private func secondPanel() async throws {
        input.window.setContentSize(CGSize(width: 740, height: 670))
        await pause(550)
        try await photo("narrow")
        let scroll: NSScrollView = try await waitFor("narrow topic scroll") { input.mainScroll }
        for _ in 0..<35 {
            if let current = node(harbor, "portrait"), input.frame(current).midY > input.window.frame.minY + 70,
               input.frame(current).midY < input.window.frame.maxY - 80 { break }
            input.scroll(scroll, vertical: -85)
            await pause(65)
        }
        let origin = try await portrait(harbor)
        try check(input.window.frame.insetBy(dx: 0, dy: 45).contains(CGPoint(x: origin.midX, y: origin.midY)),
                  "Second work is reached by ordinary shelf scrolling")
        let recording = try WindowFrames(folder: captures.appending(path: "second-work-frames"))
        try await recording.start(input.window)
        click(try await panelButton(harbor, "portrait"))
        _ = try await panelButton(harbor, "search")
        await pause(500)
        try check(node(atlas, "search") == nil, "Second work opens its own introduction")
        let openPlate = try await plate(harbor)
        try check(openPlate.minY >= input.window.frame.minY && openPlate.maxY <= input.window.frame.maxY,
                  "The entire second work plaque remains visible below the expanded introduction")
        try await photo("second-work")
        click(try await panelButton(harbor, "portrait"))
        await pause(650)
        let restored = try await portrait(harbor)
        try check(abs(origin.midY - restored.midY) <= 4 && abs(origin.height - restored.height) <= 2,
                  "Closing the second panel restores its compact position")
        try await recording.stop()
        click(try await panelButton(harbor, "portrait"))
        _ = try await panelButton(harbor, "search")
        await pause(350)
        let beforeSwitch = try await portrait(harbor)
        try await select(HeroFixture.b, in: harbor)
        try await waitCurrent("凛", in: harbor)
        let switched = try await portrait(harbor)
        try check(node(harbor, "search") != nil && abs(switched.height - beforeSwitch.height) <= 3,
                  "Switch from the second work retains its own expanded introduction")
        try await activate(panelButton(harbor, "search"))
        _ = try await waitFor("independent search destination") { input.window.title.hasSuffix(localizer.string(.advancedSearch)) ? true : nil }
        checks.append("Expanded introduction opens the independent character search")
    }

    private func smallLibraries() async throws {
        for (name, section) in [("秋", "203"), ("旅人", "unmatched")] {
            try await openCategoryCharacter(name)
            let avatar = try await panelButton(section, "portrait")
            try check(node(section, "peers") == nil, "Only the current avatar is available for " + name)
            click(avatar)
            _ = try await panelButton(section, "search")
            if section == "unmatched" {
                try await photo("no-art-expanded")
                // Keep the still-open character route and remove the only fixture claim.
                try await database.write { db in try db.execute(sql: "DELETE FROM book_tags WHERE tag_id = 105") }
                catalog.reloadCharacterDetail(tagID: 105, isTagTranslationEnabled: true, forceReload: true)
                let empty = try await panelButton("empty", "portrait")
                try check(node("empty", "peers") == nil, "Empty library character retains its own avatar")
                if node("empty", "search") == nil { click(empty) }
                _ = try await panelButton("empty", "search")
                try await photo("empty")
            }
            try await back(to: localizer.string(.tagNamespaceParody))
        }
    }
}
