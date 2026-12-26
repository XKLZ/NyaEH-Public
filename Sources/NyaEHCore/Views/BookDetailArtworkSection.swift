import SwiftUI

struct BookDetailArtworkActions {
    let localizer: AppLocalizer
    let select: (TagDisplaySummary, Tag.DatabaseID?) -> Void
    let search: (TagDisplaySummary) -> Void
    let follow: (TagDisplaySummary) -> Void
    let showIntro: (TagDisplaySummary) -> Void
    let hideIntro: (TagDisplaySummary) -> Void
    let copy: (String) -> Void
}

struct BookDetailArtworkSection: View {
    let snapshot: BookDetailArtworkSnapshot
    let catalog: CatalogStore
    let visit: BookDetailVisit
    let actions: BookDetailArtworkActions

    @Environment(\.bookDetailManagement) private var management
    @State private var width: CGFloat = 0
    private var height: CGFloat { min(240, max(160, width * 0.22)) }
    private var localizer: AppLocalizer { actions.localizer }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(localizer.string(snapshot.works.isEmpty ? .tagNamespaceCharacter : .worksAndCharacters),
                  systemImage: "person.2")
                .font(.headline)
            ForEach(snapshot.works) { work in
                workPanel(work)
            }
            if !snapshot.unmatched.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if !snapshot.works.isEmpty {
                        HStack {
                            Text(localizer.string(.detailUnmatchedCharacters)).font(.subheadline.bold())
                            Spacer()
                            if management != nil {
                                Menu(localizer.string(.relManage)) {
                                    ForEach(snapshot.unmatched) { character in
                                        Button(character.tag.displayText) {
                                            management?.open(snapshot.bookID, .relationship(character.id))
                                        }
                                        .disabled(character.id <= 0)
                                    }
                                }
                                .fixedSize()
                            }
                        }
                    }
                    characters(snapshot.unmatched, workID: nil,
                               illustrated: snapshot.unmatched.contains { $0.tag.visualProfile?.foregroundAssetPath != nil })
                }
                .padding(14)
                .background(.secondary.opacity(0.07), in: .rect(cornerRadius: 14))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func workPanel(_ work: BookDetailArtworkSnapshot.Work) -> some View {
        let stacked = width < 570 || !work.hasArtwork
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        let logoHeight = work.hasArtwork ? height * (stacked ? 0.65 : 0.88) : nil
        return layout {
            ArtworkSubject(tag: work.tag, workID: nil, claim: nil, height: logoHeight, bookID: snapshot.bookID,
                           catalog: catalog, actions: actions)
                .frame(width: stacked || work.characters.isEmpty ? nil : width * 0.30)
                .frame(maxWidth: stacked || work.characters.isEmpty ? .infinity : nil,
                       alignment: work.hasArtwork ? .center : .leading)
            if !work.characters.isEmpty {
                characters(work.characters, workID: work.id, illustrated: work.hasArtwork)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ArtworkWorkBackdrop(work: work.tag, catalog: catalog) }
        .clipShape(.rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false) }
    }

    @ViewBuilder private func characters(_ characters: [BookDetailArtworkSnapshot.Character],
                                         workID: Tag.DatabaseID?, illustrated: Bool) -> some View {
        if illustrated {
            ArtworkCharacterRail(characters: characters, height: height, memory: visit.characters(for: workID),
                                 workID: workID, bookID: snapshot.bookID, catalog: catalog, actions: actions)
        } else {
            BookDetailTagFlowLayout(spacing: 9, lineSpacing: 8) {
                ForEach(characters) { character in
                    ArtworkSubject(tag: character.tag, workID: workID, claim: character.claim, height: nil,
                                   bookID: snapshot.bookID, catalog: catalog, actions: actions)
                        .padding(.vertical, 6).padding(.horizontal, 10)
                        .background(.background.opacity(0.65), in: Capsule())
                }
            }
        }
    }
}

private struct ArtworkCharacterRail: View {
    let characters: [BookDetailArtworkSnapshot.Character]
    let height: CGFloat
    let memory: BookDetailRailMemory
    let workID: Tag.DatabaseID?
    let bookID: LibraryBook.ID
    let catalog: CatalogStore
    let actions: BookDetailArtworkActions
    @State private var position = ScrollPosition(edge: .leading)

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(characters) { character in
                    ArtworkSubject(tag: character.tag, workID: workID, claim: character.claim, height: height,
                                   bookID: bookID, catalog: catalog, actions: actions)
                        .frame(width: max(128, height * 0.7))
                }
            }
            .padding(.bottom, 6)
        }
        .frame(height: height + 58)
        .bookDetailRail(memory, position: $position, group: workID)
    }
}

private struct ArtworkSubject: View {
    let tag: TagDisplaySummary
    let workID: Tag.DatabaseID?
    let claim: WorkCharacterClaim?
    let height: CGFloat?
    let bookID: LibraryBook.ID
    let catalog: CatalogStore
    let actions: BookDetailArtworkActions
    @Environment(\.bookDetailManagement) private var management
    @State private var hovering = false

    private var isCharacter: Bool { tag.namespace == "character" }
    private var localizer: AppLocalizer { actions.localizer }
    private var identifier: String { "detail.artwork.\(isCharacter ? "character" : "work").\(tag.id)" }
    private var hint: String {
        let evidence = claim.map { WorkCharacterClaimBadge.description(for: $0, localizer: localizer) }
        return [tag.displayText, tag.rawValue, evidence].compactMap { $0 }.joined(separator: "\n")
    }

