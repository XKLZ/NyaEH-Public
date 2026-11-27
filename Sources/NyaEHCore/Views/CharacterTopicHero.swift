import SwiftUI

/// All frames are local to the work panel; the glass and portrait share their circular starting frame.
struct CharacterSectionHeroGeometry {
    let plateY: CGFloat
    let card: CGRect
    let portrait: CGRect
    let compactTitle: CGRect
    let expandedTitle: CGRect
    let details: CGRect
    let peers: CGRect
    let peerContentInset: CGFloat
    let openPeerViewport: CGFloat
    let diameter: CGFloat
    let peerLayout: CharacterPeerRailLayout
    let radius: CGFloat
    let portraitRadius: CGFloat
    let artworkProgress: CGFloat
    let compactTitleOpacity: Double
    let expandedTitleOpacity: Double
    let detailOpacity: Double

    init(width: CGFloat, plateWidth: CGFloat, compactHeight: CGFloat, expandedHeight: CGFloat, expansion: CGFloat,
         peerCount: Int, open: Bool) {
        let p = min(1, max(0, expansion))
        diameter = max(1, min(width, compactHeight - 21))
        let homeX = min(max(0, width - diameter), plateWidth > 0 ? plateWidth + 12 : 0)
        let homeY = max(0, (compactHeight - diameter - 18) / 2)
        let home = CGRect(x: homeX, y: homeY, width: diameter, height: diameter)
        let gap: CGFloat = 8
        plateY = p * (expandedHeight + gap)

        // Lift and enlarge the front circle immediately, while its neighbours follow the plaque down.
        // Start expanding left over the plaque only once its upper edge has cleared the circle.
        let liftedSize = min(diameter * 1.12, width - homeX)
        let clearance = min(0.9, (liftedSize + gap) / (expandedHeight + gap))
        let lift = min(1, p / clearance)
        let grow = max(0, (p - clearance) / (1 - clearance))
        let lifted = home.interpolated(to: CGRect(x: homeX, y: 0, width: liftedSize, height: liftedSize), progress: lift)
        artworkProgress = p
        var surface = lifted.interpolated(to: CGRect(x: 0, y: 0, width: width, height: expandedHeight), progress: grow)
        let rightEdge = lifted.maxX + (width - lifted.maxX) * grow * (2 - grow)
        surface.size.width = rightEdge - surface.minX
        card = surface
        radius = lifted.height / 2 + (22 - lifted.height / 2) * grow
        portraitRadius = lifted.height / 2 * (1 - grow)

        let inset = min(28, max(10, width * 0.035))
        let fullPortrait = CGRect(x: inset, y: inset, width: max(1, width * 0.43 - inset),
                                  height: max(1, expandedHeight - 2 * inset))
        portrait = lifted.interpolated(to: fullPortrait, progress: grow)
        let nameHalf = max(0, min(diameter / 2 + 10, home.midX - plateWidth, width - home.midX))
        compactTitle = CGRect(x: home.midX - nameHalf, y: home.maxY + 2, width: 2 * nameHalf, height: 16)
        compactTitleOpacity = max(0, min(1 - p / 0.12, (compactTitle.minY - card.maxY) / 2))

        let rightX = fullPortrait.maxX + inset
        expandedTitle = CGRect(x: rightX, y: max(18, expandedHeight * 0.17),
                               width: max(1, width - rightX - inset), height: min(108, expandedHeight * 0.24))
        let room = min(card.maxX - expandedTitle.maxX, card.maxY - expandedTitle.maxY, expandedTitle.minX - portrait.maxX)
        expandedTitleOpacity = min(1, max(0, room / inset))
        details = CGRect(x: rightX, y: expandedTitle.maxY + 8, width: expandedTitle.width,
                         height: max(0, card.maxY - inset - expandedTitle.maxY - 8))
        detailOpacity = min(expandedTitleOpacity, max(0, (grow - 0.64) / 0.36))

        let docked = p == 1
        peerLayout = CharacterPeerRailLayout(diameter: (diameter * 0.88).rounded())
        let peerX = docked ? fullPortrait.minX + 12 : homeX
        let available = max(0, (docked ? fullPortrait.maxX - 12 : width) - peerX)
        let openInset = docked ? 0 : diameter + 8
        peerContentInset = open ? openInset : (docked ? 0 : diameter * 0.44)
        openPeerViewport = min(peerLayout.rowWidth(count: peerCount), max(0, available - openInset))
        let rowHeight = peerLayout.diameter + (open ? CharacterPeerRailLayout.labelHeight : 0)
        let rowWidth = open ? peerLayout.rowWidth(count: peerCount) : peerLayout.stackWidth(count: peerCount)
        peers = CGRect(x: peerX,
                       y: docked ? fullPortrait.maxY - 12 - rowHeight : plateY + homeY + (diameter - peerLayout.diameter) / 2,
                       width: min(available, peerContentInset + rowWidth), height: rowHeight)
    }

