import SwiftUI
import ImageIO

struct ImportBatchHistoryView: View {
    let batch: ImportPipelineBatch
    let members: [ImportReviewMember]
    let localizer: AppLocalizer
    let proxy: NetworkProxySettings
    @State private var expandedID: Int64?

    let onSearchArrivals: (BookSearchFilters) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if members.count < batch.totalCount {
                Text(localizer.string(.reviewHistoryGap)).font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(members) { member in
                        row(member)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ member: ImportReviewMember) -> some View {
        let expanded = expandedID == member.id
        let state = localizer.string(member.historyStatusKey)
        let file = URL(fileURLWithPath: member.book.filepath).lastPathComponent
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ImportReviewRowSummary(member: member, localizer: localizer, proxy: proxy, history: true)
                Button { expandedID = expanded ? nil : member.id } label: {
                    HStack(spacing: 6) {
                        Text(state).font(.caption).multilineTextAlignment(.trailing)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .frame(maxWidth: 160, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(localizer.string(expanded ? .collapseSection : .expandSection))
                .accessibilityLabel(Text(verbatim: file + ", " + state + ", " + localizer.string(expanded ? .collapseSection : .expandSection)))
                .accessibilityIdentifier("import-member-\(member.id)")
            }
            if expanded {
                Divider()
                ImportMemberHistory(member: member, localizer: localizer, proxy: proxy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("import-history-detail-\(member.id)")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { TaskStatusGradient(tint: member.rowColor(processing: false), processing: false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: file + ", " + state))
        .accessibilityIdentifier("import-history-row-\(member.id)")
    }

    private var header: some View {
        let live = members.filter { !$0.isDeleted }
        let ready = live.count(where: \.isReady)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(format: localizer.string(.importBatchNumberFormat), batch.id)).font(.title3.bold())
                Text(localizer.string(batch.historyStageKey)).font(.headline)
                if batch.deletedCount > 0 {
                    Text(localizer.string(.importDeletedCount) + " " + String(batch.deletedCount))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                let arrivals = BookSearchFilters.arrivals(for: members)
                Button(localizer.string(.searchViewImportDates)) {
                    if let arrivals { onSearchArrivals(arrivals) }
                }
                .disabled(arrivals == nil)
                .help(localizer.string(arrivals == nil ? .searchImportDatesUnavailable : .searchViewImportDates))
                .accessibilityIdentifier("import-search-batch")
                Text(String(format: localizer.string(.reviewReadyFormat), ready, batch.totalCount))
                    .monospacedDigit()
            }
            Text(String(format: localizer.string(.reviewOutcomeFormat),
                        live.count { if case .accepted = $0.decision { true } else { false } },
                        live.count { if case .selected = $0.decision { true } else { false } },
                        live.count { $0.decision == .localOnly }))
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

extension ImportReviewMember {
    var historyStatusKey: L10nKey {
        if isDeleted { return .reviewDeleted }
        return historyChoiceKey ?? reviewStatusKey
    }

    var historyChoiceKey: L10nKey? {
        switch decision {
        case .undecided: return nil
        case .localOnly: return .reviewLocal
        case .legacyApplied: return .reviewLegacy
        case .existingMetadata: return .importMetadataSourceExisting
        case .accepted, .selected:
            switch confirmationSource {
            case .automaticBatch: return .reviewAutomaticallyAdopted
            case .individual: return .reviewIndividuallyConfirmed
            case nil: return .reviewConfirmationUnrecorded
            }
        }
    }

    var reviewStatusKey: L10nKey {
        if isDeleted { return .reviewDeleted }
        switch decision {
        case .localOnly: return .reviewLocal
        case .legacyApplied: return .reviewLegacy
        case .existingMetadata: return .importMetadataSourceExisting
        case .selected: return .reviewSelected
        case .accepted: return .reviewAccepted
        case .undecided:
            guard let search else { return .reviewUndecided }
            if search.preselectedID != nil { return .reviewPreselection }
            if !search.candidates.isEmpty { return .reviewChoose }
            return search.error == nil ? .reviewUnmatched : .importWorkflowNeedsAttention
        }
    }
}

private struct ImportMemberHistory: View {
    let member: ImportReviewMember
    let localizer: AppLocalizer
    let proxy: NetworkProxySettings
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            localArchive
            if let original = member.bookAtImport, original.filepath != member.book.filepath || original.hash != member.book.hash
                || original.fileCount != member.book.fileCount || original.bundleSize != member.book.bundleSize
                || original.mtime != member.book.mtime {
                LabeledContent(localizer.string(.reviewOriginalArchive)) {
                    Text(archiveFacts(original)).textSelection(.enabled)
                }.font(.caption)
            }
            if let label = member.historyChoiceKey {
                Text(localizer.string(label)).font(.callout)
            }
            if let result = member.search {
                searchRecord(result, key: "current", final: true)
            }
            if !member.previousSearches.isEmpty {
                DisclosureGroup(localizer.string(.reviewPrevious)) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(member.previousSearches.enumerated()), id: \.offset) { index, result in
                            searchRecord(result, key: String(index), final: false)
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(Array((member.organizationHistory ?? []).enumerated()), id: \.offset) { _, event in
                let stage = localizer.string(event.kind == "version" ? .importWorkflowVersion : .importWorkflowCollection)
                let result: L10nKey = switch event.outcome {
                case "accepted": .reviewDecisionAccepted
                case "dismissed": .reviewDecisionDismissed
                case "stale": .reviewDecisionStale
                case "finalMembership": .reviewFinalMembership
                default: .reviewNoRecommendation
                }
                let target = event.targetName ?? event.targetID.map { "#\($0)" }
                VStack(alignment: .leading, spacing: 2) {
                    Text([stage, localizer.string(result), target].compactMap { $0 }.joined(separator: " · "))
                    if event.decidedAt > 0 {
                        let date = Date(timeIntervalSince1970: Double(event.decidedAt) / 1_000)
                        Text([event.recommendationID.map { "#\($0)" }, date.formatted(date: .abbreviated, time: .shortened)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.font(.callout).textSelection(.enabled)
            }
            ForEach(Array(member.events.enumerated()), id: \.offset) { _, event in
                Text(eventMessage(event)).font(.callout).textSelection(.enabled)
            }
        }
    }

    private func eventMessage(_ event: String) -> String {
        if event == "Legacy batch: only surviving records are available." { return localizer.string(.reviewHistoryGap) }
        if event == "Source changed or unavailable; previous choice invalidated." { return localizer.string(.reviewSourceInvalid) }
        let prefix = "Source reviewed again · "
        if event.hasPrefix(prefix) { return localizer.string(.reviewSourceChecked) + " · " + event.dropFirst(prefix.count) }
        return event
    }

    private var localArchive: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(localizer.string(.reviewLocalSource)).font(.caption).foregroundStyle(.secondary)
            ImportCopyableTitle(text: URL(fileURLWithPath: member.book.filepath).lastPathComponent, matches: [],
                                localizer: localizer, identifier: "history-copy-file-\(member.id)", lineLimit: 4)
            Text(archiveFacts(member.book)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func archiveFacts(_ book: LibraryBook) -> String {
        let size = book.bundleSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        let modified = book.mtime.map { Date(timeIntervalSince1970: Double($0) / 1_000).formatted(date: .numeric, time: .standard) }
        return [book.filepath, book.hash.isEmpty ? nil : book.hash, book.fileCount.map(localizer.bookPageCount),
                size, modified, book.languageCode == "unknown" ? nil : book.languageCode].compactMap { $0 }.joined(separator: " · ")
    }

    private func candidateTitle(_ candidate: ImportGalleryCandidate, key: String) -> some View {
        let titles = ImportTitleComparison(archiveURL: URL(fileURLWithPath: member.book.filepath), candidate: candidate)
        return VStack(alignment: .leading, spacing: 2) {
            ImportCopyableTitle(text: titles.candidateTitle, matches: titles.candidateMatches, localizer: localizer,
                                identifier: "history-copy-title-\(member.id)-\(key)-\(candidate.id)", lineLimit: 4)
                .font(.headline)
            let alternate = titles.usesJapaneseTitle ? (candidate.metadata?.title ?? candidate.title) : candidate.metadata?.titleJpn
            if let alternate, !alternate.isEmpty, alternate != titles.candidateTitle {
                ImportCopyableTitle(text: alternate, matches: [], localizer: localizer,
                                    identifier: "history-copy-alternate-\(member.id)-\(key)-\(candidate.id)", lineLimit: 4)
                    .font(.caption)
            }
            Link(localizer.string(.openInBrowser), destination: candidate.url).font(.caption)
        }
    }

    private func searchRecord(_ result: ImportCandidateSearch, key: String, final: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !result.queries.isEmpty {
                Text(localizer.string(.reviewSearchTerms)).font(.headline)
                Text(result.queries.joined(separator: "\n")).font(.callout).textSelection(.enabled)
            }
            if let error = result.error { Label(error, systemImage: "exclamationmark.triangle").textSelection(.enabled) }
            if let priorError = result.interruptedDiscoveryError, priorError != result.error {
                Label(priorError, systemImage: "exclamationmark.triangle").textSelection(.enabled)
            }
            if !result.isComplete { Text(localizer.string(.reviewPartial)).font(.caption) }
            if let pages = result.readPageURLs, !pages.isEmpty {
                Text(localizer.importHistoryVisitedPages).font(.caption).foregroundStyle(.secondary)
                ForEach(pages, id: \.self) { url in Link(url.absoluteString, destination: url).font(.caption) }
            }
            if let pages = result.continuationURLs, !pages.isEmpty {
                Text(localizer.importHistoryRemainingPages).font(.caption).foregroundStyle(.secondary)
                ForEach(pages, id: \.self) { url in Link(url.absoluteString, destination: url).font(.caption) }
            }
            if result.isComplete, result.error == nil, result.candidates.isEmpty {
                Text(localizer.string(.reviewUnmatched)).foregroundStyle(.secondary)
            }
            ForEach(result.candidates) { candidate in
                candidateRow(candidate, in: result, key: key, final: final)
            }
        }
    }

    private func candidateRow(_ candidate: ImportGalleryCandidate, in result: ImportCandidateSearch,
                              key: String, final: Bool) -> some View {
        let selected = final && member.decision.candidateID == candidate.id
        let preselected = result.preselectedID == candidate.id
        return HStack(alignment: .top, spacing: 12) {
            ImportCoverComparison(book: member.book, candidate: candidate, proxy: proxy, localizer: localizer,
                                  accessibilityID: "import-history-cover-\(member.id)-\(key)-\(candidate.id)")
            VStack(alignment: .leading, spacing: 4) {
                candidateTitle(candidate, key: key)
                if let metadata = candidate.metadata {
                    let languages = TagParser.parseJSON(metadata.tags).filter { $0.namespace == "language" }.map(\.name)
                    Text([metadata.pages.map(localizer.bookPageCount), languages.isEmpty ? nil : languages.joined(separator: " / ")]
                        .compactMap { $0 }.joined(separator: " · "))
                }
                Text(candidate.evidenceText(in: result, localizer: localizer)).font(.caption)
                if selected {
                    let choice: L10nKey = if case .accepted = member.decision { .reviewAccepted } else { .reviewSelected }
                    Label(localizer.string(choice), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if preselected {
                    Label(localizer.string(.reviewPreselection), systemImage: "circle.dashed")
                }
            }
        }.padding(.vertical, 4)
    }

}

extension ImportGalleryCandidate {
    func evidenceText(in result: ImportCandidateSearch, localizer: AppLocalizer, primaryOnly: Bool = false) -> String {
        // Evidence from earlier searches can survive a later manual URL selection.
        // Only the completed, single-hash search itself establishes this wording.
        let onlyHashHit = result.isComplete && result.candidates.count == 1 && result.preselectedID == id
            && result.queries.count == 1 && result.queries[0].count == 40 && result.queries[0].allSatisfy(\.isHexDigit)
        let origins = primaryOnly ? evidence.prefix(1) : evidence[...]
        return origins.map { origin in
            origin == "sha1" && onlyHashHit ? localizer.string(.reviewSingleSHA1Result) : evidenceLabel(origin, localizer: localizer)
        }.joined(separator: " · ")
    }

    private func evidenceLabel(_ evidence: String, localizer: AppLocalizer) -> String {
        switch evidence {
        case "manualURL": localizer.string(.reviewEvidenceManual)
        case "webinfoURL": "webinfo.txt"
        case "localCache": localizer.string(.importMetadataSourceLocalCache)
        case "sha1": "SHA1"
        case "filename": localizer.string(.reviewEvidenceFile)
        case "cleanedFilename": localizer.string(.reviewEvidenceCleanFile)
        case "keyword": localizer.string(.reviewEvidenceKeyword)
        case "sitePage": localizer.string(.reviewEvidenceSitePage)
        default: evidence
        }
    }
}

struct ImportGalleryThumbnail: View {
    let url: URL?
    let proxy: NetworkProxySettings
    var width: CGFloat = 70
    var height: CGFloat = 94
    @State private var pixels: CGImage?
    @Environment(\.coverPrivacyRule) private var privacy

    var body: some View {
        Group {
            if let pixels {
                CoverPrivacySurface(context: .init(bookID: url?.absoluteString ?? "", path: url?.absoluteString, rule: privacy),
                                    width: width, height: height, cornerRadius: 4) {
                    Image(decorative: pixels, scale: 1).resizable().scaledToFit()
                }
            } else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
        .frame(width: width, height: height)
        .background(.quaternary, in: .rect(cornerRadius: 4))
        .task(id: url) {
            pixels = nil
            guard let url else { return }
            let proxy = self.proxy
            let worker = Task.detached(priority: .utility) {
                try Task.checkCancellation()
                return await Self.load(url: url, proxy: proxy)
            }
            let image = try? await worker.cancellableValue
            guard !Task.isCancelled else { return }
            pixels = image
        }
    }

    nonisolated private static func load(url: URL, proxy: NetworkProxySettings) async -> CGImage? {
        guard url.scheme == "https", url.user == nil, url.password == nil else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = proxy.connectionProxyDictionary
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            let (file, response) = try await session.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4 * 1024 * 1024,
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil), !Task.isCancelled else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 224
            ] as CFDictionary)
        } catch { return nil }
    }
}
