import AppKit
import SwiftUI
import GRDB
@testable import NyaEHCore

/// Drive the shipping navigation and search controls using only this session's window.
@main
struct SearchFiltersApp: App {
    let runtime: TestRuntime
    let model: NyaEHAppModel
    let preferences: AppPreferences
    let db: DatabaseQueue
    let today = Calendar.current.startOfDay(for: Date())
    let fresh: Bool
    @State private var started = false

    init() {
        do {
            guard let runtime = try TestRuntime.current.get(), runtime.profile == "qa", runtime.host == "swiftpm",
                  Bundle.main.object(forInfoDictionaryKey: "NyaEHSearchFiltersProbe") as? Bool == true
            else { throw TestRuntime.failure("Use verify.sh search-filters") }
            self.runtime = runtime
            let path = runtime.dataRoot.appending(path: "NyaEH.sqlite").path
            fresh = !FileManager.default.fileExists(atPath: path)
            db = try DatabaseQueue(path: path)
            try DatabaseMigrator.nyaeh.migrate(db)
            let books = SQLiteLibraryBookRepository(dbQueue: db)
            let pipeline = SQLiteImportPipelineRepository(dbQueue: db)
            if fresh {
                for index in 1...14 {
                    let offset = index <= 7 ? 0 : (index <= 13 ? -1 : -2)
                    try Self.insert(index, date: Calendar.current.date(byAdding: .day, value: offset, to: today)!,
                                    runtime: runtime, books: books)
                    if index == 2 || index == 7 {
                        try pipeline.reconcile(books: books.fetchAll())
                        guard let batch = try pipeline.createBatchFromPendingItems() else { throw TestRuntime.failure("Missing fixture batch") }
                        try db.write { db in
                            try db.execute(sql: "UPDATE import_pipeline_batches SET status='completed',stage='completed' WHERE id=?", arguments: [batch.id])
                        }
                    }
                }
            }
            let vectors = try SQLiteCoverVectorRepository(path: runtime.dataRoot.appending(path: "CoverVectors.sqlite").path)
            let query = FixtureCoverQuery()
            let feature = try query.featureQuery(forImageData: Data())
            try vectors.upsertVector(CoverFeatureVector(bookID: 1, coverHash: "fixture-cover",
                visionRevision: feature.visionRevision, elementType: feature.elementType, elementCount: feature.elementCount,
                featureData: feature.featureData))
            let service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                tagRepository: SQLiteTagRepository(dbQueue: db), searchRepository: SQLiteLibrarySearchRepository(dbQueue: db),
                importPipelineRepository: pipeline, coverVectorRepository: vectors, coverFeatureQueryGenerator: query,
                tagTranslationUpdateService: nil, coverCache: nil)
            model = NyaEHAppModel(catalog: CatalogStore(service: service))
            preferences = try AppPreferences.forHost(runtime)
            model.catalog.refresh()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(2)
        }
    }

    private static func insert(_ index: Int, date: Date, runtime: TestRuntime, books: SQLiteLibraryBookRepository) throws {
        let path = runtime.sourceRoot.appending(path: "QA-\(index).cbz").path
        let tags = switch index {
        case 1: #"["female:ink","female:paper"]"#
        case 2: #"["female:ink"]"#
        default: "[]"
        }
        _ = try books.insert(LibraryBook(title: "QA \(index)", hash: "qa-\(index)", filepath: path,
            tags: tags, posted: Int64(date.timeIntervalSince1970), createdAt: Int64(date.timeIntervalSince1970 * 1000) + Int64(index)))
    }

    var body: some Scene {
        Window("Search filters QA", id: "verification") {
            ContentView(appModel: model, preferences: preferences, developmentConfiguration: nil)
                .fileDialogDefaultDirectory(runtime.dataRoot.appending(path: "search-filters"))
                .task {
                    guard !started else { return }
                    started = true
                    await run()
                }
        }.defaultSize(width: 1120, height: 780)
    }

    @MainActor
    private func run() async {
        let folder = runtime.dataRoot.appending(path: "search-filters")
        var report = ["session": runtime.session]
        do {
            try runtime.writeReady()
            guard fresh else { return }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let window = try await wait("window") { NSApp.windows.first { $0.isVisible && $0.canBecomeKey } }
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXManualAccessibility"))
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
            if !NSApp.isActive {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                config.createsNewApplicationInstance = false
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
            }
            window.center()
            window.makeKeyAndOrderFront(nil)
            _ = try await wait("active QA window") { NSApp.isActive && window.isKeyWindow ? true : nil }
            let input = WindowInput(window: window)
            let pointerMonitor = input.isolatePointerPath {}
            defer { if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) } }
            let catalog = model.catalog
            func press(_ name: String, owner: WindowInput) async throws {
                let control = try await wait(name) { owner.find(name) }
                _ = owner.press(control)
                try await Task.sleep(for: .milliseconds(150))
            }
            func home() async throws {
                let table = try await wait("sidebar") {
                    window.contentView.flatMap { root in input.views(root).compactMap { $0 as? NSTableView }.first {
                        $0.bounds.width < 400 && $0.numberOfRows >= 4
                    }}
                }
                let rect = table.rect(ofRow: 1)
                input.click(at: table.convert(.init(x: rect.minX + 55, y: rect.midY), to: nil))
                try await Task.sleep(for: .milliseconds(350))
            }
            func results(_ ids: Set<String>) async throws {
                _ = try await wait("search results \(ids.sorted())") {
                    !catalog.isAdvancedSearchLoading && catalog.advancedSearchTotalCount == ids.count
                        && Set(catalog.advancedSearchResults.map(\.id)) == ids ? true : nil
                }
            }
            func openDay(_ count: Int) async throws {
                let day = try await wait("data for day with \(count) books") {
                    catalog.homeArrivalDays.first { $0.bookIDs.count == min(count, 7) && $0.hasMore == (count > 7) }
                }
                let dayID = "home-arrival-day-\(Int(day.id.timeIntervalSince1970))"
                let dayControl = try await wait(dayID) {
                    if let found = input.find(dayID) { return found }
                    if let scroll = input.mainScroll { input.scroll(scroll, vertical: -350) }
                    return nil
                }
                _ = input.press(dayControl)
                let link = count < 7 ? "home-arrival-day-link" : "home-arrival-overflow-link"
                _ = try await wait("visible cards, \(count)") {
                    let expected = day.bookIDs.prefix(6).map { "home-arrival-book-" + $0 }
                    let ids = input.elements(window).flatMap(input.strings).filter { $0.hasPrefix("home-arrival-book-") }
                    guard Set(ids) == Set(expected) else { return nil as Bool? }
                    let frames = (expected + [link]).compactMap { input.find($0, role: "AXButton") }.map(input.frame)
                    guard frames.count == expected.count + 1, frames.allSatisfy({ !$0.isEmpty }) else { return nil }
                    let ordered = zip(frames, frames.dropFirst()).allSatisfy {
                        $0.maxX <= $1.minX + 1 && abs($0.maxY - $1.maxY) < 3
                    }
                    return ordered ? true : nil
                }
                if count == 7 { try await WindowFrames.photograph(window, to: folder.appending(path: "seven-book-day.png")) }
                try await press(link, owner: input)
                _ = try await wait("expanded arrival dates") { input.find("search-date-from") }
                guard catalog.advancedSearchFilters == .arrivals(on: day.id) else { throw TestRuntime.failure("Wrong home day") }
                let ids = catalog.books.filter { SearchDay(Date(timeIntervalSince1970: Double($0.createdAt) / 1000)) == SearchDay(day.id) }.map(\.id)
                guard ids.count == count else { throw TestRuntime.failure("Fixture day count") }
                try await results(Set(ids))
            }
            for count in [1, 6, 7] {
                try await openDay(count)
                try await home()
            }
            try Self.insert(15, date: today, runtime: runtime, books: .init(dbQueue: db))
            catalog.refresh()
            try await openDay(8)
            let batches = catalog.importReviewHistory.sorted { $0.id < $1.id }
            guard batches.count == 2 else { throw TestRuntime.failure("Expected two batches") }
            let todaysIDs = Set((1...7).map(String.init) + ["15"])
            func check(_ condition: Bool, _ message: String) throws {
                if !condition { throw TestRuntime.failure(message) }
            }
            func height() async throws -> CGFloat {
                let header = try await wait("search header geometry") { input.find("search-header") }
                let height = input.frame(header).height
                try check(height > 40, "Header frame missing")
                return height
            }
            func buttonFrame(_ name: String) async throws -> CGRect {
                let button = try await wait(name) { input.find(name, role: "AXButton") }
                return input.frame(button)
            }
            func clickButton(_ name: String) async throws {
                let frame = try await buttonFrame(name)
                input.click(at: window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)))
            }
            func checkHeaderButtons(_ variant: String) async throws {
                let photo = try await buttonFrame(preferences.localizer.string(.coverImageSearchChoose))
                let tags = try await buttonFrame("search-tags-toggle")
                let save = try await buttonFrame(preferences.localizer.string(.saveSearch))
                let menu = try await buttonFrame(preferences.localizer.string(.savedSearches))
                let edge = abs(photo.maxX - tags.maxX)
                let center = abs(photo.midX - tags.midX)
                let sizes = [photo.width, photo.height, tags.width, tags.height, save.width, save.height, menu.height]
                let measurements = "photo=\(photo), tags=\(tags), save=\(save), menu=\(menu), edge=\(edge), center=\(center)"
                report["buttons-" + variant] = measurements
                try check(sizes.allSatisfy { abs($0 - 34) <= 1 } && abs(menu.width - 24) <= 1
                          && photo.midY > tags.midY && edge <= 1 && center <= 1
                          && abs(menu.minX - save.maxX - 1) <= 1, "Button layout (\(variant)): " + measurements)
            }
            func editDate(_ id: String, _ value: String, endKey: UInt16? = 36) async throws {
                let target = try await wait(id) { input.find(id, role: "AXTextField") }
                let frame = input.frame(target)
                input.click(at: window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)))
                // Give AppKit and SwiftUI one event turn to publish the focus transition before typing.
                try await Task.sleep(for: .milliseconds(100))
                guard let editor = window.firstResponder as? NSTextView else { throw TestRuntime.failure("Missing date field editor") }
                editor.selectAll(nil)
                if value.isEmpty { editor.deleteBackward(nil) }
                else { editor.insertText(value, replacementRange: editor.selectedRange()) }
                try await Task.sleep(for: .milliseconds(100))
                if let endKey { input.key(endKey, characters: endKey == 36 ? "\r" : "\t") }
                try await Task.sleep(for: .milliseconds(150))
            }
            for batch in batches {
                try await press(preferences.localizer.string(.importLibrary), owner: input)
                try await press("import-history", owner: input)
                let sheet = WindowInput(window: try await wait("history sheet") { window.attachedSheet })
                try await press("import-history-batch-\(batch.id)", owner: sheet)
                try await press("import-search-batch", owner: sheet)
                _ = try await wait("expanded history dates") { input.find("search-date-from") }
                try await results(todaysIDs)
                try check(catalog.advancedSearchFilters == .arrivals(on: today), "History route differs from home")
                try await press("search-date-filter", owner: input)
                try check(input.find("search-date-through") == nil, "Expected a collapsed date filter")
            }
            let collapsed = try await height()
            try await checkHeaderButtons("collapsed")
            try await press("search-date-filter", owner: input)
            let expanded = try await height()
            let current = SearchDay(today).inputText
            try await editDate("search-date-from", "", endKey: 48)
            try check(catalog.advancedSearchFilters.dates?.from == nil, "Tab must commit the empty lower bound")
            try await editDate("search-date-through", "")
            try await results(Set((1...15).map(String.init)))
            let empty = try await height()
            try await editDate("search-date-through", "2026-", endKey: nil)
            try check(catalog.advancedSearchFilters.dates == nil, "Partial typing submitted a range")
            try await editDate("search-date-through", "2026-02-30")
            _ = try await wait("invalid date feedback") { input.find("search-date-error") }
            try await results(Set((1...15).map(String.init)))
            try await editDate("search-date-through", current)
            catalog.advancedSearchText = "unsubmitted QA title"
            catalog.updateAdvancedSearchDraft()
            try await editDate("search-date-from", SearchDay(Calendar.current.date(byAdding: .day, value: 1, to: today)!).inputText)
            _ = try await wait("range order feedback") { input.find("search-date-error") }
            try check(catalog.advancedSearchFilters.dates?.from == nil, "Reversed dates changed the results")
            try await editDate("search-date-from", current)
            try await results(todaysIDs)
            try check(catalog.advancedSearchText == "unsubmitted QA title", "Date edit consumed the title draft")
            let applied = try await height()
            try check([expanded, empty, applied].allSatisfy { abs($0 - collapsed) <= 1 }, "Search header changed height")
            for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                window.appearance = NSAppearance(named: appearance)
                try await Task.sleep(for: .milliseconds(500))
                try await checkHeaderButtons(name)
                try await WindowFrames.photograph(window, to: folder.appending(path: "inline-dates-" + name + ".png"))
            }
            try await editDate("search-date-through", "")
            try await press("search-calendar-through", owner: input)
            let picker = try await wait("endpoint calendar") {
                NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:)).first { $0.find("search-calendar-today") != nil }
            }
            try await press("search-calendar-today", owner: picker)
            try check(catalog.advancedSearchFilters == .arrivals(on: today), "Calendar selection did not commit")
            let saved = SavedBookSearch(name: "QA saved arrival dates", query: "", scope: .all,
                                        filters: .arrivals(on: today), mode: .exact,
                                        sortKey: .added, sortDirection: .descending, layout: .card)
            preferences.saveSearch(saved)
            try await press("search-date-filter", owner: input)
            try await clickButton(preferences.localizer.string(.savedSearches))
            let savedMenu = try await wait("saved searches") {
                NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:)).first { $0.find(saved.name, role: "AXButton") != nil }
            }
            try await press(saved.name, owner: savedMenu)
            _ = try await wait("restored saved range expanded") { input.find("search-date-through") }
            try await results(todaysIDs)
            window.setContentSize(NSSize(width: 720, height: 740))
            try await Task.sleep(for: .milliseconds(300))
            try check(abs(try await height() - collapsed) <= 1, "Narrow search header wrapped")
            try await checkHeaderButtons("narrow")
            try await WindowFrames.photograph(window, to: folder.appending(path: "inline-dates-narrow.png"))
            report["narrowWindowWidth"] = String(describing: window.frame.width)
            let queryField = try await wait("native search field") {
                window.contentView.flatMap { input.views($0).compactMap { $0 as? NSSearchField }.first }
            }
            func typeQuery(_ text: String) async throws {
                window.makeFirstResponder(queryField)
                guard let editor = queryField.currentEditor() as? NSTextView else { throw TestRuntime.failure("Missing query editor") }
                editor.selectAll(nil)
                editor.insertText(text, replacementRange: editor.selectedRange())
                _ = try await wait("committed text " + text) { catalog.submittedSearchText == text ? true : nil }
            }
            // The narrow strip may now fit without scrolling after moving Mode to the toolbar.
            if let root = window.contentView,
               let strip = input.views(root).compactMap({ $0 as? NSScrollView }).first(where: {
                   (20...46).contains($0.bounds.height) && $0.bounds.width > 100
                   && ($0.documentView?.bounds.width ?? 0) > $0.contentSize.width + 5
               }) {
                input.scroll(strip, vertical: 0, horizontal: -140)
                _ = try await wait("horizontal scroll") { strip.contentView.bounds.origin.x > 1 ? true : nil }
                input.scroll(strip, vertical: 0, horizontal: 400)
            }
            guard let root = window.contentView,
                  let scopeButton = input.views(root).compactMap({ $0 as? SearchScopePopUpButton }).first,
                  let scopeMenu = scopeButton.menu else { throw TestRuntime.failure("Missing scope menu") }
            for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                window.appearance = NSAppearance(named: appearance)
                try await Task.sleep(for: .milliseconds(500))
                for scope in BookSearchScope.allCases {
                    guard let index = scopeMenu.items.firstIndex(where: { ($0.representedObject as? String) == scope.rawValue })
                    else { throw TestRuntime.failure("Missing scope item") }
                    scopeMenu.performActionForItem(at: index)
                    _ = try await wait(scope.rawValue) {
                        catalog.advancedSearchScope == scope && scopeButton.toolTip == preferences.localizer.string(scope.titleKey)
                            && scopeButton.iconView.image != nil ? true : nil
                    }
                    window.displayIfNeeded()
                    try await Task.sleep(for: .milliseconds(80))
                    let screen = try await WindowFrames.image(window)
                    let box = scopeButton.convert(scopeButton.bounds, to: nil).insetBy(dx: -6, dy: 0)
                    let crop = CGRect(x: box.minX, y: window.frame.height - box.maxY, width: box.width, height: box.height)
                    guard let icon = screen.cropping(to: crop), let png = NSBitmapImageRep(cgImage: icon).representation(using: .png, properties: [:])
                    else { throw TestRuntime.failure("Missing rendered icon") }
                    try png.write(to: folder.appending(path: "scope-\(name)-\(scope.rawValue).png"))
                }
            }
            scopeMenu.performActionForItem(at: scopeMenu.items.firstIndex(where: { ($0.representedObject as? String) == "all" })!)
            try await results(todaysIDs)
            window.setContentSize(NSSize(width: 1120, height: 780))
            try await Task.sleep(for: .milliseconds(250))
            let typeButton = try await wait("date type picker") { input.find("search-date-type") }
            var dateChoices: [String] = []
            let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard let menu = note.object as? NSMenu else { return }
                    RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                        dateChoices = menu.items.filter { $0.submenu == nil }.map(\.title)
                        menu.cancelTracking()
                    }
                }
            }
            input.click(at: window.convertPoint(fromScreen: CGPoint(x: input.frame(typeButton).midX, y: input.frame(typeButton).midY)))
            _ = try await wait("flat date menu") { dateChoices.isEmpty ? nil : true }
            NotificationCenter.default.removeObserver(observer)
            try check([SearchDateField.posted, .added].allSatisfy { dateChoices.contains(preferences.localizer.string($0.titleKey)) },
                      "Date types were not direct menu choices: \(dateChoices)")

            let picture = folder.appending(path: "seven-book-day.png")
            try await press(preferences.localizer.string(.coverImageSearchChoose), owner: input)
            let openPanel = try await wait("image file picker") {
                window.attachedSheet as? NSOpenPanel
            }
            _ = try await wait("fixture folder in file picker") {
                openPanel.directoryURL?.standardizedFileURL.path == folder.standardizedFileURL.path ? true : nil
            }
            try check(openPanel.allowedContentTypes == [.image] && !openPanel.allowsMultipleSelection, "Expected a single-image picker")
            // The system owns the file list outside this process. Verify the panel and the selected-URL path separately.
            openPanel.cancel(nil)
            _ = try await wait("image picker dismissed") { window.attachedSheet == nil ? true : nil }
            catalog.searchByCoverImage(at: picture, localizer: preferences.localizer)
            try await results(["1"])
            try check(catalog.isCoverImageSearchActive && catalog.coverImageSearchFileName == picture.lastPathComponent
                      && input.find("search-mode-exact") == nil, "Fixture URL did not enter image search")
            window.makeFirstResponder(queryField)
            guard let editor = queryField.currentEditor() as? NSTextView else { throw TestRuntime.failure("Missing marked-text editor") }
            editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
            try await Task.sleep(for: .milliseconds(500))
            try check(catalog.isCoverImageSearchActive && !catalog.submittedSearchText.contains("に"), "Marked text launched a search")
            editor.insertText("QA 15", replacementRange: editor.markedRange())
            try await results(["15"])
            try check(!catalog.isCoverImageSearchActive && queryField.currentEditor() != nil, "Typing did not leave cover search with focus")
            try await typeQuery("f:ink f:paper")
            try await results(["1"])
            try await press("search-mode-broad", owner: input)
            try await results(["1", "2"])
            try await press("search-mode-exact", owner: input)
            try await results(["1"])
            window.setContentSize(NSSize(width: 720, height: 740))
            try await Task.sleep(for: .milliseconds(300))
            try await checkHeaderButtons("narrow-tags-and-dates")
            try await clickButton(preferences.localizer.string(.saveSearch))
            _ = try await wait("bookmark saved the current tags") {
                preferences.savedSearches.first { $0.query == "f:ink f:paper" }
            }
            let wasExpanded = preferences.isAdvancedSearchFacetPanelExpanded
            for expected in [!wasExpanded, wasExpanded] {
                try await clickButton("search-tags-toggle")
                _ = try await wait("tag panel toggle") { preferences.isAdvancedSearchFacetPanelExpanded == expected ? true : nil }
            }
            try await WindowFrames.photograph(window, to: folder.appending(path: "live-search-toolbar.png"))
            report["liveSearch"] = "flat date menu, rendered nine scopes in light/dark at 720 pt, marked text, cover result to text, toolbar broad/exact"

            report["headerHeights"] = "collapsed=\(collapsed), expanded=\(expanded), empty=\(empty), applied=\(applied)"
            report["checks"] = "home 1/6/7/8, two same-day batches, date editing by Return/Tab/calendar, partial and invalid input, independent title draft, light/dark, narrow header"

        } catch {
            report["error"] = String(describing: error)
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) {
                try? await WindowFrames.photograph(window, to: folder.appending(path: "failure.png"))
                let input = WindowInput(window: window)
                try? JSONEncoder().encode(input.elements(window).flatMap(input.strings)).write(to: folder.appending(path: "controls.json"))
            }
        }
        try? JSONEncoder().encode(report).write(to: folder.appending(path: "result.json"), options: .atomic)
    }

    @MainActor
    private func wait<T>(_ label: String, read: () -> T?) async throws -> T {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let value = read() { return value }
            try await Task.sleep(for: .milliseconds(90))
        }
        throw TestRuntime.failure("Timed out waiting for " + label)
    }
}

private struct FixtureCoverQuery: CoverFeatureQueryGenerating {
    let visionRevision = 1

    func featureQuery(forImageData data: Data) throws -> CoverFeatureQuery {
        CoverFeatureQuery(visionRevision: visionRevision, elementType: 1, elementCount: 4,
                          featureData: [Float](repeating: 0, count: 4).withUnsafeBufferPointer { Data(buffer: $0) })
    }
}
