import AppKit
import SwiftUI
import GRDB
@testable import NyaEHCore

@MainActor @Observable
private final class ProbeAppearance {
    var reducedMotion = false
    var dark = false
    var taskPanel = false
}

/// Uses real archived files, the persisted import batch, and the shipping review page.
@main
struct ImportReviewApp: App {
    let runtime: TestRuntime
    let model: NyaEHAppModel
    let preferences: AppPreferences
    let database: DatabaseQueue
    private let http: ProbeGalleryHTTP
    private let appearance = ProbeAppearance()
    @State private var pageSize = 5
    @State private var started = false
    let configuration = MetadataBatchConfiguration(fetchConfiguration: .init(), minDelaySeconds: 0, maxDelaySeconds: 0, retryCount: 0)

    init() {
        do {
            guard let runtime = try TestRuntime.current.get(), runtime.profile == "qa", runtime.host == "swiftpm",
                  Bundle.main.object(forInfoDictionaryKey: "NyaEHImportReviewProbe") as? Bool == true
            else { throw TestRuntime.failure("Use verify.sh import-review") }
            self.runtime = runtime
            let db = try DatabaseQueue(path: runtime.dataRoot.appending(path: "NyaEH.sqlite").path)
            database = db
            try DatabaseMigrator.nyaeh.migrate(db)
            let books = SQLiteLibraryBookRepository(dbQueue: db)
            preferences = try AppPreferences(projectPreferencesAt: runtime.dataRoot.appending(path: "Preferences.plist"),
                                             runtime: runtime)
            if try books.fetchAll().isEmpty {
                try preferences.setLibraryRoot(url: runtime.sourceRoot)
                preferences.isCoverSimilarityVersionRecommendationEnabled = false
                preferences.isSemanticSeriesRecommendationEnabled = false
                let scanner = LibraryScannerService(repository: books)
                guard try scanner.scan(rootURL: runtime.sourceRoot).inserted == 10 else {
                    throw TestRuntime.failure("Expected ten scanned ZIP/CBZ archives")
                }
            }
            let namesByHash = Dictionary(uniqueKeysWithValues: try books.fetchAll().map {
                ($0.hash, URL(fileURLWithPath: $0.filepath).deletingPathExtension().lastPathComponent)
            })
            let versions = SQLiteVersionGroupRepository(dbQueue: db)
            http = ProbeGalleryHTTP(namesByHash: namesByHash)
            let service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                tagRepository: SQLiteTagRepository(dbQueue: db), searchRepository: SQLiteLibrarySearchRepository(dbQueue: db),
                collectionRepository: SQLiteCollectionRepository(dbQueue: db), versionGroupRepository: versions,
                versionRecommendationRepository: SQLiteVersionRecommendationRepository(dbQueue: db),
                collectionRecommendationRepository: SQLiteCollectionRecommendationRepository(dbQueue: db),
                importPipelineRepository: SQLiteImportPipelineRepository(dbQueue: db),
                metadataFetchService: GalleryMetadataFetchService(httpClient: http),
                tagTranslationUpdateService: nil, coverCache: nil)
            model = NyaEHAppModel(catalog: CatalogStore(service: service))
            model.catalog.refresh()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(2)
        }
    }

    var body: some Scene {
        Window("Import review QA", id: "verification") {
            ImportLibraryView(store: model.taskCenter, preferences: preferences, metadataBatchConfiguration: configuration,
                titleDisplayMode: .originalTitle, pageSize: $pageSize, localizer: .init(language: .en),
                onSelect: { _ in }, onSearchArrivals: { dates in model.catalog.openFilteredBookSearch(dates, isTagTranslationEnabled: false) }, onOpenVersionReview: {}, onOpenCollectionReview: {})
                .toolbar {
                    ToolbarItem(placement: .automatic) {
                        TaskCenterToolbarButton(store: model.taskCenter, isPresented: Binding(
                            get: { appearance.taskPanel }, set: { appearance.taskPanel = $0 }
                        ), localizer: .init(language: .en))
                    }
                }
                .preferredColorScheme(appearance.dark ? .dark : .light)
                .environment(\._accessibilityReduceMotion, appearance.reducedMotion)
                .task {
                    guard !started else { return }
                    started = true
                    await ImportReviewProbe(runtime: runtime, catalog: model.catalog, preferences: preferences,
                                            database: database, http: http, appearance: appearance).run()
                }
        }.defaultSize(width: 1100, height: 760)
    }
}

