import SwiftUI

extension EnvironmentValues {
    @Entry var characterTopicRouteIsActive = true
}

struct CharacterTopicSwitchRequest: Equatable {
    let id = UUID()
    let characterID: Tag.DatabaseID
    let workID: Tag.DatabaseID
    let viewport: TopicPageGeometry
}

@MainActor @Observable final class CharacterTopicSwitchSelection {
    private(set) var pending: CharacterTopicSwitchRequest?
    private(set) var failed: CharacterTopicSwitchRequest?

    func select(_ id: Tag.DatabaseID, current: Tag.DatabaseID, work: Tag.DatabaseID, viewport: TopicPageGeometry) {
        failed = nil
        pending = current == id ? nil : CharacterTopicSwitchRequest(characterID: id, workID: work, viewport: viewport)
    }

    func cancel() {
        pending = nil
        failed = nil
    }

    func prepare<Value>(_ request: CharacterTopicSwitchRequest, load: () async -> Value?, commit: (Value) -> Bool) async {
        guard pending == request else { return }
        let value = await load()
        guard !Task.isCancelled, pending == request else { return }
        let succeeded = value.map(commit) == true
        failed = succeeded ? nil : request
        pending = nil
    }
}

struct CharacterDetailView: View {
    let store: TagDiscoveryStore
    let tagID: Tag.DatabaseID
    let isTagTranslationEnabled: Bool
    let titleDisplayMode: BookTitleDisplayMode
    let browsing: CharacterTopicBrowsingState
    let usesExternalTransitionShell: Bool
    let localizer: AppLocalizer
    let onSelectBook: (LibraryBook) -> Void
    let onSelectWork: (TagDisplaySummary) -> Void
    let onSearchCharacter: (TagDisplaySummary) -> Void
    var onSwitchCharacter: ((Tag.DatabaseID) -> Bool)?

    @Environment(\.characterTopicRouteIsActive) private var isRouteActive
    @Environment(\.bookCardFields) private var fields
    @State private var selection = CharacterTopicSwitchSelection()
    @State private var retainedDetail: CharacterDetail?
    @State private var viewportSize: CGSize = .zero

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var artwork: CharacterTopicArtwork?
    @State private var artHandoff: CharacterArtHandoff?
    @State private var incomingOpacity = 1.0
    @State private var committedCharacterID: Tag.DatabaseID?
    @State private var resolvedArtworkRequest: WorkTopicAvatarRequest?
    @State private var requested = false
    @State private var visibleSectionIDs: Set<String> = []

    private var detail: CharacterDetail? {
        if let detail = store.catalog.characterDetail(tagID: tagID) { return detail }
        guard selection.pending != nil || selection.failed != nil, retainedDetail?.character.id == tagID else { return nil }
        return retainedDetail
    }

    private var renderPhase: WorkDetailRenderPhase {
        WorkDetailRenderPhase.resolve(
            hasDetail: detail != nil,
            isLoading: store.catalog.isLoadingCharacterDetail(tagID: tagID),
            hasRequestedLoad: requested,
            hasError: store.catalog.characterDetailError(tagID: tagID) != nil
        )
    }

