import SwiftUI

/// Presence of this snapshot means even an empty image is intentional (an unsaved removal).
struct TopicPreviewArtwork {
    let foreground: NSImage?
    let background: NSImage?
}

/// The surrounding scroll view owns the expansion distance. Subpage changes only replace
/// artwork and information inside this surface, keeping the work identity and navigation mounted.
struct UnifiedTopicHero: View {
    let work: WorkDetail?
    let character: CharacterDetail?
    let artwork: CharacterTopicArtwork?
    let entry: UnifiedTopicEntry
    let location: UnifiedTopicLocation
    private var subpage: UnifiedTopicSubpage { location.subpage }
    private var isCharacter: Bool { location.characterID != nil }
    let expansion: CGFloat
    let expandedHeight: CGFloat
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onPage: (UnifiedTopicSubpage) -> Void
    let onPeer: (TagDisplaySummary) -> Void
    let onCreator: (WorkDetail, WorkCreatorKind, WorkCreatorSection.ID) -> Void
    let onToggleExpansion: () -> Void
    let onUnclassified: () -> Void
    let onManage: () -> Void
    let onSearch: (TagDisplaySummary) -> Void
    let onImport: (TagVisualDropImportKind, Data, TagVisualAssetTarget) -> Void
    let onDropError: (String) -> Void
    var choosingWork = false
    var creatorDetail: CreatorTopicDetail?
    var covers: [LoadedCoverState] = []
    var onWorkBackground: (String?) -> Void = { _ in }
    var workListOpen = false
    var onOpenWorkList: () -> Void = {}
    var onProfileChoice: (WorkCreatorSection.ID) -> Void = { _ in }
    var onDestination: (TagDisplaySummary) -> Void = { _ in }
    var preview: TopicPreviewArtwork?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var open = Set<Controls>()
    @State private var pendingClose: [Controls: Task<Void, Never>] = [:]
    @State private var prefersTitle = false
    @State private var logo: NSImage?

