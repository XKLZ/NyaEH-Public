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

    func prepare<Value>(_ request: CharacterTopicSwitchRequest, load: () async throws -> Value?, commit: (Value) -> Bool) async {
        guard pending == request else { return }
        let value = try? await load()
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
        return CharacterTopicPanels(detail: detail, browsing: browsing, titleDisplayMode: titleDisplayMode, localizer: localizer,
                                    fallbackTitle: character.displayText, picture: currentArtwork?.image, artHandoff: transition,
                                    incomingOpacity: incomingOpacity, catalog: store.catalog, selection: selection,
                                    translatesTags: isTagTranslationEnabled,
                                    onSelectBook: { selection.cancel(); onSelectBook($0) },
                                    onSelectWork: { selection.cancel(); onSelectWork($0) },
                                    onSearch: { selection.cancel(); onSearchCharacter(character) },
                                    onImport: { store.catalog.importDroppedTagImage(kind: .foreground, imageData: $0, tag: character.assetTarget) },
                                    onDropError: { store.catalog.loadError = $0 },
                                    onSelectPeer: { id, work, viewport in
                                        retainedDetail = detail
                                        selection.select(id, current: character.id, work: work, viewport: viewport)
                                    })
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
            let result = try? await WorkTopicAvatarCache.characterArtwork(for: request)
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
            try await loadPeer(request)
        } commit: { prepared in
            guard isRouteActive, let old = detail, onSwitchCharacter?(request.characterID) == true else { return false }
            // Route, art and browse state change in one main-actor turn.
            let viewport = viewportSize.width > 0 && viewportSize.height > 0
                ? TopicPageGeometry(width: viewportSize.width, sidebar: 0, height: viewportSize.height) : request.viewport
            browsing.prepareHandoff(from: old, to: prepared.detail, workID: request.workID, viewport: viewport, fields: fields)
            if let members = store.catalog.workDetail(tagID: request.workID)?.characters {
                browsing.exchangePeer(request.characterID, with: old.character.id, workID: request.workID, members: members)
            }
            incomingOpacity = 0
            artHandoff = CharacterArtHandoff(characterID: request.characterID, previous: old.character,
                                             outgoing: artwork, incoming: prepared.artwork)
            committedCharacterID = request.characterID
            resolvedArtworkRequest = prepared.imageRequest
            artwork = prepared.artwork
            retainedDetail = nil
            return true
        }
    }

    private func loadPeer(_ request: CharacterTopicSwitchRequest) async throws -> PreparedCharacter? {
        let catalog = store.catalog
        guard var next = await catalog.characterDetailForSwitch(tagID: request.characterID, translatesTags: isTagTranslationEnabled)
        else { return nil }
        while selection.pending == request && !Task.isCancelled {
            let imageRequest = artworkRequest(for: next.character)
            let prepared: Result<CharacterTopicArtwork?, Error>
            do {
                if let imageRequest {
                    prepared = .success(try await WorkTopicAvatarCache.characterArtwork(for: imageRequest))
                } else if next.character.visualProfile?.foregroundAssetPath != nil {
                    throw NyaEHError.tagVisualProfileRepositoryUnavailable
                } else {
                    prepared = .success(nil)
                }
            } catch {
                prepared = .failure(error)
            }
            guard !Task.isCancelled, selection.pending == request,
                  let latest = catalog.characterDetail(tagID: request.characterID),
                  latest.sections.contains(where: { $0.work?.id == request.workID }),
                  catalog.characterDetailTranslationStates[request.characterID] == isTagTranslationEnabled else { return nil }
            if imageRequest == artworkRequest(for: latest.character) {
                return PreparedCharacter(detail: latest, artwork: try prepared.get(), imageRequest: imageRequest)
            }
            next = latest
        }
        return nil
    }
}

/// Keep the outgoing image and its mesh available until the compositor completes the fade.
struct CharacterArtHandoff {
    let id = UUID()
    let characterID: Tag.DatabaseID
    let previous: TagDisplaySummary
    let outgoing: CharacterTopicArtwork?
    let incoming: CharacterTopicArtwork?
}

struct CharacterDetailTransitionShell: View {
    let detail: CharacterDetail?
    let browsing: CharacterTopicBrowsingState
    let fallbackTitle: String
    let localizer: AppLocalizer

    var body: some View {
        CharacterTopicPanels(detail: detail, browsing: browsing, titleDisplayMode: .originalTitle, localizer: localizer,
                             fallbackTitle: fallbackTitle, placeholder: true)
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
