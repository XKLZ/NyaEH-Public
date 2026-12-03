// Import discovery holds proposed metadata separately until the entire batch is confirmed.

import Foundation

struct ImportCandidateSearchFailure: LocalizedError, Sendable {
    let partial: ImportCandidateSearch
    let underlying: any Error

    var errorDescription: String? { underlying.localizedDescription }
}

/// One instance belongs to a library service. Only outbound requests acquire a lane;
/// waiting is cancellable and concurrent callers recheck after another caller has started.
actor ImportRequestPacer {
    enum Lane: Hashable { case search, details }
    private var started: [Lane: ContinuousClock.Instant] = [:]
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void

    init(now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.now = now
        self.sleep = sleep
    }

    func wait(for lane: Lane, configuration: MetadataBatchConfiguration) async throws {
        let interval = Duration.seconds(max(0, configuration.nextDelaySeconds()))
        while let last = started[lane] {
            try Task.checkCancellation()
            let remaining = now().duration(to: last.advanced(by: interval))
            guard remaining > .zero else { break }
            try await sleep(remaining)
        }
        try Task.checkCancellation()
        started[lane] = now()
    }
}

extension GallerySearchResult {
    var importIdentity: String { "\(galleryID)/\(galleryToken)" }
}

enum ImportFilenameSearch {
    // Only remove complete known fields. Unknown bracketed titles, credits, edition
    // markers and volume/part numbers can distinguish different galleries.
    private static let noiseFields: NSRegularExpression = {
        let noise = #"(?:中文|汉化|漢化|中国翻訳|中國翻譯|english|japanese|chinese|重压缩|重壓縮|recompressed|\d{2,5}\s*(?:px|dpi))"#
        let brackets = #"(?:\[\s*"# + noise + #"\s*\]|【\s*"# + noise + #"\s*】|\(\s*"# + noise + #"\s*\))"#
        return try! NSRegularExpression(pattern: brackets, options: .caseInsensitive)
    }()

    static func noiseRanges(in text: String) -> [Range<String.Index>] {
        noiseFields.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    static func terms(for archive: URL) -> [(text: String, evidence: String)] {
        let original = archive.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return [] }
        let cleaned = noiseFields.stringByReplacingMatches(in: original, range: NSRange(original.startIndex..., in: original), withTemplate: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned == original || cleaned.isEmpty
            ? [(original, "filename")]
            : [(original, "filename"), (cleaned, "cleanedFilename")]
    }
}

extension BookLibraryService {
    func discoverImportCandidates(
        for book: LibraryBook, rootURL: URL, configuration: MetadataBatchConfiguration,
        preferredURL: String?, keyword: String?
    ) async throws -> ImportCandidateSearch {
        try Task.checkCancellation()
        var discovery = ImportDiscovery(fetch: metadataFetchService, pacer: importRequestPacer, hash: book.hash, configuration: configuration)
        do {
            return try await discoverImportCandidates(for: book, rootURL: rootURL, preferredURL: preferredURL,
                                                      keyword: keyword, discovery: &discovery)
        } catch {
            try Task.checkCancellation()
            var partial = discovery.state
            partial.interruptedDiscoveryError = error.localizedDescription
            partial.error = error.localizedDescription
            partial.isComplete = false
            if partial.queries.isEmpty, let preferredURL { partial.queries.append(preferredURL) }
            throw ImportCandidateSearchFailure(partial: partial, underlying: error)
        }
    }

