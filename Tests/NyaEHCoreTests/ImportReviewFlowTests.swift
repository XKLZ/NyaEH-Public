import Foundation
import GRDB
import Testing
import ZIPFoundation
@testable import NyaEHCore

@Suite("Smart import review", .serialized)
@MainActor
struct ImportReviewFlowTests {
    private let config = MetadataBatchConfiguration(fetchConfiguration: .init(site: .eHentai),
                                                    minDelaySeconds: 0, maxDelaySeconds: 0, retryCount: 0)
    private let strings = AppLocalizer(language: .en)

    @Test("Twenty books wait for one explicit commitment, including one local-only book across relaunch")
    func entireBatchWaitsForConfirmation() async throws {
        let fixture = try ReviewFixture(count: 20)
        let client = ReviewHTTPClient()
        let first = try fixture.store(client: client)
        start(first, fixture.root)
        try await idle(first)
        let batchID = try #require(first.importPipelineSnapshot.activeBatch?.id)
        #expect(first.importPipelineSnapshot.activeBatch?.status == .waitingForReview)
        let waitingCard = try #require(first.taskCenterSnapshots(localizer: strings).first { $0.batchID == batchID })
        #expect(waitingCard.state == .waitingForReview && !first.hasRunningTasks)
        #expect(waitingCard.fractionCompleted == 16.0 / 20.0)
        #expect(first.importReviewMembers.count == 20)
        #expect(first.importReviewMembers.count(where: { $0.search?.preselectedID != nil }) == 16)
        #expect(first.importReviewMembers.count(where: { $0.search?.candidates.count == 2 }) == 3)
        #expect(first.importReviewMembers.count(where: \.isReady) == 16)
        #expect(first.importReviewMembers.allSatisfy { $0.decision == .undecided && $0.confirmationSource == nil })
        for member in first.importReviewMembers where member.search?.candidates.count == 2 {
            let second = try #require(member.search?.candidates.last)
            first.setImportDecision(member, decision: .selected(second.id))
        }
        #expect(first.importReviewMembers.count(where: \.isReady) == 19)
        confirm(first, fixture.root)
        #expect(first.importPipelineSnapshot.activeBatch?.stage == .metadata)
        let resumed = try fixture.store(client: client)
        #expect(resumed.importReviewMembers.count(where: \.isReady) == 19)
        #expect(resumed.books.allSatisfy { $0.url == nil && $0.status == .unscanned })
        let local = try #require(resumed.importReviewMembers.first(where: { !$0.isReady }))
        resumed.setImportDecision(local, decision: .localOnly)
        #expect(resumed.importPipelineSnapshot.activeBatch?.stage == .metadata)
        confirm(resumed, fixture.root)
        confirm(resumed, fixture.root)
        try await idle(resumed)
        #expect(resumed.importPipelineSnapshot.activeBatch == nil)
        #expect(resumed.books.count(where: { $0.status == .correct }) == 19)
        #expect(resumed.importReviewHistory.map(\.id) == [batchID])
        let batchCards = resumed.taskCenterSnapshots(localizer: strings).filter { $0.batchID == batchID }
        #expect(batchCards.count == 1 && batchCards.first?.id == waitingCard.id)
        #expect(batchCards.first?.startedAt == waitingCard.startedAt && batchCards.first?.state == .completed)
        let history = try resumed.historyMembers(batchID: batchID)
        #expect(history.count == 20)
        #expect(history.count(where: { $0.confirmationSource == .automaticBatch }) == 16)
        #expect(history.count(where: { $0.confirmationSource == .individual }) == 4)
        #expect(history.first { $0.bookID == local.bookID }?.decision == .localOnly)
        #expect(resumed.importPipelineSnapshot.items.allSatisfy { !$0.stage.isIncomplete })
        let reopened = try fixture.store(client: client)
        reopened.reloadImportPipeline()
        #expect(reopened.importPipelineSnapshot.incompleteCount == 0)
    }

