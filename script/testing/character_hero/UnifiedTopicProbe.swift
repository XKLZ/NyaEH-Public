import AppKit
import GRDB
@testable import NyaEHCore

/// The Debug core posts synchronously on the main actor. Keep the observer local to
/// the book round trip, so the subsequent return to the category cannot affect its count.
@MainActor
private final class BookBackRouteTrace: NSObject {
    private(set) var latestStack: [String] = []
    private(set) var events: [[String: Any]] = []

    @objc func observe(_ notification: Notification) {
        guard let event = notification.userInfo?["event"] as? String,
              let stack = notification.userInfo?["stack"] as? [String] else { return }
        latestStack = stack
        events.append(["event": event, "stack": stack])
    }
}

/// Drives the development entries through the real ContentView in an isolated QA process.
@MainActor
final class UnifiedTopicProbe {
    private let runtime: TestRuntime
    private let database: DatabaseQueue
    private let catalog: CatalogStore
    private let localizer: AppLocalizer
    private let probe: String
    private var input: WindowInput!
    private var checks: [String] = []
    private var errors: [String] = []
    private var actions: [String] = []
    private var bookBackDiagnostic: [String: Any]?

    init(runtime: TestRuntime, database: DatabaseQueue, catalog: CatalogStore, localizer: AppLocalizer, probe: String) {
        self.runtime = runtime
        self.database = database
        self.catalog = catalog
        self.localizer = localizer
        self.probe = probe
    }

    private var captures: URL {
        runtime.dataRoot.appending(path: probe)
    }
    private func pause(_ ms: Int = 300) async {
        try? await Task.sleep(for: .milliseconds(ms))
    }

    private func wait<T>(_ name: String, _ sample: () -> T?) async throws -> T {
        for _ in 0..<56 {
            if let value = sample() { return value }
            await pause(85)
        }
        throw TestRuntime.failure("Missing " + name)
    }

    private func expect(_ condition: Bool, _ name: String) throws {
        guard condition else { throw TestRuntime.failure(name) }
        checks.append(name)
    }

    private func measure(_ condition: Bool, _ name: String, _ geometry: String) {
        actions.append(name + ": " + geometry)
        if condition { checks.append(name) } else { errors.append(name + ": " + geometry) }
    }

    func run() async {
        do {
            try FileManager.default.createDirectory(at: captures, withIntermediateDirectories: true)
            let window = try await wait("own QA window") {
                NSApp.windows.first { $0.isVisible && $0.canBecomeKey && $0.contentView != nil }
            }
            input = WindowInput(window: window)
            let monitor = input.isolatePointerPath {}
            defer { if let monitor { NSEvent.removeMonitor(monitor) } }
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXManualAccessibility"))
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try runtime.writeReady()
            if probe == "creator-topics" {
                try await creatorTopics()
            } else if probe == "topic-creators" {
                try await creatorSubpages()
            } else if probe == "topic-scroll" {
                await scenario("scroll-sample") { try await self.scrollComparison() }
            } else {
                await scenario("formal-character") { try await self.formalCharacter() }
                await scenario("single-character") { try await self.singleCharacter() }
                if probe == "unified-topic" {
                    await scenario("formal-work") { try await self.formalWork() }
                    await debugScenarios()
                }
            }
        } catch {
            errors.append(error.localizedDescription)
            if input != nil { try? await photo("failure") }
        }
        writeReport()
    }

    private func debugScenarios() async {
        await scenario("hero") {
            try await self.open("work", id: HeroFixture.atlas)
            try await self.endpoints()
        }
        await scenario("content") {
            try await self.open("work", id: HeroFixture.atlas)
            try await self.content()
        }
        await scenario("glass-and-navigation") {
            try await self.open("work", id: HeroFixture.atlas)
            try await self.glassAndNavigation()
        }
        await scenario("expanded-peers") {
            try await self.open("work", id: HeroFixture.atlas)
            try await self.switchTab("character")
            try await self.expandedPeers()
        }
        await scenario("last-cover") {
            try await self.open("work", id: HeroFixture.atlas)
            try await self.lastCover()
        }
        await scenario("assignment-search") {
            try await self.open("work", id: HeroFixture.atlas)
            try await self.actions()
        }
        await scenario("direct-character") { try await self.characterEntry() }
        await scenario("rapid-selection") { try await self.rapidSelection() }
        await scenario("rail-wheel") { try await self.railWheel() }
    }