    private func discoverImportCandidates(
        for book: LibraryBook, rootURL: URL, preferredURL: String?, keyword: String?, discovery: inout ImportDiscovery
    ) async throws -> ImportCandidateSearch {
        let archive = URL(fileURLWithPath: book.filepath)
        // An explicit search can recover from a bad embedded URL or inspect alternatives
        // to an otherwise unique hit without mutating the saved URL.
        if let keyword {
            let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            if term.isEmpty {
                try await discovery.searchFilenames(archive)
            } else {
                try await discovery.searchKeyword(term, evidence: "keyword")
            }
            return try await discovery.finish()
        }

        let preferred = preferredURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !preferred.isEmpty {
            guard let url = URL(string: preferred), let result = Self.importGalleryLink(url) else {
                throw BookMetadataEditError.invalidGalleryURL
            }
            discovery.add(result, evidence: "manualURL")
            discovery.state.queries.append(result.url.absoluteString)
            return try await discovery.finish(preselect: result.importIdentity)
        }

        let embedded = try await Task.detached(priority: .utility) {
            try ArchiveWebInfoReader().galleryURL(in: archive, securityScopedRootURL: rootURL)
        }.cancellableValue
        if let embedded, let result = Self.importGalleryLink(embedded) {
            discovery.add(result, evidence: "webinfoURL")
            discovery.state.queries.append(embedded.absoluteString)
            return try await discovery.finish(preselect: result.importIdentity)
        }

        for metadata in try importCachedCandidates(for: book) where metadata.status == .correct {
            let address: String?
            if let cached = metadata.url, !cached.isEmpty {
                address = cached
            } else if let id = metadata.galleryID, let token = metadata.galleryToken {
                address = "https://\(discovery.configuration.fetchConfiguration.site.searchHost)/g/\(id)/\(token)/"
            } else {
                address = nil
            }
            guard let address, let url = URL(string: address), let result = Self.importGalleryLink(url),
                  metadata.galleryID.map({ $0 == result.galleryID }) ?? true,
                  metadata.galleryToken.map({ $0 == result.galleryToken }) ?? true else { continue }
            discovery.add(result, evidence: "localCache", metadata: metadata)
        }
        if discovery.state.candidates.count == 1 {
            return try await discovery.finish(preselect: discovery.state.candidates[0].id)
        }
        if book.hash.range(of: #"^[A-Fa-f0-9]{40}$"#, options: .regularExpression) != nil {
            let url = try GalleryMetadataFetchService.searchURL(hash: book.hash, site: discovery.configuration.fetchConfiguration.site)
            try await discovery.searchPage(url: url, text: book.hash, evidence: "sha1")
            if discovery.state.isComplete && discovery.state.candidates.count == 1 {
                return try await discovery.finish(preselect: discovery.state.candidates[0].id)
            }
        }
        try await discovery.searchFilenames(archive)
        return try await discovery.finish()
    }

    func previewImportCandidate(
        _ candidate: ImportGalleryCandidate, for book: LibraryBook, configuration: MetadataBatchConfiguration
    ) async throws -> ImportGalleryCandidate {
        guard let link = Self.importGalleryLink(candidate.url), link.importIdentity == candidate.id else {
            throw BookMetadataEditError.invalidGalleryURL
        }
        var discovery = ImportDiscovery(fetch: metadataFetchService, pacer: importRequestPacer, hash: book.hash,
                                        configuration: configuration, state: ImportCandidateSearch(candidates: [candidate]))
        let search = try await discovery.finish()
        guard let result = search.candidates.first, result.metadataForCommit != nil else {
            throw GalleryMetadataFetchError.apiError(search.error ?? GalleryMetadataFetchError.invalidResponse.localizedDescription)
        }
        return result
    }

    /// Loads one site results page. Previously downloaded candidates and remaining cursors
    /// are included in the return value and in recoverable failures.
    func loadMoreImportCandidates(
        for book: LibraryBook, search: ImportCandidateSearch, continuationURL: URL? = nil,
        configuration: MetadataBatchConfiguration
    ) async throws -> ImportCandidateSearch {
        try Task.checkCancellation()
        guard let url = continuationURL ?? search.continuationURLs?.first else { return search }
        guard search.continuationURLs?.contains(url) == true, url.path == "/", url.query != nil else {
            throw GalleryMetadataFetchError.invalidSearchURL
        }
        var discovery = ImportDiscovery(fetch: metadataFetchService, pacer: importRequestPacer, hash: book.hash,
                                        configuration: configuration, state: search)
        discovery.state.preselectedID = nil
        if search.readPageURLs == nil, let error = search.error {
            discovery.state.interruptedDiscoveryError = error
        }
        let sources = search.continuationSources?[url.absoluteString] ?? []
        let origins = sources.isEmpty ? [ImportSearchPageSource(query: url.absoluteString, evidence: "sitePage")] : sources
        do {
            for origin in origins where !discovery.state.queries.contains(origin.query) {
                discovery.state.queries.append(origin.query)
            }
            let ids = try await discovery.readPage(url, sources: origins)
            return try await discovery.finish(only: ids)
        } catch {
            try Task.checkCancellation()
            // A failed detail fetch retains the new rows. Keep this cursor retryable;
            // on retry, rows and successful previews merge by their gallery identity.
            var partial = discovery.state
            partial.readPageURLs?.removeAll { $0 == url }
            partial.addContinuation(url, sources: origins)
            partial.continuationURLs?.removeAll { $0 == url }
            partial.continuationURLs?.insert(url, at: 0)
            partial.error = error.localizedDescription
            partial.isComplete = false
            throw ImportCandidateSearchFailure(partial: partial, underlying: error)
        }
    }

    static func importGalleryLink(_ url: URL) -> GallerySearchResult? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let result = try? GalleryMetadataFetchService.searchResult(fromGalleryURL: url),
              result.galleryID > 0, result.galleryToken.range(of: #"^[a-zA-Z0-9]+$"#, options: .regularExpression) != nil
        else { return nil }
        return result
    }
}

private struct ImportDiscovery {
    let fetch: GalleryMetadataFetchService
    let pacer: ImportRequestPacer
    let hash: String
    let configuration: MetadataBatchConfiguration
    var state: ImportCandidateSearch
    private var positions: [String: Int]