    var body: some View {
        ZStack {
            switch renderPhase {
            case .loadingShell:
                CharacterDetailTransitionShell(detail: nil, browsing: browsing, fallbackTitle: localizer.string(.tagNamespaceCharacter), localizer: localizer)
                    .transition(renderPhaseTransition)
            case .error:
                let error = store.catalog.characterDetailError(tagID: tagID) ?? localizer.string(.workDetailUnavailableDescription)
                ContentUnavailableView(
                    localizer.string(.workDetailUnavailable),
                    systemImage: "person.crop.square",
                    description: Text(error)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(renderPhaseTransition)
            case .unavailable:
                ContentUnavailableView(
                    localizer.string(.workDetailUnavailable),
                    systemImage: "person.crop.square",
                    description: Text(localizer.string(.workDetailUnavailableDescription))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(renderPhaseTransition)
            case .content:
                if let detail {
                    detailContent(detail)
                        .transition(renderPhaseTransition)
                }
            }
        }
        .animation(renderPhaseAnimation, value: renderPhase)
        .task(id: "\(tagID)-\(isTagTranslationEnabled)-\(store.catalog.characterDetailRevision)") {
            requested = true
            guard store.catalog.characterDetailTranslationStates[tagID] != isTagTranslationEnabled,
                  store.catalog.characterDetailError(tagID: tagID) == nil else { return }
            store.catalog.reloadCharacterDetail(
                tagID: tagID,
                isTagTranslationEnabled: isTagTranslationEnabled
            )
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewportSize = $0 }
        .task(id: selection.pending) {
            if let request = selection.pending { await prepareSwitch(request) }
        }
        .task(id: artHandoff?.characterID == tagID ? artHandoff?.id : nil) {
            guard let transition = artHandoff, transition.characterID == tagID else { return }
            // Start after the prepared character has a mounted frame. Loading/layout time must
            // not consume the fade, even when the incoming shelf is expensive to lay out.
            withAnimation(.easeInOut(duration: reduceMotion ? 0.12 : 0.30), completionCriteria: .removed) {
                incomingOpacity = 1
            } completion: {
                if artHandoff?.id == transition.id { artHandoff = nil }
            }
        }
        .onChange(of: isRouteActive) { _, active in
            if !active { selection.cancel() }
        }
        .onDisappear {
            NavigationPerformanceTracer.characterDetailDidDisappear(tagID: tagID)
        }
    }

    private var renderPhaseTransition: AnyTransition {
        usesExternalTransitionShell ? .identity : .opacity
    }

    private var renderPhaseAnimation: Animation? {
        usesExternalTransitionShell ? nil : .easeInOut(duration: 0.18)
    }

    private func detailContent(_ detail: CharacterDetail) -> some View {
        let character = detail.character
        let request = artworkRequest(for: character)
        let transition = artHandoff.flatMap { $0.characterID == character.id ? $0 : nil }
        let currentArtwork = transition?.incoming ?? (resolvedArtworkRequest == request ? artwork : nil)
        let isLoadingArtwork = request != nil && resolvedArtworkRequest != request
        let sections = browsing.orderedSections(in: detail)
        let visibleIndices = Set(sections.indices.filter { visibleSectionIDs.contains(sections[$0].id) })
        let visibleRange = WorkDetailSectionViewportPolicy.visibleRange(afterVisibilityChange: visibleIndices, totalCount: sections.count)
        return WorkTopicLayout(browsing: browsing) { presentation, expand in
            CharacterTopicHero(character: character, fallbackTitle: character.displayText, workCount: detail.workCount,
                               bookCount: detail.totalBookCount, picture: currentArtwork?.image, presentation: presentation,
                               localizer: localizer, isLoadingArtwork: isLoadingArtwork, artHandoff: transition, incomingOpacity: incomingOpacity,
                               onExpand: expand, onSearch: { selection.cancel(); onSearchCharacter(character) },
                               onImport: { store.catalog.importDroppedTagImage(kind: .foreground, imageData: $0, tag: character.assetTarget) },
                               onDropError: { store.catalog.loadError = $0 })
        } selector: {
            EmptyView()
        } content: {
            if detail.sections.isEmpty {
                ContentUnavailableView(localizer.string(.characterDetailNoBooks), systemImage: "books.vertical",
                                       description: Text(localizer.string(.characterDetailNoBooksDescription)))
                    .frame(maxWidth: .infinity, minHeight: 260)
                    .modifier(WorkTopicReadableContent())
            } else {
                LazyVStack(spacing: 24) {
                    ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                        let full = WorkDetailSectionViewportPolicy.contentWeight(for: index, visibleRange: visibleRange,
                                                                                totalCount: detail.sections.count) == .full
                        CharacterWorkPanel(section: section, hasWorks: detail.workCount > 0, browsing: browsing, placeholder: !full,
                                           titleDisplayMode: titleDisplayMode, localizer: localizer,
                                           assetURL: store.catalog.tagVisualAssetURL(relativePath:),
                                           onSelectWork: { selection.cancel(); onSelectWork($0) },
                                           onSelectBook: { selection.cancel(); onSelectBook($0) },
                                           singlePanel: detail.sections.count == 1, catalog: store.catalog, character: character,
                                           pendingID: selection.pending?.workID == section.work?.id ? selection.pending?.characterID : nil,
                                           failedID: selection.failed?.workID == section.work?.id ? selection.failed?.characterID : nil,
                                           translatesTags: isTagTranslationEnabled) { id, work, viewport in
                            retainedDetail = detail
                            selection.select(id, current: character.id, work: work, viewport: viewport)
                        }
                            .onScrollVisibilityChange(threshold: 0.01) { visible in
                                if visible { visibleSectionIDs.insert(section.id) } else { visibleSectionIDs.remove(section.id) }
                            }
                    }
                }
            }
        }
        .background {
            ZStack {
                if let transition {
                    WorkDetailMeshBackground(palette: TagVisualAssetService.backgroundMeshPalette(palette: transition.outgoing?.palette, fallbackHex: nil))
                }
                WorkDetailMeshBackground(palette: TagVisualAssetService.backgroundMeshPalette(palette: currentArtwork?.palette, fallbackHex: nil))
                    .opacity(transition == nil ? 1 : incomingOpacity)
            }
            .ignoresSafeArea()
        }
        .task(id: request) {
            guard request != resolvedArtworkRequest else { return }
            guard let request else { artwork = nil; resolvedArtworkRequest = nil; return }
            let result = await WorkTopicAvatarCache.characterArtwork(for: request)
            guard !Task.isCancelled, committedCharacterID == nil || committedCharacterID == character.id,
                  let current = store.catalog.characterDetail(tagID: character.id),
                  artworkRequest(for: current.character) == request else { return }
            artwork = result
            resolvedArtworkRequest = request
        }
    }

    private func artworkRequest(for character: TagDisplaySummary) -> WorkTopicAvatarRequest? {
        guard let profile = character.visualProfile, let path = profile.foregroundAssetPath,
              let url = store.catalog.tagVisualAssetURL(relativePath: path) else { return nil }
        return WorkTopicAvatarRequest(url: url, revision: profile.updatedAt, pixels: Int(ceil(640 * displayScale)))
    }

    private struct PreparedCharacter {
        let detail: CharacterDetail
        let artwork: CharacterTopicArtwork?
        let imageRequest: WorkTopicAvatarRequest?
    }

    private func prepareSwitch(_ request: CharacterTopicSwitchRequest) async {
        await selection.prepare(request) {
            await loadPeer(request)
        } commit: { prepared in
            guard isRouteActive, let old = detail, onSwitchCharacter?(request.characterID) == true else { return false }
            // Route, art and browse state change in one main-actor turn.
            let viewport = viewportSize.width > 0 && viewportSize.height > 0
                ? TopicPageGeometry(width: viewportSize.width, sidebar: 0, height: viewportSize.height) : request.viewport
            browsing.prepareHandoff(from: old, to: prepared.detail, workID: request.workID, viewport: viewport, fields: fields)
            incomingOpacity = 0
            artHandoff = CharacterArtHandoff(characterID: request.characterID, outgoing: artwork, incoming: prepared.artwork)
            committedCharacterID = request.characterID
            resolvedArtworkRequest = prepared.imageRequest
            artwork = prepared.artwork
            retainedDetail = nil
            return true
        }
    }

    private func loadPeer(_ request: CharacterTopicSwitchRequest) async -> PreparedCharacter? {
        let catalog = store.catalog
        guard var next = await catalog.characterDetailForSwitch(tagID: request.characterID, translatesTags: isTagTranslationEnabled)
        else { return nil }
        while selection.pending == request && !Task.isCancelled {
            let imageRequest = artworkRequest(for: next.character)
            let prepared = if let imageRequest { await WorkTopicAvatarCache.characterArtwork(for: imageRequest) } else { nil as CharacterTopicArtwork? }
            guard !Task.isCancelled, selection.pending == request,
                  let latest = catalog.characterDetail(tagID: request.characterID),
                  latest.sections.contains(where: { $0.work?.id == request.workID }),
                  catalog.characterDetailTranslationStates[request.characterID] == isTagTranslationEnabled else { return nil }
            if imageRequest == artworkRequest(for: latest.character) {
                return PreparedCharacter(detail: latest, artwork: prepared, imageRequest: imageRequest)
            }
            next = latest
        }
        return nil
    }
}

/// Keep the outgoing image and its mesh available until the compositor completes the fade.
private struct CharacterArtHandoff {
    let id = UUID()
    let characterID: Tag.DatabaseID
    let outgoing: CharacterTopicArtwork?
    let incoming: CharacterTopicArtwork?
}

struct CharacterTopicPortraitLayout {
    let viewport: CGRect
    let imageSize: CGSize
    let compactReservation: CGFloat

