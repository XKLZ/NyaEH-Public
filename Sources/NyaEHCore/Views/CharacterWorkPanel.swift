import SwiftUI

struct CharacterWorkPanel<Header: View>: View {
    let section: CharacterWorkBookSection?
    let hasWorks: Bool
    let browsing: CharacterTopicBrowsingState
    let placeholder: Bool
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelectBook: (LibraryBook) -> Void
    var characterID: Tag.DatabaseID?
    @ViewBuilder let header: () -> Header
    @Environment(\.topicPageGeometry) private var page
    @Environment(\.bookCardFields) private var fields

    var body: some View {
        let expanded = section?.work != nil || section == nil || browsing.showsUnmatched(hasWorks: hasWorks)
        let layout = TopicShelfLayout(count: section?.bookCount ?? 6, usableWidth: page.readableWidth)
        VStack(alignment: .leading, spacing: 8) {
            header()
                .padding(.leading, page.leading).padding(.trailing, page.margin)
            if expanded {
                if let section, !placeholder {
                    TopicBookCarousel(slots: section.slots, shelf: layout, height: layout.height(fields: fields),
                                      viewportWidth: page.readableWidth, leadingInset: page.leading, trailingInset: page.margin,
                                      backArrowX: page.leading + 4, forwardInset: page.margin + 4,
                                      position: browsing.shelf(for: section.work?.id), titleDisplayMode: titleDisplayMode,
                                      localizer: localizer, onSelectBook: onSelectBook)
                        .id(layout.reflowKey)
                        .characterTopicFade(characterID)
                        .frame(height: layout.height(fields: fields), alignment: .top)
                } else {
                    TopicShelfSkeleton(layout: layout, width: page.width, leading: page.leading, trailing: page.margin,
                                       position: browsing.shelf(for: section?.work?.id), slots: section?.slots ?? [])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CharacterWorkNameplate: View {
    let section: CharacterWorkBookSection?
    let hasWorks: Bool
    let browsing: CharacterTopicBrowsingState
    let placeholder: Bool
    let height: CGFloat
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onSelectWork: (TagDisplaySummary) -> Void
    @Environment(\.topicPageGeometry) private var page
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logo: CGImage?

    private var expanded: Bool { section?.work != nil || section == nil || browsing.showsUnmatched(hasWorks: hasWorks) }
    private var count: Int { section?.bookCount ?? 6 }
    private var title: String { section?.work?.displayText ?? localizer.string(.characterDetailUntaggedWork) }

    var body: some View {
        let plateWidth = min(260, max(40, page.readableWidth * 0.52))
        let request = logoRequest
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
        .glassEffect(.clear.interactive(), in: .rect(cornerRadius: 14))
        .help(title)
        .accessibilityLabel(section?.work == nil ? "\(title), \(localizer.workDetailBookCount(count))" : "\(localizer.string(.characterDetailOpenWork))：\(title)")
        .accessibilityIdentifier("character.work." + (section?.work.map { String($0.id) } ?? "unmatched"))
        .accessibilityValue(section?.work == nil ? localizer.string(expanded ? .characterTopicExpanded : .characterTopicCollapsed) : "")
        .onKeyPress(.return) { openOrDisclose(); return .handled }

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

/// A compact logo stays at its intrinsic width; long work names stay inside the readable column.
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

/// Real content, intermediate loading and a frozen navigation layer share the same document.
struct CharacterTopicPanels: View {
    let detail: CharacterDetail?
    let browsing: CharacterTopicBrowsingState
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let fallbackTitle: String
    var placeholder = false
    var picture: CGImage?
    var artHandoff: CharacterArtHandoff?
    var incomingOpacity = 1.0
    var catalog: CatalogStore?
    var selection: CharacterTopicSwitchSelection?
    var translatesTags = false
    var onSelectBook: (LibraryBook) -> Void = { _ in }
    var onSelectWork: (TagDisplaySummary) -> Void = { _ in }
    var onSearch: () -> Void = {}
    var onImport: (Data) -> Void = { _ in }
    var onDropError: (String) -> Void = { _ in }
    var onSelectPeer: (Tag.DatabaseID, Tag.DatabaseID, TopicPageGeometry) -> Void = { _, _, _ in }

    @Environment(\.bookCardFields) private var fields
    @State private var visibleIDs: Set<String> = []

    var body: some View {
        let sections = detail.map(browsing.orderedSections(in:)) ?? []
        let firstID = sections.first?.id ?? CharacterPanelScrollGeometry.emptyID
        CharacterTopicLayout(browsing: browsing, firstID: firstID, placeholder: placeholder) { presentation in
            if sections.isEmpty {
                if detail == nil {
                    panel(nil, id: firstID, compactOrigin: 0, singlePanel: true, deferred: true, presentation: presentation)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        header(nil, id: firstID, compactOrigin: 0, height: 64, placeholder: placeholder,
                               presentation: presentation, showsPlate: false)
                            .padding(.leading, presentation.page.leading).padding(.trailing, presentation.page.margin)
                        ContentUnavailableView(localizer.string(.characterDetailNoBooks), systemImage: "books.vertical",
                                               description: Text(localizer.string(.characterDetailNoBooksDescription)))
                            .frame(maxWidth: .infinity, minHeight: 260)
                            .modifier(WorkTopicReadableContent())
                    }
                }
            } else {
                let panels = CharacterPanelGeometry(sections: sections, viewport: presentation.page, fields: fields,
                                                    unmatchedExpanded: browsing.unmatchedExpanded, sizing: browsing.sharedNameplateSizing)
                let visible = Set(sections.indices.filter { visibleIDs.contains(sections[$0].id) })
                let range = WorkDetailSectionViewportPolicy.visibleRange(afterVisibilityChange: visible, totalCount: sections.count)
                LazyVStack(spacing: 24) {
                    ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                        let deferred = placeholder || WorkDetailSectionViewportPolicy.contentWeight(for: index, visibleRange: range, totalCount: sections.count) != .full
                        panel(section, id: section.id, compactOrigin: panels.origins[index], singlePanel: sections.count == 1,
                              deferred: deferred, presentation: presentation)
                            .onScrollVisibilityChange(threshold: 0.01) { visible in
                                if visible { visibleIDs.insert(section.id) } else { visibleIDs.remove(section.id) }
                            }
                    }
                }
            }
        }
        .onChange(of: sections.map(\.id)) { _, currentIDs in
            guard !placeholder, let anchor = browsing.localHero, !currentIDs.contains(anchor.sectionID) else { return }
            browsing.localHero = nil
        }
    }

    private func panel(_ section: CharacterWorkBookSection?, id: String, compactOrigin: CGFloat, singlePanel: Bool,
                       deferred: Bool, presentation: CharacterPanelPresentation) -> some View {
        let sizing = section.map { browsing.nameplateSizing(for: $0, singlePanel: singlePanel) }
            ?? CharacterNameplateSizing(count: 6, singlePanel: singlePanel)
        let height = sizing.height(in: presentation.page, fields: fields)
        return CharacterWorkPanel(section: section, hasWorks: (detail?.workCount ?? 1) > 0, browsing: browsing,
                                  placeholder: deferred, titleDisplayMode: titleDisplayMode, localizer: localizer,
                                  onSelectBook: onSelectBook, characterID: detail?.character.id) {
            header(section, id: id, compactOrigin: compactOrigin, height: height, placeholder: deferred,
                   presentation: presentation, showsPlate: true)
        }
    }

    private func header(_ section: CharacterWorkBookSection?, id: String, compactOrigin: CGFloat, height: CGFloat,
                        placeholder: Bool, presentation: CharacterPanelPresentation, showsPlate: Bool) -> some View {
        CharacterSectionHero(sectionID: id, character: detail?.character, fallbackTitle: detail?.character.displayText ?? fallbackTitle,
                             workCount: detail?.workCount ?? 1, bookCount: detail?.totalBookCount ?? 0, picture: picture,
                             expansion: presentation.expansion(for: id), compactHeight: height,
                             expandedHeight: presentation.geometry.expandedHeight, localizer: localizer, placeholder: placeholder,
                             artHandoff: artHandoff, incomingOpacity: incomingOpacity, work: section?.work,
                             catalog: placeholder ? nil : catalog, browsing: browsing, selection: selection, translatesTags: translatesTags,
                             onExpand: { presentation.open(id, compactOrigin, height) }, onCollapse: presentation.close,
                             onSearch: onSearch, onImport: onImport, onDropError: onDropError,
                             onSelectPeer: { onSelectPeer($0, $1, presentation.page) }) {
            if showsPlate {
                CharacterWorkNameplate(section: section, hasWorks: (detail?.workCount ?? 1) > 0, browsing: browsing,
                                       placeholder: placeholder, height: height, localizer: localizer,
                                       assetURL: { catalog?.tagVisualAssetURL(relativePath: $0) }, onSelectWork: onSelectWork)
            }
        }
    }
}