private actor ProbeGalleryHTTP: GalleryMetadataHTTPClient {
    let namesByHash: [String: String]
    private(set) var requestCount = 0
    private var holdSearch = false
    private var failFirstGalleryEightPreview = true

    init(namesByHash: [String: String]) { self.namesByHash = namesByHash }
    func holdSearches(_ hold: Bool) { holdSearch = hold }
    // Seven real images per archive. Galleries 1–8 cover 0, ±1, ±5, ±6 and unknown.
    static let pageCounts: [Int: Int] = [1: 7, 2: 8, 3: 6, 4: 12, 5: 2, 6: 13, 7: 1, 91: 7, 92: 7]

    func data(for request: URLRequest, proxySettings: NetworkProxySettings) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        requestCount += 1
        while holdSearch { try await Task.sleep(for: .milliseconds(30)) }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if request.httpMethod == "POST", let body = request.httpBody,
           let values = try JSONSerialization.jsonObject(with: body) as? [String: Any],
           let entries = values["gidlist"] as? [[Any]] {
            let rows: [[String: Any]] = entries.compactMap { entry in
                guard let id = entry.first as? Int, let token = entry.last as? String else { return nil }
                if id == 8 && failFirstGalleryEightPreview {
                    failFirstGalleryEightPreview = false
                    return ["gid": id, "error": "Fixture gallery temporarily unavailable"]
                }
                var row: [String: Any] = ["gid": id, "token": token, "title": "Gallery " + String(id), "tags": ["language:english"]]
                if let pages = Self.pageCounts[id] { row["filecount"] = pages }
                if id == 1 { row["title_jpn"] = namesByHash.values.first { $0.hasPrefix("QA-01") }?.components(separatedBy: " [").first }
                return row
            }
            return (try JSONSerialization.data(withJSONObject: ["gmetadata": rows]), response)
        }
        let terms = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let hash = terms.first { $0.name == "f_shash" }?.value
        let keyword = terms.first { $0.name == "f_search" }?.value
        var matches = ""
        let n = hash.flatMap { namesByHash[$0] }.flatMap { Int($0.dropFirst(3).prefix(2)) }
        if let n, (1...8).contains(n) {
            matches = "<a href=\"/g/\(n)/t\(n)/\">Gallery \(n)</a>"
        } else if n == 9 || keyword == "QA-09" {
            let next = terms.contains { $0.name == "next" }
            let ids = next ? Array(97...98) : Array(91...97)
            matches = ids.map { "<a href=\"/g/\($0)/t\($0)/\">Gallery \($0)</a>" }.joined()
            if n == 9 && !next {
                matches += "<a rel=\"next\" href=\"?f_shash=\(hash!)&amp;next=2\">Next</a>"
            }
        }
        return (Data(("<html><body>" + matches + "</body></html>").utf8), response)
    }
}

@MainActor
private struct ImportReviewProbe {
    let runtime: TestRuntime
    let catalog: CatalogStore
    let preferences: AppPreferences
    let database: DatabaseQueue
    let http: ProbeGalleryHTTP
    let appearance: ProbeAppearance