    init(fetch: GalleryMetadataFetchService, pacer: ImportRequestPacer, hash: String,
         configuration: MetadataBatchConfiguration, state: ImportCandidateSearch = .init()) {
        self.fetch = fetch
        self.pacer = pacer
        self.hash = hash
        self.configuration = configuration
        self.state = state
        positions = Dictionary(state.candidates.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }

    mutating func searchFilenames(_ archive: URL) async throws {
        for (term, evidence) in ImportFilenameSearch.terms(for: archive) {
            try await searchKeyword(term, evidence: evidence)
        }
    }

    mutating func searchKeyword(_ term: String, evidence: String) async throws {
        let url = try GalleryMetadataFetchService.keywordSearchURL(term, site: configuration.fetchConfiguration.site)
        try await searchPage(url: url, text: term, evidence: evidence)
    }

    mutating func searchPage(url: URL, text: String, evidence: String) async throws {
        state.queries.append(text)
        _ = try await readPage(url, sources: [ImportSearchPageSource(query: text, evidence: evidence)])
    }

    mutating func readPage(_ url: URL, sources: [ImportSearchPageSource]) async throws -> Set<String> {
        try await pacer.wait(for: .search, configuration: configuration)
        let page = try await fetch.searchPage(url: url, configuration: configuration.fetchConfiguration)
        var ids = Set<String>()
        for result in page.results where BookLibraryService.importGalleryLink(result.url) != nil {
            ids.insert(result.importIdentity)
            for origin in sources { add(result, evidence: origin.evidence) }
        }
        if state.readPageURLs == nil { state.readPageURLs = [] }
        if state.readPageURLs?.contains(url) == false { state.readPageURLs?.append(url) }
        state.continuationURLs?.removeAll { $0 == url }
        state.continuationSources?.removeValue(forKey: url.absoluteString)
        if let next = page.nextURL {
            if state.readPageURLs?.contains(next) == true {
                state.interruptedDiscoveryError = GalleryMetadataFetchError.invalidResponse.localizedDescription
            } else {
                state.addContinuation(next, sources: sources)
            }
        }
        state.isComplete = state.continuationURLs?.isEmpty != false && state.interruptedDiscoveryError == nil
        return ids
    }

    mutating func add(_ result: GallerySearchResult, evidence: String, metadata: GalleryMetadata? = nil) {
        if let index = positions[result.importIdentity] {
            if !state.candidates[index].evidence.contains(evidence) { state.candidates[index].evidence.append(evidence) }
            return
        }
        positions[result.importIdentity] = state.candidates.count
        state.candidates.append(ImportGalleryCandidate(
            id: result.importIdentity, title: metadata?.title ?? result.title,
            url: result.url, metadata: metadata, evidence: [evidence]
        ))
    }

    mutating func finish(preselect: String? = nil, only ids: Set<String>? = nil) async throws -> ImportCandidateSearch {
        try Task.checkCancellation()
        let links = state.candidates.filter { (ids?.contains($0.id) ?? true) && $0.metadataForCommit == nil }.compactMap { candidate -> GallerySearchResult? in
            guard var link = BookLibraryService.importGalleryLink(candidate.url) else { return nil }
            link.title = candidate.title
            return link
        }
        var detailError: String?
        for start in stride(from: 0, to: links.count, by: 25) {
            let chunk = Array(links[start..<min(start + 25, links.count)])
            do {
                try await pacer.wait(for: .details, configuration: configuration)
                let previews = try await fetch.importPreviews(for: chunk, hash: hash, configuration: configuration.fetchConfiguration)
                for (id, preview) in previews {
                    guard let index = positions[id] else { continue }
                    state.candidates[index].metadata = preview.metadata
                    state.candidates[index].title = preview.metadata.title ?? state.candidates[index].title
                    state.candidates[index].thumbnailURL = preview.thumbnail
                }
                if previews.count != chunk.count { detailError = GalleryMetadataFetchError.invalidResponse.localizedDescription }
            } catch GalleryMetadataFetchError.apiError(let message) {
                // Keep the supplied link/evidence for review even when it is no longer accessible.
                detailError = message
            }
        }
        try Task.checkCancellation()
        state.error = detailError ?? state.interruptedDiscoveryError
        if let candidate = state.candidates.first, state.candidates.count == 1, candidate.id == preselect,
           candidate.metadataForCommit != nil, state.error == nil, state.isComplete {
            state.preselectedID = candidate.id
        } else {
            state.preselectedID = nil
        }
        return state
    }
}