    private enum Controls: Hashable { case navigation, peers }
    private var animation: Animation { .easeInOut(duration: reduceMotion ? 0.12 : 0.26) }
    private var exchange: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity)
    }
    private var members: [TagDisplaySummary] { work?.characters ?? [] }

    private var currentCharacter: HeroCharacterChoice? {
        if let character { return HeroCharacterChoice(tag: character.character) }
        guard case let .profile(_, filter) = location, filter.page == .character,
              let section = creatorDetail?.section(for: filter) else { return nil }
        return HeroCharacterChoice(tag: section.tag)
    }

    private func characterPeers(excluding current: HeroCharacterChoice?) -> [HeroCharacterChoice] {
        guard let current else { return [] }
        let choices = creatorDetail?.characters.map { HeroCharacterChoice(tag: $0.tag) }
            ?? members.map { HeroCharacterChoice(tag: $0) }
        return choices.filter { $0.id != current.id }
    }

    var body: some View {
        GeometryReader { proxy in
            let frames = HeroFrames(size: proxy.size, progress: expansion, character: isCharacter)
            let current = currentCharacter
            let peers = characterPeers(excluding: current)
            let rail = HeroPeerFrames(hero: frames, count: peers.count, open: open.contains(.peers))
            let navWidth = min(UnifiedSubpageNavigation.expandedWidth(for: localizer, entry: entry), max(38, frames.size.width - frames.navX - 4))
            let navRect = CGRect(x: frames.navX, y: frames.navY - 19,
                                 width: open.contains(.navigation) ? navWidth : 38, height: 38)
            let navObscured = open.contains(.peers) && (frames.p == 0 || rail.visible.intersects(navRect))
            let conflict = frames.p == 0 || rail.expanded.intersects(
                CGRect(x: frames.navX, y: frames.navY - 19, width: navWidth, height: 38))
            ZStack(alignment: .topLeading) {
                surface(frames)
                identity(frames)
                if frames.p < 1 {
                    counts(compact: true)
                        .opacity(frames.compactInfo)
                        .heroFrame(frames.compactCounts)
                        .allowsHitTesting(frames.compactInfo >= 0.5)
                        .accessibilityHidden(frames.compactInfo < 0.5)
                }
                if frames.expandedInfo > 0 { introduction(frames) }
                // Clip sliding foreground controls at the window edge. The glass surface
                // below keeps its ambient shadow outside the rounded card on all sides.
                ZStack(alignment: .topLeading) {
                    if preview == nil, work != nil, subpage == .overview, frames.p == 0 { actions(frames).transition(exchange) }
                    if frames.creatorViewport.width > 0 {
                        let rect = frames.creatorViewport
                        let navigation = open.contains(.navigation) ? navRect.offsetBy(dx: -rect.minX, dy: -rect.minY) : nil
                        nameRail(in: rect, progress: frames.p, navigation: navigation)
                    }
                    if case let .profile(_, filter) = location, filter.page == .work, let detail = creatorDetail,
                       let selected = filter.selection, frames.workChoice.width > 0 {
                        let obscured = open.contains(.navigation) && navRect.intersects(frames.workChoice)
                        CreatorWorkSelector(sections: detail.works, selected: selected, localizer: localizer,
                                            assetURL: assetURL, onSelect: onProfileChoice, onSearch: onSearch,
                                            listOpen: workListOpen, onOpenList: onOpenWorkList)
                            .anchorPreference(key: CreatorWorkAnchor.self, value: .bounds) { $0 }
                            .opacity(workListOpen ? 0 : 1)
                            .heroFrame(frames.workChoice)
                            .opacity(obscured ? 0 : 1).allowsHitTesting(!obscured).accessibilityHidden(obscured)
                    }
                    if let current {
                        if !peers.isEmpty || frames.compactInfo > 0 {
                            avatarBackplate
                                .heroFrame(rail.backplate)
                                .opacity(peers.isEmpty ? frames.compactInfo : 1)
                                .zIndex(1)
                                .transition(exchange)
                        }
                        currentPortrait(current, frames: frames)
                            .zIndex(frames.compactInfo > 0 ? (open.contains(.peers) ? 2 : 4) : 0)
                            .transition(exchange)
                        if !peers.isEmpty {
                            peerSelector(peers, frames: frames, rail: rail, conflict: conflict)
                                .zIndex(3)
                                .transition(exchange)
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .clipped()
                .animation(animation, value: frames.p == 0)
                if preview == nil {
                    navigation(frames, expandedWidth: navWidth, conflict: conflict, visible: !navObscured).zIndex(2)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .animation(animation, value: isCharacter)
            .onChange(of: conflict) { _, value in
                if value && open.count > 1 { close(.navigation) }
            }
        }
        .task(id: work?.work.foregroundIdentity) {
            prefersTitle = false
            logo = nil
            guard preview == nil || isCharacter, let profile = work?.work.visualProfile,
                  let path = profile.foregroundAssetPath, let url = assetURL(path) else { return }
            let image = await TagVisualImageCache.shared.portraitImage(for: url, version: profile.updatedAt)
            guard !Task.isCancelled else { return }
            logo = image
        }
        .onChange(of: subpage) { closeControls() }
        .onChange(of: work?.work.id) { closeControls() }
        .onDisappear { closeControls() }
    }

    @ViewBuilder private func nameRail(in rect: CGRect, progress: CGFloat, navigation: CGRect?) -> some View {
        if case let .creator(_, kind, selected) = location, let work {
            let choices = work.creatorSections(for: kind)
            if !choices.isEmpty {
                UnifiedTopicCreatorSelector(sections: choices, kind: kind, selected: selected,
                                            width: rect.width, expansion: progress, navigation: navigation, localizer: localizer,
                                            onSearch: onSearch, onDestination: onDestination,
                                            onSelect: { onCreator(work, kind, $0) })
                    .id(kind)
                    .heroFrame(rect)
            }
        }
    }

    private var glassCardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
    }

    private func surface(_ frames: HeroFrames) -> some View {
        ZStack {
            Color.clear
            if let work {
                WorkHeroBackground(work: work.work, assetURL: assetURL, onFailureChange: onWorkBackground,
                                   preview: preview)
                    .opacity(isCharacter ? 0 : frames.p)
            }
        }
        .overlay(alignment: .topLeading) {
            if frames.p > 0 {
                TopicHeroCoverWall(covers: covers,
                                   expandedSize: CGSize(width: frames.size.width, height: expandedHeight),
                                   expansion: frames.p, isOverview: subpage == .overview)
            }
        }
        .clipShape(glassCardShape)
        .glassEffect(.regular, in: glassCardShape)
        .contentShape(glassCardShape)
        .onTapGesture(perform: onToggleExpansion)
        .overlay {
            if let work, !isCharacter, preview == nil, frames.p > 0.35 {
                WorkHeroDropCaptureOverlay(detail: work, localizer: localizer, onImportTagImage: onImport, onDropError: onDropError)
            }
        }
        .heroFrame(frames.surface)
    }

    // The editor supplies its own activation surface for enlarging or dragging
    // the preview. Do not leave nested keyboard targets in that surface.
    @ViewBuilder private func expansionControl<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        if preview == nil {
            Button(action: onToggleExpansion) { label() }
        } else {
            label()
        }
    }

    private func identity(_ frames: HeroFrames) -> some View {
        let name = creatorDetail?.subject.displayText ?? work?.work.displayText ?? localizer.string(choosingWork ? .unifiedTopicWorkPicker : .characterDetailUntaggedWork)
        let actionHint = creatorDetail == nil
            ? localizer.string(frames.p < 0.5 ? .workTopicExpandIntroduction : .characterTopicCollapsed)
            : localizer.string(frames.p < 0.5 ? .expandSection : .collapseSection)
        return expansionControl {
            Group {
                if let logo = (preview != nil && !isCharacter ? preview?.foreground : logo), !prefersTitle {
                    Image(nsImage: logo).resizable().aspectRatio(contentMode: .fit)
                        .scaleEffect(work?.work.visualProfile?.foregroundScale ?? 1)
                        .offset(x: (work?.work.visualProfile?.foregroundOffsetX ?? 0) * frames.logo.width,
                                y: (work?.work.visualProfile?.foregroundOffsetY ?? 0) * frames.logo.height)
                } else {
                    Text(name).font(.system(size: frames.titleSize, weight: .bold))
                        .lineLimit(2).minimumScaleFactor(0.72)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .clipped().contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { if preview == nil, logo != nil { Button(localizer.string(.workTopicSwitchTitle)) { prefersTitle.toggle() } } }
        .help(name + " · " + actionHint)
        .accessibilityLabel(name)
        .accessibilityHint(actionHint)
        .accessibilityIdentifier("unified.hero.identity")
        .heroFrame(frames.logo)
    }

    private func counts(compact: Bool) -> some View {
        // With no work selected, the compact card describes the character itself.
        let readsCharacter = (isCharacter && !compact) || work == nil
        let first = readsCharacter ? localizer.characterDetailWorkCount(character?.workCount ?? 0)
            : localizer.workDetailCharacterCount(work?.characterCount ?? 0)
        let books = readsCharacter ? localizer.unifiedLibraryBookCount(character?.totalBookCount ?? 0)
            : localizer.workDetailBookCount(work?.overviewSlots.count ?? 0)
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            if let creatorDetail {
                let peers = creatorDetail.counterparts
                let kind = creatorDetail.counterpartKind
                if peers.count == 1, let peer = peers.first {
                    CreatorCounterpartButton(peer: peer, kind: kind, inHero: true, localizer: localizer,
                                             onDestination: onDestination, onSearch: onSearch)
                } else if peers.count > 1 {
                    let name = String(format: localizer.string(creatorDetail.isGroup ? .creatorArtistCount : .creatorGroupCount),
                                      peers.count)
                    Label(name, systemImage: kind.navigationItem.symbol)
                        .foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.85).help(name)
                }
                Label(localizer.workDetailBookCount(creatorDetail.overview.count), systemImage: "books.vertical")
                    .foregroundStyle(.secondary)
            } else {
                Label(first, systemImage: readsCharacter ? "rectangle.stack" : "person.2")
                    .foregroundStyle(.secondary)
                Label(books, systemImage: "books.vertical").foregroundStyle(.secondary)
            }
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .accessibilityElement(children: creatorDetail?.counterparts.count == 1 ? .contain : .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func introduction(_ frames: HeroFrames) -> some View {
        let tag = creatorDetail?.subject ?? (isCharacter ? character?.character : work?.work)
        let intro = tag?.effectiveIntro?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: frames.size.height < 280 ? 5 : 9) {
                if isCharacter, let tag {
                    Text(tag.displayText).font(.system(size: frames.size.height < 250 ? 27 : 30, weight: .bold))
                        .lineLimit(2).minimumScaleFactor(0.8).layoutPriority(1)
                        .accessibilityIdentifier("unified.hero.characterName")
                        .help(tag.displayText)
                    if tag.name != tag.displayText, frames.size.height >= 255 { Text(tag.name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                counts(compact: false)
                if !intro.isEmpty || creatorDetail == nil {
                    Text(intro.isEmpty ? localizer.string(isCharacter ? .characterDetailNoIntro : .workDetailNoIntro) : intro)
                        .font(.body).lineLimit(4).foregroundStyle(.secondary).help(intro)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped().heroFrame(frames.info)
            .id(tag?.id).transition(.opacity)
            if preview == nil {
                TopicHeroSearchButton(presentation: WorkTopicHeaderMetrics(viewportHeight: frames.size.height, offset: 0),
                                      label: localizer.string(.unifiedTopicSearch), systemImage: "arrow.up.right",
                                      placesIconAfterLabel: true, action: { if let tag { onSearch(tag) } })
                    .help(localizer.string(creatorDetail != nil ? .unifiedTopicSearch : isCharacter ? .characterDetailSearchCharacter : .workDetailSearchWork))
                    .accessibilityIdentifier("unified.search")
                    .heroFrame(frames.search)
            }
        }
        .frame(width: frames.size.width, height: frames.size.height)
        .opacity(frames.expandedInfo)
        .allowsHitTesting(frames.expandedInfo > 0.6)
        .accessibilityHidden(frames.expandedInfo < 0.6)
        .animation(animation, value: tag?.id)
    }

    private func currentPortrait(_ current: HeroCharacterChoice, frames: HeroFrames) -> some View {
        let name = current.title(localizer)
        let rect = frames.portrait
        let shape = RoundedRectangle(cornerRadius: (1 - frames.p) * rect.height / 2, style: .continuous)
        return ZStack {
            if frames.p < 1 / 3.0 {
                Circle().fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: frames.diameter, height: frames.diameter)
                    .opacity(max(0, 1 - 3 * frames.p))
            }
            expansionControl {
                ZStack(alignment: .top) {
                    if current.tag != nil, let image = artwork?.image {
                        let ratio = CGFloat(image.width) / CGFloat(image.height)
                        let head = CharacterPortraitFraming.headAndShouldersImageSize(in: rect.size, aspect: ratio)
                        let fit = min(rect.height, rect.width / ratio)
                        let h = head.height + (fit - head.height) * frames.p
                        let placement = CharacterPortraitPlacement(profile: current.tag?.visualProfile, expansion: frames.p)
                        Image(decorative: image, scale: 1).resizable()
                            .frame(width: h * ratio, height: h)
                            .scaleEffect(placement.scale)
                            .offset(placement.offset(in: rect.size))
                            .offset(y: max(0, rect.height - h) * frames.p)
                    } else {
                        ZStack {
                            Text(String(name.prefix(1))).font(.title.bold())
                                .opacity(max(0, 1 - 3 * frames.p))
                            let placeholder = preview == nil ? L10nKey.characterTopicDropPortrait : .resourceEditMissingArt
                            Label(creatorDetail == nil ? localizer.string(placeholder) : name,
                                  systemImage: creatorDetail == nil && preview == nil ? "person.crop.rectangle.badge.plus" : "person.crop.circle")
                                .font(.callout).foregroundStyle(.secondary).opacity(frames.expandedInfo)
                        }.frame(width: rect.width, height: rect.height)
                    }
                }
                .frame(width: rect.width, height: rect.height, alignment: .top)
                .clipShape(shape).contentShape(shape)
                .id(current.id).transition(.opacity)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityValue(localizer.string(frames.p == 0 ? .characterTopicCollapsed : .characterTopicExpanded))
            .accessibilityIdentifier("unified.hero.portrait")
            .help(name)
            .overlay(alignment: .top) {
                if creatorDetail != nil, artwork != nil, frames.expandedInfo > 0 {
                    Text(name).font(.caption.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.regularMaterial, in: .capsule)
                        .opacity(frames.expandedInfo).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay {
                shape.strokeBorder(.primary.opacity(0.35 * frames.compactInfo), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
            .overlay {
                if preview == nil, creatorDetail == nil, let tag = current.tag, frames.p > 0.35 {
                    Color.clear.tagVisualImageDropTarget(kind: .foreground, localizer: localizer,
                        hasExistingAsset: { tag.visualProfile?.foregroundAssetPath != nil },
                        onImport: { onImport(.foreground, $0, tag.assetTarget) }, onError: onDropError)
                }
            }
        }
        .heroFrame(rect)
        .overlay(alignment: .topLeading) {
            if frames.compactInfo > 0 {
                PeerName(text: name, active: open.contains(.peers))
                    .frame(width: frames.diameter + 12).position(x: rect.midX, y: rect.maxY + 9)
                    .opacity(frames.compactInfo).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .animation(animation, value: current.id)
    }

    private var avatarBackplate: some View {
        glassCardShape
            .fill(Color(nsColor: .windowBackgroundColor).opacity(reduceTransparency ? 1 : 0.90))
            .overlay { glassCardShape.strokeBorder(.separator, lineWidth: 1) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func actions(_ frames: HeroFrames) -> some View {
        HStack(spacing: 8) {
            icon(localizer.string(.workTopicUnclassified), "tray", id: "unified.unclassified", action: onUnclassified)
            icon(localizer.string(.relManage), "point.3.connected.trianglepath.dotted", id: "unified.manage", action: onManage)
        }
        .frame(width: 90, height: 44, alignment: .trailing)
        .position(x: frames.size.width - 46, y: frames.size.height / 2)
    }

    private func navigation(_ frames: HeroFrames, expandedWidth: CGFloat, conflict: Bool, visible: Bool) -> some View {
        UnifiedSubpageNavigation(entry: entry, current: subpage, expandedWidth: expandedWidth, hasWork: work != nil || creatorDetail != nil,
                                 hasPeers: creatorDetail != nil || !members.isEmpty, open: open.contains(.navigation),
                                 visible: visible, localizer: localizer, onOpen: { activate(.navigation, conflict: conflict) },
                                 onExit: { scheduleClose(.navigation) },
                                 onClose: { close(.navigation) }, onPage: onPage)
            .frame(width: max(1, frames.size.width - frames.navX), alignment: .leading)
            .position(x: (frames.size.width + frames.navX) / 2, y: frames.navY)
    }

    private func icon(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 38, height: 38).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .glassEffect(.clear.interactive(), in: .circle)
        .accessibilityLabel(title).accessibilityIdentifier(id).help(title)
    }

    private func peerSelector(_ peers: [HeroCharacterChoice], frames: HeroFrames,
                              rail: HeroPeerFrames, conflict: Bool) -> some View {
        UnifiedPeerAvatars(peers: peers, open: open.contains(.peers), rail: rail, interactive: preview == nil,
                          localizer: localizer, assetURL: assetURL,
                          onOpen: { activate(.peers, conflict: conflict) },
                          onClose: { close(.peers) }, onSelect: { choice in
                              if creatorDetail != nil {
                                  close(.peers)
                                  onProfileChoice(choice.id)
                              }
                              else if let tag = choice.tag { onPeer(tag) }
                          })
            .background(alignment: .trailing) {
                if preview == nil, !(conflict && open.contains(.navigation)) {
                    let extra = frames.p < 0.05 ? max(0, frames.portrait.maxX - rail.visible.maxX) : 0
                    CharacterPeerHoverArea { inside in
                        if inside { activate(.peers, conflict: conflict) } else { scheduleClose(.peers) }
                    } onOutsideClick: { scheduleClose(.peers) } onResignKey: { close(.peers) }
                        .frame(width: rail.visible.width + extra, height: rail.visible.height)
                        .offset(x: extra)
                }
            }
            .heroFrame(rail.expanded)
    }

    private func activate(_ control: Controls, conflict: Bool) {
        pendingClose.removeValue(forKey: control)?.cancel()
        guard !open.contains(control) else { return }
        let other: Controls = control == .peers ? .navigation : .peers
        if conflict { close(other) }
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.31, bounce: 0.10)) {
            _ = open.insert(control)
        }
    }

    private func scheduleClose(_ control: Controls) {
        guard open.contains(control), pendingClose[control] == nil else { return }
        pendingClose[control] = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            close(control)
        }
    }

    private func close(_ control: Controls) {
        pendingClose.removeValue(forKey: control)?.cancel()
        guard open.contains(control) else { return }
        withAnimation(animation) { _ = open.remove(control) }
    }

    private func closeControls() {
        close(.peers)
        close(.navigation)
    }

}

struct HeroFrames {
    let size: CGSize
    let p: CGFloat
    let surface, logo, compactCounts, info, search, portrait, creatorViewport, workChoice: CGRect
    let titleSize, compactInfo, expandedInfo, navX, navY, diameter, peerRight, peerWidth, peerY: CGFloat

    init(size: CGSize, progress: CGFloat, character: Bool) {
        self.size = size
        let t = min(1, max(0, progress))
        p = t
        let w = size.width, h = size.height
        let compactWidth = max(1, min(320, w * 0.44, w - 152))
        let inset = min(22, max(10, w * 0.027))
        let textWidth = max(1, w * 0.55 - 2 * inset)
        let countWidth = min(93, compactWidth * 0.38)
        let titleWidth = max(1, compactWidth - countWidth - 2 * inset)
        func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        surface = .init(x: 0, y: 0, width: blend(compactWidth, w), height: h)
        titleSize = blend(17, character ? 19 : 32)
        // Move the logo below the navigation track before widening it. At every
        // intermediate frame these controls are separated horizontally or vertically.
        let lowerLogo = min(1, t / 0.38)
        let widenLogo = max(0, (t - 0.38) / 0.62)
        let targetWidth = character ? min(150, textWidth) : textWidth
        let lowWindow = min(1, max(0, (h - 225) / 55))
        let logoTop = 57 + lowWindow * 6
        logo = .init(x: inset, y: 7 + (logoTop - 7) * lowerLogo,
                     width: titleWidth + (targetWidth - titleWidth) * widenLogo,
                     height: blend(62, character ? 21 + lowWindow * 15 : min(63, h * 0.22)))
        compactCounts = .init(x: titleWidth + inset + 6, y: 6, width: countWidth, height: 64)
        compactInfo = max(0, 1 - t * 4.5)
        expandedInfo = max(0, min(1, (t - 0.45) / 0.44))
        navX = blend(compactWidth + 8, inset)
        navY = blend(38, 31)
        let infoY = logo.maxY + 8
        info = .init(x: inset, y: infoY, width: textWidth, height: max(1, h - 59 - infoY))
        search = .init(x: inset, y: max(0, h - 53), width: min(155, textWidth), height: 36)
        diameter = min(52, max(30, w * 0.13))
        let compactRect = CGRect(x: w - diameter - 17, y: 4, width: diameter, height: diameter)
        let artWidth = max(1, w * 0.43 - inset)
        portrait = .init(x: blend(compactRect.minX, w - artWidth - inset),
                         y: blend(compactRect.minY, 8), width: blend(diameter, artWidth),
                         height: blend(diameter, max(1, h - 16)))
        peerRight = blend(compactRect.minX + diameter * 0.32, w - inset - 7)
        let peerDiameter = min(43, diameter * 0.85)
        peerY = blend(compactRect.midY - peerDiameter / 2,
                      h - 12 - peerDiameter - CharacterPeerRailLayout.labelHeight)
        peerWidth = max(1, peerRight - blend(compactWidth + 8, w - artWidth - inset))

        // Reserve the expanded text column and the compact navigation trigger for the entire visit.
        let creatorLeft = max(info.maxX, compactWidth + 8 + 38) + 8
        let choiceWidth = min(compactWidth, max(0, w - creatorLeft))
        workChoice = CGRect(x: w - choiceWidth, y: max(0, h - UnifiedTopicViewport.compactHeight - 12 * t),
                            width: choiceWidth, height: UnifiedTopicViewport.compactHeight)
        let creatorHeight = CreatorSelectorLayout.maximumHeight
        creatorViewport = CGRect(x: creatorLeft, y: h - blend(5, 12) - creatorHeight,
                                 width: max(0, w - 18 - creatorLeft), height: creatorHeight)
    }
}

private extension View {
    func heroFrame(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }
}


private struct HeroPeerFrames {
    let layout: CharacterPeerRailLayout
    let visible: CGRect
    let expanded: CGRect
    let backplate: CGRect
    let rowWidth: CGFloat
    let overflows: Bool

    init(hero: HeroFrames, count: Int, open: Bool) {
        layout = .init(diameter: min(43, hero.diameter * 0.85))
        rowWidth = layout.rowWidth(count: count)
        // In the compact stack the front character covers the first peer's edge.
        // In the portrait column the right anchor is identical in both states.
        let compactGap = open ? (hero.diameter * 0.32 + 3) * (1 - hero.p) : 0
        let right = hero.peerRight - compactGap
        let available = max(1, hero.peerWidth - compactGap)
        let viewport = min(rowWidth, available)
        let stack = min(viewport, layout.stackWidth(count: count) + 2 * layout.tileInset)
        let width = open ? viewport : stack
        let height = layout.diameter + CharacterPeerRailLayout.labelHeight
        expanded = CGRect(x: right - viewport, y: hero.peerY, width: viewport, height: height)
        visible = CGRect(x: right - width, y: hero.peerY, width: width, height: height)
        overflows = rowWidth > viewport + 1

        // The focused portrait leaves the backplate as it grows into the Hero.
        // The right edge follows the Hero only. Opening the list moves its left edge.
        let t = hero.p
        let trailing = (hero.size.width - 1) * (1 - t) + (hero.peerRight + 8) * t
        let leading = count > 0 ? max(1, visible.minX - 8) : trailing - hero.diameter - 30
        let top = max(1, hero.peerY - 7)
        let labelHeight = CharacterPeerRailLayout.labelHeight
        let compactHeight = hero.diameter + labelHeight + 4
        let peerHeight = layout.diameter + (open ? labelHeight : 0) + 12
        backplate = CGRect(x: leading, y: top, width: max(1, trailing - leading),
                         height: min(hero.size.height - top - 1, compactHeight * (1 - t) + peerHeight * t))
    }
}

private struct HeroCharacterChoice: Identifiable {
    let tag: TagDisplaySummary?
    var id: WorkCreatorSection.ID { tag.map { .tag($0.id) } ?? .untagged }
    func title(_ localizer: AppLocalizer) -> String {
        tag?.displayText ?? localizer.string(.creatorUntaggedCharacter)
    }
}

private struct UnifiedPeerAvatars: View {
    let peers: [HeroCharacterChoice]
    let open: Bool
    let rail: HeroPeerFrames
    let interactive: Bool
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onOpen: () -> Void
    let onClose: () -> Void
    let onSelect: (HeroCharacterChoice) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: WorkCreatorSection.ID?
    @State private var hovered: WorkCreatorSection.ID?
    @State private var scroll = ScrollPosition(edge: .trailing)
    @State private var distanceFromTrailing: CGFloat = 0
    @State private var focusAfterOpening = false

    var body: some View {
        ZStack(alignment: .trailing) {
            ScrollView(.horizontal) {
                tiles
                    .background {
                        if open && rail.overflows { WorkTopicWheelBridge(onWheel: {}) }
                    }
            }
            .defaultScrollAnchor(.trailing)
            .scrollPosition($scroll)
            .scrollIndicators(.hidden)
            .scrollDisabled(!open || !rail.overflows)
            .allowsHitTesting(open)
            .onScrollGeometryChange(for: CGFloat.self) { metrics in
                max(0, metrics.contentSize.width + metrics.contentInsets.trailing
                    - metrics.containerSize.width - metrics.contentOffset.x)
            } action: { _, offset in
                distanceFromTrailing = offset
            }
            .mask(alignment: .trailing) { Rectangle().frame(width: rail.visible.width) }
            if interactive, !open {
                Button {
                    focusAfterOpening = true
                    onOpen()
                } label: { Color.clear.contentShape(.rect) }
                    .frame(width: rail.visible.width, height: rail.layout.diameter, alignment: .top)
                    .offset(y: -CharacterPeerRailLayout.labelHeight / 2)
                    .buttonStyle(.plain)
                    .accessibilityLabel(localizer.string(.characterTopicPeers))
                    .accessibilityIdentifier("unified.peers")
                    .help(localizer.string(.characterTopicPeers))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("unified.peers.rail")
        .onChange(of: open) { _, value in
            if value && focusAfterOpening && focused == nil { focused = peers.first?.id }
            focusAfterOpening = false
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard interactive, !peers.isEmpty else { return .ignored }
            if !open { onOpen() }
            let step = press.key == .leftArrow ? 1 : -1
            let index = focused.flatMap { id in peers.firstIndex { $0.id == id } }
            let next = min(peers.count - 1, max(0, index.map { $0 + step } ?? 0))
            let start = rail.rowWidth - rail.layout.tileWidth - CGFloat(next) * rail.layout.stride
            let left = rail.rowWidth - distanceFromTrailing - rail.expanded.width
            if start < left { scroll.scrollTo(x: start) }
            else if start + rail.layout.tileWidth > left + rail.expanded.width {
                scroll.scrollTo(x: start + rail.layout.tileWidth - rail.expanded.width)
            }
            focused = peers[next].id
            return .handled
        }
        .onKeyPress(.escape) { onClose(); return .handled }
    }

    private var tiles: some View {
        let layout = rail.layout
        let slots = layout.mountedSlots(count: peers.count, offset: distanceFromTrailing,
                                        viewport: rail.expanded.width)
        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: rail.rowWidth, height: rail.expanded.height)
                .accessibilityHidden(true).allowsHitTesting(false)
            ForEach(Array(peers[slots.range].enumerated()), id: \.element.id) { offset, choice in
                let name = choice.title(localizer)
                let index = slots.range.lowerBound + offset
                let slot = index - slots.preview
                let inStack = (0..<CharacterPeerRailLayout.previewLimit).contains(slot)
                let spreadX = rail.rowWidth - layout.tileWidth - CGFloat(index) * layout.stride
                let stackX = rail.rowWidth - min(distanceFromTrailing, max(0, rail.rowWidth - rail.expanded.width))
                    - layout.tileWidth - layout.stackOffset(slot)
                VStack(spacing: 3) {
                    ZStack {
                        if let tag = choice.tag {
                            PeerPortrait(character: tag, diameter: layout.diameter, selected: false,
                                         loadImage: open || inStack, assetURL: assetURL, usesGlass: false)
                        } else {
                            Image(systemName: "person.crop.circle.dashed")
                                .frame(width: layout.diameter, height: layout.diameter)
                                .background(.background, in: .circle)
                        }
                        if open {
                            Button { onSelect(choice) } label: { Color.clear.contentShape(.circle) }
                                .buttonStyle(.plain)
                                .focused($focused, equals: choice.id)
                                .onKeyPress(.return) { onSelect(choice); return .handled }
                                .accessibilityLabel(name)
                                .accessibilityIdentifier("unified.peer.\(choice.id.accessibilitySuffix)")
                                .help(name)
                                .transition(.identity)
                        }
                    }
                    .frame(width: layout.diameter, height: layout.diameter)
                    if open {
                        PeerName(text: name, active: hovered == choice.id || focused == choice.id)
                            .contentShape(.rect)
                            .onTapGesture { onSelect(choice) }
                            .accessibilityHidden(true)
                            .accessibilityIdentifier("unified.peer.name.\(choice.id.accessibilitySuffix)")
                    }
                }
                .frame(width: layout.tileWidth, height: rail.expanded.height, alignment: .top)
                .opacity(open || inStack ? 1 : 0)
                .accessibilityHidden(!open)
                .animation(reduceMotion ? .easeOut(duration: 0.12) : nil, value: reduceMotion && open)
                .offset(x: open ? spreadX : stackX)
                .zIndex(Double(-index))
                .onHover { inside in
                    if inside { hovered = choice.id }
                    else if hovered == choice.id { hovered = nil }
                }
            }
        }
    }
}
