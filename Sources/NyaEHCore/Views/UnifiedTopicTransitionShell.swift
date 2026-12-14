import SwiftUI

struct UnifiedTopicViewport {
    let size: CGSize
    static let compactHeight: CGFloat = 76
    var compact: CGFloat { Self.compactHeight }
    var expanded: CGFloat { max(225, size.height * 0.625) }
    var margin: CGFloat { min(32, max(12, size.width * 0.03)) }

    func heroHeight(at expansion: CGFloat) -> CGFloat {
        compact + (expanded - compact) * expansion
    }
}

/// Route transitions retain the visible Hero and reserve book cells without mounting a second book browser.
struct UnifiedTopicTransitionShell: View {
    let visit: UnifiedTopicVisit
    let catalog: CatalogStore
    let localizer: AppLocalizer
    @Environment(\.bookCardFields) private var fields
    @Environment(\.coverPrivacyRule) private var coverPrivacy

    private var location: UnifiedTopicLocation {
        if let location = visit.location { return location }
        switch visit.entry {
        case .creator(_, let id): return .profile(id, CreatorTopicFilter())
        case .work(let id): return .overview(id)
        case .character(let id):
            return .character(id, .initial(for: catalog.characterDetail(tagID: id)?.sections ?? []))
        }
    }

    var body: some View {
        let location = location
        let work = location.scope.workID.flatMap(catalog.workDetail(tagID:)) ?? visit.retainedWork
        let character = location.characterID.flatMap { catalog.characterDetail(tagID: $0) ?? visit.retainedCharacter }
        let visibleCount = location.slots(work: work, character: character, creator: visit.creatorDetail).map { slots in
            Pagination.pageItems(slots, page: visit.pageByLocation[location] ?? 1, pageSize: visit.pageSize).count
        }
        let request = visit.coverRequest(for: location, work: work, privacy: coverPrivacy.mode)
        let covers = visit.coverArtwork(for: request)
        GeometryReader { proxy in
            let geometry = UnifiedTopicViewport(size: proxy.size)
            VStack(alignment: .leading, spacing: 16) {
                UnifiedTopicHero(work: work, character: character, artwork: visit.artwork,
                                 entry: visit.entry, location: location, expansion: visit.expansion, expandedHeight: geometry.expanded,
                                 localizer: localizer, assetURL: catalog.tagVisualAssetURL(relativePath:),
                                 onPage: { _ in }, onPeer: { _ in }, onCreator: { _, _, _ in },
                                 onToggleExpansion: {}, onUnclassified: {},
                                 onManage: {}, onSearch: { _ in }, onImport: { _, _, _ in }, onDropError: { _ in },
                                 choosingWork: location.scope == .choose, creatorDetail: visit.creatorDetail,
                                 covers: covers?.covers ?? [])
                    .redacted(reason: work == nil && character == nil && visit.creatorDetail == nil ? .placeholder : [])
                    .frame(height: geometry.heroHeight(at: visit.expansion))
                if let detail = visit.creatorDetail, detail.showsCounterpartRow(at: location),
                   (visit.reading.positions[location]?.depth ?? 0) < 1 {
                    CreatorCounterpartRow(peers: detail.counterparts, kind: detail.counterpartKind, localizer: localizer,
                                          onDestination: { _ in }, onSearch: { _ in },
                                          leadingID: .constant(visit.leadingCounterpartID))
                }
                placeholders(count: visibleCount ?? 12)
            }
            .padding(.horizontal, geometry.margin)
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
        }
        .background {
            TopicBackground(page: location.subpage, profile: work?.work.visualProfile ?? visit.creatorDetail?.subject.visualProfile,
                            portrait: visit.artwork?.palette, covers: covers?.palette,
                            characterProfile: visit.portraitTag(character: character)?.visualProfile,
                            workPalette: visit.assetPalette?.value(for: visit.assetRequest(for: work)))
        }
        .environment(\.tagVisualDropTargetsEnabled, false)
        .allowsHitTesting(false)
        .environment(\.characterTopicRouteIsActive, false)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func placeholders(count: Int) -> some View {
        let metrics = BookCardMetrics.default
        let tile = RoundedRectangle(cornerRadius: 8).fill(.quaternary)
        switch visit.layout {
        case .cover, .card:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: metrics.gridMinimumWidth,
                                                   maximum: metrics.gridMaximumWidth), spacing: 12)],
                      alignment: .leading, spacing: 18) {
                ForEach(0..<min(12, count), id: \.self) { _ in
                    tile.frame(width: metrics.cardWidth, height: visit.layout == .cover
                               ? SearchExpandedRowMetrics.coverHeight : metrics.cardHeight(for: fields))
                }
            }
        case .row, .expandedRow:
            VStack(spacing: 1) {
                ForEach(0..<min(8, count), id: \.self) { _ in
                    tile.frame(height: visit.layout == .row ? SearchCompactRowMetrics.height : SearchExpandedRowMetrics.rowHeight)
                }
            }
        }
    }
}