    static func maximumPlateWidth(in width: CGFloat) -> CGFloat { min(280, width * 0.5, max(0, width - 140)) }
}

private extension CGRect {
    func interpolated(to other: CGRect, progress: CGFloat) -> CGRect {
        if progress <= 0 { return self }
        if progress >= 1 { return other }
        return CGRect(x: minX + (other.minX - minX) * progress, y: minY + (other.minY - minY) * progress,
                      width: width + (other.width - width) * progress, height: height + (other.height - height) * progress)
    }
}

private struct CharacterPlateAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

struct CharacterSectionHero<Plate: View>: View {
    let sectionID: String
    let character: TagDisplaySummary?
    let fallbackTitle: String
    let workCount: Int
    let bookCount: Int
    let picture: CGImage?
    let expansion: CGFloat
    let compactHeight: CGFloat
    let expandedHeight: CGFloat
    let localizer: AppLocalizer
    var placeholder = false
    var artHandoff: CharacterArtHandoff?
    var incomingOpacity = 1.0
    var work: TagDisplaySummary?
    var catalog: CatalogStore?
    var browsing: CharacterTopicBrowsingState?
    var selection: CharacterTopicSwitchSelection?
    var translatesTags = false
    let onExpand: () -> Void
    let onCollapse: () -> Void
    let onSearch: () -> Void
    let onImport: (Data) -> Void
    let onDropError: (String) -> Void
    var onSelectPeer: ((Tag.DatabaseID, Tag.DatabaseID) -> Void)?
    @ViewBuilder let plate: () -> Plate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var peersOpen = false

