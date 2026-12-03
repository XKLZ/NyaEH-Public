// Candidate discovery and review are drafts until the entire batch is confirmed.
import Foundation

struct ImportPageComparison: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case equal, near, far, unknown }

    let local: Int?
    let gallery: Int?

    init(local: Int?, gallery: Int?) {
        self.local = local.flatMap { $0 > 0 ? $0 : nil }
        self.gallery = gallery.flatMap { $0 > 0 ? $0 : nil }
    }

    var kind: Kind {
        guard let local, let gallery else { return .unknown }
        let difference = abs(local - gallery)
        if difference == 0 { return .equal }
        return difference <= 5 ? .near : .far
    }

    var allowsAutomatic: Bool { kind == .equal || kind == .near }
}

enum ImportReviewConfirmationSource: String, Codable, Sendable {
    case automaticBatch, individual
}

struct ImportGalleryCandidate: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var url: URL
    var metadata: GalleryMetadata? = nil
    var thumbnailURL: URL? = nil
    var evidence: [String] = []

    /// Selection and persistence validate exactly the same locator and preview identity.
    var metadataForCommit: GalleryMetadata? {
        guard var metadata, metadata.status == .correct,
              let link = BookLibraryService.importGalleryLink(url),
              id == "\(link.galleryID)/\(link.galleryToken)",
              metadata.galleryID.map({ $0 == link.galleryID }) ?? true,
              metadata.galleryToken.map({ $0 == link.galleryToken }) ?? true else { return nil }
        metadata.galleryID = link.galleryID
        metadata.galleryToken = link.galleryToken
        metadata.url = url.absoluteString
        return metadata
    }
}

struct ImportSearchPageSource: Codable, Equatable, Sendable {
    let query: String
    let evidence: String
}

struct ImportCandidateSearch: Codable, Equatable, Sendable {
    var candidates: [ImportGalleryCandidate] = []
    var preselectedID: String? = nil
    var queries: [String] = []
    var error: String? = nil
    var isComplete: Bool = true
    // Older drafts have only URLs. New drafts can attribute a page shared by multiple searches.
    var continuationURLs: [URL]? = nil
    var continuationSources: [String: [ImportSearchPageSource]]? = nil
    var readPageURLs: [URL]? = nil
    var interruptedDiscoveryError: String? = nil
}

enum ImportReviewDecision: Codable, Equatable, Sendable {
    case undecided
    case accepted(String)
    case selected(String)
    case localOnly
    case existingMetadata
    case legacyApplied

    var candidateID: String? {
        switch self {
        case .accepted(let id), .selected(let id): id
        default: nil
        }
    }

    var isDecided: Bool { self != .undecided }
}

struct ImportOrganizationHistoryEvent: Codable, Equatable, Sendable {
    var kind: String
    var outcome: String
    var recommendationID: Int64?
    var targetID: Int64?
    var targetName: String?
    var decidedAt: Int64
}

struct ImportReviewMember: Codable, Equatable, Identifiable, Sendable {
    var batchID: Int64
    var bookID: Int64
    var book: LibraryBook
    var revision: Int = 0
    var search: ImportCandidateSearch? = nil
    var decision: ImportReviewDecision = .undecided
    var events: [String] = []
    var isDeleted: Bool = false
    var previousSearches: [ImportCandidateSearch] = []
    var bookAtImport: LibraryBook? = nil
    var organizationHistory: [ImportOrganizationHistoryEvent]? = nil

    var confirmationSource: ImportReviewConfirmationSource? = nil

    var id: Int64 { bookID }

    var reviewCandidate: ImportGalleryCandidate? {
        guard let search else { return nil }
        switch decision {
        case .localOnly: return nil
        case .accepted(let id), .selected(let id): return search.candidates.first { $0.id == id }
        case .undecided, .existingMetadata, .legacyApplied:
            if let id = search.preselectedID, let chosen = search.candidates.first(where: { $0.id == id }) { return chosen }
            return search.candidates.count == 1 ? search.candidates.first : nil
        }
    }

