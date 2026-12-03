import AppKit
import SwiftUI

@MainActor
enum ImportTitleClipboard {
    // An isolated host exercises the real pasteboard write without touching the user's clipboard.
    static let pasteboard: NSPasteboard = {
        switch TestRuntime.current {
        case .success(let runtime):
            if let runtime, runtime.profile == "qa" {
                return NSPasteboard(name: .init("NyaEH.ImportTitles." + runtime.session))
            }
            return .general
        case .failure:
            return .withUniqueName()
        }
    }()

    @discardableResult
    static func copy(_ title: String) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(title, forType: .string)
    }
}

// The inbox page can evict a row while the user is comparing candidates.
// Keep its unsubmitted input and local page for the lifetime of this batch.
@MainActor
final class ImportInlineReviewDrafts {
    private var batchID: Int64?
    private var byBookID: [Int64: ImportInlineReviewDraft] = [:]

    func draft(for member: ImportReviewMember) -> ImportInlineReviewDraft {
        if batchID != member.batchID {
            reset()
            batchID = member.batchID
        }
        if let existing = byBookID[member.id] { return existing }
        let new = ImportInlineReviewDraft()
        byBookID[member.id] = new
        return new
    }

    func reset() {
        byBookID.removeAll()
        batchID = nil
    }
}

@MainActor @Observable
final class ImportInlineReviewDraft {
    var input = ""
    var candidatePage = 1

    private struct RankingInput: Equatable {
        let revision: Int
        let path: String
        let pages: Int?
        let decision: ImportReviewDecision
    }
    @ObservationIgnored private var lastRankingInput: RankingInput?
    @ObservationIgnored private var ranking: [ImportGalleryCandidate] = []

    func rankedCandidates(for member: ImportReviewMember) -> [ImportGalleryCandidate] {
        let current = RankingInput(revision: member.revision, path: member.book.filepath,
                                   pages: member.book.fileCount, decision: member.decision)
        if current != lastRankingInput {
            ranking = member.rankedCandidates
            lastRankingInput = current
        }
        return ranking
    }
}

struct ImportInlineReviewRow: View {
    let member: ImportReviewMember
    let draft: ImportInlineReviewDraft
    let isExpanded: Bool
    let editable: Bool
    let processing: Bool
    let proxy: NetworkProxySettings
    let localizer: AppLocalizer
    let onToggle: () -> Void
    let onDecision: (ImportReviewDecision) -> Void
    let onSearch: (String?, String?) -> Void
    let onPreview: (ImportGalleryCandidate) -> Void
    let onLoadMore: () -> Void
    let onOpen: () -> Void

    @State private var clipboardError = false