    @Test("a whole ready inbox page cannot advance while the next page still needs a choice")
    func unresolvedBookOnAnotherPageBlocksAll() async throws {
        let fixture = try ReviewFixture(count: 21)
        let store = try fixture.store(client: ReviewHTTPClient())
        start(store, fixture.root)
        try await idle(store)
        let firstPage = Pagination.pageItems(store.importReviewMembers, page: 1, pageSize: PageSizeOption.twenty.rawValue)
        for member in firstPage where !member.isReady { store.setImportDecision(member, decision: .localOnly) }
        #expect(store.importReviewMembers.count(where: \.isReady) == 20)
        confirm(store, fixture.root)
        #expect(store.importPipelineSnapshot.activeBatch?.stage == .metadata)
        #expect(store.books.allSatisfy { $0.url == nil })
        let secondPage = Pagination.pageItems(store.importReviewMembers, page: 2, pageSize: PageSizeOption.twenty.rawValue)
        let final = try #require(secondPage.first)
        store.setImportDecision(final, decision: .localOnly)
        confirm(store, fixture.root)
        try await idle(store)
        #expect(store.importPipelineSnapshot.activeBatch == nil)
        let history = try store.historyMembers(batchID: final.batchID)
        #expect(history.count == 21 && history.allSatisfy(\.isReady))
        #expect(history.count(where: { $0.confirmationSource == .automaticBatch }) == 16)
    }

    @Test("rate limiting pauses discovery, then resume stays in the original batch")
    func limitAndResume() async throws {
        let fixture = try ReviewFixture(count: 1)
        let client = ReviewHTTPClient()
        await client.setRateLimited(true)
        let store = try fixture.store(client: client)
        start(store, fixture.root)
        try await idle(store)
        let id = try #require(store.importPipelineSnapshot.activeBatch?.id)
        #expect(store.importPipelineSnapshot.activeBatch?.status == .paused)
        #expect(store.books.first?.url == nil)
        await client.setRateLimited(false)
        start(store, fixture.root)
        try await idle(store)
        #expect(store.importPipelineSnapshot.activeBatch?.id == id)
        #expect(store.importPipelineSnapshot.activeBatch?.status == .waitingForReview)
        #expect(store.importReviewMembers.first?.search?.preselectedID != nil)
    }

    @Test("superseding a delayed keyword drops its result even if the transport ignores cancellation")
    func supersededSearch() async throws {
        let fixture = try ReviewFixture(count: 1)
        let client = ReviewHTTPClient()
        let store = try fixture.store(client: client)
        start(store, fixture.root)
        try await idle(store)
        let initial = try #require(store.importReviewMembers.first)
        let originalID = try #require(initial.reviewCandidate?.id)
        store.setImportDecision(initial, decision: .selected(originalID))
        let original = try #require(store.importReviewMembers.first)
        store.searchImportMember(original, keyword: "slow", preferredURL: nil, rootURL: fixture.root, configuration: config)
        #expect(store.processingImportBookID == original.bookID)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(await client.holdsSlowRequest), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await client.holdsSlowRequest)
        store.searchImportMember(original, keyword: "replacement", preferredURL: nil, rootURL: fixture.root, configuration: config)
        #expect(store.processingImportBookID == original.bookID)
        await client.releaseSlowRequest()
        try await idle(store)
        let member = try #require(store.importReviewMembers.first)
        #expect(member.search?.queries.contains("replacement") == true)
        #expect(!member.previousSearches.contains { $0.queries.contains("slow") })
        #expect(member.decision == .selected(originalID) && member.confirmationSource == .individual)
        #expect(store.processingImportBookID == nil)
        #expect(store.books.first?.url == nil)
    }

