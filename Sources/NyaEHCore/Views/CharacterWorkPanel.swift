import SwiftUI

struct CharacterWorkPanel: View {
    let section: CharacterWorkBookSection?
    let hasWorks: Bool
    let browsing: CharacterTopicBrowsingState
    let placeholder: Bool
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onSelectWork: (TagDisplaySummary) -> Void
    let onSelectBook: (LibraryBook) -> Void
    var singlePanel = false
    var catalog: CatalogStore?
    var character: TagDisplaySummary?
    var pendingID: Tag.DatabaseID?
    var failedID: Tag.DatabaseID?
    var translatesTags = false
    var onSwitch: ((Tag.DatabaseID, Tag.DatabaseID, TopicPageGeometry) -> Void)?
    @Environment(\.topicPageGeometry) private var page
    @Environment(\.bookCardFields) private var fields
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logo: CGImage?

    private var expanded: Bool { section?.work != nil || section == nil || browsing.showsUnmatched(hasWorks: hasWorks) }
    private var count: Int { section?.bookCount ?? 6 }
    private var title: String { section?.work?.displayText ?? localizer.string(.characterDetailUntaggedWork) }

    var body: some View {
        let layout = TopicShelfLayout(count: count, usableWidth: page.readableWidth)
        let sizing = section.map { browsing.nameplateSizing(for: $0, singlePanel: singlePanel) }
            ?? CharacterNameplateSizing(count: count, singlePanel: singlePanel)
        let height = sizing.height(in: page, fields: fields)
        let plateWidth = max(40, page.readableWidth - height - 16)
        let request = logoRequest
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: openOrDisclose) {
                    WidthLimitedLayout(limit: plateWidth) {
                        HStack(spacing: 8) {
                            if let logo, !placeholder {
                                Image(decorative: logo, scale: displayScale)
                                    .resizable().aspectRatio(contentMode: .fit)
                                    .frame(width: min(200, max(1, plateWidth - 56), CGFloat(logo.width) / CGFloat(logo.height) * (height - 24)),
                                           height: height - 24)
                            } else {
                                Text(title).font(.headline).lineLimit(1)
                            }
                            if section?.work == nil && section != nil { Text(localizer.workDetailBookCount(count)).monospacedDigit() }
                            Image(systemName: section?.work == nil && section != nil ? (expanded ? "chevron.down" : "chevron.right") : "arrow.up.right")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 16)
                        .frame(height: height)
                        .contentShape(.rect(cornerRadius: 14))
                    }
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .glassEffect(.clear.interactive(), in: .rect(cornerRadius: 14))
                .help(title)
                .accessibilityLabel(section?.work == nil ? "\(title), \(localizer.workDetailBookCount(count))" : "\(localizer.string(.characterDetailOpenWork))：\(title)")
                .accessibilityValue(section?.work == nil ? localizer.string(expanded ? .characterTopicExpanded : .characterTopicCollapsed) : "")
                .onKeyPress(.return) { openOrDisclose(); return .handled }

                if let work = section?.work, let catalog, let character {
                    CharacterTopicPeerStrip(catalog: catalog, work: work, current: character, height: height,
                                            translatesTags: translatesTags, localizer: localizer,
                                            pendingID: pendingID, failedID: failedID) { next in
                        onSwitch?(next, work.id, page)
                    }
                } else if section?.work != nil || section == nil {
                    HStack(spacing: -12) {
                        ForEach(0..<3) { _ in Circle().fill(.quaternary).frame(width: 34, height: 34) }
                    }
                    .frame(height: height)
                    .accessibilityHidden(true)
                }
            }
            .padding(.leading, page.leading).padding(.trailing, page.margin)

            if expanded {
                if let section, !placeholder {
                    TopicBookCarousel(slots: section.slots, shelf: layout, height: layout.height(fields: fields),
                                      viewportWidth: page.readableWidth, leadingInset: page.leading, trailingInset: page.margin,
                                      backArrowX: page.leading + 4, forwardInset: page.margin + 4,
                                      position: browsing.shelf(for: section.work?.id), titleDisplayMode: titleDisplayMode,
                                      localizer: localizer, onSelectBook: onSelectBook)
                        .id(layout.reflowKey)
                        .characterTopicFade(character?.id)
                        .frame(height: layout.height(fields: fields), alignment: .top)
                } else {
                    TopicShelfSkeleton(layout: layout, width: page.width, leading: page.leading, trailing: page.margin,
                                       position: browsing.shelf(for: section?.work?.id), slots: section?.slots ?? [])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: request) {
            logo = nil
            guard let request else { return }
            let image = await WorkTopicAvatarCache.shared.image(for: request)
            guard !Task.isCancelled else { return }
            logo = image
        }
    }

    private var logoRequest: WorkTopicAvatarRequest? {
        guard !placeholder, let profile = section?.work?.visualProfile, let path = profile.foregroundAssetPath,
              let url = assetURL(path) else { return nil }
        return .init(url: url, revision: profile.updatedAt, pixels: Int(ceil(170 * displayScale)))
    }

    private func openOrDisclose() {
        if let work = section?.work { onSelectWork(work) }
        else { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { browsing.unmatchedExpanded = !expanded } }
    }
}

/// A compact logo stays at its intrinsic width; long work names leave room for the peer strip.
private struct WidthLimitedLayout: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let proposedWidth = min(limit, proposal.width ?? limit)
        let width = min(proposedWidth, view.sizeThatFits(.unspecified).width)
        return view.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}