    private var name: String { character?.displayText ?? fallbackTitle }
    private var prefix: String {
        "character.panel." + (sectionID == "work.untagged" ? "unmatched" : String(sectionID.replacingOccurrences(of: "work.", with: "")))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            Color.clear
                .overlay(alignment: .bottomLeading) {
                    plate()
                        .anchorPreference(key: CharacterPlateAnchor.self, value: .bounds) { $0 }
                        .frame(maxWidth: CharacterSectionHeroGeometry.maximumPlateWidth(in: width), alignment: .leading)
                        .frame(height: compactHeight)
                }
                .overlayPreferenceValue(CharacterPlateAnchor.self) { anchor in
                    let plateWidth = anchor.map { proxy[$0].width } ?? 0
                    controls(width: width, plateWidth: plateWidth)
                }
        }
        .frame(height: compactHeight + expansion * (expandedHeight + 8))
    }

    private func controls(width: CGFloat, plateWidth: CGFloat) -> some View {
        let members = work.flatMap { work in
            catalog?.workDetailTranslationStates[work.id] == translatesTags ? catalog?.workDetail(tagID: work.id)?.characters : nil
        }
        let peerCount = members.map { $0.count - ($0.contains(where: { $0.id == character?.id }) ? 1 : 0) }
        let hasPeers = work != nil && (peerCount ?? 1) > 0
        let geometry = CharacterSectionHeroGeometry(width: width, plateWidth: plateWidth, compactHeight: compactHeight,
                                                   expandedHeight: expandedHeight, expansion: expansion,
                                                   peerCount: peerCount ?? 1, open: peersOpen)
        let docked = expansion >= 1
        return ZStack(alignment: .topLeading) {
            Color.clear
                .glassEffect(.regular, in: .rect(cornerRadius: geometry.radius))
                .inCharacterFrame(geometry.card)
                .allowsHitTesting(false).accessibilityHidden(true)
            if hasPeers, let work, let current = character, let catalog, let browsing, let selection {
                CharacterTopicPeerStrip(catalog: catalog, work: work, current: current, browsing: browsing,
                                        translatesTags: translatesTags, localizer: localizer, selection: selection,
                                        members: members, prefix: prefix, layout: geometry.peerLayout,
                                        contentInset: geometry.peerContentInset, openViewport: geometry.openPeerViewport,
                                        open: $peersOpen) { onSelectPeer?($0, work.id) }
                    .inCharacterFrame(geometry.peers)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: docked)
                    .zIndex(docked ? 2 : (peersOpen ? 0 : -1))
            }
            portraitControl(in: geometry)
            names(in: geometry)
            if geometry.detailOpacity > 0 {
                details(in: geometry)
                    .opacity(geometry.detailOpacity)
                    .allowsHitTesting(docked)
                    .accessibilityHidden(!docked)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func names(in geometry: CharacterSectionHeroGeometry) -> some View {
        ZStack(alignment: .topLeading) {
            Text(name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .inCharacterFrame(geometry.compactTitle)
                .opacity(geometry.compactTitleOpacity)
            TopicHeroTitle(title: name, expansion: 1, expandedLineWidth: geometry.expandedTitle.width)
                .inCharacterFrame(geometry.expandedTitle)
                .opacity(geometry.expandedTitleOpacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .characterTopicFade(character?.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityIdentifier(prefix + ".title")
        .allowsHitTesting(false)
    }

    private func portraitControl(in geometry: CharacterSectionHeroGeometry) -> some View {
        let action = expansion == 0 ? onExpand : onCollapse
        let hint = localizer.string(expansion == 0 ? .characterTopicExpandIntroduction : .collapseSection)
        return ZStack {
            Color.clear.tagVisualImageDropTarget(kind: .foreground, localizer: localizer, isEnabled: !placeholder,
                                                 hasExistingAsset: { character?.visualProfile?.foregroundAssetPath != nil },
                                                 onImport: onImport, onError: onDropError)
            Button(action: action) {
                ZStack {
                    if let handoff = artHandoff {
                        portrait(handoff.outgoing?.image, name: handoff.previous.displayText, geometry: geometry)
                            .opacity(1 - incomingOpacity)
                    }
                    portrait(picture, name: name, geometry: geometry).opacity(artHandoff == nil ? 1 : incomingOpacity)
                }
                .overlay {
                    Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .primary.opacity(0.3), .white.opacity(0.6)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                        .opacity(geometry.compactTitleOpacity)
                        .allowsHitTesting(false)
                }
                .contentShape(.rect(cornerRadius: geometry.portraitRadius))
            }
            .buttonStyle(.plain)
            .help("\(name) · \(hint)")
            .accessibilityLabel(name)
            .accessibilityHint(hint)
            .accessibilityValue(localizer.string(expansion == 0 ? .characterTopicCollapsed : .characterTopicExpanded))
            .accessibilityIdentifier(prefix + ".portrait")
            .onKeyPress(.return) { action(); return .handled }
        }
        .inCharacterFrame(geometry.portrait)
    }

    private func portrait(_ image: CGImage?, name: String, geometry: CharacterSectionHeroGeometry) -> some View {
        let size = geometry.portrait.size
        let progress = geometry.artworkProgress
        return ZStack(alignment: .top) {
            if let image {
                let aspect = CGFloat(image.width) / CGFloat(image.height)
                let crop = CharacterPortraitFraming.headAndShouldersImageSize(in: size, aspect: aspect)
                let fitHeight = min(size.height, size.width / aspect)
                let height = crop.height + (fitHeight - crop.height) * progress
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: height * aspect, height: height)
                    .offset(y: max(0, size.height - height) * progress)
            } else {
                ZStack {
                    Text(String(name.prefix(1)))
                        .font(.system(size: geometry.diameter * 0.44, weight: .medium))
                        .opacity(max(0, 1 - progress / 0.2))
                    if !placeholder, progress > 0.35 {
                        Label(localizer.string(.characterTopicDropPortrait), systemImage: "person.crop.rectangle.badge.plus")
                            .font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .opacity(min(1, (progress - 0.35) / 0.25))
                    }
                }
                .frame(width: size.width, height: size.height)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(.rect(cornerRadius: geometry.portraitRadius))
    }

    private func details(in geometry: CharacterSectionHeroGeometry) -> some View {
        let intro = character?.translationIntro?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return VStack(alignment: .leading, spacing: 12) {
            if let character, character.name != name {
                Text(character.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(intro.isEmpty ? localizer.string(.characterDetailNoIntro) : intro)
                .font(.body).lineLimit(4)
            WorkTopicHeroCounts(workCount: workCount, bookCount: bookCount, localizer: localizer)
            TopicHeroSearchButton(presentation: WorkTopicHeaderMetrics(viewportHeight: expandedHeight, offset: 0),
                                  label: localizer.string(.characterDetailSearchCharacter), action: onSearch)
                .frame(width: min(170, geometry.details.width), height: 36)
                .disabled(expansion < 1)
                .accessibilityIdentifier(prefix + ".search")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .contentTransition(.opacity)
        .animation(.easeInOut(duration: reduceMotion ? 0.10 : 0.24), value: character?.id)
        .inCharacterFrame(geometry.details)
    }
}

private extension View {
    func inCharacterFrame(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}