    init(width: CGFloat, aspect: CGFloat, presentation: WorkTopicHeaderMetrics) {
        let inset = min(18, width * 0.035)
        let compactWidth = min(80, width * 0.15)
        let expanded = CGRect(x: width * 0.52, y: 8, width: width * 0.46, height: presentation.expandedHeight - 8)
        let compact = CGRect(x: width - inset - 42 - compactWidth, y: 2, width: compactWidth, height: 62)
        let lerp = presentation.interpolate
        viewport = CGRect(x: lerp(expanded.minX, compact.minX), y: lerp(expanded.minY, compact.minY),
                          width: lerp(expanded.width, compact.width), height: lerp(expanded.height, compact.height))
        let ratio = max(0.01, aspect)
        let fullHeight = min(expanded.height, expanded.width / ratio)
        // Show the upper third of a tall figure. Wide art stays fully inside the reserved width.
        let cropHeight = CharacterPortraitFraming.headAndShouldersImageSize(in: compact.size, aspect: ratio).height
        let height = lerp(fullHeight, cropHeight)
        imageSize = CGSize(width: height * ratio, height: height)
        compactReservation = compactWidth + 8
    }

    func imageTop(progress: CGFloat) -> CGFloat { max(0, viewport.height - imageSize.height) * (1 - progress) }
}

private struct CharacterTopicHero: View {
    let character: TagDisplaySummary?
    let fallbackTitle: String
    let workCount: Int
    let bookCount: Int
    let picture: CGImage?
    let presentation: WorkTopicHeaderMetrics
    let localizer: AppLocalizer
    var placeholder = false
    var isLoadingArtwork = false
    var artHandoff: CharacterArtHandoff?
    var incomingOpacity = 1.0
    let onExpand: () -> Void
    let onSearch: () -> Void
    let onImport: (Data) -> Void
    let onDropError: (String) -> Void

