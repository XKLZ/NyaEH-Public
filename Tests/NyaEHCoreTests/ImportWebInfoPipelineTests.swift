import Foundation
import Testing
import Synchronization
import ZIPFoundation
@testable import NyaEHCore

@Suite("Smart import webinfo", .serialized)
struct ImportWebInfoPipelineTests {
    @Test("embedded URL precedes cache and hash search; manual URL precedes embedded URL")
    @MainActor
    func urlPrecedence() async throws {
        for preferredURL in [nil, "https://e-hentai.org/g/333/manual/"] {
            let fixture = try makeFixture(webInfo: "https://e-hentai.org/g/222/embedded/", preferredURL: preferredURL)
            _ = try fixture.metadata.upsert(GalleryMetadata(hash: fixture.hash, title: "Cached"))
            let client = FixtureHTTPClient(responses: [gdata(id: preferredURL == nil ? 222 : 333, token: preferredURL == nil ? "embedded" : "manual")])
            let store = makeStore(fixture, client: client)
            await runMetadata(store, fixture: fixture)

            let member = try #require(store.importReviewMembers.first)
            let search = try #require(member.search)
            #expect(search.preselectedID == (preferredURL == nil ? "222/embedded" : "333/manual"))
            #expect(search.candidates.first?.evidence == [preferredURL == nil ? "webinfoURL" : "manualURL"])
            #expect(search.candidates.first?.metadata?.title == "Remote")
            #expect(member.decision == .undecided)
            let requests = await client.requests
            #expect(requests.count == 1)
            #expect(requests.first?.url?.host == "api.e-hentai.org")
            #expect(try fixture.books.fetch(id: fixture.bookID)?.title == "Sample")
            #expect(try fixture.metadata.fetch(hash: fixture.hash)?.title == "Cached")
            #expect(try fixture.pipeline.fetchActiveBatch()?.stage == .metadata)
        }
    }