    @Test("batch focus follows the book, clears on pause, and a late result cannot change the resumed draft")
    func processingBookAcrossPause() async throws {
        let fixture = try ReviewFixture(count: 2)
        let client = ReviewHTTPClient()
        await client.holdHash(2)
        let store = try fixture.store(client: client)
        start(store, fixture.root)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(await client.holdsSlowRequest), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await client.holdsSlowRequest)
        let second = try #require(store.importReviewMembers.last)
        #expect(store.processingImportBookID == second.id && store.importReviewMembers.first?.isReady == true)
        #expect(store.importPipelineMessage == nil)
        store.pauseImportPipeline()
        #expect(store.processingImportBookID == nil && !store.isProcessingImportPipeline)
        start(store, fixture.root)
        await client.releaseSlowRequest()
        try await idle(store)
        #expect(store.processingImportBookID == nil)
        #expect(store.importReviewMembers.allSatisfy { $0.isReady })
        #expect(store.importReviewMembers.last?.previousSearches.isEmpty == true)
    }

    @Test("manual search, single-gallery detail and site continuations publish their book and preserve other candidates")
    func processingManualRequests() async throws {
        let fixture = try ReviewFixture(count: 1)
        let client = ReviewHTTPClient()
        let store = try fixture.store(client: client)
        start(store, fixture.root)
        try await idle(store)
        var member = try #require(store.importReviewMembers.first)
        let selected = try #require(member.reviewCandidate?.id)
        store.setImportDecision(member, decision: .selected(selected))
        member = try #require(store.importReviewMembers.first)
        await client.withholdPreview(30)
        store.searchImportMember(member, keyword: "paged", preferredURL: nil, rootURL: fixture.root, configuration: config)
        #expect(store.processingImportBookID == member.id)
        try await idle(store)
        member = try #require(store.importReviewMembers.first)
        let missing = try #require(member.search?.candidates.first { $0.id == "30/token30" })
        try #require(missing.metadata == nil && member.search?.continuationURLs?.count == 1)
        await client.withholdPreview(nil)
        store.previewImportCandidate(missing, member: member, configuration: config)
        #expect(store.processingImportBookID == member.id)
        try await idle(store)
        member = try #require(store.importReviewMembers.first)
        #expect(member.search?.candidates.first { $0.id == missing.id }?.metadataForCommit != nil)
        #expect(member.search?.error == nil)
        #expect(member.previousSearches.compactMap(\.error).isEmpty == false)
        store.loadMoreImportCandidates(member, configuration: config)
        #expect(store.processingImportBookID == member.id)
        try await idle(store)
        member = try #require(store.importReviewMembers.first)
        #expect(store.processingImportBookID == nil)
        #expect(member.search?.candidates.map(\.id) == [selected, missing.id, "31/token31"])
        #expect(member.search?.continuationURLs?.isEmpty != false && member.decision == .selected(selected))
    }

    @Test("further searches keep an individual confirmation and its errors until refreshed pages change")
    func refiningConfirmedChoice() async throws {
        let fixture = try ReviewFixture(count: 1)
        let client = ReviewHTTPClient()
        let store = try fixture.store(client: client)
        start(store, fixture.root)
        try await idle(store)
        var member = try #require(store.importReviewMembers.first)
        let original = try #require(member.automaticCandidate)
        store.setImportDecision(member, decision: .accepted(original.id))
        member = try #require(store.importReviewMembers.first)
        store.searchImportMember(member, keyword: "replacement", preferredURL: nil, rootURL: fixture.root, configuration: config)
        try await idle(store)
        member = try #require(store.importReviewMembers.first)
        #expect(member.search?.candidates.count == 2 && member.search?.preselectedID == nil)
        #expect(member.decision == .accepted(original.id) && member.confirmationSource == .individual && member.isReady)

        await client.setRateLimited(true)
        store.searchImportMember(member, keyword: "failing", preferredURL: nil, rootURL: fixture.root, configuration: config)
        try await idle(store)
        member = try #require(store.importReviewMembers.first)
        #expect(member.search?.queries == ["failing"] && member.search?.error != nil)
        #expect(member.search?.candidates.count == 2 && member.reviewCandidate?.id == original.id)
        #expect(member.decision == .accepted(original.id) && member.confirmationSource == .individual && member.isReady)

        await client.setRateLimited(false)
        await client.setGalleryPages(7)
        store.searchImportMember(member, keyword: nil, preferredURL: original.url.absoluteString, rootURL: fixture.root, configuration: config)
        try await idle(store)
        member = try #require(store.importReviewMembers.first)
        #expect(member.search?.candidates.first { $0.id == original.id }?.metadata?.pages == 7)
        #expect(member.decision == .undecided && member.confirmationSource == nil && !member.isReady)
        #expect(member.previousSearches.contains { $0.queries == ["failing"] && $0.error != nil })
        #expect(store.books.first?.url == nil)
    }

    @Test("a replaced source archive preserves the entire pending draft")
    func sourceChangedBeforeCommit() async throws {
        let fixture = try ReviewFixture(count: 2)
        let store = try fixture.store(client: ReviewHTTPClient())
        start(store, fixture.root)
        try await idle(store)
        #expect(store.importReviewMembers.count(where: { $0.automaticCandidate != nil }) == 2)
        let member = try #require(store.importReviewMembers.first)
        try Data("changed".utf8).write(to: URL(fileURLWithPath: member.book.filepath))
        confirm(store, fixture.root)
        try await idle(store)
        #expect(store.importPipelineSnapshot.activeBatch?.stage == .metadata)
        #expect(store.books.allSatisfy { $0.url == nil })
        #expect(store.importReviewMembers.count(where: \.isReady) == 2)
    }

    private func start(_ store: CatalogStore, _ root: URL) {
        store.startImportPipeline(securityScopedRootURL: root, configuration: config, useCoverSimilarity: false,
                                  useSemanticSeriesSimilarity: false, maximumCoverDistance: 0, localizer: strings)
    }

    private func confirm(_ store: CatalogStore, _ root: URL) {
        store.confirmImportReview(rootURL: root, configuration: config, useCoverSimilarity: false,
                                  useSemanticSeriesSimilarity: false, maximumCoverDistance: 0, localizer: strings)
    }

    private func idle(_ store: CatalogStore) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while store.isProcessingImportPipeline, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!store.isProcessingImportPipeline)
    }
}