    func run() async {
        let folder = runtime.dataRoot.appending(path: "import-review")
        let partial = folder.appending(path: "partial.json")
        let result = folder.appending(path: "result.json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try runtime.writeReady()
            // Reopening a previously completed/failed QA session is for inspection only.
            guard !FileManager.default.fileExists(atPath: result.path) else { return }
            let window = try await wait("own window") { NSApp.windows.first { $0.isVisible && $0.canBecomeKey } }
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXManualAccessibility"))
            NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
            window.makeKeyAndOrderFront(nil)
            let input = WindowInput(window: window)
            func button(_ id: String) async throws -> NSObject {
                try await wait(id) {
                    let owner = window.attachedSheet.map(WindowInput.init(window:)) ?? input
                    if let button = owner.find(id, role: "AXButton") { return button }
                    if let scroll = owner.mainScroll {
                        let topActions = ["import-confirm-batch", "import-show-pending", "import-locate-processing", "import-pause", "import-start"]
                        owner.scroll(scroll, vertical: topActions.contains(id) ? 200 : -150)
                    }
                    return nil
                }
            }
            func press(_ id: String) async throws {
                let control = try await button(id)
                guard input.press(control) else { throw TestRuntime.failure("Disabled QA action: " + id) }
                try await Task.sleep(for: .milliseconds(150))
            }
            func openHistory() async throws -> NSWindow {
                let control = try await button("import-history")
                // Native toolbar items can return false from AXPress after successfully presenting a sheet.
                _ = input.press(control)
                return try await wait("history sheet") { window.attachedSheet }
            }
            // A locked display can deny capture while the window still accepts local control
            // input. Finish independent checks and preserve the visual failure in the result.
            var visualFailure: Error?
            func capture(_ name: String) async {
                guard visualFailure == nil else { return }
                do { try await WindowFrames.photograph(window, to: folder.appending(path: name)) }
                catch { visualFailure = error }
            }
            var page = 1
            func goTo(_ member: ImportReviewMember) async throws {
                guard let index = catalog.books.firstIndex(where: { $0.databaseID == member.bookID }) else {
                    throw TestRuntime.failure("Fixture disappeared")
                }
                let target = index / 5 + 1
                while page != target {
                    let step = page < target ? 1 : -1
                    let direction = step > 0 ? "Next" : "Previous"
                    // The expanded candidate list has its own Next and Previous buttons.
                    let footer = try await wait("book list " + direction) {
                        input.elements(window).first { node in
                            let labels = input.strings(node)
                            return input.isButton(node) && labels.contains(direction)
                                && !labels.contains(where: { $0.hasPrefix("import-inline-") })
                        }
                    }
                    guard input.press(footer) else { throw TestRuntime.failure("Cannot page the book list") }
                    page += step
                    try await Task.sleep(for: .milliseconds(150))
                }
            }
            if !FileManager.default.fileExists(atPath: partial.path) {
                try await verifyTaskPanel(input, expectedCount: 0, folder: folder)
                // Completed synthetic batch from a legacy library with deleted detail rows.
                try await database.write { db in
                    try db.execute(sql: """
                        INSERT INTO import_pipeline_batches(status,stage,total_count,deleted_count,created_at,updated_at,completed_at)
                        VALUES ('completed','completed',20,1,1590000000000,1590000000100,1590000000100)
                        """)
                }
                catalog.reloadImportPipeline()
                try await verifyTaskPanel(input, expectedCount: 1, folder: folder)
                await http.holdSearches(true)
                try await press("import-start")
                let firstActive = try await wait("first processing book") { catalog.processingImportBookID }
                do {
                    try await verifyPhaseMotion(input)
                    try await verifyTaskPanel(input, expectedCount: 2, folder: folder)
                } catch { visualFailure = error }
                guard let firstIndex = catalog.books.firstIndex(where: { $0.databaseID == firstActive }),
                      let away = catalog.importReviewMembers.first(where: { member in
                          catalog.books.firstIndex(where: { $0.databaseID == member.id }).map { $0 / 5 != firstIndex / 5 } == true
                      }) else { throw TestRuntime.failure("Missing second inbox page") }
                try await goTo(away)
                guard let waitingRow = input.find("import-inline-row-\(away.id)"),
                      input.strings(waitingRow).contains(where: { $0.contains("Waiting for Metadata") }),
                      input.find("import-inline-row-\(firstActive)") == nil else {
                    throw TestRuntime.failure("Processing unexpectedly changed the inspected page")
                }
                try await press("import-locate-processing")
                page = firstIndex / 5 + 1
                let activeRow = try await wait("visible processing row after locating") {
                    input.find("import-inline-row-\(firstActive)").flatMap { input.strings($0).contains(where: { $0.contains("Fetching Metadata") }) ? $0 : nil }
                }
                do { try await verifyProcessingAppearance(activeRow, input: input, folder: folder) }
                catch { visualFailure = error }
                try await press("import-pause")
                _ = try await wait("pause clears current book") { catalog.processingImportBookID == nil && !catalog.isProcessingImportPipeline ? true : nil }
                try await press("import-start")
                _ = try await wait("restart tracks active book") { catalog.processingImportBookID }
                await http.holdSearches(false)
                _ = try await wait("ten scanned books ready to review") {
                    catalog.importReviewMembers.count == 10 && !catalog.isProcessingImportPipeline
                        && catalog.importPipelineSnapshot.activeBatch?.status == .waitingForReview ? true : nil
                }
                let members = catalog.importReviewMembers.sorted { $0.book.filepath < $1.book.filepath }
                guard members.allSatisfy({ $0.book.fileCount == 7 }),
                      members.prefix(8).map(\.pageComparison.kind) == [.equal,.near,.near,.near,.near,.far,.far,.unknown],
                      members.filter({ $0.automaticCandidate != nil }).count == 5 else {
                    throw TestRuntime.failure("Scanned page-count rules did not match the mocked gallery")
                }
                let first = members[0]
                func checkState(_ member: ImportReviewMember, _ key: L10nKey) async throws {
                    try await goTo(member)
                    let label = AppLocalizer(language: .en).string(key)
                    _ = try await wait("row state " + label) {
                        input.find("import-inline-row-\(member.id)").flatMap { input.strings($0).contains(where: { $0.contains(label) }) ? true : nil }
                    }
                }
                try await checkState(members[7], .importWorkflowNeedsAttention)
                guard input.find("import-inline-request-error-\(members[7].id)") != nil else { throw TestRuntime.failure("Missing row error") }
                try await checkState(members[8], .reviewChoose)
                try await checkState(members[9], .reviewUnmatched)
                try await checkState(first, .inlineCanAutoConfirm)
                try await goTo(first)
                try await press("import-inline-copy-local-\(first.id)")
                let filename = URL(fileURLWithPath: first.book.filepath).deletingPathExtension().lastPathComponent
                guard ImportTitleClipboard.pasteboard.string(forType: .string) == filename else { throw TestRuntime.failure("Local title was truncated") }
                try await press("import-inline-copy-gallery-\(first.id)")
                guard ImportTitleClipboard.pasteboard.string(forType: .string) == filename.components(separatedBy: " [").first else {
                    throw TestRuntime.failure("Best-matching Japanese title was not copied intact")
                }
                ImportTitleClipboard.pasteboard.releaseGlobally()
                try await press("import-inline-toggle-\(first.id)")
                let beforeFill = await http.requestCount
                try await press("import-inline-fill-title-\(first.id)")
                guard let field = input.find("import-inline-search-field-\(first.id)"),
                      input.strings(field).contains(filename),
                      let editor = window.firstResponder as? NSTextView, editor.string == filename,
                      await http.requestCount == beforeFill else {
                    throw TestRuntime.failure("Fill title must focus the complete local filename without fetching")
                }
                try await press("import-inline-toggle-\(first.id)")
                await capture("inbox.png")
                let disabled = try await button("import-confirm-batch")
                guard input.isEnabled(disabled) == false else {
                    throw TestRuntime.failure("Unresolved books on the other page must block confirmation")
                }
                for member in members[5...7] {
                    try await goTo(member)
                    if member.id == members[7].id {
                        let previousCount = await http.requestCount
                        ImportTitleClipboard.copy("https://e-hentai.org/g/8/t8/")
                        try await press("import-inline-paste-\(member.id)")
                        _ = try await wait("pasted gallery evidence") {
                            catalog.importReviewMembers.first { $0.id == member.id }?.search?.candidates.first {
                                $0.evidence.contains("manualURL")
                            }
                        }
                        guard await http.requestCount == previousCount + 1 else {
                            throw TestRuntime.failure("Pasting a gallery URL did not take the direct detail path")
                        }
                    }
                    try await press("import-inline-accept-\(member.id)")
                }
                let ambiguous = members[8]
                try await goTo(ambiguous)
                try await press("import-inline-toggle-\(ambiguous.id)")
                let initialCount = await http.requestCount
                guard ambiguous.search?.candidates.count == 7, ambiguous.search?.isComplete == false else {
                    throw TestRuntime.failure("Initial search fetched later site pages")
                }
                try await press("import-inline-fill-title-\(ambiguous.id)")
                let customQuery = "QA edited keyword"
                guard let editor = window.firstResponder as? NSTextView else { throw TestRuntime.failure("Missing keyword editor") }
                editor.selectAll(nil)
                editor.insertText(customQuery, replacementRange: editor.selectedRange())
                try await press("import-inline-next-\(ambiguous.id)")
                let outside = catalog.books.enumerated().first { $0.offset / 5 + 1 != page }?.element.databaseID
                guard let other = members.first(where: { $0.id == outside }) else { throw TestRuntime.failure("Missing other book page") }
                try await goTo(other)
                try await goTo(ambiguous)
                guard let field = input.find("import-inline-search-field-\(ambiguous.id)"),
                      input.strings(field).contains(customQuery),
                      let pageLabel = input.find("import-inline-candidate-page-\(ambiguous.id)"),
                      input.strings(pageLabel).contains("2 / 2") else {
                    throw TestRuntime.failure("Returning to the book lost the search field or candidate page")
                }
                try await press("import-inline-prev-\(ambiguous.id)")
                guard await http.requestCount == initialCount else { throw TestRuntime.failure("Local candidate paging fetched from the site") }
                try await press("import-inline-search-submit-\(ambiguous.id)")
                _ = try await wait("submitted edited keyword") {
                    catalog.importReviewMembers.first { $0.id == ambiguous.id && $0.search?.queries.contains(customQuery) == true }
                }
                guard await http.requestCount == initialCount + 1 else { throw TestRuntime.failure("Keyword submission used unexpected requests") }
                let searchID = "import-inline-search-field-\(ambiguous.id)"
                _ = try await wait("showing expanded comparison") {
                    guard let field = input.find(searchID), let scroll = input.mainScroll else { return nil as Bool? }
                    let offset = window.frame.maxY - 165 - input.frame(field).midY
                    if abs(offset) < 60 { return true }
                    let before = scroll.contentView.bounds.origin.y
                    input.scroll(scroll, vertical: Int32(-min(280, max(-280, offset))))
                    return scroll.contentView.bounds.origin.y == before ? true : nil
                }
                await capture("candidates.png")
                try await press("import-inline-load-more-\(ambiguous.id)")
                let loaded = try await wait("one additional unique gallery") {
                    catalog.importReviewMembers.first { $0.id == ambiguous.id && $0.search?.candidates.count == 8 && !catalog.isProcessingImportPipeline }
                }
                let chosen = loaded.rankedCandidates[5]
                let chooseID = "import-inline-select-\(ambiguous.id)-\(chosen.id)"
                if input.find(chooseID) == nil { try await press("import-inline-next-\(ambiguous.id)") }
                try await press(chooseID)
                guard catalog.importReviewMembers.count(where: \.isReady) == 9,
                      catalog.books.allSatisfy({ $0.url == nil }), catalog.importPipelineSnapshot.activeBatch?.stage == .metadata else {
                    throw TestRuntime.failure("Decisions did not remain drafts")
                }
                try JSONEncoder().encode(["session": runtime.session, "chosen": chosen.id, "checks": "edited keyword and candidate page retained across outer pages, local paging sends no requests, submitting keyword fetches once, next site page deduplicated"]).write(to: folder.appending(path: "candidate-comparison.json"), options: .atomic)
                try await goTo(first)
                do { try await verifyCover(first.id, input: input) }
                catch { visualFailure = visualFailure ?? error }
                try await goTo(ambiguous)
                let priorOffset = input.mainScroll?.contentView.bounds.origin.y ?? 0
                let activeSheet = try await openHistory()
                let timeline = WindowInput(window: activeSheet)
                guard let batch = catalog.importPipelineSnapshot.activeBatch else { throw TestRuntime.failure("Missing active batch") }
                guard let firstID = catalog.importReviewMembers.first?.id else { throw TestRuntime.failure("Empty activity") }
                let liveRow = "import-member-\(firstID)"
                _ = try await wait("active timeline members") { timeline.find(liveRow) }
                let activeNode = try await wait("active timeline node") { timeline.find("import-history-batch-\(batch.id)", role: "AXButton") }
                _ = timeline.press(activeNode)
                timeline.key(123, characters: "\u{f702}")
                _ = try await wait("left arrow selected the older batch") {
                    timeline.find(liveRow) == nil ? true : nil
                }
                catalog.reloadImportPipeline()
                guard timeline.find(liveRow) == nil else { throw TestRuntime.failure("Refresh moved timeline selection") }
                timeline.key(124, characters: "\u{f703}")
                _ = try await wait("right arrow returned to current batch") { timeline.find(liveRow) }
                let close = try await button("import-close-history")
                _ = input.press(close)
                _ = try await wait("closing history sheet") { window.attachedSheet == nil ? true : nil }
                guard abs(priorOffset - (input.mainScroll?.contentView.bounds.origin.y ?? 0)) < 3,
                      input.find("import-inline-toggle-\(ambiguous.id)") != nil else {
                    throw TestRuntime.failure("History did not return to the same list page and position")
                }
                var checkpoint = ["session": runtime.session, "chosen": chosen.id]
                if let visualFailure { checkpoint["visualError"] = visualFailure.localizedDescription }
                try JSONEncoder().encode(checkpoint).write(to: partial, options: .atomic)
            } else {
                let saved = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: partial))
                guard let chosen = saved["chosen"] else { throw TestRuntime.failure("Missing saved gallery") }
                guard catalog.importReviewMembers.count(where: \.isReady) == 9,
                      catalog.importReviewMembers.contains(where: { $0.decision == .selected(chosen) }),
                      catalog.books.allSatisfy({ $0.url == nil }) else { throw TestRuntime.failure("Restart lost draft decisions") }
                guard let unresolved = catalog.importReviewMembers.first(where: { !$0.isReady }) else { throw TestRuntime.failure("Missing undecided book") }
                try await press("import-show-pending")
                let previousCount = await http.requestCount
                ImportTitleClipboard.copy("invalid synthetic URL")
                try await press("import-inline-paste-\(unresolved.id)")
                guard input.find("import-inline-paste-error-\(unresolved.id)") != nil,
                      await http.requestCount == previousCount,
                      catalog.importReviewMembers.first(where: { $0.id == unresolved.id }) == unresolved else {
                    throw TestRuntime.failure("Invalid paste must explain the error and preserve the draft")
                }
                try await chooseLocalOnly(unresolved.id, input: input)
                _ = try await wait("menu chose local metadata") {
                    catalog.importReviewMembers.first { $0.id == unresolved.id && $0.decision == .localOnly }
                }
                guard let bookmark = preferences.libraryRootBookmarkData,
                      let batch = catalog.importPipelineSnapshot.activeBatch,
                      try preferences.resolvedLibraryRootURL()?.standardizedFileURL == runtime.sourceRoot else {
                    throw TestRuntime.failure("Restart did not resolve the persisted library bookmark")
                }
                let drafts = try catalog.historyMembers(batchID: batch.id)
                preferences.libraryRootBookmarkData = Data("invalid QA bookmark".utf8)
                try await press("import-confirm-batch")
                let expectedError = AppLocalizer(language: .en).string(.savedLibraryFolderUnavailable)
                _ = try await wait("visible bookmark recovery message") { input.find(expectedError) }
                guard try catalog.historyMembers(batchID: batch.id) == drafts,
                      catalog.importPipelineSnapshot.activeBatch == batch,
                      !catalog.isProcessingImportPipeline,
                      try await database.read({ try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM book_gallery_bindings") }) == 0
                else { throw TestRuntime.failure("Invalid bookmark changed the review batch or committed metadata") }
                // Restore the bytes written by the first process, without choosing the folder again.
                preferences.libraryRootBookmarkData = bookmark
                let confirm = try await button("import-confirm-batch")
                guard input.press(confirm) else { throw TestRuntime.failure("Cannot confirm restored batch") }
                _ = input.press(confirm)
                _ = try await wait("completed batch") {
                    catalog.importReviewHistory.first?.status == .completed && !catalog.isProcessingImportPipeline ? true : nil
                }
                appearance.dark = true
                // Committing gallery tags also launches the real work/character index job.
                _ = try await wait("organization of finished task cards") {
                    let cards = catalog.taskCenterSnapshots(localizer: .init(language: .en))
                    return cards.count == 3 && cards.allSatisfy { $0.state == .completed }
                        && cards.filter { $0.kind == .importPipeline }.count == 2
                        && cards.contains { $0.kind == .workCharacterIndex } ? true : nil
                }
                try await verifyTaskPanel(input, expectedCount: 3, folder: folder, dark: true)
                let sheet = try await openHistory()
                let owner = WindowInput(window: sheet)
                let history = try catalog.historyMembers(batchID: catalog.importReviewHistory[0].id)
                guard catalog.importReviewHistory.count == 2, catalog.importReviewHistory.first?.id == batch.id, history.count == drafts.count,
                      input.find(expectedError) == nil,
                      let automatic = history.first(where: { $0.confirmationSource == .automaticBatch }),
                      let individual = history.first(where: { $0.decision == .selected(chosen) }),
                      history.filter({ $0.confirmationSource == .automaticBatch }).count == 5,
                      individual.confirmationSource == .individual, catalog.books.filter({ $0.url != nil }).count == 9 else {
                    throw TestRuntime.failure("Final history mismatch")
                }
                try await press("import-member-\(automatic.id)")
                _ = try await wait("expanded batch confirmation record") {
                    owner.find("import-history-detail-\(automatic.id)").flatMap { detail in
                        owner.elements(detail).contains { owner.strings($0).contains("Preselection applied at batch confirmation") } ? true : nil
                    }
                }
                try await press("import-member-\(individual.id)")
                let individualDetail = try await wait("expanded individual confirmation record") {
                    owner.find("import-history-detail-\(individual.id)").flatMap { detail in
                        owner.elements(detail).contains { owner.strings($0).contains("Confirmed for this book") } ? detail : nil
                    }
                }
                if let scroll = owner.mainScroll {
                    for _ in 0..<18 {
                        let top = owner.frame(individualDetail).maxY
                        if top >= sheet.frame.minY + 140 && top <= sheet.frame.maxY - 100 { break }
                        owner.scroll(scroll, vertical: top < sheet.frame.minY + 140 ? -120 : 120)
                        try await Task.sleep(for: .milliseconds(80))
                    }
                }
                try photographPanel(sheet, to: folder.appending(path: "history.png"))
                let close = try await button("import-close-history")
                _ = owner.press(close)
                _ = try await wait("returning from completed history") { window.attachedSheet == nil ? true : nil }
                try await verifyFailedCard(input, folder: folder)
                if let visualError = saved["visualError"] { throw TestRuntime.failure(visualError) }
                try JSONEncoder().encode(["session": runtime.session, "result": "passed", "checks": "timeline keyboard navigation, expandable history, rotating and reduced-motion stage, empty/single/multiple task cards, light/dark, stale retry control isolation, request-free title fill and candidate paging, remote continuation deduplication, direct URL and invalid paste, local-only menu, locating active book, animated and reduced-motion background, pause and restart, cover preview, history and bookmark restoration, repeated whole-batch confirmation"]).write(to: result, options: .atomic)
            }
        } catch {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) {
                let input = WindowInput(window: window)
                let labels = input.elements(window).flatMap(input.strings)
                try? JSONEncoder().encode(labels).write(to: folder.appending(path: "controls.json"), options: .atomic)
                try? await WindowFrames.photograph(window, to: folder.appending(path: "failure.png"))
                if let sheet = window.attachedSheet { window.endSheet(sheet) }
            }
            try? JSONEncoder().encode(["session": runtime.session, "error": error.localizedDescription]).write(to: result, options: .atomic)
        }
    }

    private func verifyTaskPanel(_ input: WindowInput, expectedCount: Int, folder: URL, dark: Bool = false) async throws {
        let button = try await wait("task center toolbar") { input.find("task-center-button", role: "AXButton") }
        _ = input.press(button)
        defer { appearance.taskPanel = false }
        let owner = try await wait("task center popover") {
            NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:)).first { $0.find("task-center-panel") != nil }
        }
        let ids = Set(owner.elements(owner.window).flatMap(owner.strings).filter { $0.hasPrefix("task-run-") })
        guard ids.count == expectedCount else { throw TestRuntime.failure("Expected \(expectedCount) task cards, got \(ids)") }
        if expectedCount == 0 {
            guard owner.find("task-center-empty") != nil, let panel = owner.find("task-center-panel"),
                  owner.frame(panel).height < 140 else { throw TestRuntime.failure("Task center empty layout is too tall") }
        }
        try await Task.sleep(for: .milliseconds(350))
        try photographPanel(owner.window, to: folder.appending(path: "tasks-\(expectedCount)-\(dark ? "dark" : "light").png"))
        appearance.taskPanel = false
        _ = try await wait("dismissed task center") { !NSApp.windows.filter(\.isVisible).contains { WindowInput(window: $0).find("task-center-panel") != nil } ? true : nil }
    }

    private func verifyFailedCard(_ input: WindowInput, folder: URL) async throws {
        // This isolated host provides no external-import service. The real Store failure
        // path supplies a deterministic failed execution and a safe retry button.
        let english = AppLocalizer(language: .en)
        func errors() -> [LibraryTaskSnapshot] {
            catalog.taskCenterSnapshots(localizer: english).filter { $0.kind == .externalImport && $0.state == .failed }
        }
        catalog.importExhentaiMangaManager(from: runtime.sourceRoot, localizer: english)
        let old = try await wait("initial failed task") { errors().first }
        let open = try await wait("task center toolbar") { input.find("task-center-button", role: "AXButton") }
        _ = input.press(open)
        defer { appearance.taskPanel = false }
        let owner = try await wait("failed task card") {
            NSApp.windows.filter(\.isVisible).map(WindowInput.init(window:)).first { $0.find("task-run-" + old.id) != nil }
        }
        let oldButton = try await wait("retry on failed task") { owner.find("task-retry-" + old.id, role: "AXButton") }
        _ = owner.press(oldButton)
        let new = try await wait("retry became a distinct card") { errors().first { $0.id != old.id } }
        _ = owner.press(oldButton)
        try await Task.sleep(for: .milliseconds(250))
        guard errors().count == 2, owner.find("task-retry-" + old.id) == nil,
              owner.find("task-retry-" + new.id) != nil else { throw TestRuntime.failure("Stale retry acted on a different run") }
        try photographPanel(owner.window, to: folder.appending(path: "tasks-failed-dark.png"))
    }

    // ScreenCaptureKit can report the parent window for transient popovers. Render
    // this host's actual popover content at its native backing scale instead.
    private func photographPanel(_ window: NSWindow, to url: URL) throws {
        guard let view = window.contentView else { throw TestRuntime.failure("Missing popover view") }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw TestRuntime.failure("Cannot allocate popover image")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw TestRuntime.failure("Cannot encode popover image") }
        try data.write(to: url, options: .atomic)
    }

    private func verifyPhaseMotion(_ input: WindowInput) async throws {
        // Starting from the button below the phases can leave the phase row above the
        // viewport. Scroll the host's own list back to its header before sampling pixels.
        if let scroll = input.mainScroll {
            for _ in 0..<8 where scroll.contentView.bounds.origin.y > 1 {
                input.scroll(scroll, vertical: 400)
                try await Task.sleep(for: .milliseconds(70))
            }
        }
        let node = try await wait("running metadata node") {
            let nodes = input.elements(input.window).filter { input.strings($0).contains("import-phase-metadata") }
            return nodes.first { input.frame($0).width > 0 && input.window.frame.contains(CGPoint(x: input.frame($0).midX, y: input.frame($0).midY)) } ?? nodes.first
        }
        let frame = input.frame(node)
        let bounds = input.window.frame
        let x = Int(frame.midX - bounds.minX)
        let y = Int(bounds.maxY - frame.maxY + 16)
        func iconPixels() async throws -> [UInt8] {
            let bitmap = NSBitmapImageRep(cgImage: try await WindowFrames.image(input.window))
            guard x >= 10, y >= 10, x + 10 < bitmap.pixelsWide, y + 10 < bitmap.pixelsHigh else {
                throw TestRuntime.failure("Workflow node outside the test window: node=\(frame), window=\(bounds), pixel=(\(x),\(y))")
            }
            var pixels: [UInt8] = []
            for row in (y-9)...(y+9) {
                for col in (x-9)...(x+9) {
                    if let c = bitmap.colorAt(x: col, y: row)?.usingColorSpace(.sRGB) {
                        pixels.append(UInt8(clamping: Int(c.redComponent * 255)))
                    }
                }
            }
            return pixels
        }
        let first = try await iconPixels()
        try await Task.sleep(for: .milliseconds(270))
        let next = try await iconPixels()
        guard first != next else { throw TestRuntime.failure("Running workflow icon is static") }
        appearance.reducedMotion = true
        defer { appearance.reducedMotion = false }
        try await Task.sleep(for: .milliseconds(330))
        let still = try await iconPixels()
        try await Task.sleep(for: .milliseconds(270))
        let later = try await iconPixels()
        guard still == later else { throw TestRuntime.failure("Reduced motion workflow icon moved") }
    }

    private func verifyProcessingAppearance(_ row: NSObject, input: WindowInput, folder: URL) async throws {
        // Sample the top padding above the cover, away from text and controls.
        let frame = input.frame(row)
        let bounds = input.window.frame
        let x = Int(frame.minX - bounds.minX + 35)
        let y = Int(bounds.maxY - frame.maxY + 5)
        func samples() async throws -> [[CGFloat]] {
            var colors = [[CGFloat]]()
            for _ in 0..<5 {
                let bitmap = NSBitmapImageRep(cgImage: try await WindowFrames.image(input.window))
                guard x >= 0, y >= 0, x < bitmap.pixelsWide, y < bitmap.pixelsHigh,
                      let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    throw TestRuntime.failure("Active row not visible at sample point \(x),\(y)")
                }
                colors.append([color.redComponent, color.greenComponent, color.blueComponent])
                try await Task.sleep(for: .milliseconds(220))
            }
            return colors
        }
        let moving = try await samples()
        try await WindowFrames.photograph(input.window, to: folder.appending(path: "processing.png"))
        appearance.reducedMotion = true
        defer { appearance.reducedMotion = false }
        try await Task.sleep(for: .milliseconds(350))
        let reduced = try await samples()
        guard moving.contains(where: { $0 != moving[0] }), reduced.allSatisfy({ $0 == reduced[0] }) else {
            throw TestRuntime.failure("Expected a pulsing background, then a static reduced-motion background: \(moving) / \(reduced)")
        }
    }

    private func chooseLocalOnly(_ id: Int64, input: WindowInput) async throws {
        let origin = try await wait("row menu") { input.find("import-inline-more-\(id)") }
        let title = AppLocalizer(language: .en).string(.reviewLocal)
        @MainActor final class Selection {
            var menu: NSMenu?
            var chosen = false
        }
        let selection = Selection()
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                                              object: nil, queue: .main) { note in
            MainActor.assumeIsolated { selection.menu = note.object as? NSMenu }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        let timer = Timer(timeInterval: 0.08, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !selection.chosen, let menu = selection.menu else { return }
                if let index = menu.items.firstIndex(where: { $0.title == title }) {
                    selection.chosen = true
                    menu.performActionForItem(at: index)
                    menu.cancelTrackingWithoutAnimation()
                } else if ProcessInfo.processInfo.systemUptime >= deadline {
                    menu.cancelTrackingWithoutAnimation()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        defer {
            timer.invalidate()
            NotificationCenter.default.removeObserver(observer)
            selection.menu?.cancelTrackingWithoutAnimation()
        }
        if !input.press(origin), selection.menu == nil {
            let box = input.frame(origin)
            input.click(at: input.window.convertPoint(fromScreen: CGPoint(x: box.midX, y: box.midY)))
        }
        _ = try await wait("local-only menu action") {
            if selection.chosen { return true }
            if let item = input.find(title, role: "AXMenuItem"), input.press(item) { return true }
            return nil
        }
    }

    private func verifyCover(_ id: Int64, input: WindowInput) async throws {
        let key = "import-cover-" + String(id)
        if !NSApp.isActive {
            // LaunchServices activates this already running, isolated QA host.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        }
        input.window.makeKeyAndOrderFront(nil)
        _ = try await wait("active AppKit window for cover input (requires an unlocked Mac)") {
            NSApp.isActive && input.window.isKeyWindow ? true : nil
        }
        func preview() -> NSObject? {
            NSApp.windows.filter(\.isVisible).compactMap { WindowInput(window: $0).find(key + "-preview") }.first
        }
        let cover = try await wait("visible cover action") { () -> NSObject? in
            guard let cover = input.find(key, role: "AXButton") else { return nil }
            let rect = input.frame(cover)
            if let scroll = input.mainScroll {
                if rect.midY < input.window.frame.minY + 110 { input.scroll(scroll, vertical: -130); return nil }
                if rect.midY > input.window.frame.maxY - 115 { input.scroll(scroll, vertical: 130); return nil }
            }
            return cover
        }
        let rect = input.frame(cover)
        let monitor = input.isolatePointerPath({})
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        input.movePointer(to: CGPoint(x: rect.minX - 18, y: rect.midY))
        try await Task.sleep(for: .milliseconds(240))
        input.movePointer(to: CGPoint(x: rect.midX, y: rect.midY))
        _ = try await wait("hover comparison for missing remote cover") { preview() }
        input.movePointer(to: CGPoint(x: rect.minX - 18, y: rect.midY))
        _ = try await wait("closing hover preview") { preview() == nil ? true : nil }
        // SwiftUI can vend virtual AX buttons without formal NSAccessibilityProtocol conformance.
        // Traverse the window's keyboard focus loop, then open the cover through its real key handler.
        func windowFocus() -> NSObject? {
            let getter = NSSelectorFromString("accessibilityFocusedUIElement")
            guard input.window.responds(to: getter) else { return nil }
            return input.window.perform(getter)?.takeUnretainedValue() as? NSObject
        }
        func focusedCover() -> Bool {
            if let element = windowFocus(),
               input.strings(element).contains(key) { return true }
            guard let node = input.find(key, role: "AXButton") else { return false }
            let selector = NSSelectorFromString("isAccessibilityFocused")
            guard node.responds(to: selector) else { return false }
            typealias ReadFocus = @convention(c) (NSObject, Selector) -> Bool
            return unsafeBitCast(node.method(for: selector), to: ReadFocus.self)(node, selector)
        }
        input.window.makeKeyAndOrderFront(nil)
        let steps = input.elements(input.window).count + 1
        for _ in 0..<steps {
            if focusedCover() { break }
            input.key(48, characters: "\t")
            try await Task.sleep(for: .milliseconds(40))
        }
        guard focusedCover() else {
            let focused = windowFocus()
            throw TestRuntime.failure("Tab did not reach \(key); window focus: \(focused.map(input.strings) ?? [])")
        }
        input.key(36, characters: "\r")
        _ = try await wait("keyboard cover preview") { preview() }
        // A native popover may own the key responder while it is open.
        let keyWindow = NSApp.keyWindow ?? input.window
        WindowInput(window: keyWindow).key(53, characters: "\u{1b}")
        _ = try await wait("escape closes cover") { preview() == nil ? true : nil }
    }

    private func wait<T>(_ name: String, _ sample: () -> T?) async throws -> T {
        for _ in 0..<100 {
            if let value = sample() { return value }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw TestRuntime.failure("Missing " + name)
    }
}