    var body: some View {
        ZStack(alignment: height == nil ? .trailing : .topTrailing) {
            Button { actions.select(tag, workID) } label: {
                VStack(spacing: 8) {
                    if let height {
                        TagSummaryForegroundImageView(
                            url: tag.visualProfile?.foregroundAssetPath.flatMap(catalog.tagVisualAssetURL(relativePath:)),
                            profile: tag.visualProfile, layout: isCharacter ? .characterPortrait : .landscape,
                            detailFallback: true
                        )
                        .id(tag.foregroundIdentity)
                        .frame(height: height)
                        .padding(.horizontal, isCharacter ? 0 : 24)
                    }
                    HStack(spacing: 4) {
                        if claim?.source == .automatic {
                            Image(systemName: "sparkles").foregroundStyle(.secondary)
                        }
                        Text(tag.displayText).font(isCharacter ? .callout.weight(.medium) : .headline)
                            .lineLimit(2).multilineTextAlignment(.center)
                            .underline(hovering)
                    }
                }
                .padding(.trailing, height == nil ? 28 : 0)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .workCharacterClaimHint(claim, localizer: localizer)
            .help(hint)
            if tag.id > 0 {
                Button { actions.follow(tag) } label: {
                    Image(systemName: tag.isFollowed ? "heart.fill" : "heart")
                        .foregroundStyle(tag.isFollowed ? Color.red : .secondary)
                        .frame(width: 24, height: 24)
                        .background(.background.opacity(height == nil ? 0 : 0.85), in: Circle())
                }
                .buttonStyle(.plain)
                .help(localizer.string(tag.isFollowed ? .tagUnfollow : .tagFollow))
                .accessibilityLabel(localizer.string(tag.isFollowed ? .tagUnfollow : .tagFollow))
                .accessibilityIdentifier(identifier + ".follow")
            }
        }
        .contextMenu {
            Button(localizer.string(.search), systemImage: "magnifyingglass") { actions.search(tag) }
            Button(localizer.string(.detailCopyName), systemImage: "doc.on.doc") { actions.copy(tag.displayText) }
            Button(localizer.string(.detailCopyTag), systemImage: "number") { actions.copy(tag.rawValue) }
            if let management, tag.id > 0, TagOpenDestinationResolver.destination(for: tag) != .search {
                Divider()
                Button(localizer.string(.detailManageArtwork), systemImage: "photo") {
                    management.open(bookID, .resource(tag.id))
                }
                Button(localizer.string(.relManage), systemImage: "link") {
                    management.open(bookID, .relationship(tag.id, peer: workID))
                }
            }
        }
        .background {
            if tag.effectiveIntro != nil {
                GeometryReader { proxy in
                    Color.clear.preference(key: BookDetailTagPillFramePreferenceKey.self,
                                           value: [tag.id: proxy.frame(in: .named(BookDetailTagCoordinateSpace.name))])
                }
            }
        }
        .onHover { inside in
            hovering = inside
            if !inside { actions.hideIntro(tag) }
        }
        .task(id: hovering) {
            guard hovering, tag.effectiveIntro != nil else { return }
            try? await Task.sleep(for: .milliseconds(TagHoverExplanationDelay.defaultMilliseconds))
            if !Task.isCancelled { actions.showIntro(tag) }
        }
        .onDisappear { actions.hideIntro(tag) }
    }
}

private struct ArtworkWorkBackdrop: View {
    let work: TagDisplaySummary
    let catalog: CatalogStore
    @Environment(\.artworkStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var loaded: LoadedAssetPalette?
    @State private var failedBackground: String?

    private var request: ArtworkAssetRequest? {
        ArtworkAssetRequest(work.visualProfile, failedBackground: failedBackground != nil && failedBackground == work.backgroundIdentity)
    }

    var body: some View {
        ZStack {
            Color(nsColor: .controlBackgroundColor)
            if let theme = localTheme {
                ArtworkBackdrop(theme: theme, usage: .topic)
                    .opacity(contrast == .increased ? 0.3 : 0.65)
            }
            if work.backgroundIdentity != nil && !reduceTransparency {
                WorkHeroBackground(work: work, assetURL: catalog.tagVisualAssetURL(relativePath:),
                                   onFailureChange: { failedBackground = $0 })
                    .id(work.backgroundIdentity)
                    .opacity(contrast == .increased ? 0.06 : 0.16)
            }
        }
        .task(id: request) {
            guard let request, request != loaded?.request else { return }
            let palette = await request.load(service: catalog.resourceService)
            guard !Task.isCancelled else { return }
            loaded = LoadedAssetPalette(request: request, palette: palette)
        }
    }

    private var localTheme: ArtworkTheme? {
        let manual = work.visualProfile?.backgroundColorSource == .manual
        let background = TagVisualAssetService.backgroundMeshPalette(
            palette: loaded?.value(for: request), fallbackHex: manual ? work.visualProfile?.backgroundColorHex : nil,
            manual: manual
        )
        guard let palette = background.raw else { return nil }
        return ArtworkThemeResolver.theme(palette, style: style, scheme: scheme, usage: .topic, manual: manual)
    }
}