    private func writeReport() {
        var report: [String: Any] = ["session": runtime.session, "input": "in-process AppKit",
            "capture": "own window", "checks": checks, "actions": actions, "physicalGestures": "not tested"]
        report["bookBackDiagnostic"] = bookBackDiagnostic
        if !errors.isEmpty {
            report["error"] = errors.joined(separator: "\n")
            if input != nil {
                report["controls"] = windows.flatMap { driver in
                    driver.elements(driver.window).flatMap { driver.strings($0) }
                }
                // A modal sheet can defer the ordinary termination request from the
                // session owner. Capture diagnostics first, then dismiss only our own sheets.
                for driver in windows where driver.window.sheetParent != nil {
                    driver.window.sheetParent?.endSheet(driver.window, returnCode: .cancel)
                }
            }
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: captures.appending(path: "result.json"), options: .atomic)
        } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)) }
    }

    // Sheets below are descendants of this single verified host window.
    private var windows: [WindowInput] {
        var result = [input!]
        while let sheet = result.last?.window.attachedSheet { result.append(WindowInput(window: sheet)) }
        return Array(result.reversed())
    }

    private func find(_ key: String, prefix: Bool = false, role: String? = nil) -> (WindowInput, NSObject)? {
        for driver in windows {
            if let node = driver.find(key, prefix: prefix, role: role) { return (driver, node) }
        }
        return nil
    }

    private func control(_ key: String, prefix: Bool = false, role: String? = nil) async throws -> (WindowInput, NSObject) {
        try await wait(key) { self.find(key, prefix: prefix, role: role) }
    }

    private func activate(_ key: String, prefix: Bool = false, role: String? = nil) async throws {
        let (driver, node) = try await control(key, prefix: prefix, role: role)
        trace("Activate " + key)
        actions.append("Activate " + key + " " + String(describing: driver.frame(node)))
        if !driver.press(node) {
            let frame = driver.frame(node)
            guard !frame.isEmpty else { throw TestRuntime.failure("Empty frame: " + key) }
            driver.click(at: driver.window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY)))
        }
        await pause(440)
    }

    private func rect(_ key: String) async throws -> CGRect {
        let (driver, node) = try await control(key)
        return driver.frame(node)
    }

    private func closedNavigationFrame() async throws -> CGRect {
        try await wait("fully collapsed navigation hit target") {
            guard self.find("unified.nav.character") == nil, self.find("unified.nav.overview") == nil,
                  let (owner, button) = self.find("unified.nav") else { return nil as CGRect? }
            let box = owner.frame(button)
            return abs(box.width - 38) < 0.15 && abs(box.height - 38) < 0.15 ? box : nil
        }
    }

    private func clickClosedNavigation() async throws {
        let frame = try await closedNavigationFrame()
        trace("Click folded navigation at \(frame)")
        input.click(at: input.window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY)))
        _ = try await control("unified.nav.character")
        await pause(350)
    }

    private func readingGeometry(_ phase: String) async throws -> (CGRect, CGRect) {
        await pause(460)
        let nav = try await rect("unified.nav"), logo = try await rect("unified.hero.identity")
        let scroll = input.mainScroll
        actions.append("\(phase): nav=\(nav), identity=\(logo), window=\(input.window.frame), " +
            "clip=\(scroll?.contentView.bounds ?? .zero), insets=\(scroll?.contentInsets ?? .init()), " +
            "document=\(scroll?.documentView?.bounds ?? .zero)")
        return (nav, logo)
    }

    private func photo(_ name: String) async throws {
        try await WindowFrames.photograph(input.window, to: captures.appending(path: name + ".png"))
    }

    private func scenario(_ name: String, _ exercise: () async throws -> Void) async {
        trace("Scenario " + name)
        do { try await exercise() }
        catch {
            trace(name + " failed: " + error.localizedDescription)
            errors.append(name + ": " + error.localizedDescription)
            try? await photo("failure-" + name)
            for driver in windows where driver.window.sheetParent != nil {
                driver.window.sheetParent?.endSheet(driver.window, returnCode: .cancel)
            }
        }
    }

    private func trace(_ message: String) {
        FileHandle.standardError.write(Data(("[unified-topic] " + message + "\n").utf8))
    }

    private func sidebarTable() async throws -> NSTableView {
        guard let root = input.window.contentView else { throw TestRuntime.failure("No content view") }
        let window = input.window
        return try await wait("sidebar") {
            self.input.views(root).compactMap { $0 as? NSTableView }.first { table in
                let frame = window.convertToScreen(table.convert(table.visibleRect, to: nil))
                return !frame.isEmpty && frame.width < 400 && frame.minX < window.frame.minX + 25 && table.numberOfRows >= 4
            }
        }
    }

    private func clickSidebar(_ table: NSTableView, row: Int) async {
        let r = table.rect(ofRow: row)
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        input.click(at: table.convert(.init(x: r.minX + 55, y: r.midY), to: nil))
        await pause(400)
    }

    private func development() async throws {
        let table = try await sidebarTable()
        await clickSidebar(table, row: table.numberOfRows - 1)
    }

    private func category(_ tab: TagCategoryTab, open name: String) async throws {
        let table = try await sidebarTable()
        if table.numberOfRows < 7 {
            let row = table.rect(ofRow: 2)
            input.click(at: table.convert(.init(x: row.minX + 55, y: row.midY), to: nil))
            _ = try await wait("expanded native category sidebar") { table.numberOfRows >= 7 ? true : nil }
        }
        let row = tab == .artist || tab == .group ? 4 : 3
        if table.selectedRow == row { await clickSidebar(table, row: 0) }
        await clickSidebar(table, row: row)
        try await activate("category-page-" + tab.rawValue)
        try await activate(name + ",", prefix: true, role: "AXButton")
        _ = try await control("unified.hero.identity")
        _ = try await control("topic-layout-", prefix: true)
        await pause(380)
        checks.append("Opened formal " + tab.namespace + " topic " + name + " through its category card")
    }

    private func backToCategory(_ tab: TagCategoryTab) async throws {
        try await activate("unified.back")
        _ = try await control("category-page-" + tab.rawValue)
        try expect(find("unified.nav") == nil && find("topic-layout-", prefix: true) == nil,
                   "Formal topic returns to the source " + tab.namespace + " category")
    }

    private func open(_ kind: String, id: Int64) async throws {
        try await development()
        if find("unified.back") != nil { try await activate("unified.back") }
        try await activate("unified.entry." + kind)
        let names = [HeroFixture.atlas: "atlas", HeroFixture.crew: "crew", HeroFixture.a: "marin", 105: "guest"]
        guard let name = names[id] else { throw TestRuntime.failure("Missing fixture search name") }
        let (driver, search) = try await control("unified.chooser.search")
        let box = driver.frame(search)
        driver.click(at: driver.window.convertPoint(fromScreen: .init(x: box.midX, y: box.midY)))
        let editor = try await wait("picker field editor") { driver.window.firstResponder as? NSTextView }
        editor.insertText(name, replacementRange: editor.selectedRange())
        await pause(200)
        driver.key(36, characters: "\r")
        _ = try await control("unified.nav")
        await pause(650)
        checks.append("Opened from " + kind + " through Debug and its library picker")
    }

    private func switchTab(_ key: String) async throws {
        let option = "unified.nav." + key
        if find(option) == nil { try await activate("unified.nav") }
        try await activate(option)
        _ = try await control("unified.nav")
        await pause(420)
    }

    /// A warmed, folded peer stack on a long, colorful character shelf. The same
    /// wheel envelopes and fixed window position drive the reference and changed builds.
    private func scrollComparison() async throws {
        try await category(.parody, open: HeroFixture.atlasName)
        try await switchTab("character")
        let scroll = try await wait("scroll sampling viewport") { self.input.mainScroll }
        let window = input.window
        let point = CGPoint(x: window.frame.minX + window.frame.width * 0.70,
                            y: window.frame.minY + window.frame.height * 0.43)
        input.movePointer(to: point)
        let top = scroll.contentView.bounds.minY + scroll.contentInsets.top
        func depth() -> CGFloat { scroll.contentView.bounds.minY + scroll.contentInsets.top }
        func move(to target: CGFloat) async throws {
            for _ in 0..<3 where abs(depth() - target) > 1 {
                try input.wheel(at: point, vertical: Int32((depth() - target).rounded()))
                await pause(140)
            }
            try expect(abs(depth() - target) <= 1, "Native wheel reaches \(target) pt")
        }
        try expect(top > 130 && find("unified.peer." + String(HeroFixture.b)) == nil,
                   "Sampling starts at the compact endpoint with the peer list folded")
        let checkSettlement = Bundle.main.object(forInfoDictionaryKey: "NyaEHCheckScrollSettlement") as? Bool == true
        var frames: [[String: Any]] = []
        for (name, target) in [("compact", top), ("compact-plus-20", top + 20),
                               ("compact-plus-48", top + 48), ("compact-minus-20", top - 20),
                               ("half", top / 2), ("expanded-plus-48", CGFloat(48)),
                               ("expanded-plus-20", CGFloat(20)), ("expanded", CGFloat.zero)] {
            let delta = Int32((depth() - target).rounded())
            if delta != 0 { try input.wheel(at: point, vertical: delta) }
            let atDispatch = depth()
            await pause(30)
            let immediate = abs(atDispatch - target) <= 1 ? atDispatch : depth()
            await pause(450)
            let logo = try await rect("unified.hero.identity")
            let portrait = try await rect("unified.hero.portrait")
            frames.append(["name": name, "requestedDepth": target, "initialDepth": immediate,
                           "depth": depth(), "logo": NSStringFromRect(logo),
                           "portrait": NSStringFromRect(portrait)])
            measure(abs(immediate - target) <= 1, "The single wheel reaches " + name,
                    "target=\(target), initial=\(immediate)")
            if checkSettlement {
                let expected = abs(top - target) <= 32 ? top : (target <= 32 ? 0 : target)
                measure(abs(depth() - expected) <= 1, "The native Hero settles correctly at " + name,
                        "target=\(target), expected=\(expected), final=\(depth())")
            }
            try await photo(name)
        }
        let sampler = ScrollFrameSample()
        try await sampler.start(window)
        var runs: [[String: Any]] = []
        do {
            for pass in 0...5 {
                try await move(to: top)
                await pause(360)
                let beginDepth = depth()
                let cpu = try ScrollFrameSample.mainCPUSeconds()
                let clock = ContinuousClock(), start = clock.now
                let beginTime = ScrollFrameSample.hostTime()
                for tick in 0..<72 {
                    try await clock.sleep(until: start.advanced(by: .nanoseconds(Int64(tick) * 16_666_667)), tolerance: .zero)
                    try input.wheel(at: point, vertical: -12)
                }
                try await clock.sleep(until: start.advanced(by: .milliseconds(1200)), tolerance: .zero)
                let endTime = ScrollFrameSample.hostTime(), cpuMS = (try ScrollFrameSample.mainCPUSeconds() - cpu) * 1000
                await pause(90) // Let the final presentation's sample buffer reach the serial capture queue.
                let endDepth = depth()
                try expect(abs(endDepth - beginDepth - 864) <= 2, "Sample \(pass) traverses the same 864 pt")
                if pass == 0 { continue }
                let interval = sampler.milliseconds(between: beginTime, and: endTime)
                try expect(interval.count > 15, "Sample \(pass) captures changed frames from the QA window")
                let sorted = interval.sorted()
                runs.append(["run": pass, "y0": beginDepth, "y1": endDepth, "mainCPUMs": cpuMS,
                             "wallMs": (endTime - beginTime) * 1000, "frameIntervalsMs": interval,
                             "p95Ms": sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1],
                             "maxMs": sorted.last!, "over33ms": sorted.filter { $0 > 33.3334 }.count])
            }
        } catch {
            try? await sampler.stop()
            throw error
        }
        try await sampler.stop()
        let report: [String: Any] = ["window": NSStringFromRect(window.frame), "screenHz": window.screen?.maximumFramesPerSecond ?? 0,
            "frames": frames, "runs": runs, "durationMs": 1200, "inputHz": 60, "wheelEvents": 72,
            "metrics": "Window-only ScreenCaptureKit complete-frame PTS. Main Mach thread user+system CPU, including input delivery. One warmup excluded."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: captures.appending(path: "scroll-metrics.json"), options: .atomic)
    }

    private func creatorTopics() async throws {
        let routes = BookBackRouteTrace()
        NotificationCenter.default.addObserver(routes, selector: #selector(BookBackRouteTrace.observe(_:)),
                                               name: .init("NyaEHQA.topicNavigation"), object: nil)
        defer {
            bookBackDiagnostic = ["events": routes.events]
            NotificationCenter.default.removeObserver(routes)
        }
        func groupID(_ name: String) async throws -> String {
            let id = try await database.read { db in
                try Int64.fetchOne(db, sql: "SELECT id FROM tags WHERE raw_value = ?", arguments: ["group:" + name])
            }
            guard let id else { throw TestRuntime.failure(name) }
            return String(id)
        }
        func followLink(_ id: String, to name: String) async throws {
            let frame = try await rect(id)
            input.click(at: input.window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY)))
            try await expectCreatorSubject(name)
            await pause(440)
        }
        func checkHome(_ label: String) async throws {
            try await clickClosedNavigation()
            let (owner, home) = try await control("unified.nav.overview")
            try expect(owner.strings(home).contains(label) && find("unified.nav.work") != nil
                       && find("unified.nav.character") != nil && find("unified.nav.artist") == nil
                       && find("unified.nav.group") == nil, label + " has only its home, work and character items")
            input.key(53, characters: "\u{1b}")
            _ = try await closedNavigationFrame()
        }
        func chooseCharacter(_ id: Int64, title: String) async throws {
            let (owner, current) = try await control("unified.hero.portrait")
            if !owner.strings(current).contains(title) {
                try await activate("unified.peers")
                try await activate("unified.peer." + String(id))
            }
        }

        try await verifyLongWorkList()

        let birch = "Birch · 白桦"
        let artistCard = "unified.artist.521"
        let signed = try creatorFixtureCover("rune 15"), outside = try creatorFixtureCover("marin 14"), unsigned = try creatorFixtureCover("Atlas 21")
        let longGroupID = try await groupID(HeroFixture.longGroupName)
        let longGroup = "unified.group." + longGroupID
        let birchLink = "creator.link.artist.521"
        let longLink = "creator.link.group." + longGroupID
        try await category(.parody, open: HeroFixture.atlasName)
        try await selectLayout(.cover)
        try await switchTab("artist")
        try await activate(artistCard)
        try await creatorMenu(artistCard, kind: "作者", searchable: true, chooseTopic: true)
        _ = try await control("marin 14, 2 页", prefix: true)
        try await selectLayout(.cover)
        _ = try await control(outside)
        _ = try await control(signed)
        try expect(find(unsigned) == nil, "Author overview contains signed books across works and excludes group-only books")
        try await expectCreatorSubject(birch)
        try await checkHome("作者")
        _ = try await control(longLink)
        try await chooseProfilePage("work")
        try expect(find("creator.links") == nil, "The counterpart row is limited to the home page")
        let originalSize = input.window.frame
        input.window.setContentSize(.init(width: 805, height: 640))
        await pause(380)
        let startsAtAtlas = find(signed) != nil
        let firstID = startsAtAtlas ? HeroFixture.atlas : HeroFixture.harbor
        let workFrame = try await rect("creator.work.open." + String(firstID))
        let navFrame = try await rect("unified.nav")
        try expect(abs(workFrame.height - 76) < 1 && !navFrame.intersects(workFrame),
                   "Work plaque matches compact Hero height and clears navigation in a narrow window")
        let other = startsAtAtlas ? outside : signed
        let center = CGPoint(x: workFrame.midX, y: workFrame.midY)
        try input.wheel(at: center, horizontal: -Int32(ceil(workFrame.width)))
        _ = try await control(other)
        try expect(find(startsAtAtlas ? signed : outside) == nil, "A horizontal wheel gesture selects the next work in place")
        try await activate("creator.work.previous")
        _ = try await control(startsAtAtlas ? signed : outside)
        input.click(at: input.window.convertPoint(fromScreen: center))
        _ = try await control("creator.work.list")
        let firstOption = "creator.work.option." + String(firstID)
        await pause(320)
        let firstRow = try await rect(firstOption)
        actions.append("First work row: " + NSStringFromRect(firstRow) + ", folded " + NSStringFromRect(workFrame))
        try expect(abs(firstRow.midY - center.y) < 2 && abs(firstRow.width - workFrame.width) < 2,
                   "Expanding the work column keeps the selected card at the plaque")
        try await activate(firstOption)
        _ = try await control(startsAtAtlas ? signed : outside)
        input.key(124, characters: "\u{f703}")
        _ = try await control(other)
        checks.append("Arrow buttons and the focused Right key change the displayed work and shelf")
        if startsAtAtlas { try await activate("creator.work.previous") }
        _ = try await control(signed)
        try await photo("creator-work-logo")
        try await activate("unified.hero.identity")
        _ = try await control("unified.search")
        let expandedWork = try await rect("creator.work.open." + String(HeroFixture.atlas))
        try expect(abs(workFrame.width - expandedWork.width) < 1 && abs(workFrame.height - expandedWork.height) < 1,
                   "Expanding the Hero preserves the work plaque dimensions")
        try await expectCreatorSubject(birch)
        try await activate("unified.hero.identity")
        await pause(450)
        if startsAtAtlas { try await activate("creator.work.next") }
        else { try await activate("creator.work.previous") }
        _ = try await control(outside)
        try await photo("creator-work-name")
        input.window.setFrame(originalSize, display: true)
        await pause(350)
        try await chooseProfilePage("character")
        try await chooseCharacter(HeroFixture.a, title: HeroFixture.longName)
        _ = try await control(outside)
        try await chooseCharacter(HeroFixture.b, title: "凛")
        _ = try await control(signed)
        try expect(find(outside) == nil, "The portrait rail filters the author's signed editions")
        try await expectCreatorSubject(birch)
        try await chooseProfilePage("overview")
        _ = try await control("creator.links")
        try await followLink(longLink, to: HeroFixture.longGroupName)
        try await checkHome("社团")
        try await selectLayout(.cover)
        _ = try await control(outside)
        _ = try await control(unsigned)
        try expect(find("creator.links") == nil && find(birchLink) != nil,
                   "A group with one artist keeps its complete shelf and links from the compact Hero")
        try await activate(unsigned)
        _ = try await control(localizer.string(.fetchMetadata))
        let (owner, back) = try await control("detail.back")
        try expect(owner.strings(back).contains(HeroFixture.longGroupName), "Book back button names the source group")
        let bookStack = routes.latestStack
        _ = owner.press(back)
        _ = try await wait("book returns one layer to the group") {
            routes.latestStack == Array(bookStack.dropLast()) ? true : nil
        }
        _ = try await control(unsigned)
        try await expectCreatorSubject(HeroFixture.longGroupName)
        try await activate("unified.back")
        try await expectCreatorSubject(birch)
        _ = try await control(longLink)
        _ = try await control(signed)
        _ = try await control(outside)
        try expect(find(unsigned) == nil, "Returning to the author restores credited books and the links row")
        try await activate("unified.back")
        _ = try await control(signed)
        try expect(find(outside) == nil, "Returning to the source work restores its selected artist")

        try await switchTab("group")
        try await creatorMenu(longGroup, kind: "社团", searchable: true, chooseTopic: true)
        try await expectCreatorSubject(HeroFixture.longGroupName)
        try await selectLayout(.cover)
        _ = try await control(unsigned)
        try await followLink(birchLink, to: birch)
        try await followLink(longLink, to: HeroFixture.longGroupName)
        _ = try await control(unsigned)
        try expect(find("unified.search") == nil, "Reciprocal links reuse the compact group visit without expanding it")
        try await activate("unified.back")
        try await expectCreatorSubject(HeroFixture.atlasName)

        try await category(.group, open: "atlas press")
        _ = try await control("creator.links")
        try await followLink(birchLink, to: birch)
        try await selectLayout(.cover)
        _ = try await control(signed)
        _ = try await control(outside)
        try expect(find(unsigned) == nil, "A multi-artist group links to all of the author's works")
        try await category(.group, open: "beacon")
        try await selectLayout(.cover)
        _ = try await control(unsigned)
        try expect(find("creator.links") == nil && find("creator.link.", prefix: true) == nil,
                   "A group with no known artist has no counterpart link")
        try await chooseProfilePage("work")
        _ = try await control(unsigned)
        let single = try await rect("creator.workSelector")
        input.click(at: input.window.convertPoint(fromScreen: CGPoint(x: single.midX, y: single.midY)))
        await pause(200)
        try expect(find("creator.work.list") == nil, "A single work keeps the ordinary plaque")
        try expect(find("creator.work.next") == nil, "A group-only work stays reachable in the sole work plaque")
        try await chooseProfilePage("character")
        try await chooseCharacter(HeroFixture.b, title: "凛")
        _ = try await control(unsigned)
        try await expectCreatorSubject("beacon")
        try await activate(unsigned)
        try await activate("book.tag." + longGroupID)
        try await expectCreatorSubject(HeroFixture.longGroupName)
        checks.append("Group tags on book detail open the group overview")

        let soloSigned = try creatorFixtureCover("guest 20"), soloUnsigned = try creatorFixtureCover("Atlas 36")
        try await category(.artist, open: "lone pen")
        try await expectCreatorSubject("lone pen")
        try await selectLayout(.cover)
        _ = try await control(soloSigned)
        try expect(find("creator.links") == nil && find(soloUnsigned) == nil,
                   "A one-to-one artist shows credited books without a row")
        let lonePressID = try await groupID("lone press")
        try await activate("unified.hero.identity")
        _ = try await control("unified.search")
        try await followLink("creator.link.group." + lonePressID, to: "lone press")
        try await selectLayout(.cover)
        _ = try await control(soloSigned)
        _ = try await control(soloUnsigned)
        try expect(find("creator.links") == nil, "The group includes its unsigned edition without another shelf")
        try await activate("unified.back")
        try await expectCreatorSubject("lone pen")
        _ = try await control("unified.search")
        try await followLink("creator.link.group." + lonePressID, to: "lone press")
        try await selectLayout(.cover)
        try await chooseProfilePage("character")
        try await chooseCharacter(105, title: "旅人")
        _ = try await control(soloSigned)
        try await activate("unified.peers")
        try await activate("unified.peer.untagged")
        _ = try await control(soloUnsigned)
        try expect(find(soloSigned) == nil, "A portrait placeholder and the untagged character select distinct group shelves")
        try await chooseProfilePage("work")
        _ = try await control(soloUnsigned)
        try await activate("creator.work.open." + String(HeroFixture.atlas))
        try await activate("creator.work.option.untagged")
        _ = try await control(soloSigned)
        try expect(find(soloUnsigned) == nil, "Untagged work is a selectable work plaque")

        let endpoint = try await rect("creator.workSelector")
        try await activate("creator.work.open.untagged")
        let lastRow = try await rect("creator.work.option.untagged")
        try expect(abs(lastRow.midY - endpoint.midY) < 2, "The last work stays anchored near the window edge")
        try await activate("creator.work.option." + String(HeroFixture.atlas))
        _ = try await control(soloUnsigned)

    }

    private func creatorFixtureCover(_ title: String) throws -> String {
        guard let book = catalog.books.first(where: { $0.title == title }) else { throw TestRuntime.failure(title) }
        return "unified.cover." + book.id
    }

    private func chooseProfilePage(_ page: String) async throws {
        // A transition shell can share the same frame. Deliver clicks to the visible window surface.
        func click(_ id: String) async throws {
            let rect = try await self.rect(id)
            input.click(at: input.window.convertPoint(fromScreen: .init(x: rect.midX, y: rect.midY)))
            await pause(420)
        }
        if find("unified.nav.work") == nil { try await click("unified.nav") }
        try await click("unified.nav." + page)
    }

    private func expectCreatorSubject(_ name: String) async throws {
        _ = try await wait("Hero for " + name) {
            guard let (owner, identity) = self.find("unified.hero.identity") else { return nil as Bool? }
            return owner.strings(identity).contains(name) ? true : nil
        }
        checks.append("The topic Hero retains its entry subject " + name)
    }

    private func verifyLongWorkList() async throws {
        let longWindow = input.window.frame
        input.window.setContentSize(.init(width: 805, height: 620))
        for (tab, name) in [(TagCategoryTab.artist, "folio maker"), (.group, "folio press")] {
            try await category(tab, open: name)
            try await chooseProfilePage("work")
            try await selectLayout(.cover)
            let works = try await database.read { db in
                try Int64.fetchAll(db, sql: "SELECT id FROM tags WHERE namespace='parody' AND name LIKE 'folio %' ORDER BY name")
            }
            let title = try creatorFixtureCover("marin 10")
            let target = works[8]
            let item = "creator.work.option." + String(target)
            let plaque = try await rect("creator.workSelector")
            let center = CGPoint(x: plaque.midX, y: plaque.midY)
            input.click(at: input.window.convertPoint(fromScreen: center))
            _ = try await control("creator.work.list")
            await pause(250)
            let list = try await rect("creator.work.list")
            let wheelPoint = CGPoint(x: list.midX, y: list.midY)
            try input.wheel(at: wheelPoint, vertical: -1500)
            await pause(350)
            let row = try await rect(item)
            try expect(list.contains(CGPoint(x: row.midX, y: row.midY)),
                       "The long work column scrolls to a nonadjacent work within the " + name + " viewport")
            actions.append("Work option click: " + NSStringFromRect(row) + ", column " + NSStringFromRect(list))
            input.click(at: input.window.convertPoint(fromScreen: CGPoint(x: row.midX, y: row.midY)))
            _ = try await wait("work option commits and closes") {
                self.find("creator.work.list") == nil && self.find(title) != nil ? true : nil
            }
            try await expectCreatorSubject(name)
            try expect(find("creator.work.list") == nil && find(try creatorFixtureCover("marin 11")) == nil,
                       "A distant work selection collapses the column and scopes the current topic")
            try await activate(title)
            _ = try await control(localizer.string(.fetchMetadata))
            try await activate("detail.back")
            _ = try await control(title)
            try expect(find("creator.work.list") == nil, "Returning from a book retains the chosen work and closes the picker")

            try await activate("unified.hero.identity")
            _ = try await control("unified.search")
            let openPlaque = try await rect("creator.workSelector")
            let (owner, face) = try await control("creator.work.open." + String(target))
            let visibleFace = owner.frame(face)
            try expect(visibleFace.contains(CGPoint(x: openPlaque.midX, y: openPlaque.midY)),
                       "The restored horizontal plaque visibly matches the selected work")
            input.click(at: input.window.convertPoint(fromScreen: .init(x: openPlaque.midX, y: openPlaque.midY)))
            _ = try await control("creator.work.list")
            await pause(320)
            let aligned = try await rect(item)
            try expect(abs(aligned.midY - openPlaque.midY) < 2,
                       "A middle selection remains anchored inside a scrollable work list")
            if tab == .artist { try await photo("work-picker-expanded") }
            input.key(125, characters: "\u{f701}")
            input.key(53, characters: "\u{1b}")
            _ = try await wait("Escape closes the work list") { self.find("creator.work.list") == nil ? true : nil }
            _ = try await control(title)
            try expect(find("creator.work.list") == nil, "Escape discards the pending keyboard choice")
            input.key(49, characters: " ")
            _ = try await control("creator.work.list")
            input.key(125, characters: "\u{f701}")
            input.key(36, characters: "\r")
            _ = try await control(try creatorFixtureCover("marin 11"))
            input.key(36, characters: "\r")
            let panel = try await rect("creator.work.list")
            let outsidePoint = CGPoint(x: panel.minX - 8, y: panel.midY)
            input.click(at: input.window.convertPoint(fromScreen: outsidePoint))
            _ = try await wait("outside click closes the work list") { self.find("creator.work.list") == nil ? true : nil }
            _ = try await control(try creatorFixtureCover("marin 11"))
            try expect(find("creator.work.list") == nil, "Keyboard selection commits once and an outside click only dismisses")
        }
        input.window.setFrame(longWindow, display: true)
        await pause(350)
    }

    private func creatorSubpages() async throws {
        try await category(.parody, open: HeroFixture.atlasName)
        try await selectLayout(.cover)
        guard let first = catalog.books.first(where: { $0.title == "marin 01" }),
              let second = catalog.books.first(where: { $0.title == "rune 15" }) else {
            throw TestRuntime.failure("Missing creator fixture books")
        }
        let alba = "unified.cover." + first.id
        let birch = "unified.cover." + second.id
        func card(_ kind: String, _ name: String) async throws -> String {
            let id = try await database.read { db in
                try Int64.fetchOne(db, sql: "SELECT id FROM tags WHERE raw_value = ?", arguments: [kind + ":" + name])
            }
            guard let id else { throw TestRuntime.failure("Missing creator fixture " + name) }
            return "unified." + kind + "." + String(id)
        }
        let albaCard = try await card("artist", "alba")
        let birchCard = try await card("artist", "birch")

        let original = input.window.frame
        input.window.setContentSize(.init(width: 760, height: 690))
        await pause()
        try await clickClosedNavigation()
        for key in ["overview", "character", "artist", "group"] {
            let frame = try await rect("unified.nav." + key)
            try expect(!frame.isEmpty && input.window.frame.contains(frame), "Narrow window contains " + key + " button")
        }
        input.key(124, characters: "\u{f703}")
        input.key(124, characters: "\u{f703}")
        input.key(36, characters: "\r")
        _ = try await control(alba)
        _ = try await control("unified.artist.untagged")
        try expect(find(birch) == nil, "Keyboard opens the first artist and limits its books")
        input.window.setFrame(original, display: true)
        await pause(450)
        let a = try await rect(albaCard), b = try await rect(birchCard)
        let u = try await rect("unified.artist.untagged"), nav = try await rect("unified.nav")
        actions.append("Resized artist frames: \(a), \(b), \(u)")
        try expect(abs(a.midY - b.midY) < 1 && abs(b.midY - u.midY) < 1 && a.minX > nav.maxX
                   && abs(a.midY - nav.midY) < 2 && a.width >= 112
                   && abs(a.width - b.width) <= 1 && abs(u.width - b.width) <= 1,
                   "Sparse artists share one equal-width row beside the compact navigation")
        try await activate("unified.artist.untagged")
        let selectedUntagged = try await rect("unified.artist.untagged")
        try expect(abs(selectedUntagged.width - u.width) < 1 && abs(selectedUntagged.height - u.height) < 1,
                   "The last artist retains the resized card dimensions on selection")
        try await photo("artist-single-row")
        try await creatorMenu("unified.artist.untagged", kind: "作者", searchable: false)
        try await activate(albaCard)
        input.key(124, characters: "\u{f703}")
        input.key(36, characters: "\r")
        _ = try await control(birch)
        let selected = try await rect(birchCard)
        try expect(abs(selected.width - b.width) < 0.5 && abs(selected.height - b.height) < 0.5,
                   "Right arrow and Return switch artist without changing the card footprint")
        try await openBookAndTraceBack(birch, returnTitle: HeroFixture.atlasName, restoredControl: birch)
        try expect(find(alba) == nil, "Book return restores the selected artist")

        try await switchTab("group")
        _ = try await control(alba)
        _ = try await control(birch)
        let atlasCard = try await card("group", "atlas press")
        let longCard = try await card("group", HeroFixture.longGroupName)
        let shortCard = try await card("group", "beacon")
        let otherShortCard = try await card("group", "blue sail")
        try await creatorRailGeometry(first: atlasCard, long: longCard, short: shortCard, otherShort: otherShortCard, firstBook: alba)
        // Scroll the real, window-local rail to the last card.
        let rail = try await rect("unified.creatorSelector")
        for _ in 0..<12 {
            if let (owner, button) = find("unified.group.untagged"), rail.contains(owner.frame(button)) { break }
            try input.wheel(at: .init(x: rail.midX, y: rail.midY + 8), horizontal: -210)
            await pause(100)
        }
        let last = try await rect("unified.group.untagged")
        try expect(rail.insetBy(dx: -1, dy: -1).contains(last), "Horizontal scrolling reveals the final group in the Hero")
        try await photo("group-scroll-end")
        try await activate("unified.group.untagged")
        try expect(find(alba) == nil && find(birch) == nil, "Untagged group excludes credited books")
        try await switchTab("artist")
        _ = try await control(birch)
        try expect(find(alba) == nil, "Artist selection survives switching dimensions")
        try await switchTab("group")
        try expect(find(alba) == nil && find(birch) == nil, "Untagged group selection is remembered")
        let restoredRail = try await rect("unified.creatorSelector")
        let restoredCard = try await rect("unified.group.untagged")
        try expect(restoredRail.insetBy(dx: -1, dy: -1).contains(restoredCard), "Restoring a group scrolls its selected card into view")

        input.window.setFrame(original, display: true)
        try await backToCategory(.parody)
        try await category(.character, open: HeroFixture.longName)
        try await activate("unified.nav")
        for key in ["artist", "group"] {
            let (owner, control) = try await control("unified.nav." + key)
            try expect(owner.isEnabled(control) == false, key + " requires a selected work")
        }
        input.key(53, characters: "\u{1b}")
        try await activate("unified.scope.work." + String(HeroFixture.atlas))
        try await selectLayout(.cover)
        try await switchTab("artist")
        try await activate(birchCard)
        _ = try await control(birch)
        try await switchTab("group")
        _ = try await control(alba)
        _ = try await control(birch)
        checks.append("Both creator pages include editions outside the entry character in the selected work")

        try await creatorMenu(longCard, kind: "社团", searchable: true, photoName: "group-context-menu")
        try expect(find(alba) != nil, "Dismissing a secondary click on another group preserves the current books")
        try await creatorMenu(longCard, kind: "社团", searchable: true, chooseSearch: true)
        try await verifyCreatorSearch(kind: "group", name: HeroFixture.longGroupName, total: 15)
        try await category(.parody, open: HeroFixture.atlasName)
        try await switchTab("artist")
        try await creatorMenu(birchCard, kind: "作者", searchable: true, chooseSearch: true)
        try await verifyCreatorSearch(kind: "artist", name: "birch", total: 2)
    }

    private func creatorRailGeometry(first: String, long: String, short: String, otherShort: String, firstBook: String) async throws {
        let compact = try await rect("unified.creatorSelector")
        let a = try await rect(first), b = try await rect(long), c = try await rect(short), d = try await rect(otherShort)
        let rowDistance = abs(a.midY - b.midY)
        actions.append("Group frames: first=\(a), long=\(b), short=\(c), otherShort=\(d)")
        try expect(abs(rowDistance - 36) <= 1 && abs(a.midY - c.midY) < 1 && abs(c.width - d.width) <= 1
                   && abs(c.minX - a.maxX - 6) <= 1
                   && b.width > a.width && abs(a.height - 30) <= 1 && abs(a.height - b.height) < 1,
                   "Dense groups use two 30 pt rows with a 6 pt gap and only the long card widens")
        let (owner, button) = try await control(first)
        try expect(owner.strings(button).contains(localizer.workDetailBookCount(12)), "The count is independently accessible with two digits")
        try await photo("group-double-row")
        try await activate("unified.hero.identity")
        _ = try await control("unified.search")
        await pause(400)
        let expanded = try await rect("unified.creatorSelector"), search = try await rect("unified.search")
        let logo = try await rect("unified.hero.identity")
        try expect(expanded.minX > search.maxX && expanded.midY < logo.minY && abs(expanded.midY - search.midY) < 50,
                   "Expanded groups sit at the lower right beside the work introduction")
        try await photo("group-double-row-expanded")
        try await wheel(-110, in: "unified.hero.identity")
        await pause(300)
        let middle = try await rect("unified.creatorSelector")
        let middleLogo = try await rect("unified.hero.identity")
        let middleNav = try await rect("unified.nav")
        try expect(middle != expanded && !middle.intersects(middleLogo) && !middle.intersects(middleNav),
                   "During expansion the rail clears the work identity and navigation")
        for (phase, rect) in [("compact", compact), ("intermediate", middle)] {
            try expect(abs(rect.minX - expanded.minX) <= 1 && abs(rect.maxX - expanded.maxX) <= 1,
                       "The " + phase + " selector matches both edges of the expanded selector")
        }
        try await wheel(-900, in: "unified.hero.identity")
        await pause(250)
        input.window.setContentSize(.init(width: 940, height: 690))
        await pause(350)
        let narrowCompact = try await rect("unified.creatorSelector")
        try await activate("unified.hero.identity")
        _ = try await control("unified.search")
        await pause(250)
        let narrowExpanded = try await rect("unified.creatorSelector")
        try await clickClosedNavigation()
        let visibleBesideNav = try await rect("unified.creatorSelector")
        let openNav = try await rect("unified.nav.group")
        try expect(visibleBesideNav == narrowExpanded && !openNav.intersects(visibleBesideNav),
                   "The expanded Hero keeps its list visible when the open navigation fits")
        input.key(53, characters: "\u{1b}")
        _ = try await closedNavigationFrame()
        try await wheel(-100, in: "unified.hero.identity")
        await pause(250)
        let narrowMiddle = try await rect("unified.creatorSelector")
        try expect(narrowMiddle.midY != narrowCompact.midY && narrowMiddle.midY != narrowExpanded.midY
                   && [narrowCompact, narrowMiddle].allSatisfy {
                       abs($0.minX - narrowExpanded.minX) <= 1 && abs($0.maxX - narrowExpanded.maxX) <= 1
                   }, "Both narrow-window rail edges stay fixed throughout expansion")
        try await wheel(-900, in: "unified.hero.identity")
        await pause(250)
        try await activate(first)
        input.key(125, characters: "\u{f701}")
        input.key(49, characters: " ")
        _ = try await wait("Space selects the long group") { self.find(firstBook) == nil ? true : nil }
        let selected = try await rect(long), rail = try await rect("unified.creatorSelector")
        let nav = try await rect("unified.nav")
        actions.append("Narrow selection: card=\(selected), viewport=\(rail), nav=\(nav)")
        try expect(rail.insetBy(dx: -1, dy: -1).contains(selected) && rail.minX > nav.maxX,
                   "A narrow window keeps the selected long group fully visible beside the controls")
        try await photo("group-narrow-long-name")
        try input.wheel(at: .init(x: rail.midX, y: rail.midY + 8), horizontal: -120)
        await pause(300)
        let scrolled = try await rect(short)
        try await photo("group-scroll-middle")
        try await clickClosedNavigation()
        let lastOption = try await rect("unified.nav.group")
        try expect(lastOption.intersects(rail) && find("unified.creatorSelector") == nil,
                   "The overlapping open navigation hides the list from accessibility and keeps its hit area")
        input.key(53, characters: "\u{1b}")
        _ = try await closedNavigationFrame()
        let restored = try await rect(short)
        try expect(abs(restored.minX - scrolled.minX) <= 1 && find(firstBook) == nil,
                   "Closing the navigation restores the same scrolled list and group")
    }

    private func verifyCreatorSearch(kind: String, name: String, total: Int) async throws {
        let constraint = SearchTagConstraint(namespace: kind, name: name, isExact: true)
        _ = try await wait("exact global " + kind + " search for " + name) {
            self.catalog.advancedSearchParsedQuery.requiredTags == [constraint]
                && self.catalog.advancedSearchScope == .all && self.catalog.advancedSearchTotalCount == total
                && self.find("unified.nav") == nil ? true : nil
        }
        try expect(catalog.advancedSearchResults.contains { $0.title == "marin 14" },
                   "The " + kind + " menu searches outside the current work with the original tag")
    }

    private func creatorMenu(_ key: String, kind: String, searchable: Bool,
                             chooseSearch: Bool = false, chooseTopic: Bool = false, photoName: String? = nil) async throws {
        let card = try await rect(key), window = input.window
        let local = window.convertPoint(fromScreen: .init(x: card.midX, y: card.midY))
        let searchTitle = localizer.string(.unifiedTopicSearch), destinationTitle = "跳转至" + kind
        let tracking = MenuTracking()
        var result: [String: Bool]?
        var capture: Task<Void, Never>?
        var captureError: String?
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
            object: nil, queue: .main) { note in MainActor.assumeIsolated {
                if let menu = note.object as? NSMenu { tracking.menus.append(menu) }
            } }
        defer { NotificationCenter.default.removeObserver(observer) }
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        // AppKit may enter a nested tracking loop. The timer runs in that loop too.
        let timer = Timer(timeInterval: 0.12, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let menu = tracking.menus.last, result == nil else { return }
                if ProcessInfo.processInfo.systemUptime > deadline {
                    menu.cancelTrackingWithoutAnimation()
                    result = [:]
                    return
                }
                guard let index = menu.items.firstIndex(where: { $0.title == searchTitle }),
                      menu.item(withTitle: destinationTitle) != nil else { return }
                if let photoName, capture == nil {
                    let id = CGWindowID(window.windowNumber), size = window.frame.size
                    let url = self.captures.appending(path: photoName + ".png")
                    capture = Task.detached {
                        do { try await WindowFrames.photographTrackingMenu(hostID: id, size: size, to: url) }
                        catch {
                            let message = error.localizedDescription
                            RunLoop.main.perform(inModes: [.eventTracking, .common]) { captureError = message }
                        }
                    }
                    return
                }
                if let photoName, captureError == nil,
                   !FileManager.default.fileExists(atPath: self.captures.appending(path: photoName + ".png").path) { return }
                result = [searchTitle: menu.items[index].isEnabled, destinationTitle: menu.item(withTitle: destinationTitle)!.isEnabled]
                if chooseSearch && menu.items[index].isEnabled { menu.performActionForItem(at: index) }
                if chooseTopic, let destination = menu.item(withTitle: destinationTitle), destination.isEnabled {
                    menu.performActionForItem(at: menu.index(of: destination))
                }
                menu.cancelTrackingWithoutAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        defer { timer.invalidate(); capture?.cancel(); tracking.menus.forEach { $0.cancelTrackingWithoutAnimation() } }
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: local, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .rightMouseDown ? 1 : 0)
            else { throw TestRuntime.failure("Unable to click creator menu") }
            NSApp.postEvent(event, atStart: false)
        }
        let flags = try await wait("native context menu " + key) { result }
        if let captureError { throw TestRuntime.failure(captureError) }
        actions.append("Right-click " + key + ": " + String(describing: flags))
        try expect(flags[searchTitle] == searchable && flags[destinationTitle] == searchable,
                   key + " offers the expected search and topic actions")
        await pause(220)
    }

    private func formalWork() async throws {
        try await category(.parody, open: HeroFixture.atlasName)
        _ = try await control("unified.manage")
        try await animateToTop("unified.hero.identity", deep: false, name: "work-near")
        try await wheel(-1000, in: "unified.hero.identity")
        await pause(240)
        try await animateToTop("unified.hero.identity", deep: true, name: "work-deep")
        try await wheel(-790, in: "unified.hero.identity")
        await pause(230)
        try await interruptReturn("unified.hero.identity")
        try await backToCategory(.parody)
    }

    /// Record the native clip position and the visible header control while the click drives both.
    private func animateToTop(_ target: String, deep: Bool, name: String) async throws {
        let (owner, trigger) = try await control(target)
        let (navOwner, nav) = try await control("unified.nav")
        let scroll = try await wait("formal scroll view") { self.input.mainScroll }
        // The formal route extends behind its native toolbar. AppKit represents the
        // top as a negative clip origin equal to the top content inset.
        var proposedTop = scroll.contentView.bounds
        proposedTop.origin.y = -100_000
        let nativeTop = scroll.contentView.constrainBoundsRect(proposedTop).minY
        func distanceFromTop() -> CGFloat { scroll.contentView.bounds.minY - nativeTop }
        let start = distanceFromTop()
        let reduced = Bundle.main.object(forInfoDictionaryKey: "NyaEHCharacterHeroAppearance") as? String == "dark-reduced"
        try expect(start > (deep ? 400 : 1), name + " begins at the requested reading depth")
        let before = navOwner.frame(nav).midX
        let film = !reduced && !name.hasPrefix("single-") ? try WindowFrames(folder: captures.appending(path: name + "-animation")) : nil
        try await film?.start(input.window)
        let pressed = owner.press(trigger)
        var samples: [(y: CGFloat, x: CGFloat)] = []
        for _ in 0..<52 {
            await pause(14)
            let y = distanceFromTop()
            if let (owner, node) = find("unified.nav") {
                samples.append((y, owner.frame(node).midX))
            }
            if samples.count > 4 && abs(y) < 1 { break }
        }
        await pause(180)
        try await film?.stop()
        try expect(pressed, name + " responds to its visible Hero control")
        let end = try await rect("unified.nav")
        let final = distanceFromTop(), search = find("unified.search") != nil
        let geometry = "nativeTop=\(nativeTop), clip=\(scroll.contentView.bounds), " +
            "visible=\(scroll.documentVisibleRect), document=\(scroll.documentView?.bounds ?? .zero), insets=\(scroll.contentInsets)"
        trace("\(name): remaining=\(final), \(geometry), search=\(search)")
        measure(abs(final) <= 1 && search, name + " reaches the true top and the expanded Hero",
                geometry + ", search=\(search)")
        let middle = samples.filter { $0.y > 1 && $0.y < start - 1 && $0.x < before - 1 && $0.x > end.midX + 1 }
        actions.append(name + " (clip y, nav x): " + samples.map { String(format: "(%.0f,%.0f)", $0.y, $0.x) }.joined(separator: " "))
        try expect(middle.count >= (reduced ? 1 : 2), name + " moves the books and Hero through intermediate frames")
        if !reduced && deep {
            try expect(middle.contains { $0.y > 300 && $0.x < before - 5 },
                       name + " starts opening while distant books are still scrolling")
        }
        try await photo(name + "-expanded")
    }

    private func interruptReturn(_ target: String) async throws {
        guard Bundle.main.object(forInfoDictionaryKey: "NyaEHCharacterHeroAppearance") as? String == "light" else { return }
        let (owner, trigger) = try await control(target)
        let scroll = try await wait("interruptible native scroll view") { self.input.mainScroll }
        let start = scroll.contentView.bounds.minY
        guard owner.press(trigger) else { throw TestRuntime.failure("Cannot start reverse sample") }
        var midpoint = start
        for _ in 0..<26 {
            await pause(13)
            midpoint = scroll.contentView.bounds.minY
            if midpoint > 2 && midpoint < start - 30 { break }
        }
        let point = try await rect(target)
        try input.wheel(at: CGPoint(x: point.midX, y: point.midY), vertical: -72)
        await pause(100)
        let interrupted = scroll.contentView.bounds.minY
        await pause(450)
        let final = scroll.contentView.bounds.minY
        measure(midpoint > 2 && midpoint < start && interrupted > midpoint && abs(final - interrupted) <= 2,
                "A reverse wheel interrupts an active return without a late jump to top",
                "start=\(start), mid=\(midpoint), wheel=\(interrupted), settled=\(final)")
    }

    private func singleCharacter() async throws {
        try await category(.parody, open: "独奏")
        try await switchTab("character")
        _ = try await control("unified.hero.portrait")
        try expect(find("unified.peers") == nil, "A one-character work shows its current avatar independently")
        try await photo("single-character-compact")
        try await animateToTop("unified.hero.portrait", deep: false, name: "single-character")
        try expect(find("unified.peers") == nil, "Single-character expanded portrait has no empty peer rail")
        try await backToCategory(.parody)
    }

    private func formalCharacter() async throws {
        try await category(.character, open: HeroFixture.longName)
        try await activate("unified.scope.work." + String(HeroFixture.atlas))
        try await activate("unified.peers")
        try await activate("unified.peer." + String(HeroFixture.b))
        if find("unified.nav") == nil {
            let rail = try await rect("unified.peers.rail")
            input.movePointer(to: CGPoint(x: rail.midX, y: rail.midY))
            input.movePointer(to: CGPoint(x: rail.midX, y: rail.minY - 90))
            _ = try await control("unified.nav")
        }
        try await selectLayout(.cover)
        try await wheel(-430, in: "unified.hero.portrait")
        await pause(300)
        let nav = try await rect("unified.nav"), footer = try await rect("unified.footer")
        let scroll = try await wait("reading position before opening book") { self.input.mainScroll }
        let start = scroll.contentView.bounds.minY
        let (bookID, box) = try await wait("fully visible cover on the selected character page") {
            self.input.elements(self.input.window).compactMap { node -> (String, CGRect)? in
                let f = self.input.frame(node)
                guard f.minY >= footer.maxY, f.maxY < nav.minY, let id = self.input.strings(node).first(where: { $0.hasPrefix("unified.cover.") }) else { return nil }
                return (id, f)
            }.first
        }
        try await openBookAndTraceBack(bookID)
        let restoredBook = try await rect(bookID)
        let restored = try await wait("restored formal scroller") { self.input.mainScroll }
        let (reader, avatar) = try await control("unified.hero.portrait")
        measure(reader.strings(avatar).contains("凛") && abs(restored.contentView.bounds.minY - start) < 2
                && abs(restoredBook.midY - box.midY) < 2,
                "Book Back recovers the chosen character, visible book and reading depth",
                "offset \(start) -> \(restored.contentView.bounds.minY), book \(box) -> \(restoredBook)")
        try await animateToTop("unified.hero.portrait", deep: true, name: "character-deep")
        try await backToCategory(.character)
    }

    private func openBookAndTraceBack(_ bookID: String, returnTitle: String = "凛",
                                      restoredControl: String = "unified.hero.portrait") async throws {
        let routes = BookBackRouteTrace()
        NotificationCenter.default.addObserver(routes, selector: #selector(BookBackRouteTrace.observe(_:)),
                                               name: .init("NyaEHQA.topicNavigation"), object: nil)
        defer { NotificationCenter.default.removeObserver(routes) }
        try await activate(bookID)
        _ = try await control(localizer.string(.fetchMetadata))
        let back = try await wait("book toolbar returns to " + returnTitle) {
            self.input.elements(self.input.window).first {
                self.input.isButton($0) && self.input.strings($0).contains(returnTitle)
                    && self.input.frame($0).midY > self.input.window.frame.maxY - 56
            }
        }
        let backBox = input.frame(back)
        let point = CGPoint(x: backBox.midX, y: backBox.midY)
        let before = routes.latestStack
        let eventStart = routes.events.count
        let target = input.strings(back)
        let hit = (input.window.accessibilityHitTest(point) as? NSObject).map(input.strings) ?? []
        defer {
            let events = Array(routes.events.dropFirst(eventStart))
            bookBackDiagnostic = [
                "book": bookID, "clicksSent": 1, "screenPoint": NSStringFromPoint(point),
                "target": target, "targetFrame": NSStringFromRect(backBox), "accessibilityHit": hit,
                "stackBefore": before, "stackAfter": routes.latestStack,
                "closeTopRouteCalls": events.filter { $0["event"] as? String == "closeTopRoute" }.count,
                "events": events, "windowTitleAfter": input.window.title,
                "bookBackVisibleToAX": find("detail.back") != nil,
                "topicBackVisibleToAX": find("unified.back") != nil,
                "portraitVisibleToAX": find("unified.hero.portrait") != nil
            ]
        }
        input.click(at: input.window.convertPoint(fromScreen: point), queued: true)
        _ = try await wait("one return to the topic route") {
            routes.latestStack == Array(before.dropLast()) ? true : nil
        }
        _ = try await control(restoredControl)
        await pause(550)
    }

    @MainActor private final class MenuTracking {
        var menus: [NSMenu] = []
        var ended: Set<ObjectIdentifier> = []
        var performed = false
        var timedOut = false
    }

    /// Drive the real menu attached to this window's toolbar. Keep observing until
    /// the menu enters its tracking loop, which can occur after AXPress returns.
    private func selectLayout(_ layout: SearchResultLayout) async throws {
        _ = try await control("topic-layout-", prefix: true)
        let button = ResultLayoutToolbarScope.topic.buttonID(layout)
        if find(button) != nil {
            try await activate(button)
            return
        }
        trace("Open toolbar menu to select " + layout.rawValue)
        let title = localizer.string(layout.titleKey)
        input.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let (driver, origin) = try await control("topic-layout-menu")
        let toolbarFrame = driver.frame(origin)
        try expect(toolbarFrame.midY > input.window.frame.maxY - 60 && toolbarFrame.midX > input.window.frame.midX,
                   "Layout menu is in the trailing window toolbar")
        let menuID = ResultLayoutToolbarScope.topic.buttonID(layout)
        let tracking = MenuTracking()
        func findItem(in menu: NSMenu) -> (NSMenu, Int)? {
            for (index, item) in menu.items.enumerated() {
                if item.title == title || item.identifier?.rawValue == menuID { return (menu, index) }
                if let submenu = item.submenu, let result = findItem(in: submenu) { return result }
            }
            return nil
        }
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
            object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                if let menu = note.object as? NSMenu {
                    tracking.menus.append(menu)
                    self.trace("Tracking menu: " + menu.items.map(\.title).joined(separator: " · "))
                }
            }
        }
        let endObserver = NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification,
            object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                if let menu = note.object as? NSMenu { tracking.ended.insert(ObjectIdentifier(menu)) }
            }
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            NotificationCenter.default.removeObserver(endObserver)
            tracking.menus.forEach { $0.cancelTrackingWithoutAnimation() }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        let choose = Timer(timeInterval: 0.08, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !tracking.performed, !tracking.timedOut else { return }
                for menu in tracking.menus {
                    if let (owner, index) = findItem(in: menu) {
                        tracking.performed = true
                        owner.performActionForItem(at: index)
                        menu.cancelTrackingWithoutAnimation()
                        return
                    }
                }
                if ProcessInfo.processInfo.systemUptime >= deadline {
                    tracking.timedOut = true
                    tracking.menus.forEach { $0.cancelTrackingWithoutAnimation() }
                    if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: driver.window.windowNumber,
                        context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                        NSApp.postEvent(escape, atStart: true)
                    }
                }
            }
        }
        RunLoop.main.add(choose, forMode: .common)
        RunLoop.main.add(choose, forMode: .eventTracking)
        defer { choose.invalidate() }
        if !driver.press(origin) {
            input.click(at: input.window.convertPoint(fromScreen: CGPoint(x: toolbarFrame.midX, y: toolbarFrame.midY)))
        }
        for attempt in 0..<30 {
            if tracking.performed { break }
            if let (visibleMenu, item) = find(menuID) ?? find(title, role: "AXMenuItem"),
               visibleMenu.press(item) { tracking.performed = true; break }
            if attempt == 6 && tracking.menus.isEmpty {
                // Following a previous popup, AXPress can serve only to reactivate
                // its toolbar item. Click the verified control in our own window.
                trace("Click toolbar item after waiting for native menu tracking")
                driver.click(at: driver.window.convertPoint(fromScreen: .init(x: toolbarFrame.midX, y: toolbarFrame.midY)))
            }
            await pause(90)
        }
        let items = tracking.menus.map { $0.items.map(\.title).joined(separator: ",") }
        actions.append("Toolbar menu \(layout.rawValue): \(items)")
        guard tracking.performed else { throw TestRuntime.failure("Missing toolbar menu item \(title), menus=\(items)") }
        _ = try await wait("selected toolbar layout " + title) {
            guard let (owner, button) = self.find("topic-layout-menu"), owner.strings(button).contains(title) else { return nil as Bool? }
            return true
        }
        if !tracking.menus.isEmpty {
            _ = try await wait("end of toolbar menu tracking") {
                tracking.menus.allSatisfy { tracking.ended.contains(ObjectIdentifier($0)) } ? true : nil
            }
        }
        await pause(200)
    }

    private func wheel(_ amount: Int32, in heroControl: String) async throws {
        let box = try await rect(heroControl)
        try input.wheel(at: .init(x: box.midX, y: box.midY), vertical: amount)
    }

    private func endpoints() async throws {
        _ = try await control("unified.manage")
        let compactLogo = try await rect("unified.hero.identity")
        let compactNav = try await rect("unified.nav")
        try await photo("work-compact")
        try await switchTab("character")
        _ = try await control("unified.hero.portrait")
        let peerLogo = try await rect("unified.hero.identity")
        let peerNav = try await rect("unified.nav")
        try expect(abs(compactLogo.midX - peerLogo.midX) < 2 && abs(compactLogo.width - peerLogo.width) < 2
            && abs(compactNav.midX - peerNav.midX) < 2 && abs(compactNav.midY - peerNav.midY) < 2,
            "Compact work identity and navigation retain their positions across tabs")
        try expect(find("unified.manage") == nil, "Character actions replace compact management controls")
        let countFrame = try await rect("unified.scope.count")
        let (bookDriver, first) = try await control("marin 01", prefix: true)
        let cover = bookDriver.frame(first)
        let usable = input.window.frame.insetBy(dx: 1, dy: 1)
        measure(usable.intersects(countFrame) && countFrame.midY < usable.minY + 85
                && usable.intersects(cover) && cover.midY < peerLogo.minY && cover.midY > countFrame.midY,
                "First character page shows its first book below the Hero and its count in the fixed footer",
                "count=\(countFrame), book=\(cover), logo=\(peerLogo)")
        try await photo("character-compact")
        try await activate("unified.hero.portrait")
        _ = try await control("unified.search")
        await pause(650)
        let nav = try await rect("unified.nav")
        try await photo("character-expanded")
        try await switchTab("overview")
        _ = try await control("unified.search")
        let workNav = try await rect("unified.nav")
        try expect(abs(nav.midX - workNav.midX) < 2 && abs(nav.midY - workNav.midY) < 2,
                   "Expanded navigation stays at the same coordinates")
        try expect(find("unified.manage") == nil, "Work management is confined to the compact endpoint")
        try await photo("work-expanded")

        let scroll = try await wait("native vertical scroll view") { self.input.mainScroll }
        actions.append("Before wheel: clip=\(scroll.contentView.bounds.origin), insets=\(scroll.contentInsets), document=\(scroll.documentView?.bounds ?? .zero)")
        for _ in 0..<5 {
            try await wheel(-18, in: "unified.hero.identity"); await pause(65)
            let f = try await rect("unified.nav")
            actions.append("Wheel -18: clip=\(scroll.contentView.bounds.origin), nav=\(f)")
        }
        await pause(260)
        let half = try await rect("unified.nav")
        try await photo("before-partial-switch")
        try expect(abs(half.midX - nav.midX) > 3 && abs(half.midX - compactNav.midX) > 3,
                   "Window-local wheel reaches an intermediate Hero frame")
        try await switchTab("character")
        let halfPeer = try await rect("unified.nav")
        measure(abs(half.midX - halfPeer.midX) < 3 && abs(half.midY - halfPeer.midY) < 3,
                "Changing tabs keeps the intermediate Hero frame", "\(half) -> \(halfPeer)")
        for _ in 0..<4 { try await wheel(12, in: "unified.hero.portrait"); await pause(65) }
        await pause(240)
        let reversed = try await rect("unified.nav")
        measure(abs(reversed.midX - nav.midX) < abs(half.midX - nav.midX),
                "Reversing the wheel moves the Hero back toward its expanded endpoint", "\(halfPeer) -> \(reversed)")
        try await photo("intermediate")
        try await switchTab("overview")
        _ = try await wait("overview scroll view") { self.input.mainScroll }
        for _ in 0..<45 where find("unified.manage") == nil {
            try await wheel(-22, in: "unified.hero.identity")
            await pause(45)
        }
        _ = try await control("unified.manage")
    }

    private func content() async throws {
        for layout: SearchResultLayout in [.cover, .row, .expandedRow, .card] {
            try await selectLayout(layout)
            if layout == .cover { _ = try await control("unified.cover.", prefix: true) }
            checks.append("Activated " + layout.rawValue + " display from the window toolbar")
        }
        try await selectLayout(.cover)
        let (beforePage, oldIdentity) = try await readingGeometry("Before page change")
        try await activate(localizer.string(.nextPage))
        _ = try await control("Atlas 36")
        let (afterPage, newIdentity) = try await readingGeometry("After page change")
        measure(abs(beforePage.midX - afterPage.midX) < 3 && abs(beforePage.midY - afterPage.midY) < 2
                && abs(oldIdentity.minX - newIdentity.minX) < 2 && abs(oldIdentity.height - newIdentity.height) < 2,
                "Pagination keeps Hero height and alignment", "\(beforePage) -> \(afterPage), \(oldIdentity) -> \(newIdentity)")
        checks.append("Second results page includes the unclassified book")
        try await activate("Atlas 36", role: "AXButton")
        _ = try await control(localizer.string(.fetchMetadata))
        try expect(find("topic-layout-", prefix: true) == nil, "Topic layout menu is absent from book details")
        await pause(500)
        let back = try await wait("book toolbar Back") {
            self.input.elements(self.input.window).first {
                self.input.isButton($0) && self.input.strings($0).contains(self.localizer.string(.developmentTools))
                    && self.input.frame($0).midY > self.input.window.frame.maxY - 60
            }
        }
        let bounds = input.frame(back)
        input.click(at: input.window.convertPoint(fromScreen: .init(x: bounds.midX, y: bounds.midY)))
        _ = try await wait("book dismissal") { self.find(self.localizer.string(.fetchMetadata)) == nil ? true : nil }
        _ = try await control("unified.hero.identity")
        _ = try await control("Atlas 36")
        _ = try await control("topic-layout-", prefix: true)
        _ = try await control("unified.cover.", prefix: true)
        let afterBack = try await rect("unified.nav")
        measure(abs(afterBack.midX - afterPage.midX) < 3, "Book return keeps Hero height", "\(afterPage) -> \(afterBack)")
        checks.append("Opening a book and returning restores the overview page")
        try await switchTab("character")
        let fromShort = try await rect("unified.nav")
        try await switchTab("overview")
        let toShort = try await rect("unified.nav")
        measure(abs(fromShort.midX - afterBack.midX) < 3 && abs(fromShort.midX - toShort.midX) < 3,
                "Round trip over a short results page keeps Hero height", "\(afterBack) -> \(fromShort) -> \(toShort)")
        _ = try await control("Atlas 36")
        checks.append("Independent page restored on tab round trip")
    }

    private func glassAndNavigation() async throws {
        let identity = try await rect("unified.hero.identity")
        let third = try await control("marin 03", prefix: true)
        let initialBook = third.0.frame(third.1)
        let sample = CGPoint(x: initialBook.midX, y: identity.midY)
        let initialPixel = try await color(at: sample)
        for _ in 0..<10 {
            try await wheel(-15, in: "unified.hero.identity"); await pause(45)
            if let (owner, node) = find("marin 03", prefix: true), owner.frame(node).maxY > sample.y + 28 { break }
        }
        await pause(220)
        let resultPixel = try await color(at: sample)
        let colorChange = zip(initialPixel, resultPixel).map { abs($0 - $1) }.reduce(0, +)
        try await photo("covers-behind-hero")
        measure(colorChange > 0.30, "A real cover becomes visible in the clear area beside the compact work glass",
                "\(sample): \(initialPixel) -> \(resultPixel)")
        let nav = try await rect("unified.nav")
        input.movePointer(to: .init(x: nav.midX, y: nav.midY))
        let other = try await rect("unified.nav.character")
        input.movePointer(to: .init(x: other.midX, y: other.midY))
        await pause(400)
        try expect(find("unified.manage") != nil && find("unified.hero.portrait") == nil,
                   "Hovering the other segment keeps the work subpage selected")
        try await photo("segmented-hover")
        input.movePointer(to: .init(x: nav.midX, y: nav.minY - 84))
        input.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        await pause(150)
        try await clickClosedNavigation()
        trace("Escape in window: key=\(input.window.isKeyWindow), responder=\(String(describing: input.window.firstResponder))")
        input.key(53, characters: "\u{1b}")
        try expect(find("unified.manage") != nil, "Escape closes navigation and leaves the work selected")
        try await clickClosedNavigation()
        trace("Keyboard select in window: key=\(input.window.isKeyWindow), responder=\(String(describing: input.window.firstResponder))")
        input.key(124, characters: "\u{f703}")
        input.key(36, characters: "\r")
        _ = try await control("unified.hero.portrait")
        checks.append("Right arrow and Return select the focused navigation segment")
    }

    private func expandedPeers() async throws {
        try await activate("unified.hero.portrait")
        _ = try await control("unified.search")
        let closed = try await rect("unified.peers")
        input.movePointer(to: .init(x: closed.midX, y: closed.midY))
        _ = try await control("unified.peer." + String(HeroFixture.b))
        await pause(400)
        let firstPeer = try await rect("unified.peer." + String(HeroFixture.b))
        _ = try await control("unified.nav")
        try await photo("expanded-peers")
        measure(abs(closed.maxX - firstPeer.maxX) < 8 && abs(closed.midY - firstPeer.midY) < 4,
                "Opening the expanded peer rail preserves its trailing edge and avatar baseline", "\(closed) -> \(firstPeer)")
        if let (driver, label) = find("unified.peer.name." + String(HeroFixture.b)) {
            let frame = driver.frame(label)
            try expect(frame.midY < firstPeer.minY, "Peer name is displayed beneath the circular portrait")
        }
        input.movePointer(to: .init(x: closed.midX, y: closed.minY - 84))
        await pause(480)
    }

    private func lastCover() async throws {
        try await selectLayout(.cover)
        for _ in 0..<25 {
            try await wheel(-330, in: "unified.hero.identity"); await pause(70)
            if let (owner, book) = find("Atlas 34"), let (footerOwner, dock) = find("unified.footer"),
               owner.frame(book).minY >= footerOwner.frame(dock).maxY { break }
        }
        await pause(250)
        let last = try await rect("Atlas 34")
        let footer = try await rect("unified.footer")
        try await photo("last-book-and-footer")
        try expect(last.minY >= footer.maxY - 1 && input.window.frame.contains(last),
                   "The last cover on a full page can clear the floating pagination dock")
    }

    private func color(at screen: CGPoint) async throws -> [CGFloat] {
        let image = try await WindowFrames.image(input.window)
        let source = input.window.frame
        let x = Int((screen.x - source.minX) * CGFloat(image.width) / source.width)
        let y = Int((source.maxY - screen.y) * CGFloat(image.height) / source.height)
        guard let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let sample = NSBitmapImageRep(cgImage: crop).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)
        else { throw TestRuntime.failure("Cannot sample own window at \(screen)") }
        return [sample.redComponent, sample.greenComponent, sample.blueComponent]
    }

    private func actions() async throws {
        try await activate("unified.manage")
        try await activate(localizer.string(.workCharacterDone), role: "AXButton")
        try await activate("unified.unclassified")
        try await activate(localizer.string(.workTopicAddCharacterTag), role: "AXButton")
        if find(HeroFixture.longName, prefix: true, role: "AXButton") != nil {
            try await activate(HeroFixture.longName, prefix: true, role: "AXButton")
        } else {
            // AppKit may expose a SwiftUI List's rows only through its table. Filter
            // with the sheet's field and invoke the single matching visible row.
            let sheet = try await wait("assignment picker sheet") { self.windows.first { $0.window.sheetParent != nil } }
            let editor = try await wait("assignment field editor") { sheet.window.firstResponder as? NSTextView }
            editor.insertText("marin", replacementRange: editor.selectedRange())
            await pause(450)
            let table = try await wait("filtered assignment list") {
                sheet.window.contentView.flatMap { root in
                    sheet.views(root).compactMap { $0 as? NSTableView }.first { table in
                        (1...2).contains(table.numberOfRows)
                    }
                }
            }
            let r = table.rect(ofRow: table.numberOfRows - 1)
            sheet.click(at: table.convert(.init(x: r.minX + 85, y: r.midY), to: nil))
        }
        _ = try await wait("saved character tag on the target synthetic edition") {
            let saved = try? self.database.read { db in
                try Int.fetchOne(db, sql: """
                    SELECT count(*) FROM book_tags
                    JOIN library_books ON library_books.id = book_tags.book_id
                    WHERE library_books.title = 'Atlas 36' AND book_tags.tag_id = ?
                    """, arguments: [HeroFixture.a])
            }
            return saved == 1 ? true : nil
        }
        checks.append("Assignment UI writes the character tag to the isolated fixture")
        if find("unified.unclassified.done") != nil { try await activate("unified.unclassified.done") }
        try await switchTab("character")
        try await activate("unified.peers")
        try await activate("unified.peer." + String(HeroFixture.b))
        _ = try await control("unified.hero.portrait")
        try await activate("unified.hero.portrait")
        _ = try await control("unified.search")
        _ = try await control("凛", prefix: true)
        try await activate("unified.search")
        _ = try await wait("search after character handoff") { self.find("unified.nav") == nil ? true : nil }
        try expect(SearchQueryParser.parse(catalog.advancedSearchText).requiredTags.contains {
            $0.namespace == "character" && $0.name == "rune"
        }, "Peer selection opens Search with the selected character tag")
    }

    private func characterEntry() async throws {
        try await open("character", id: 105)
        _ = try await control("unified.hero.portrait")
        try await activate("unified.hero.portrait")
        _ = try await control("unified.search")
        checks.append("No-known-work character opens and can expand its Hero")
        try await photo("unmatched")
        try await activate("unified.back")
        try await open("character", id: HeroFixture.a)
        _ = try await control("unified.scope")
        checks.append("Direct character entry offers multiple work scopes")
        let title = "海港手记"
        try await activate("unified.scope.work." + String(HeroFixture.harbor))
        _ = try await wait("selected Harbor work and its single Marin edition") {
            guard let (d, node) = self.find("unified.scope.count"),
                  d.strings(node).contains(self.localizer.unifiedWorkBookCount(1)) else { return nil as Bool? }
            return true
        }
        try await switchTab("overview")
        let (owner, identity) = try await control("unified.hero.identity")
        try expect(owner.strings(identity).contains(title), "Direct entry can select a specific work and open its overview")
        let old = input.window.frame
        input.window.setContentSize(CGSize(width: 840, height: 740))
        await pause(500)
        let narrowCount = try await rect("unified.scope.count")
        try expect(input.window.frame.contains(narrowCount) && narrowCount.midY < input.window.frame.minY + 120,
                   "The narrow window keeps its book count visible in the bottom dock")
        try await photo("narrow")
        input.window.setFrame(old, display: true)
        try await open("work", id: HeroFixture.atlas)
        try await switchTab("character")
        input.window.setContentSize(CGSize(width: 840, height: 740))
        await pause(350)
        let stack = try await rect("unified.peers")
        input.movePointer(to: .init(x: stack.midX, y: stack.midY))
        _ = try await control("unified.peer." + String(HeroFixture.b))
        _ = try await wait("navigation finishes disappearing during pointer hover") {
            self.find("unified.nav") == nil ? true : nil
        }
        try expect(find("unified.nav") == nil, "Narrow-window pointer hover opens peers and removes the navigation hit target")
        input.movePointer(to: .init(x: stack.midX, y: stack.minY - 100))
        let nav = try await closedNavigationFrame()
        trace("Narrow-window hover over restored nav at \(nav)")
        input.movePointer(to: .init(x: nav.midX, y: nav.midY))
        _ = try await control("unified.nav.overview")
        _ = try await wait("peer buttons finish disappearing during navigation hover") {
            self.find("unified.peer." + String(HeroFixture.b)) == nil ? true : nil
        }
        try expect(find("unified.peer." + String(HeroFixture.b)) == nil,
                   "Pointer departure closes peers and navigation hover reveals the other subpage")
        try await activate("unified.nav.overview")
        try await activate("unified.hero.identity")
        try await activate("unified.search")
        try expect(SearchQueryParser.parse(catalog.advancedSearchText).requiredTags.contains {
            $0.namespace == "parody" && $0.name == "atlas"
        }, "Overview Search receives the work tag")
    }

    private func rapidSelection() async throws {
        try await open("work", id: HeroFixture.atlas)
        try await switchTab("character")
        try await activate("unified.peers")
        let (firstDriver, first) = try await control("unified.peer." + String(HeroFixture.b))
        let (lastDriver, last) = try await control("unified.peer." + String(HeroFixture.c))
        // Issue both real control actions before yielding to the data/art preparation tasks.
        guard firstDriver.press(first), lastDriver.press(last) else {
            throw TestRuntime.failure("Unable to invoke both visible peer buttons")
        }
        func showsLast() -> Bool {
            guard let (driver, portrait) = find("unified.hero.portrait"), driver.strings(portrait).contains("空"),
                  let (labels, count) = find("unified.scope.count"),
                  labels.strings(count).contains(localizer.unifiedWorkBookCount(1)) else { return false }
            return find("sora 18", prefix: true) != nil
        }
        _ = try await wait("last consecutively selected character and its single book") { showsLast() ? true : nil }
        await pause(500)
        try expect(showsLast(), "Rapid B then C activation commits C's portrait, count and shelf together")
    }

    private func railWheel() async throws {
        try await open("work", id: HeroFixture.atlas)
        try await switchTab("character")
        // Test event routing away from the Hero's 32-point endpoint snap zone.
        try await wheel(-120, in: "unified.hero.identity")
        await pause(250)
        try await activate("unified.peers")
        let peer = try await rect("unified.peer." + String(HeroFixture.b))
        let shortPoint = CGPoint(x: peer.midX, y: peer.midY)
        guard let page = input.mainScroll else { throw TestRuntime.failure("Missing page for short peer rail") }
        let start = page.contentView.bounds.minY
        try input.wheel(at: shortPoint, vertical: -2, lines: true)
        await pause(300)
        measure(page.contentView.bounds.minY > start + 1,
                "An ordinary wheel over a short open peer row scrolls the page",
                "\(shortPoint), y \(start) -> \(page.contentView.bounds.minY)")
        try await wheel(-120, in: "unified.hero.identity")
        await pause(250)
        _ = try await control("unified.peer." + String(HeroFixture.b))
        try await photo("compact-peers-over-covers")
        try await open("work", id: HeroFixture.crew)
        try await switchTab("character")
        try await activate("unified.peers")
        let rail = try await rect("unified.peers.rail")
        let point = CGPoint(x: rail.maxX - 18, y: rail.maxY - 20)
        let hit = input.hitScrollViews(at: point)
        guard let strip = hit.first(where: { ($0.documentView?.bounds.width ?? 0) > $0.contentView.bounds.width + 5 }),
              let page = input.mainScroll else {
            throw TestRuntime.failure("No overflowing horizontal peer viewport at \(point), rect \(rail); \(hit)")
        }
        let oldX = strip.contentView.bounds.minX, oldY = page.contentView.bounds.minY
        func visiblePeers() -> Set<String> {
            Set(input.elements(input.window).compactMap { node in
                guard let id = input.strings(node).first(where: { $0.hasPrefix("unified.peer.") }),
                      rail.contains(input.frame(node)) else { return nil }
                return id
            })
        }
        let initialPeers = visiblePeers()
        try input.wheel(at: point, vertical: 3, lines: true)
        await pause(280)
        measure(strip.contentView.bounds.minX < oldX - 1 && abs(page.contentView.bounds.minY - oldY) <= 1,
                "An ordinary wheel over an overflowing peer row finds characters horizontally and holds the page",
                "\(point), x \(oldX) -> \(strip.contentView.bounds.minX), y \(oldY) -> \(page.contentView.bounds.minY)")
        try await photo("overflowing-peers")
        for _ in 0..<20 where strip.contentView.bounds.minX > 1 {
            try input.wheel(at: point, vertical: 5, lines: true)
            await pause(35)
        }
        let distantPeers = visiblePeers()
        try expect(strip.contentView.bounds.minX < 1 && !initialPeers.isEmpty && !distantPeers.isEmpty
            && initialPeers.isDisjoint(with: distantPeers),
            "Both ends of the long peer rail bring distinct avatar buttons fully into view")
    }
}