    private var archive: URL { URL(fileURLWithPath: member.book.filepath) }
    private var canEdit: Bool { editable && !member.isDeleted }
    private var candidates: [ImportGalleryCandidate] { member.search?.candidates ?? [] }
    private var localTitle: String { archive.deletingPathExtension().lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    summary
                    shortcutActions
                }
                VStack(alignment: .leading, spacing: 8) {
                    summary
                    HStack { Spacer(minLength: 0); shortcutActions }
                }
            }
            if clipboardError {
                Label(localizer.string(.importClipboardGalleryURLInvalid), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("import-inline-paste-error-\(member.id)")
            }
            if let error = member.search?.error, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .accessibilityIdentifier("import-inline-request-error-\(member.id)")
            }
            if isExpanded {
                Divider()
                expandedContent
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { TaskStatusGradient(tint: member.rowColor(processing: processing), processing: processing) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: localTitle + ", " + localizer.string(statusKey)))
        .accessibilityValue(Text(verbatim: localizer.string(statusKey)))
        .accessibilityIdentifier("import-inline-row-\(member.id)")
        .help(localizer.string(statusKey))
        .onChange(of: member.decision) { clipboardError = false }
    }

    private var summary: some View {
        ImportReviewRowSummary(member: member, localizer: localizer, proxy: proxy)
    }

    private var statusKey: L10nKey {
        if processing { return .importItemMetadataFetching }
        if member.isDeleted { return .reviewDeleted }
        if member.automaticCandidate != nil { return .inlineCanAutoConfirm }
        if member.confirmationSource == .individual, member.decision.candidateID != nil {
            return .reviewIndividuallyConfirmed
        }
        if !member.isReady, member.search?.error != nil { return .importWorkflowNeedsAttention }
        if !member.isReady, member.reviewCandidate != nil { return .reviewUndecided }
        if candidates.isEmpty, member.search?.isComplete != true, !member.isReady { return .importItemMetadataWaiting }
        return member.reviewStatusKey
    }


    private func titleLine(_ key: L10nKey, text: String, matches: [Range<String.Index>],
                           identifier: String) -> some View {
        ImportCopyableTitle(text: text, matches: matches, localizer: localizer, identifier: identifier)
            .accessibilityHint([localizer.string(key), localizer.string(.copyTitle)].joined(separator: ", "))
    }

    private func pages(_ comparison: ImportPageComparison, identifier: String) -> some View {
        ImportRowPagePill(comparison: comparison, localizer: localizer)
            .accessibilityIdentifier(identifier)
    }

    private var actionKey: L10nKey {
        if isExpanded { return .inlineHideCandidates }
        if !member.isReady, candidates.count > 1 { return .inlineCompareCandidates }
        if candidates.isEmpty && !member.isReady { return .inlineRefineSearch }
        return .inlineChangeCandidate
    }

    private var shortcutActions: some View {
        HStack(spacing: 6) {
            Button(action: pasteURL) {
                Label(localizer.string(.inlinePasteGallery), systemImage: "doc.on.clipboard")
            }
            .disabled(!canEdit)
            .accessibilityIdentifier("import-inline-paste-\(member.id)")
            if !member.isReady, let candidate = member.reviewCandidate {
                Button(localizer.string(candidate.metadataForCommit == nil ? .reviewMetadataMissing : .inlineUseMatch)) {
                    if candidate.metadataForCommit == nil { onPreview(candidate) }
                    else { onDecision(.selected(candidate.id)) }
                }
                .disabled(!canEdit)
                .accessibilityIdentifier("import-inline-accept-\(member.id)")
            }
            Button(action: onToggle) {
                Label(localizer.string(actionKey), systemImage: isExpanded ? "chevron.up" : "chevron.down")
            }
            .accessibilityIdentifier("import-inline-toggle-\(member.id)")
            Menu {
                Button(localizer.string(.details), action: onOpen)
                    .disabled(member.isDeleted)
                    .accessibilityIdentifier("import-inline-open-\(member.id)")
                if let candidate = member.reviewCandidate {
                    Link(localizer.string(.openInBrowser), destination: candidate.url)
                }
                Button(localizer.string(.reviewLocal)) { onDecision(.localOnly) }
                    .disabled(!canEdit || member.decision == .localOnly)
                    .accessibilityIdentifier("import-inline-menu-local-\(member.id)")
            } label: {
                Label(localizer.string(.managementMoreActions), systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("import-inline-more-\(member.id)")
        }
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            ImportReviewSearchField(draft: draft, bookID: member.id, localTitle: localTitle,
                                    localizer: localizer, onSubmit: submitSearch)
                .disabled(!canEdit)
            if let result = member.search {
                let ranked = draft.rankedCandidates(for: member)
                let page = Pagination.clampedPage(draft.candidatePage, itemCount: ranked.count, pageSize: 5)
                let pageCount = Pagination.pageCount(itemCount: ranked.count, pageSize: 5)
                ForEach(Pagination.pageItems(ranked, page: page, pageSize: 5)) { candidate in
                    candidateLine(candidate, in: result)
                    Divider()
                }
                HStack(spacing: 8) {
                    if pageCount > 1 {
                        Button { draft.candidatePage = page - 1 } label: {
                            Label(localizer.string(.previousPage), systemImage: "chevron.left")
                        }.labelStyle(.iconOnly).disabled(page == 1)
                            .accessibilityIdentifier("import-inline-prev-\(member.id)")
                        Text("\(page) / \(pageCount)").monospacedDigit()
                            .accessibilityIdentifier("import-inline-candidate-page-\(member.id)")
                        Button { draft.candidatePage = page + 1 } label: {
                            Label(localizer.string(.nextPage), systemImage: "chevron.right")
                        }.labelStyle(.iconOnly).disabled(page == pageCount)
                            .accessibilityIdentifier("import-inline-next-\(member.id)")
                    }
                    if result.continuationURLs?.isEmpty == false {
                        Button(localizer.string(.inlineLoadMore), action: onLoadMore)
                            .disabled(!canEdit)
                            .accessibilityIdentifier("import-inline-load-more-\(member.id)")
                    }
                }.font(.caption)
                if !result.isComplete, result.error == nil, result.continuationURLs?.isEmpty != false {
                    Text(localizer.string(.reviewPartial)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.controlSize(.small)
    }

    private func candidateLine(_ candidate: ImportGalleryCandidate, in result: ImportCandidateSearch) -> some View {
        let titles = ImportTitleComparison(archiveURL: archive, candidate: candidate)
        let selected = member.decision.candidateID == candidate.id && member.isReady
        return HStack(spacing: 10) {
            ImportCoverComparison(book: member.book, candidate: candidate, proxy: proxy, localizer: localizer,
                                  accessibilityID: "import-cover-\(member.id)-\(candidate.id)")
            VStack(alignment: .leading, spacing: 4) {
                if candidates.count > 1 {
                    titleLine(.inlineLocalTitle, text: titles.localTitle, matches: titles.localMatches,
                              identifier: "import-inline-copy-local-\(member.id)-\(candidate.id)")
                }
                titleLine(.inlineGalleryTitle, text: titles.candidateTitle, matches: titles.candidateMatches,
                          identifier: "import-inline-copy-gallery-\(member.id)-\(candidate.id)")
                let alt = titles.usesJapaneseTitle ? (candidate.metadata?.title ?? candidate.title) : candidate.metadata?.titleJpn
                if let alt, !alt.isEmpty, alt != titles.candidateTitle {
                    ImportCopyableTitle(text: alt, matches: [], localizer: localizer,
                                        identifier: "import-inline-copy-alt-\(member.id)-\(candidate.id)")
                        .font(.caption)
                }
                HStack {
                    if let metadata = candidate.metadata {
                        let languages = TagParser.parseJSON(metadata.tags).filter { $0.namespace == "language" }.map(\.name)
                        if !languages.isEmpty { Text(languages.joined(separator: " / ")) }
                    }
                    Text(candidate.evidenceText(in: result, localizer: localizer))
                    Link(localizer.string(.openInBrowser), destination: candidate.url)
                }.font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            pages(.init(local: member.book.fileCount, gallery: candidate.metadata?.pages),
                  identifier: "import-inline-pages-\(member.id)-\(candidate.id)")
            Button(localizer.string(candidate.metadataForCommit == nil ? .reviewMetadataMissing : selected ? .reviewSelected : .inlineUseMatch)) {
                if candidate.metadataForCommit == nil { onPreview(candidate) }
                else { onDecision(.selected(candidate.id)) }
            }
            .disabled(!canEdit || selected)
            .accessibilityIdentifier("import-inline-select-\(member.id)-\(candidate.id)")
        }
    }

    private func submitSearch(_ term: String) {
        guard canEdit else { return }
        clipboardError = false
        draft.candidatePage = 1
        if URL(string: term)?.scheme != nil { onSearch(nil, term) }
        else { onSearch(term, nil) }
    }

    private func pasteURL() {
        guard canEdit else { return }
        guard let url = ImportGalleryURLPasteboardReader.read(from: ImportTitleClipboard.pasteboard) else {
            clipboardError = true
            return
        }
        clipboardError = false
        draft.candidatePage = 1
        draft.input = url.absoluteString
        if !isExpanded { onToggle() }
        onSearch(nil, url.absoluteString)
    }
}

extension ImportReviewMember {
    func rowColor(processing: Bool) -> Color {
        if processing { return .blue }
        if isDeleted { return .gray }
        if isReady { return .green }
        if search?.candidates.isEmpty == false { return .orange }
        if search?.isComplete == true, search?.error == nil { return .red }
        return .gray
    }

}

struct ImportReviewRowSummary: View {
    let member: ImportReviewMember
    let localizer: AppLocalizer
    let proxy: NetworkProxySettings
    var history = false

    var body: some View {
        let prefix = history ? "import-history-" : "import-inline-"
        let archive = URL(fileURLWithPath: member.book.filepath)
        let candidate = member.reviewCandidate
        let titles = candidate.map { ImportTitleComparison(archiveURL: archive, candidate: $0) }
        let localTitle = titles?.localTitle ?? archive.deletingPathExtension().lastPathComponent
        let candidateCount = member.search?.candidates.count ?? 0
        HStack(alignment: .center, spacing: 10) {
            ImportCoverComparison(book: member.book, candidate: candidate, proxy: proxy, localizer: localizer,
                                  width: 56, height: 76,
                                  accessibilityID: (history ? "import-history-cover-" : "import-cover-") + String(member.id))
            VStack(alignment: .leading, spacing: 4) {
                ImportCopyableTitle(text: localTitle, matches: titles?.localMatches ?? [], localizer: localizer,
                                    identifier: prefix + "copy-local-" + String(member.id))
                    .accessibilityHint([localizer.string(.inlineLocalTitle), localizer.string(.copyTitle)].joined(separator: ", "))
                if let titles {
                    ImportCopyableTitle(text: titles.candidateTitle, matches: titles.candidateMatches, localizer: localizer,
                                        identifier: prefix + "copy-gallery-" + String(member.id))
                        .accessibilityHint([localizer.string(.inlineGalleryTitle), localizer.string(.copyTitle)].joined(separator: ", "))
                } else {
                    Text(candidateCount > 1 && !member.decision.isDecided ?
                         String(format: localizer.string(.inlineCountCandidates), candidateCount) : "—")
                        .foregroundStyle(.secondary)
                        .accessibilityHint(localizer.string(.inlineGalleryTitle))
                }
                if let candidate, let search = member.search {
                    let source = candidate.evidenceText(in: search, localizer: localizer, primaryOnly: true)
                    if !source.isEmpty {
                        Text(source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .frame(minWidth: 134, maxWidth: .infinity, alignment: .leading)
            ImportRowPagePill(comparison: member.pageComparison, localizer: localizer)
                .accessibilityIdentifier(prefix + "pages-" + String(member.id))
        }
    }
}

private struct ImportReviewSearchField: View {
    @Bindable var draft: ImportInlineReviewDraft
    let bookID: Int64
    let localTitle: String
    let localizer: AppLocalizer
    let onSubmit: (String) -> Void
    @FocusState private var focused: Bool

    private var term: String { draft.input.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 8) {
            Button(localizer.string(.inlineFillTitle)) {
                draft.input = localTitle
                focused = true
            }
            .accessibilityIdentifier("import-inline-fill-title-\(bookID)")
            TextField(localizer.string(.reviewSearchInput), text: $draft.input)
                .focused($focused)
                .onSubmit { if !term.isEmpty { onSubmit(term) } }
                .accessibilityIdentifier("import-inline-search-field-\(bookID)")
            Button(localizer.string(.search)) { onSubmit(term) }
                .disabled(term.isEmpty)
                .accessibilityIdentifier("import-inline-search-submit-\(bookID)")
        }
    }
}

struct TaskStatusGradient: View {
    let tint: Color
    let processing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(.background.secondary)
            .overlay {
                if processing && !reduceMotion {
                    PhaseAnimator([false, true]) { brighter in
                        gradient(opacity: brighter ? 0.31 : 0.14)
                    } animation: { _ in .easeInOut(duration: 1.8) }
                } else {
                    gradient(opacity: processing ? 0.25 : 0.18)
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }

    private func gradient(opacity: Double) -> some View {
        LinearGradient(colors: [tint, .clear], startPoint: .leading,
                       endPoint: UnitPoint(x: 0.4, y: 0.5))
            .opacity(opacity)
    }
}

struct ImportCopyableTitle: View {
    let text: String
    let matches: [Range<String.Index>]
    let localizer: AppLocalizer
    let identifier: String
    var lineLimit = 1
    @State private var copyGeneration = 0

    var body: some View {
        Button {
            if ImportTitleClipboard.copy(text) { copyGeneration += 1 }
        } label: {
            HStack(spacing: 4) {
                ImportComparedTitle(text: text, matches: matches)
                    .lineLimit(lineLimit).truncationMode(.tail)
                if copyGeneration > 0 {
                    Image(systemName: "checkmark").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(text + "\n" + localizer.string(.copyTitle))
        .accessibilityLabel(text)
        .accessibilityHint(localizer.string(.copyTitle))
        .accessibilityIdentifier(identifier)
        .task(id: copyGeneration) {
            guard copyGeneration > 0 else { return }
            do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
            copyGeneration = 0
        }
    }
}

private struct ImportRowPagePill: View {
    let comparison: ImportPageComparison
    let localizer: AppLocalizer

    private var tint: Color {
        switch comparison.kind {
        case .equal: .green
        case .near: .orange
        case .far: .red
        case .unknown: .secondary
        }
    }

    private var detail: String {
        guard let l = comparison.local, let r = comparison.gallery else { return localizer.string(.inlineUnknownPages) }
        switch comparison.kind {
        case .equal: return localizer.string(.inlineEqualPages)
        case .near: return String(format: localizer.string(.inlineNearPages), abs(l - r))
        case .far: return String(format: localizer.string(.inlineFarPages), abs(l - r))
        case .unknown: return localizer.string(.inlineUnknownPages)
        }
    }

    var body: some View {
        let left = String(format: localizer.string(.inlineLocalPages), comparison.local.map(String.init) ?? "—")
        let right = String(format: localizer.string(.inlineGalleryPages), comparison.gallery.map(String.init) ?? "—")
        HStack(spacing: 5) {
            Text(left)
            Rectangle().fill(tint.opacity(0.55)).frame(width: 1, height: 9)
            Text(right)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .font(.caption.monospacedDigit().weight(.medium))
        .background(tint.opacity(0.17), in: Capsule())
        .overlay { Capsule().strokeBorder(tint.opacity(0.55), lineWidth: 1) }
        .fixedSize(horizontal: true, vertical: false)
        .help([left, right, detail].joined(separator: ", "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([left, right, detail].joined(separator: ", "))
    }
}
