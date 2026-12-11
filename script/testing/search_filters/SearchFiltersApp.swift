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
    private let windowProbe = Bundle.main.object(forInfoDictionaryKey: "NyaEHWindowProbe") as? String ?? "search-filters"
    let fresh: Bool
    @State private var probeScheme: ColorScheme?
    @State private var reducedMotion = false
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
                                    runtime: runtime, books: books, categoryFixture: ["category-toolbar", "root-transitions", "search-covers"].contains(windowProbe))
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
                collectionRepository: SQLiteCollectionRepository(dbQueue: db),
                versionGroupRepository: SQLiteVersionGroupRepository(dbQueue: db),
                versionRecommendationRepository: SQLiteVersionRecommendationRepository(dbQueue: db),
                collectionRecommendationRepository: SQLiteCollectionRecommendationRepository(dbQueue: db),
                importPipelineRepository: pipeline, workCharacterRepository: SQLiteWorkCharacterRepository(dbQueue: db),
                workDetailRepository: SQLiteWorkDetailRepository(dbQueue: db),
                coverVectorRepository: vectors, coverFeatureQueryGenerator: query,
                tagTranslationUpdateService: nil, coverCache: nil)
            if ["management-toolbar", "root-transitions"].contains(windowProbe), fresh, let book = try books.fetch(id: 1) {
                _ = try service.setMarked(true, for: book)
                if windowProbe == "management-toolbar" { try service.addBook(book, to: service.createCollection(name: "QA Series")) }
            }
            if windowProbe == "search-covers", fresh {
                for var book in try books.fetchAll() {
                    guard let index = Int(book.id) else { throw TestRuntime.failure("Missing fixture ID") }
                    book.coverPath = try Self.fixtureCover(index, in: runtime.dataRoot)
                    book.pages = index + 10
                    book.rating = Double(35 + index % 15) / 10
                    _ = try books.update(book)
                }
                for members in [[1], [2, 3], [4, 5, 6, 7]] {
                    let series = try service.createCollection(name: "QA series " + String(members.count))
                    for id in members {
                        guard let book = try books.fetch(id: Int64(id)) else { throw TestRuntime.failure("Missing series fixture") }
                        try service.addBook(book, to: series)
                    }
                }
                let editions = try books.fetchAll().filter { ["13", "14"].contains($0.id) }.sorted { $0.id < $1.id }
                _ = try service.createVersionGroup(with: editions)
                try service.setPrimaryVersion(editions[0])
            }
            model = NyaEHAppModel(catalog: CatalogStore(service: service))
            UserDefaults.standard.set(["zh-Hans"], forKey: "AppleLanguages")
            preferences = try AppPreferences.forHost(runtime)
            model.catalog.refresh()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(2)
        }
    }

    private static func insert(_ index: Int, date: Date, runtime: TestRuntime, books: SQLiteLibraryBookRepository, categoryFixture: Bool = false) throws {
        let path = runtime.sourceRoot.appending(path: "QA-\(index).cbz").path
        let tags = switch index {
        case 1 where categoryFixture: #"["artist:painter","group:circle","parody:story","character:hero","female:ink","male:ink","mixed:color","location:city","other:ink"]"#
        case 1: #"["female:ink","female:paper"]"#
        case 2: #"["female:ink"]"#
        default: "[]"
        }
        _ = try books.insert(LibraryBook(title: "QA \(index)", hash: "qa-\(index)", filepath: path,
            tags: tags, posted: Int64(date.timeIntervalSince1970), createdAt: Int64(date.timeIntervalSince1970 * 1000) + Int64(index)))
    }

    private static func fixtureCover(_ index: Int, in directory: URL) throws -> String {
        // Saturated diagonal bands make the same cover identifiable beneath the toolbar glass.
        let cover = directory.appending(path: "qa-cover-\(index).png")
        let size = index == 12 ? NSSize(width: 240, height: 160) : NSSize(width: 160, height: 240)
        let image = NSImage(size: size, flipped: false) { frame in
            let colors: [NSColor] = [.systemIndigo, .systemOrange, .systemTeal, .systemPink]
            colors[index % colors.count].setFill()
            frame.fill()
            for (n, x) in [-150, -70, 10, 90].enumerated() {
                colors[(index + n + 1) % colors.count].setFill()
                let band = NSBezierPath()
                band.move(to: CGPoint(x: x, y: 0))
                band.line(to: CGPoint(x: x + 32, y: 0))
                band.line(to: CGPoint(x: x + 160, y: 240))
                band.line(to: CGPoint(x: x + 128, y: 240))
                band.close()
                band.fill()
            }
            return true
        }
        guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
              let png = bitmap.representation(using: .png, properties: [:]) else { throw TestRuntime.failure("Missing QA cover") }
        try png.write(to: cover)
        return cover.path
    }

    var body: some Scene {
        Window("Search filters QA", id: "verification") {
            ContentView(appModel: model, preferences: preferences,
                        developmentConfiguration: windowProbe == "root-transitions" ? .init(readerTestArchiveURL: runtime.sourceRoot.appending(path: "QA-1.cbz")) : nil,
                        environmentTitle: windowProbe == "search-filters" ? nil : runtime.name)
                .managedFocusAppearance()
                .tint(.pink)
                .preferredColorScheme(probeScheme)
                .environment(\._accessibilityReduceMotion, reducedMotion)
                .fileDialogDefaultDirectory(runtime.dataRoot.appending(path: "search-filters"))
                .task {
                    guard !started else { return }
                    started = true
                    await run()
                }
        }.defaultSize(width: 1120, height: 780)
        .commands {
            if windowProbe == "root-transitions" { NyaEHCommands(preferences: preferences, updateManager: nil) }
        }
    }

    @MainActor
    private func run() async {
        let folder = runtime.dataRoot.appending(path: windowProbe)
        var report = ["session": runtime.session]
        do {
            try runtime.writeReady()
            guard fresh else { return }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let window = try await wait("window") { NSApp.windows.first { $0.isVisible && $0.canBecomeKey } }
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXManualAccessibility"))
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
            window.center()
            let input = WindowInput(window: window)
            try await input.activateSearchTestWindow()
            let pointerMonitor = input.isolatePointerPath {}
            defer { if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) } }
            let catalog = model.catalog
            let toolbarProbe = SearchToolbarProbe(input: input, catalog: catalog, preferences: preferences, folder: folder) { scheme, reduced in
                probeScheme = scheme
                reducedMotion = reduced
            }
            if windowProbe != "search-filters" {
                if windowProbe == "search-covers" {
                    try await toolbarProbe.checkSearchCovers()
                    report["checks"] = "four layouts, saved cover layout, native title help, small landscape flip, keyboard, favorite, reduced motion, hover edition deck and change primary on back, grouped and individual editions, series member return, work and character cover backs"
                } else if windowProbe == "toolbar-resize" {
                    try await toolbarProbe.checkToolbarResize()
                    report["checks"] = "toolbar feedback and held presses, continuous resize, compact and overflow actions, navigation reversals, reduced motion, mode keyboard controls, docked editing and cover search"
                } else if windowProbe == "root-transitions" {
                    try await toolbarProbe.checkRootTransitions()
                    report["checks"] = "100 sidebar pairs, five representative round trips, native task button continuity, interrupted search, detail navigation, menu focus, reduced motion and overflow"
                } else if windowProbe == "management-toolbar" {
                    try await toolbarProbe.checkManagement()
                    report["checks"] = "management actions, candidate preferences, compact sheets, favorites, book detail and overflow"
                } else {
                    try await toolbarProbe.checkCategories()
                    report["checks"] = "category tabs, menus, layout, sidebar resizing, search, task center, overflow and return"
                }
                try JSONEncoder().encode(report).write(to: folder.appending(path: "result.json"), options: .atomic)
                return
            }
            func press(_ name: String, owner: WindowInput) async throws {
                if owner.window === window && window.attachedSheet == nil { try await input.activateSearchTestWindow() }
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
                table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
                _ = try await wait("home route after sidebar selection") { input.find("search-header") == nil ? true : nil }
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
            _ = try await wait("featured Home book") { input.find("home.feature.read") }
            try await toolbarProbe.checkHome()
            report["homeToolbar"] = "two separate capsules at 1120 and 720 points, individual hover, inert shuffle, task center and book detail navigation"
            for count in [1, 6, 7] {
                try await openDay(count)
                try check(input.find("home-shuffle") == nil, "Shuffle leaked into search")
                try await home()
                _ = try await wait("restored Home toolbar") { input.find("home-shuffle") }
            }
            try Self.insert(15, date: today, runtime: runtime, books: .init(dbQueue: db))
            for index in [1, 2, 3, 4, 5, 6, 7, 15] {
                let path = try Self.fixtureCover(index, in: folder)
                try await db.write { try $0.execute(sql: "UPDATE library_books SET cover_path=? WHERE id=?", arguments: [path, index]) }
            }
            catalog.refresh()
            try await openDay(8)
            try await toolbarProbe.checkDockedField()
            report["dockedSearch"] = "partial scroll and reversal, fast dock, wide and narrow layout, marked text, live result shrinkage and editor release"
            try await toolbarProbe.checkPinnedResultLayouts()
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
            func checkSearchTitleHidden() async throws {
                let header = try await wait("search header") { input.find("search-header") }
                let headerFrame = input.frame(header)
                let titleBand = CGRect(x: headerFrame.minX, y: window.frame.maxY - 48,
                                       width: headerFrame.width, height: 48)
                let visibleTitle = input.elements(window).contains { node in
                    input.strings(node).contains(preferences.localizer.string(.advancedSearch))
                        && titleBand.intersects(input.frame(node)) && input.frame(node).height < 40
                }
                try check(!visibleTitle && headerFrame.maxY <= titleBand.minY, "Search title visible or header under toolbar")
            }
            func clickButton(_ name: String) async throws {
                try await input.activateSearchTestWindow()
                let frame = try await buttonFrame(name)
                input.click(at: window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)))
            }
            func checkHeaderButtons(_ variant: String) async throws {
                let photo = try await buttonFrame(preferences.localizer.string(.coverImageSearchChoose))
                let tags = try await buttonFrame("search-tags-toggle")
                let pin = try await buttonFrame("search-pin-header")
                let save = try await buttonFrame(preferences.localizer.string(.saveSearch))
                let menu = try await buttonFrame(preferences.localizer.string(.savedSearches))
                let edge = abs(photo.maxX - pin.maxX)
                let center = abs(photo.midX - pin.midX)
                let sizes = [photo.width, photo.height, tags.width, tags.height, pin.width, pin.height, save.width, save.height, menu.height]
                let measurements = "photo=\(photo), tags=\(tags), save=\(save), menu=\(menu), edge=\(edge), center=\(center)"
                report["buttons-" + variant] = measurements
                try check(sizes.allSatisfy { abs($0 - 34) <= 1 } && abs(menu.width - 24) <= 1
                          && tags.maxX < pin.minX && abs(tags.midY - pin.midY) <= 1
                          && photo.midY > tags.midY && edge <= 1 && center <= 1
                          && abs(menu.minX - save.maxX - 1) <= 1, "Button layout (\(variant)): " + measurements)
            }
            @discardableResult
            func openDate(_ id: String) async throws -> NSTextView {
                try await input.activateSearchTestWindow()
                let target = try await wait(id) { input.find(id, role: "AXTextField") }
                let frame = input.frame(target)
                input.click(at: window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)))
                try await Task.sleep(for: .milliseconds(120))
                let point = window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
                let hit = window.contentView?.superview?.hitTest(point)
                let detail = "\(id) pinned=\(preferences.isAdvancedSearchHeaderPinned) screen=\(frame) hit=\(String(describing: hit)) focus=\(String(describing: window.firstResponder))"
                _ = try await wait("calendar under " + detail) { input.find("search-calendar-today") }
                guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
                    throw TestRuntime.failure("Calendar took focus from " + id)
                }
                return editor
            }
            func editDate(_ id: String, _ value: String, endKey: UInt16? = 36) async throws {
                let editor = try await openDate(id)
                editor.selectAll(nil)
                if value.isEmpty { editor.deleteBackward(nil) }
                else { editor.insertText(value, replacementRange: editor.selectedRange()) }
                try await Task.sleep(for: .milliseconds(100))
                if let endKey { input.key(endKey, characters: endKey == 36 ? "\r" : "\t") }
                try await Task.sleep(for: .milliseconds(150))
            }
            func dateFieldHasFocus(_ id: String) -> Bool {
                guard let field = input.find(id, role: "AXTextField"), let editor = window.firstResponder as? NSTextView else { return false }
                let fieldFrame = input.frame(field)
                let editorFrame = window.convertToScreen(editor.convert(editor.visibleRect, to: nil))
                return editor.isFieldEditor && editorFrame.contains(CGPoint(x: fieldFrame.midX, y: fieldFrame.midY))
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
            try await checkSearchTitleHidden()
            let collapsed = try await height()
            try await checkHeaderButtons("collapsed")
            try await press("search-date-filter", owner: input)
            let expanded = try await height()
            let current = SearchDay(today).inputText
            try await editDate("search-date-from", "", endKey: 48)
            try check(catalog.advancedSearchFilters.dates?.from == nil, "Tab must commit the empty lower bound")
            _ = try await wait("Tab focuses the end date") { dateFieldHasFocus("search-date-through") ? true : nil }
            input.key(48, characters: "\u{19}", flags: .shift, ignoringModifiers: "\t")
            _ = try await wait("Shift-Tab returns to start date") { dateFieldHasFocus("search-date-from") ? true : nil }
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
                probeScheme = name == "light" ? .light : .dark
                window.appearance = NSAppearance(named: appearance)
                try await Task.sleep(for: .milliseconds(500))
                try await checkHeaderButtons(name)
                try await WindowFrames.photograph(window, to: folder.appending(path: "inline-dates-" + name + ".png"))
            }
            try await editDate("search-date-through", "")
            let dateEditor = try await openDate("search-date-through")
            try await clickButton("search-calendar-next")
            try check(window.firstResponder === dateEditor && dateEditor.string.isEmpty
                      && catalog.advancedSearchFilters.dates?.through == nil, "Paging the calendar committed or stole focus")
            try await clickButton("search-calendar-previous")
            dateEditor.insertText("2026-", replacementRange: dateEditor.selectedRange())
            input.key(53, characters: "\u{1b}")
            _ = try await wait("escape closes calendar") { input.find("search-calendar-today") == nil ? true : nil }
            try check(window.firstResponder === dateEditor && dateEditor.string == "2026-"
                      && catalog.advancedSearchFilters.dates?.through == nil, "Escape discarded or committed draft")
            input.key(125, characters: "\u{f701}", flags: .option)
            _ = try await wait("option-down opens calendar") { input.find("search-calendar-today") }
            try await clickButton("search-calendar-day-" + current)
            _ = try await wait("picked day") { catalog.advancedSearchFilters == .arrivals(on: today) ? true : nil }
            try await openDate("search-date-through")
            try await clickButton("search-calendar-today")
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
            func focusQuery() async throws -> NSTextView {
                try await input.activateSearchTestWindow()
                let field = try await wait("visible query field") {
                    window.contentView?.superview.flatMap { root in
                        input.views(root).compactMap { $0 as? NSSearchField }.first {
                            $0.delegate is NativeSearchField.Coordinator && $0.window === window &&
                                !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty
                        }
                    }
                }
                input.click(at: field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil))
                return try await wait("focused query editor") {
                    guard let editor = field.currentEditor() as? NSTextView,
                          window.firstResponder === editor else { return nil }
                    return editor
                }
            }
            func typeQuery(_ text: String) async throws {
                let editor = try await focusQuery()
                editor.selectAll(nil)
                editor.insertText(text, replacementRange: editor.selectedRange())
                _ = try await wait("committed text " + text) { catalog.submittedSearchText == text ? true : nil }
            }
            // The narrow strip may now fit without scrolling after moving Mode to the toolbar.
            func currentStrip() -> NSScrollView? {
                guard let root = window.contentView else { return nil }
                return input.views(root).compactMap { $0 as? NSScrollView }.first {
                    $0.window === window && !$0.isHiddenOrHasHiddenAncestor
                        && (20...46).contains($0.bounds.height) && $0.bounds.width > 100
                        && ($0.documentView?.bounds.width ?? 0) > $0.contentSize.width + 5
                }
            }
            if let strip = currentStrip() {
                input.scroll(strip, vertical: 0, horizontal: -140)
                let scrolled = try await wait("horizontal scroll") {
                    currentStrip().flatMap { $0.contentView.bounds.origin.x > 1 ? $0 : nil }
                }
                input.scroll(scrolled, vertical: 0, horizontal: 400)
            }
            guard let root = window.contentView,
                  let scopeButton = input.views(root).compactMap({ $0 as? SearchScopePopUpButton }).first,
                  let scopeMenu = scopeButton.menu else { throw TestRuntime.failure("Missing scope menu") }
            for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                probeScheme = name == "light" ? .light : .dark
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
            let editor = try await focusQuery()
            editor.selectAll(nil)
            editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
            try await Task.sleep(for: .milliseconds(500))
            try check(catalog.isCoverImageSearchActive && !catalog.submittedSearchText.contains("に"), "Marked text launched a search")
            editor.insertText("QA-15.cbz", replacementRange: editor.markedRange())
            do {
                try await results(["15"])
            } catch {
                report["coverToText"] = "editor=\(editor.string), marked=\(editor.hasMarkedText()), draft=\(catalog.advancedSearchText), submitted=\(catalog.submittedSearchText), results=\(catalog.advancedSearchResults.map(\.id))"
                throw error
            }
            try check(!catalog.isCoverImageSearchActive && window.firstResponder === editor, "Typing did not leave cover search with focus")
            try await typeQuery("NoSuchBookInPinFixture")
            try await results([])
            for _ in 0..<2 {
                try await toolbarProbe.togglePin()
                _ = try await wait("visible empty result message") { input.find(preferences.localizer.string(.advancedSearchNoResults)) }
            }
            try await toolbarProbe.photo("pinned-empty-results")
            try await typeQuery("f:ink f:paper")
            try await results(["1"])
            try await press("search-mode-broad", owner: input)
            try await results(["1", "2"])
            try await press("search-mode-exact", owner: input)
            try await results(["1"])
            window.setContentSize(NSSize(width: 720, height: 740))
            try await Task.sleep(for: .milliseconds(300))
            try await checkHeaderButtons("narrow-tags-and-dates")
            // Finish the tag-suggestion interaction before exercising the bookmark button.
            if input.find("f:paper$") != nil {
                _ = try await focusQuery()
                input.key(53, characters: "\u{1b}")
                _ = try await wait("closed tag suggestions before saving") { input.find("f:paper$") == nil ? true : nil }
            }
            try await clickButton(preferences.localizer.string(.saveSearch))
            report["bookmarkInput"] = "draft=\(catalog.advancedSearchText), saved=\(preferences.savedSearches.map(\.query))"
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

            // This scenario moves the whole header. Finish checks using the original query editor first.
            window.makeFirstResponder(nil)
            try await Task.sleep(for: .milliseconds(180))
            func setDatePanelPinned(_ pinned: Bool) async throws {
                guard preferences.isAdvancedSearchHeaderPinned != pinned else { return }
                let oldField = window.contentView.flatMap { root in
                    input.views(root).compactMap { $0 as? NSSearchField }.first { $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
                }
                try await press("search-pin-header", owner: input)
                _ = try await wait("date header moved to its new scroll container") {
                    preferences.isAdvancedSearchHeaderPinned == pinned && oldField?.window == nil
                        && input.find("search-date-from", role: "AXTextField") != nil ? true : nil
                }
            }
            let initiallyPinned = preferences.isAdvancedSearchHeaderPinned
            for pinned in [initiallyPinned, !initiallyPinned] {
                try await setDatePanelPinned(pinned)
                for end in ["from", "through"] {
                    try await openDate("search-date-" + end)
                    let top = try await buttonFrame("search-calendar-previous")
                    let bottom = try await buttonFrame("search-calendar-today")
                    try check(window.frame.contains(top) && window.frame.contains(bottom), "Clipped narrow calendar")
                    if end == "through" && pinned {
                        try await WindowFrames.photograph(window, to: folder.appending(path: "inline-date-calendar.png"))
                    }
                    input.key(53, characters: "\u{1b}")
                    _ = try await wait("narrow calendar closes") { input.find("search-calendar-today") == nil ? true : nil }
                }
            }
            try await setDatePanelPinned(initiallyPinned)

            try await toolbarProbe.run()
            catalog.searchByCoverImage(at: picture, localizer: preferences.localizer)
            try await results(["1"])
            _ = try await wait("cover search toolbar") {
                let items = Set(window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [])
                return catalog.isCoverImageSearchActive && items.contains("search-grouping") && items.isDisjoint(with: [
                    "search-mode-broad", "search-mode-exact", "search-sort-menu", "search-sort-direction"
                ]) ? true : nil
            }
            try await checkSearchTitleHidden()
            let pinned = preferences.isAdvancedSearchHeaderPinned
            let individual = catalog.advancedSearchShowsIndividualBooks
            for expected in [!pinned, pinned] {
                try await toolbarProbe.togglePin()
                try await toolbarProbe.openFirstPinnedResult()
                _ = try await wait("cover panel pin") { preferences.isAdvancedSearchHeaderPinned == expected ? true : nil }
                try await Task.sleep(for: .milliseconds(300))
            }
            for expected in [!individual, individual] {
                try await press("search-grouping", owner: input)
                _ = try await wait("cover search grouping") { catalog.advancedSearchShowsIndividualBooks == expected ? true : nil }
            }
            try await WindowFrames.photograph(window, to: folder.appending(path: "toolbar-cover-search.png"))
            // Make a real series after the individual-book fixture checks have finished.
            catalog.createCollection(localizer: preferences.localizer)
            await catalog.waitForOrganizationMutations()
            guard let series = catalog.collections.first, let one = catalog.book(id: "1"), let two = catalog.book(id: "2")
            else { throw TestRuntime.failure("Missing series fixture") }
            catalog.addBooks([one, two], to: series)
            await catalog.waitForOrganizationMutations()
            catalog.advancedSearchResultLayout = .card
            catalog.advancedSearchShowsIndividualBooks = false
            catalog.advancedSearchText = "f:ink"
            catalog.submitAdvancedSearch(isTagTranslationEnabled: false)
            _ = try await wait("series search result") { catalog.advancedSearchDisplayItems.first { $0.id == "collection.\(series.id)" } }
            if !preferences.isAdvancedSearchHeaderPinned { try await toolbarProbe.togglePin() }
            let seriesCard = try await wait("series card") { input.find(series.name, prefix: true, role: "AXButton") }
            _ = input.press(seriesCard)
            func seriesPopover() -> WindowInput? {
                NSApp.windows.filter { $0.isVisible && $0 !== window }.map(WindowInput.init(window:)).first {
                    $0.find(preferences.localizer.string(.searchSeriesDetails)) != nil
                }
            }
            let popover = try await wait("series members under pinned header", read: seriesPopover)
            let member = try await wait("first series member") { popover.find("QA 1", prefix: true, role: "AXButton") }
            _ = popover.press(member)
            try await press("detail.back", owner: input)
            _ = try await wait("restored series at its visible card", read: seriesPopover)
            report["pinChecks"] = "detail round trips across all search layouts, rapid toggles, narrow panel scrolling, empty and cover results, series popover restoration"
            report["dateCalendar"] = "field remains editable, month browsing, day/today selection, Escape, Option-Down, Tab/Shift-Tab, narrow pinned and scrolling headers, pink accent"
            report["toolbar"] = "title hidden in text and cover search, wide, compact and overflow actions, keyboard selection, hover, light/dark, text and cover panel pins"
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