    @Test("missing or invalid webinfo falls back to hash search")
    @MainActor
    func absentOrInvalidFallback() async throws {
        for webInfo in [nil, "https://example.com/g/1/wrong/"] {
            let fixture = try makeFixture(webInfo: webInfo)
            let client = FixtureHTTPClient(responses: [
                Data(#"<a href="https://e-hentai.org/g/444/search/"><div class="glink">Result</div></a>"#.utf8),
                gdata(id: 444, token: "search")
            ])
            let store = makeStore(fixture, client: client)
            await runMetadata(store, fixture: fixture)
            let member = try #require(store.importReviewMembers.first)
            let search = try #require(member.search)
            #expect(search.preselectedID == "444/search")
            #expect(search.candidates.first?.evidence == ["sha1"])
            #expect(search.candidates.first?.metadata?.title == "Remote")
            #expect(member.decision == .undecided)
            #expect(try fixture.metadata.fetch(hash: fixture.hash) == nil)
            #expect(try fixture.books.fetch(id: fixture.bookID)?.title == "Sample")
            #expect(try fixture.pipeline.fetchActiveBatch()?.stage == .metadata)
            let requests = await client.requests
            #expect(requests.count == 2)
            #expect(requests.first?.url?.host == "e-hentai.org")
        }
    }

    @Test("direct API failure defers without hash search")
    @MainActor
    func directFailureDoesNotSearch() async throws {
        let fixture = try makeFixture(webInfo: "https://e-hentai.org/g/222/embedded/")
        let client = FixtureHTTPClient(responses: [Data(#"{"gmetadata":[{"gid":"222","token":"embedded","error":"unavailable"}]}"#.utf8)])
        let store = makeStore(fixture, client: client)
        await runMetadata(store, fixture: fixture)
        let member = try #require(store.importReviewMembers.first)
        let search = try #require(member.search)
        #expect(search.error?.contains("unavailable") == true)
        #expect(search.preselectedID == nil)
        #expect(search.candidates.first?.evidence == ["webinfoURL"])
        #expect(member.decision == .undecided)
        #expect(try fixture.pipeline.fetchActiveBatch()?.stage == .metadata)
        #expect(try fixture.metadata.fetch(hash: fixture.hash) == nil)
        #expect(try fixture.books.fetch(id: fixture.bookID)?.title == "Sample")
        let requests = await client.requests
        #expect(requests.count == 1)
        #expect(requests.first?.url?.host == "api.e-hentai.org")
    }

    @Test("ambiguous hash and conservative filename searches merge independent evidence, without selecting a result")
    func ambiguousCandidates() async throws {
        let original = "[社团] 漫画 C++ 第02卷 前篇 [修订版] [中文] [重压缩]"
        let cleaned = "[社团] 漫画 C++ 第02卷 前篇 [修订版]"
        let fixture = try makeFixture(webInfo: nil, archiveName: original + ".cbz")
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let first = #"<a href="/g/11/first/">First edition</a>"#
        let second = #"<a href="/g/22/second/">Second edition</a>"#
        let client = FixtureHTTPClient(responses: [
            Data((first + second).utf8), Data(first.utf8), Data((second + first).utf8),
            Data(#"{"gmetadata":[{"gid":22,"token":"second","title":"B","filecount":31},{"gid":11,"token":"first","title":"A","thumb":"https://ehgt.org/a.jpg","filecount":32,"tags":["language:chinese"]}]}"#.utf8)
        ])
        let search = try await makeService(fixture, client: client).discoverImportCandidates(
            for: book, rootURL: fixture.root, configuration: configuration, preferredURL: nil, keyword: nil
        )
        #expect(search.preselectedID == nil)
        #expect(search.queries == [fixture.hash, original, cleaned])
        #expect(search.candidates.map(\.id) == ["11/first", "22/second"])
        #expect(search.candidates.map(\.title) == ["A", "B"])
        #expect(search.candidates[0].metadata?.pages == 32)
        #expect(search.candidates[0].thumbnailURL?.host == "ehgt.org")
        #expect(search.candidates[1].thumbnailURL == nil)
        #expect(search.candidates.map(\.evidence) == [["sha1", "filename", "cleanedFilename"], ["sha1", "cleanedFilename"]])
        let requests = await client.requests
        #expect(requests.count == 4)
        #expect(requests[0].url?.query?.contains("f_shash") == true)
        #expect(requests[1].url?.absoluteString.contains("%2B%2B") == true)
        #expect(try fixture.metadata.fetch(hash: fixture.hash) == nil)
    }

    @Test("keyword requests use NFC bytes and preserve original input in the draft")
    func normalizedSearchRequests() async throws {
        let fixture = try makeFixture(webInfo: nil)
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let examples = [
            ("へ\u{3099}", "べ"), ("べ", "べ"), ("か\u{3099}", "が"), ("が", "が"),
            ("は\u{309A}", "ぱ"), ("ぱ", "ぱ"), ("ウ\u{3099}", "ヴ"), ("ヴ", "ヴ"),
            ("ｶﾞ", "ｶﾞ"), ("あ\u{3099}", "あ\u{3099}")
        ]
        let http = FixtureHTTPClient(responses: examples.map { _ in Data("<html></html>".utf8) })
        let service = makeService(fixture, client: http)
        for (input, _) in examples {
            let search = try await service.discoverImportCandidates(for: book, rootURL: fixture.root,
                configuration: configuration, preferredURL: nil, keyword: input)
            let original = try #require(search.queries.first)
            #expect(Array(original.utf8) == Array(input.utf8))
        }
        let requests = await http.requests
        #expect(requests.count == examples.count)
        for (request, example) in zip(requests, examples) {
            let url = try #require(request.url)
            let value = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
            #expect(Array(value.utf8) == Array(example.1.utf8))
        }
    }

    @Test("an unchanged filename issues one text search and preserves its original encoding")
    func normalizedFilename() async throws {
        let fixture = try makeFixture(webInfo: nil, archiveName: "へ\u{3099}.cbz")
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let http = FixtureHTTPClient(responses: [Data(), Data()])
        let result = try await makeService(fixture, client: http).discoverImportCandidates(for: book, rootURL: fixture.root,
            configuration: configuration, preferredURL: nil, keyword: nil)
        let requests = await http.requests
        #expect(requests.count == 2) // SHA1 and one filename query.
        #expect(requests.last?.url?.query == "f_search=%E3%81%B9")
        let original = try #require(result.queries.last)
        #expect(Array(original.utf8) == Array(URL(fileURLWithPath: book.filepath).deletingPathExtension().lastPathComponent.utf8))
    }

    @Test("a sole text hit or a paginated hash result is never preselected; unavailable details can be retried")
    func incompleteResults() async throws {
        let fixture = try makeFixture(webInfo: nil)
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let first = #"<a href="/g/11/first/">First edition</a>"#
        let next = #"<a href="/?next=10" id="unext">Next</a>"#
        for keyword in [nil, "manual term"] {
            // A SHA1 first page with a continuation cannot establish uniqueness.
            var responses = keyword == nil ? [Data((first + next).utf8), Data(first.utf8)] : [Data(first.utf8)]
            responses.append(Data(#"{"gmetadata":[{"gid":11,"error":"unavailable"}]}"#.utf8))
            responses.append(gdata(id: 11, token: "first"))
            let client = FixtureHTTPClient(responses: responses)
            let service = makeService(fixture, client: client)
            let search = try await service.discoverImportCandidates(
                for: book, rootURL: fixture.root, configuration: configuration, preferredURL: nil, keyword: keyword)
            #expect(search.preselectedID == nil)
            #expect(search.isComplete == (keyword != nil))
            #expect((search.continuationURLs?.count ?? 0) == (keyword == nil ? 1 : 0))
            #expect(search.candidates.first?.metadata == nil)
            #expect(search.error == "unavailable")
            let candidate = try #require(search.candidates.first)
            let restored = try await service.previewImportCandidate(candidate, for: book, configuration: configuration)
            #expect(restored.metadata?.galleryID == 11)
            #expect(try fixture.metadata.fetch(hash: fixture.hash) == nil)
        }
    }

    @Test("keyword searches propagate authentication and rate limits without sending fallback requests")
    func blockedSearch() async throws {
        let fixture = try makeFixture(webInfo: nil)
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let client = FixtureHTTPClient(responses: [Data()], status: 429)
        let service = makeService(fixture, client: client)
        var exConfiguration = configuration
        exConfiguration.fetchConfiguration.site = .exHentai
        for (settings, expected) in [(exConfiguration, GalleryMetadataFetchError.missingExHentaiCookies), (configuration, .httpStatus(429))] {
            do {
                _ = try await service.discoverImportCandidates(for: book, rootURL: fixture.root, configuration: settings,
                                                               preferredURL: nil, keyword: "example")
                Issue.record("Expected a typed access failure")
            } catch let failure as ImportCandidateSearchFailure {
                #expect(failure.underlying as? GalleryMetadataFetchError == expected)
                #expect(failure.partial.queries == ["example"])
                #expect(!failure.partial.isComplete)
            }
        }
        let requests = await client.requests
        #expect(requests.count == 1)
    }

    @Test("each gdata request is bounded, but all discovered candidates remain available")
    func retainsCandidatesAcrossChunks() async throws {
        let fixture = try makeFixture(webInfo: nil)
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let links = (1...26).map { id in #"<a href="/g/\#(id)/key/">Item \#(id)</a>"# }.joined()
        let details = (1...25).map { id in #"{"gid":\#(id),"token":"key","title":"Item \#(id)"}"# }.joined(separator: ",")
        let client = FixtureHTTPClient(responses: [Data(links.utf8), Data(#"{"gmetadata":[\#(details)]}"#.utf8), gdata(id: 26, token: "key")])
        let service = makeService(fixture, client: client)
        let search = try await service.discoverImportCandidates(for: book, rootURL: fixture.root, configuration: configuration,
                                                               preferredURL: nil, keyword: "series")
        #expect(search.isComplete && search.preselectedID == nil)
        #expect(search.candidates.count == 26)
        #expect(search.candidates.allSatisfy { $0.metadata != nil })
        let requests = await client.requests
        let entryCounts = try requests.dropFirst().map {
            let body = try #require($0.httpBody)
            let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            return try #require(json["gidlist"] as? [[Any]]).count
        }
        #expect(entryCounts == [25, 1])
    }

    @Test("a later filename search can fail without losing candidates already discovered")
    func partialDiscovery() async throws {
        let fixture = try makeFixture(webInfo: nil, archiveName: "Title [中文].cbz")
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let links = #"<a href="/g/11/a/">One</a><a href="/g/22/b/">Two</a>"#
        let client = FixtureHTTPClient(responses: [Data(links.utf8), Data(links.utf8), Data()], statuses: [200, 200, 503])
        do {
            _ = try await makeService(fixture, client: client).discoverImportCandidates(for: book, rootURL: fixture.root,
                        configuration: configuration, preferredURL: nil, keyword: nil)
            Issue.record("Expected a partial search failure")
        } catch let failure as ImportCandidateSearchFailure {
            #expect(failure.underlying as? GalleryMetadataFetchError == .httpStatus(503))
            #expect(failure.partial.candidates.map(\.id) == ["11/a", "22/b"])
            #expect(failure.partial.candidates[0].evidence == ["sha1", "filename"])
            #expect(failure.partial.queries == [fixture.hash, "Title [中文]", "Title"])
        }
    }

    @Test("request pacing is cancellable before candidate detail retrieval")
    func cancelledSearch() async throws {
        let fixture = try makeFixture(webInfo: nil)
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let client = FixtureHTTPClient(responses: [gdata(id: 99, token: "prior"), Data(#"<a href="/g/11/first/">First</a>"#.utf8)])
        let service = makeService(fixture, client: client)
        let paused = MetadataBatchConfiguration(fetchConfiguration: configuration.fetchConfiguration,
                                                minDelaySeconds: 30, maxDelaySeconds: 30)
        let root = fixture.root
        let prior = ImportGalleryCandidate(id: "99/prior", title: "Earlier book", url: URL(string: "https://e-hentai.org/g/99/prior/")!)
        _ = try await service.previewImportCandidate(prior, for: book, configuration: paused)
        let task = Task {
            try await service.discoverImportCandidates(for: book, rootURL: root, configuration: paused,
                                                       preferredURL: nil, keyword: "example")
        }
        for _ in 0..<200 {
            if await client.requests.count >= 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Expected the candidate search to cancel")
        } catch is CancellationError {
            // The queued detail request was cancelled before it reached the HTTP client.
        }
        let requests = await client.requests
        #expect(requests.map(\.httpMethod) == ["POST", "GET"])
        #expect(try fixture.metadata.fetch(hash: fixture.hash) == nil)
    }

    @Test("one continuation fetch retains prior previews and recovers the page across a failed detail fetch and a restart")
    func manualPagination() async throws {
        let fixture = try makeFixture(webInfo: nil)
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let first = #"<a href="/g/11/a/">One</a>"#
        let second = #"<a href="/g/22/b/">Two</a>"#
        let page2 = #"<a href="/?next=10" id="unext">Next</a>"#
        let page3 = #"<a href="/?next=20" id="unext">Next</a>"#
        let client = FixtureHTTPClient(responses: [
            Data((first + page2).utf8), gdata(id: 11, token: "a"),
            Data((first + second + page3).utf8), Data(),
            Data((first + second + page3).utf8), gdata(id: 22, token: "b"), Data(second.utf8)
        ], statuses: [200, 200, 200, 429, 200, 200, 200])
        let service = makeService(fixture, client: client)
        let initial = try await service.discoverImportCandidates(for: book, rootURL: fixture.root, configuration: configuration,
                                                                 preferredURL: nil, keyword: "first query")
        let cursor = try #require(initial.continuationURLs?.first)
        #expect(initial.candidates.count == 1 && initial.preselectedID == nil && !initial.isComplete)
        #expect(await client.requests.count == 2)
        var partial: ImportCandidateSearch?
        do {
            _ = try await service.loadMoreImportCandidates(for: book, search: initial, configuration: configuration)
            Issue.record("Expected a rate limited detail request")
        } catch let failure as ImportCandidateSearchFailure {
            #expect(failure.underlying as? GalleryMetadataFetchError == .httpStatus(429))
            partial = failure.partial
        }
        let saved = try JSONEncoder().encode(#require(partial))
        let restored = try JSONDecoder().decode(ImportCandidateSearch.self, from: saved)
        #expect(restored.candidates.map(\.id) == ["11/a", "22/b"])
        #expect(restored.continuationURLs?.first == cursor && restored.candidates.first?.metadataForCommit != nil)
        let next = try await service.loadMoreImportCandidates(for: book, search: restored, configuration: configuration)
        #expect(next.continuationURLs?.count == 1 && next.error == nil)
        #expect(next.candidates.allSatisfy { $0.metadataForCommit != nil && $0.evidence == ["keyword"] })
        let final = try await service.loadMoreImportCandidates(for: book, search: next, configuration: configuration)
        #expect(final.isComplete && final.preselectedID == nil && final.continuationURLs?.isEmpty != false)
        #expect(final.candidates.count == 2)
        let requests = await client.requests
        #expect(requests.map(\.httpMethod) == ["GET", "POST", "GET", "POST", "GET", "POST", "GET"])
        for request in [requests[3], requests[5]] {
            let body = try #require(request.httpBody)
            let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect((json["gidlist"] as? [[Any]])?.count == 1)
        }
        let merged = final.combined(with: initial)
        #expect(merged.continuationURLs?.isEmpty != false && merged.isComplete)
    }

    @Test("refining a search updates gallery IDs in place and combines cursor provenance")
    func stableRefinement() throws {
        let url = try #require(URL(string: "https://e-hentai.org/?next=8"))
        func candidate(_ number: Int, evidence: String) -> ImportGalleryCandidate {
            ImportGalleryCandidate(id: "\(number)/key", title: "Title \(number)",
                                   url: URL(string: "https://e-hentai.org/g/\(number)/key/")!, evidence: [evidence])
        }
        var prior = ImportCandidateSearch(candidates: [candidate(1, evidence: "sha1"), candidate(2, evidence: "sha1")])
        prior.addContinuation(url, sources: [ImportSearchPageSource(query: "hash", evidence: "sha1")])
        let second = candidate(2, evidence: "keyword")
        var refined = ImportCandidateSearch(candidates: [candidate(3, evidence: "keyword"), second], preselectedID: second.id)
        refined.addContinuation(url, sources: [ImportSearchPageSource(query: "new words", evidence: "keyword")])
        let merged = refined.combined(with: prior)
        #expect(merged.candidates.map(\.id) == ["1/key", "2/key", "3/key"])
        #expect(merged.candidates[1].evidence == ["sha1", "keyword"] && merged.preselectedID == nil)
        #expect(merged.continuationURLs == [url] && !merged.isComplete)
        #expect(Set(merged.continuationSources?[url.absoluteString]?.map(\.query) ?? []) == ["hash", "new words"])
    }

    @Test("old URL-only cursors load a page without attributing unsupported evidence")
    func legacyCursor() async throws {
        let fixture = try makeFixture(webInfo: nil)
        let book = try #require(try fixture.books.fetch(id: fixture.bookID))
        let json = #"{"candidates":[],"queries":["earlier"],"isComplete":false,"continuationURLs":["https://e-hentai.org/?next=8"]}"#
        let search = try JSONDecoder().decode(ImportCandidateSearch.self, from: Data(json.utf8))
        let client = FixtureHTTPClient(responses: [Data(#"<a href="/g/11/a/">One</a>"#.utf8), gdata(id: 11, token: "a")])
        let service = makeService(fixture, client: client)
        let final = try await service.loadMoreImportCandidates(for: book, search: search, configuration: configuration)
        #expect(final.candidates.first?.evidence == ["sitePage"] && final.isComplete && final.preselectedID == nil)
        let requests = await client.requests
        #expect(requests.first?.url == search.continuationURLs?.first && requests.count == 2)
    }

    @Test("same synthetic books and site compare old automatic paging with independent first-page pacing")
    func firstRoundTiming() async throws {
        let fixture = try makeFixture(webInfo: nil, archiveName: "Garden [中文].cbz")
        let first = try #require(try fixture.books.fetch(id: fixture.bookID))
        var second = first
        second.databaseID = nil
        second.filepath = fixture.root.appendingPathComponent("River [中文].cbz").path
        second.hash = String(repeating: "b", count: 40)
        try FileManager.default.copyItem(atPath: first.filepath, toPath: second.filepath)
        second = try fixture.books.insert(second)
        let books = [first, second]
        let config = MetadataBatchConfiguration(fetchConfiguration: configuration.fetchConfiguration, minDelaySeconds: 8, maxDelaySeconds: 8)
        let oldClock = SearchTimingClock()
        let oldHTTP = TimingGallery(clock: oldClock)
        let fetch = GalleryMetadataFetchService(httpClient: oldHTTP)
        // Frozen previous scheduler for this fixture: up to 3 pages for each query,
        // one pause between every two requests and an extra pause between books.
        for (index, book) in books.enumerated() {
            if index > 0 { oldClock.wait(.seconds(8)) }
            let filename = URL(fileURLWithPath: book.filepath)
            let queries = try [GalleryMetadataFetchService.searchURL(hash: book.hash, site: .eHentai)]
                + ImportFilenameSearch.terms(for: filename).map { try GalleryMetadataFetchService.keywordSearchURL($0.text, site: .eHentai) }
            var results: [String: GallerySearchResult] = [:]
            var requested = false
            for firstURL in queries {
                var next: URL? = firstURL
                for _ in 0..<3 {
                    guard let url = next else { break }
                    if requested { oldClock.wait(.seconds(8)) }
                    requested = true
                    let page = try await fetch.searchPage(url: url, configuration: config.fetchConfiguration)
                    for hit in page.results { results[hit.importIdentity] = hit }
                    next = page.nextURL
                }
            }
            oldClock.wait(.seconds(8))
            _ = try await fetch.importPreviews(for: Array(results.values), hash: book.hash, configuration: config.fetchConfiguration)
        }
        let clock = SearchTimingClock()
        let http = TimingGallery(clock: clock)
        let pacer = ImportRequestPacer(now: { clock.now }, sleep: { clock.wait($0) })
        let service = makeService(fixture, client: http, pacer: pacer)
        for book in books {
            let search = try await service.discoverImportCandidates(for: book, rootURL: fixture.root, configuration: config,
                                                                  preferredURL: nil, keyword: nil)
            #expect(search.continuationURLs?.count == 3 && search.candidates.count == 2 && search.preselectedID == nil)
            #expect(search.candidates.allSatisfy { $0.metadataForCommit != nil })
        }
        let oldCounts = await oldHTTP.counts
        #expect(oldCounts == [18, 2])
        let newCounts = await http.counts
        #expect(newCounts == [6, 2])
        #expect(oldClock.measured.wait == .seconds(152) && oldClock.measured.network == .seconds(20))
        #expect(clock.measured.wait == .seconds(34) && clock.measured.network == .seconds(8))

        // An authoritative cached gallery makes no request and acquires neither clock.
        _ = try fixture.metadata.upsert(GalleryMetadata(hash: first.hash, galleryID: 1, galleryToken: "key", title: "Cached",
                                                       status: .correct, url: "https://e-hentai.org/g/1/key/"))
        let cached = try await service.discoverImportCandidates(for: first, rootURL: fixture.root, configuration: config,
                                                              preferredURL: nil, keyword: nil)
        #expect(cached.preselectedID == "1/key")
        #expect(clock.measured.wait == .seconds(34) && clock.measured.network == .seconds(8))
    }

    private var configuration: MetadataBatchConfiguration {
        MetadataBatchConfiguration(fetchConfiguration: GalleryMetadataFetchConfiguration(site: .eHentai),
                                   minDelaySeconds: 0, maxDelaySeconds: 0, retryCount: 0)
    }

    @MainActor
    private func runMetadata(_ store: CatalogStore, fixture: Fixture) async {
        store.refresh()
        store.startImportPipeline(
            securityScopedRootURL: fixture.root,
            configuration: configuration,
            useCoverSimilarity: false,
            useSemanticSeriesSimilarity: false,
            maximumCoverDistance: 0,
            localizer: AppLocalizer(language: .en)
        )
        for _ in 0..<200 where store.isProcessingImportPipeline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @MainActor
    private func makeStore(_ fixture: Fixture, client: FixtureHTTPClient) -> CatalogStore {
        CatalogStore(service: makeService(fixture, client: client), sleep: { _ in })
    }

    private func makeService(_ fixture: Fixture, client: any GalleryMetadataHTTPClient, pacer: ImportRequestPacer = ImportRequestPacer()) -> BookLibraryService {
        BookLibraryService(
            bookRepository: fixture.books,
            metadataRepository: fixture.metadata,
            importPipelineRepository: fixture.pipeline,
            metadataFetchService: GalleryMetadataFetchService(httpClient: client),
            importRequestPacer: pacer,
            coverCache: nil
        )
    }

    private func makeFixture(webInfo: String?, preferredURL: String? = nil, archiveName: String = "sample.cbz") throws -> Fixture {
        let root = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let archiveURL = root.appendingPathComponent(archiveName)
        let archive = try Archive(url: archiveURL, accessMode: .create)
        var entries = ["001.jpg": Data("page".utf8)]
        if let webInfo { entries["webinfo.txt"] = Data(webInfo.utf8) }
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        let database = try DatabaseManager(path: root.appendingPathComponent("NyaEH.sqlite").path)
        let books = SQLiteLibraryBookRepository(dbQueue: database.dbQueue)
        let metadata = SQLiteGalleryMetadataRepository(dbQueue: database.dbQueue)
        let pipeline = SQLiteImportPipelineRepository(dbQueue: database.dbQueue)
        let hash = String(repeating: "a", count: 40)
        let book = try books.insert(LibraryBook(title: "Sample", hash: hash, filepath: archiveURL.path, type: .archive, status: .unscanned, exist: true))
        let bookID = try #require(book.databaseID)
        try pipeline.reconcile(books: [book])
        if let preferredURL {
            var item = try #require(try pipeline.fetchItem(bookID: bookID))
            item.preferredGalleryURL = preferredURL
            try pipeline.updateItem(item)
        }
        return Fixture(root: root, hash: hash, bookID: bookID, books: books, metadata: metadata, pipeline: pipeline)
    }

    private func gdata(id: Int, token: String) -> Data {
        Data(#"{"gmetadata":[{"gid":"\#(id)","token":"\#(token)","title":"Remote","category":"Doujinshi","filecount":"1","tags":[]}]}"#.utf8)
    }
}

private struct Fixture {
    let root: URL
    let hash: String
    let bookID: Int64
    let books: SQLiteLibraryBookRepository
    let metadata: SQLiteGalleryMetadataRepository
    let pipeline: SQLiteImportPipelineRepository
}

private actor FixtureHTTPClient: GalleryMetadataHTTPClient {
    var responses: [Data]
    var requests: [URLRequest] = []
    let status: Int
    var statuses: [Int]

    init(responses: [Data], status: Int = 200, statuses: [Int] = []) {
        self.responses = responses
        self.status = status
        self.statuses = statuses
    }

    func data(for request: URLRequest, proxySettings: NetworkProxySettings) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !responses.isEmpty else { throw GalleryMetadataFetchError.invalidResponse }
        let data = responses.removeFirst()
        let code = statuses.isEmpty ? status : statuses.removeFirst()
        return (data, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }
}

private final class SearchTimingClock: Sendable {
    private let start = ContinuousClock.now
    private let times = Mutex((wait: Duration.zero, network: Duration.zero))
    var measured: (wait: Duration, network: Duration) { times.withLock { $0 } }
    var now: ContinuousClock.Instant { times.withLock { start.advanced(by: $0.wait + $0.network) } }
    func wait(_ time: Duration) { times.withLock { $0.wait += time } }
    func receiveResponse() { times.withLock { $0.network += .seconds(1) } }
}

private actor TimingGallery: GalleryMetadataHTTPClient {
    let clock: SearchTimingClock
    var searches = 0
    var details = 0
    var counts: [Int] { [searches, details] }
    init(clock: SearchTimingClock) { self.clock = clock }

    func data(for request: URLRequest, proxySettings: NetworkProxySettings) async throws -> (Data, HTTPURLResponse) {
        clock.receiveResponse()
        let url = try #require(request.url)
        let data: Data
        if request.httpMethod == "GET" {
            searches += 1
            var components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let page = Int(components.queryItems?.first { $0.name == "next" }?.value ?? "0") ?? 0
            let links = [page * 2 + 1, page * 2 + 2].map { #"<a href="/g/\#($0)/key/">Gallery \#($0)</a>"# }.joined()
            var next = ""
            if page < 2 {
                components.queryItems?.removeAll { $0.name == "next" }
                components.queryItems?.append(URLQueryItem(name: "next", value: String(page + 1)))
                let target = try #require(components.url).absoluteString.replacingOccurrences(of: "&", with: "&amp;")
                next = #"<a href="\#(target)" id="unext">Next</a>"#
            }
            data = Data((links + next).utf8)
        } else {
            details += 1
            let body = try #require(request.httpBody)
            let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let items = try #require(payload["gidlist"] as? [[Any]]).map { pair -> [String: Any] in
                ["gid": pair[0], "token": pair[1], "title": "Remote", "filecount": 1]
            }
            data = try JSONSerialization.data(withJSONObject: ["gmetadata": items])
        }
        return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