    var body: some View {
        GeometryReader { proxy in
            let layout = CharacterTopicPortraitLayout(width: proxy.size.width,
                aspect: picture.map { CGFloat($0.width) / CGFloat($0.height) } ?? 0.45, presentation: presentation)
            ZStack {
                ZStack {
                    if let artHandoff {
                        let old = artHandoff.outgoing?.image
                        let oldLayout = CharacterTopicPortraitLayout(width: proxy.size.width,
                            aspect: old.map { CGFloat($0.width) / CGFloat($0.height) } ?? 0.45, presentation: presentation)
                        portrait(old, layout: oldLayout).opacity(1 - incomingOpacity)
                    }
                    portrait(picture, layout: layout).opacity(artHandoff == nil ? 1 : incomingOpacity)
                }
                .tagVisualImageDropTarget(kind: .foreground, localizer: localizer, isEnabled: !placeholder,
                                          hasExistingAsset: { character?.visualProfile?.foregroundAssetPath != nil },
                                          onImport: onImport, onError: onDropError)
                .frame(width: layout.viewport.width, height: layout.viewport.height)
                .position(x: layout.viewport.midX, y: layout.viewport.midY)
                if presentation.canExpand {
                    Button(action: onExpand) { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(localizer.string(.characterTopicExpandIntroduction))
                        .onKeyPress(.return) { onExpand(); return .handled }
                }
                WorkTopicHeroControls(presentation: presentation, compactPortraitWidth: picture != nil || isLoadingArtwork ? layout.compactReservation : 0) {
                    TopicHeroTitle(title: character?.displayText ?? fallbackTitle, presentation: presentation)
                        .characterTopicFade(character?.id)
                        .onTapGesture { if presentation.canExpand { onExpand() } }
                    WorkTopicHeroCounts(workCount: workCount, bookCount: bookCount, localizer: localizer)
                        .characterTopicFade(character?.id)
                        .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 5) {
                        if let character, character.displayText != character.name {
                            Text(character.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Text(introduction).font(.title3.weight(.medium)).lineLimit(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .characterTopicFade(character?.id)
                    .clipped().opacity(presentation.introductionOpacity)
                    .accessibilityHidden(presentation.introductionOpacity == 0)
                    .allowsHitTesting(false)
                    TopicHeroSearchButton(presentation: presentation, label: localizer.string(.characterDetailSearchCharacter), action: onSearch)
                }
            }
        }
    }

    private func portrait(_ picture: CGImage?, layout: CharacterTopicPortraitLayout) -> some View {
        ZStack(alignment: .top) {
            if let picture {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .frame(width: layout.imageSize.width, height: layout.imageSize.height)
                    .offset(y: layout.imageTop(progress: presentation.progress))
            } else if !isLoadingArtwork && !placeholder {
                Label(localizer.string(.characterTopicDropPortrait), systemImage: "person.crop.rectangle.badge.plus")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
                    .opacity(presentation.introductionOpacity)
                    .accessibilityHidden(presentation.introductionOpacity == 0)
            }
        }
        .frame(width: layout.viewport.width, height: layout.viewport.height, alignment: .top)
        .clipped()
    }

    private var introduction: String {
        let text = character?.translationIntro?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? localizer.string(.characterDetailNoIntro) : text
    }
}

struct CharacterDetailTransitionShell: View {
    let detail: CharacterDetail?
    let browsing: CharacterTopicBrowsingState
    let fallbackTitle: String
    let localizer: AppLocalizer

    var body: some View {
        WorkTopicLayout(browsing: browsing, isPlaceholder: true) { presentation, _ in
            CharacterTopicHero(character: detail?.character, fallbackTitle: fallbackTitle, workCount: detail?.workCount ?? 1,
                               bookCount: detail?.totalBookCount ?? 2, picture: nil, presentation: presentation, localizer: localizer,
                               placeholder: true, onExpand: {}, onSearch: {}, onImport: { _ in }, onDropError: { _ in })
        } selector: {
            EmptyView()
        } content: {
            LazyVStack(spacing: 24) {
                if let detail {
                    if detail.sections.isEmpty {
                        ContentUnavailableView(localizer.string(.characterDetailNoBooks), systemImage: "books.vertical")
                            .frame(maxWidth: .infinity, minHeight: 260)
                            .modifier(WorkTopicReadableContent())
                    }
                    ForEach(browsing.orderedSections(in: detail)) { section in
                        CharacterWorkPanel(section: section, hasWorks: detail.workCount > 0, browsing: browsing, placeholder: true,
                                           titleDisplayMode: .originalTitle, localizer: localizer, assetURL: { _ in nil },
                                           onSelectWork: { _ in }, onSelectBook: { _ in }, singlePanel: detail.sections.count == 1)
                    }
                } else {
                    CharacterWorkPanel(section: nil, hasWorks: true, browsing: browsing, placeholder: true,
                                       titleDisplayMode: .originalTitle, localizer: localizer, assetURL: { _ in nil },
                                       onSelectWork: { _ in }, onSelectBook: { _ in }, singlePanel: true)
                }
            }
        }
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    func characterTopicFade(_ characterID: Tag.DatabaseID?) -> some View {
        modifier(CharacterContentFade(characterID: characterID))
    }
}

/// The outer layout remains mounted; only the payload is replaced on a successful handoff.
private struct CharacterContentFade: ViewModifier {
    let characterID: Tag.DatabaseID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        ZStack(alignment: .topLeading) { content.id(characterID).transition(.opacity) }
            .animation(.easeInOut(duration: reduceMotion ? 0.12 : 0.30), value: characterID)
    }
}