private struct ReviewFixture {
    let root: URL
    let dbURL: URL

    init(count: Int) throws {
        root = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        dbURL = root.appendingPathComponent("library.sqlite")
        let database = try DatabaseManager(path: dbURL.path)
        let books = SQLiteLibraryBookRepository(dbQueue: database.dbQueue)
        for n in 1...count {
            let path = root.appendingPathComponent("Fixture-\(n).cbz")
            let archive = try Archive(url: path, accessMode: .create)
            let data = Data("synthetic page \(n)".utf8)
            try archive.addEntry(with: "01.jpg", type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<(Int(position) + size))
            }
            let size = try path.resourceValues(forKeys: [.fileSizeKey]).fileSize
            _ = try books.insert(LibraryBook(title: "Local \(n)", hash: String(format: "%040x", n),
                filepath: path.path, type: .archive, fileCount: 1, bundleSize: size.map(Int64.init)))
        }
    }

    @MainActor func store(client: ReviewHTTPClient) throws -> CatalogStore {
        let db = try DatabaseManager(path: dbURL.path).dbQueue
        let service = BookLibraryService(bookRepository: SQLiteLibraryBookRepository(dbQueue: db),
            metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db), tagRepository: SQLiteTagRepository(dbQueue: db),
            versionRecommendationRepository: SQLiteVersionRecommendationRepository(dbQueue: db),
            collectionRecommendationRepository: SQLiteCollectionRecommendationRepository(dbQueue: db),
            importPipelineRepository: SQLiteImportPipelineRepository(dbQueue: db),
            metadataFetchService: GalleryMetadataFetchService(httpClient: client), coverCache: nil)
        let store = CatalogStore(service: service, sleep: { _ in })
        store.refresh()
        return store
    }
}

private actor ReviewHTTPClient: GalleryMetadataHTTPClient {
    private var rateLimited = false
    private var galleryPages = 1
    private var delayedHash: Int?
    private var missingPreview: Int?
    private var slow: CheckedContinuation<Void, Never>?
    var holdsSlowRequest: Bool { slow != nil }
    func setRateLimited(_ value: Bool) { rateLimited = value }
    func setGalleryPages(_ value: Int) { galleryPages = value }
    func holdHash(_ value: Int) { delayedHash = value }
    func withholdPreview(_ value: Int?) { missingPreview = value }
    func releaseSlowRequest() { slow?.resume(); slow = nil }

    func data(for request: URLRequest, proxySettings: NetworkProxySettings) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: rateLimited ? 429 : 200,
                                                     httpVersion: nil, headerFields: nil))
        if rateLimited { return (Data(), response) }
        if let body = request.httpBody {
            let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let pairs = try #require(payload["gidlist"] as? [[Any]])
            let details = try pairs.map { pair -> [String: Any] in
                let gid = try #require(pair.first as? Int)
                if gid == missingPreview { return ["gid": gid, "error": "Preview unavailable"] }
                return ["gid": gid, "token": "token\(gid)", "title": "Gallery \(gid)", "filecount": String(galleryPages), "tags": []]
            }
            return (try JSONSerialization.data(withJSONObject: ["gmetadata": details]), response)
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var ids: [Int] = []
        var next = ""
        if query.contains(where: { $0.name == "next" }) {
            ids = [30,31]
        } else if let hash = query.first(where: { $0.name == "f_shash" })?.value, let n = Int(hash, radix: 16) {
            if delayedHash == n {
                delayedHash = nil
                await withCheckedContinuation { slow = $0 }
            }
            if n <= 16 { ids = [n] }
            else if n < 20 { ids = [n, n + 100] }
        } else if let term = query.first(where: { $0.name == "f_search" })?.value {
            if term == "slow" { await withCheckedContinuation { slow = $0 }; ids = [300] }
            if term == "replacement" { ids = [400] }
            if term == "paged" {
                ids = [30]
                next = #"<a href="/?next=30" id="unext">Next</a>"#
            }
        }
        let html = ids.map { "<a href=\"https://e-hentai.org/g/\($0)/token\($0)/\">Gallery \($0)</a>" }
            .joined(separator: "\n")
        return (Data((ids.isEmpty ? "No hits found" : html + next).utf8), response)
    }
}