    var pageComparison: ImportPageComparison {
        ImportPageComparison(local: book.fileCount, gallery: reviewCandidate?.metadata?.pages)
    }

    private var eligiblePreselection: ImportGalleryCandidate? {
        guard !isDeleted, book.exist, book.status != .broken, book.status != .missing,
              let search, search.isComplete, search.error == nil,
              search.continuationURLs?.isEmpty != false, search.candidates.count == 1,
              let candidate = search.candidates.first, candidate.id == search.preselectedID,
              candidate.evidence.contains(where: { ["manualURL", "webinfoURL", "localCache", "sha1"].contains($0) }),
              let metadata = candidate.metadataForCommit,
              ImportPageComparison(local: book.fileCount, gallery: metadata.pages).allowsAutomatic else { return nil }
        return candidate
    }

    var automaticCandidate: ImportGalleryCandidate? {
        decision == .undecided ? eligiblePreselection : nil
    }

    var isReady: Bool {
        if isDeleted { return true }
        switch decision {
        case .undecided: return automaticCandidate != nil
        case .accepted:
            // Old draft acceptances could be made by the former bulk button; there is no proof of individual review.
            return reviewCandidate?.metadataForCommit != nil && (confirmationSource != nil || eligiblePreselection != nil)
        case .selected: return reviewCandidate?.metadataForCommit != nil
        case .localOnly, .existingMetadata, .legacyApplied: return true
        }
    }

    mutating func recordSearch(_ result: ImportCandidateSearch) {
        if let search { previousSearches.append(search) }
        search = result.combined(with: search)
    }
}

extension ImportCandidateSearch {
    /// Keep alternative galleries available when refining a query. Preselection belongs to the latest search.
    func combined(with previous: ImportCandidateSearch?) -> ImportCandidateSearch {
        guard let previous else { return self }
        var joined = self
        joined.candidates = previous.candidates
        var positions = Dictionary(previous.candidates.enumerated().map { ($0.element.id, $0.offset) },
                                   uniquingKeysWith: { first, _ in first })
        for fresh in candidates {
            guard let index = positions[fresh.id] else {
                positions[fresh.id] = joined.candidates.count
                joined.candidates.append(fresh)
                continue
            }
            let prior = joined.candidates[index]
            var candidate = fresh
            candidate.evidence = prior.evidence
            for origin in fresh.evidence where !candidate.evidence.contains(origin) { candidate.evidence.append(origin) }
            if candidate.metadata == nil {
                candidate.metadata = prior.metadata
                candidate.title = prior.metadata?.title ?? fresh.title
            }
            if candidate.thumbnailURL == nil { candidate.thumbnailURL = prior.thumbnailURL }
            joined.candidates[index] = candidate
        }
        let read = (readPageURLs ?? []) + (previous.readPageURLs ?? [])
        joined.readPageURLs = read.isEmpty ? nil : Array(Set(read)).sorted { $0.absoluteString < $1.absoluteString }
        let visited = Set(read)
        joined.continuationURLs = nil
        joined.continuationSources = nil
        for result in [self, previous] {
            for url in result.continuationURLs ?? [] where !visited.contains(url) {
                joined.addContinuation(url, sources: result.continuationSources?[url.absoluteString] ?? [])
            }
        }
        if joined.continuationURLs?.isEmpty == false { joined.isComplete = false }
        if joined.candidates.count != 1 || !joined.isComplete || joined.error != nil { joined.preselectedID = nil }
        return joined
    }

    mutating func addContinuation(_ url: URL, sources: [ImportSearchPageSource]) {
        if continuationURLs == nil { continuationURLs = [] }
        if continuationURLs?.contains(url) == false { continuationURLs?.append(url) }
        guard !sources.isEmpty else { return }
        if continuationSources == nil { continuationSources = [:] }
        var combined = continuationSources?[url.absoluteString] ?? []
        for source in sources where !combined.contains(source) { combined.append(source) }
        continuationSources?[url.absoluteString] = combined
    }

}
