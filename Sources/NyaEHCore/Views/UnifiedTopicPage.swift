import SwiftUI

enum UnifiedTopicEntry: Hashable {
    case work(Tag.DatabaseID)
    case character(Tag.DatabaseID)
    case creator(WorkCreatorKind, Tag.DatabaseID)
}

/// One visit lives as long as its navigation entry, including while a book covers the page.
@MainActor @Observable final class UnifiedTopicVisit {
    let entry: UnifiedTopicEntry
    var preferredWorkID: Tag.DatabaseID?
    var layout = SearchResultLayout.card
    var location: UnifiedTopicLocation?
    var creatorDetail: CreatorTopicDetail?
    var coverArtwork: TopicHeroCoverArtwork?
    var assetPalette: LoadedAssetPalette?

    func assetRequest(for work: WorkDetail?) -> ArtworkAssetRequest? {
        guard let tag = work?.work else { return nil }
        let failed = failedWorkBackground != nil && failedWorkBackground == tag.backgroundIdentity
        return ArtworkAssetRequest(tag.visualProfile, failedBackground: failed)
    }
    var failedWorkBackground: String?
    var savedFilters: [UnifiedTopicSubpage: CreatorTopicFilter] = [:]
    var leadingCounterpartID: Tag.DatabaseID?
    var retainedWork: WorkDetail?
    var retainedCharacter: CharacterDetail?
    var artwork: CharacterTopicArtwork?
    var preparedArt: WorkTopicAvatarRequest?
    var selectedByWork: [Tag.DatabaseID: Tag.DatabaseID] = [:]
    private var creatorsByWork: [Tag.DatabaseID: [WorkCreatorKind: WorkCreatorSection.ID]] = [:]
    var pageByLocation: [UnifiedTopicLocation: Int] = [:]
    var pageSize = PageSizeOption.defaultValue
    var expansion: CGFloat = 0
    let reading = UnifiedTopicReadingMemory()

    init(entry: UnifiedTopicEntry) { self.entry = entry }

    func portraitTag(character: CharacterDetail?) -> TagDisplaySummary? {
        if let character { return character.character }
        guard case let .profile(_, filter) = location, filter.page == .character else { return nil }
        return creatorDetail?.section(for: filter)?.tag
    }

    func creatorSelection(in work: WorkDetail, kind: WorkCreatorKind) -> WorkCreatorSection.ID? {
        let sections = work.creatorSections(for: kind)
        let previous = creatorsByWork[work.work.id]?[kind]
        let choice = sections.first { $0.id == previous } ?? sections.first
        return choice?.id
    }

    func selectCreator(in work: WorkDetail, kind: WorkCreatorKind, selection: WorkCreatorSection.ID?) {
        creatorsByWork[work.work.id, default: [:]][kind] = selection
        location = .creator(work.work.id, kind, selection)
    }

    func displayTitle(in catalog: CatalogStore) -> String? {
        switch location {
        case .overview(let id), .creator(let id, _, _): return (catalog.workDetail(tagID: id) ?? retainedWork)?.work.displayText
        case .character(let id, _): return (catalog.characterDetail(tagID: id) ?? retainedCharacter)?.character.displayText
        case .profile: return creatorDetail?.subject.displayText
        case nil: return nil
        }
    }
}

enum UnifiedWorkScope: Hashable {
    case choose, unmatched, work(Tag.DatabaseID)

    var workID: Tag.DatabaseID? {
        if case let .work(id) = self { return id }
        return nil
    }

    static func initial(for sections: [CharacterWorkBookSection], preferred: Tag.DatabaseID? = nil) -> Self {
        let works = sections.compactMap(\.work)
        if let preferred, works.contains(where: { $0.id == preferred }) { return .work(preferred) }
        if works.count == 1 { return .work(works[0].id) }
        return works.isEmpty ? .unmatched : .choose
    }
}

enum UnifiedTopicLocation: Hashable {
    case overview(Tag.DatabaseID)
    case profile(Tag.DatabaseID, CreatorTopicFilter)
    case character(Tag.DatabaseID, UnifiedWorkScope)
    case creator(Tag.DatabaseID, WorkCreatorKind, WorkCreatorSection.ID?)

    var subpage: UnifiedTopicSubpage {
        switch self {
        case .profile(_, let filter): filter.page
        case .overview: .overview
        case .character: .character
        case .creator(_, .artist, _): .artist
        case .creator(_, .group, _): .group
        }
    }

    var scope: UnifiedWorkScope {
        switch self {
        case .overview(let id), .creator(let id, _, _): .work(id)
        case .character(_, let scope): scope
        case .profile: .unmatched
        }
    }

    func slots(work: WorkDetail?, character: CharacterDetail?, creator: CreatorTopicDetail? = nil) -> [WorkTopicBookSlot]? {
        switch self {
        case .profile(_, let filter): return creator?.slots(for: filter)
        case .overview: return work?.overviewSlots
        case .creator(_, let kind, let selection):
            return work.map { $0.creatorSections(for: kind).first { $0.id == selection }?.slots ?? [] }
        case .character(_, .choose): return []
        case .character(_, let scope):
            return character.map { detail in
                detail.sections.first { $0.work?.id == scope.workID }?.slots ?? []
            }
        }
    }

    var characterID: Tag.DatabaseID? {
        if case let .character(id, _) = self { return id }
        return nil
    }
}

private struct UnifiedTopicRequest: Equatable {
    let id = UUID()
    let entry: UnifiedTopicEntry
    let scope: UnifiedWorkScope?
}

struct UnifiedTopicPage: View {
    @Bindable var visit: UnifiedTopicVisit
    let store: TagDiscoveryStore
    let translatesTags: Bool
    let titleMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let isActive: Bool
    var onBack: (() -> Void)?
    let onBook: (LibraryBook) -> Void
    let onSearch: (TagDisplaySummary) -> Void
    let onDestination: (TagDisplaySummary) -> Void

    @Environment(\.displayScale) private var scale
    @Environment(\.coverPrivacyRule) private var coverPrivacy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pending: UnifiedTopicRequest?
    @State private var failure: UnifiedTopicRequest?
    @State private var creatorRetry = 0
    @State private var creatorUnavailable = false
    @State private var footerHeight: CGFloat = 78
    @State private var resultsOpacity = 1.0
    @State private var toggleID = 0
    @State private var workListOpen = false
    @Environment(\.relationNavigation) private var relations
    @State private var sheet: WorkSheet?

    private enum WorkSheet: String, Identifiable {
        case unclassified
        var id: Self { self }
    }

    private var work: WorkDetail? {
        guard let id = visit.location?.scope.workID else { return nil }
        return store.catalog.workDetail(tagID: id) ?? visit.retainedWork
    }

    private var character: CharacterDetail? {
        guard let id = visit.location?.characterID else { return nil }
        return store.catalog.characterDetail(tagID: id) ?? visit.retainedCharacter
    }

    private var displayedArtworkRequest: WorkTopicAvatarRequest? {
        visit.portraitTag(character: character).flatMap(artworkRequest)
    }

    private struct CreatorRead: Equatable {
        let kind: WorkCreatorKind
        let id: Tag.DatabaseID
        let revision: Int
        let tagRevision: Int
        let translates: Bool
        let retry: Int
    }

    private var creatorRead: CreatorRead? {
        guard isActive, case let .creator(kind, id) = visit.entry else { return nil }
        return CreatorRead(kind: kind, id: id, revision: store.creatorTopicRevision,
                           tagRevision: store.tagSummaryRevision, translates: translatesTags, retry: creatorRetry)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let onBack {
                HStack {
                    Button(action: onBack) { Label(localizer.string(.developmentTools), systemImage: "chevron.left") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("unified.back")
                    Spacer()
                }
                .padding(.horizontal, 20).frame(height: 34)
            }
            if let failure, visit.location != nil { retry(failure) }
            if let location = visit.location {
                topic(location)
                    .overlay(alignment: .bottom) {
                        if location.scope != .choose {
                            footer(location)
                        }
                    }
                    .environment(\.characterTopicRouteIsActive, isActive && !workListOpen)
                    .accessibilityHidden(workListOpen)
                    .allowsHitTesting(!workListOpen)
                    .overlayPreferenceValue(CreatorWorkAnchor.self) { anchor in
                        if workListOpen, isActive, let anchor, case let .profile(_, filter) = location,
                           filter.page == .work, let selected = filter.selection, let detail = visit.creatorDetail,
                           detail.works.count > 1 {
                            GeometryReader { proxy in
                                CreatorWorkList(sections: detail.works, selected: selected,
                                                anchor: proxy[anchor], viewport: proxy.size,
                                                localizer: localizer, assetURL: store.catalog.tagVisualAssetURL(relativePath:),
                                                onChoose: { choice in
                                                    workListOpen = false
                                                    if choice != selected { selectProfileChoice(choice) }
                                                }, onClose: { workListOpen = false })
                            }
                            .ignoresSafeArea(.container, edges: .top)
                        }
                    }
            } else if creatorUnavailable {
                ContentUnavailableView {
                    Label(localizer.string(.creatorUnavailable), systemImage: "exclamationmark.triangle")
                } actions: {
                    Button(localizer.string(.characterTopicRetry)) { creatorRetry += 1 }
                }
            } else if let failure {
                ContentUnavailableView {
                    Label(localizer.string(.workDetailUnavailable), systemImage: "exclamationmark.triangle")
                } actions: { retry(failure) }
            } else {
                UnifiedTopicTransitionShell(visit: visit, catalog: store.catalog, localizer: localizer)
            }
        }
        .onChange(of: visit.location) { workListOpen = false }
        .onChange(of: visit.creatorDetail?.works.count) { _, count in
            if (count ?? 0) < 2 { workListOpen = false }
        }
        .onDisappear { workListOpen = false }
        .task(id: isActive) {
            guard isActive else { pending = nil; workListOpen = false; return }
            if case .creator = visit.entry { return }
            if visit.location == nil, pending == nil { request(visit.entry) }
            else { refreshCaches(); resolveCurrentScope(); reconcileCreatorSelection() }
        }
        .task(id: creatorRead) {
            if let read = creatorRead { await loadCreator(read) }
        }
        .task(id: pending) {
            if let next = pending { await prepare(next) }
        }
        .task(id: visit.location) {
            guard resultsOpacity < 1 else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.12 : 0.22)) { resultsOpacity = 1 }
        }
        .onChange(of: store.catalog.workDetailRevision) { _, _ in refreshCaches() }
        .onChange(of: store.catalog.characterDetailRevision) { _, _ in refreshCaches() }
        .onChange(of: translatesTags) { _, _ in refreshCaches() }
        .onChange(of: resolvedCreatorLocation, initial: true) { _, _ in reconcileCreatorSelection() }
        .onChange(of: character?.sections.map(\.id)) { _, _ in resolveCurrentScope() }
        .task(id: displayedArtworkRequest) {
            let target = displayedArtworkRequest
            guard target != visit.preparedArt else { return }
            let loaded = if let target { try? await WorkTopicAvatarCache.characterArtwork(for: target) } else { nil as CharacterTopicArtwork? }
            guard !Task.isCancelled, target == displayedArtworkRequest else { return }
            visit.preparedArt = target
            visit.artwork = loaded
        }
        .sheet(item: $sheet) { choice in
            if let work {
                switch choice {
                case .unclassified:
                    unclassified(work)
                }
            }
        }
    }

    private func topic(_ location: UnifiedTopicLocation) -> some View {
        let coverSource = visit.coverRequest(for: location, work: work, privacy: coverPrivacy.mode)
        let covers = visit.coverArtwork(for: coverSource)
        let portrait = visit.preparedArt == displayedArtworkRequest ? visit.artwork : nil
        return GeometryReader { viewport in
            let geometry = UnifiedTopicViewport(size: viewport.size)
            UnifiedTopicScrollPane(location: location, compact: geometry.compact, expanded: geometry.expanded,
                                   margin: geometry.margin, expansion: $visit.expansion, toggleID: toggleID,
                                   layout: visit.layout, page: visit.pageByLocation[location] ?? 1,
                                   pageSize: visit.pageSize, reading: visit.reading, isActive: isActive,
                                   canSettle: pending == nil && sheet == nil && !workListOpen) {
                results(location).opacity(resultsOpacity)
            } hero: {
                UnifiedTopicHero(work: work, character: character, artwork: portrait,
                                 entry: visit.entry, location: location, expansion: visit.expansion, expandedHeight: geometry.expanded,
                                 localizer: localizer, assetURL: store.catalog.tagVisualAssetURL(relativePath:),
                                 onPage: selectPage, onPeer: { request(.character($0.id), scope: location.scope) },
                                 onCreator: { work, kind, selection in
                                     visit.selectCreator(in: work, kind: kind, selection: selection)
                                 },
                                 onToggleExpansion: { toggleID += 1 }, onUnclassified: { sheet = .unclassified },
                                 onManage: { if let work { relations?.open(work.work, nil, nil) } }, onSearch: onSearch, onImport: { kind, data, target in
                                     store.catalog.importDroppedTagImage(kind: kind, imageData: data, tag: target)
                                 }, onDropError: { store.catalog.loadError = $0 }, choosingWork: location.scope == .choose,
                                 creatorDetail: visit.creatorDetail, covers: covers?.covers ?? [],
                                 onWorkBackground: { visit.failedWorkBackground = $0 },
                                 workListOpen: workListOpen, onOpenWorkList: { workListOpen = true },
                                 onProfileChoice: selectProfileChoice,
                                 onDestination: onDestination)
                    .padding(.horizontal, geometry.margin)
                    .frame(height: geometry.heroHeight(at: visit.expansion))
            }
        }
        .background {
            TopicBackground(page: location.subpage, profile: work?.work.visualProfile ?? visit.creatorDetail?.subject.visualProfile,
                            portrait: portrait?.palette, covers: covers?.palette,
                            characterProfile: visit.portraitTag(character: character)?.visualProfile,
                            workPalette: visit.assetPalette?.value(for: visit.assetRequest(for: work)))
        }
        .task(id: isActive ? visit.assetRequest(for: work) : nil) {
            guard isActive, let request = visit.assetRequest(for: work), request != visit.assetPalette?.request else { return }
            let palette = await request.load(service: store.catalog.resourceService)
            guard !Task.isCancelled, request == visit.assetRequest(for: work) else { return }
            visit.assetPalette = LoadedAssetPalette(request: request, palette: palette)
        }
        .task(id: isActive ? coverSource : nil) {
            guard isActive else { return }
            guard let coverSource else { visit.coverArtwork = nil; return }
            guard visit.coverArtwork(for: coverSource) == nil else { return }
            let loaded = await coverSource.load()
            guard !Task.isCancelled, let current = visit.location,
                  coverSource == visit.coverRequest(for: current, work: work, privacy: coverPrivacy.mode) else { return }
            visit.coverArtwork = loaded
        }
    }

    @ViewBuilder private func results(_ location: UnifiedTopicLocation) -> some View {
        let isCharacter = location.characterID != nil
        if let subject = visit.creatorDetail?.subject ?? (isCharacter ? character?.character : work?.work) {
            RelationTopicLinks(subject: subject, extra: isCharacter ? character?.additionalWorks ?? [] : work?.additionalCharacters ?? [],
                               localizer: localizer, open: onDestination,
                               showsManage: location.subpage != .overview || work == nil)
        }
        if isCharacter, case .character = visit.entry, let character, character.sections.count > 1 {
            workChoices(character, selection: location.scope)
        }
        if location.scope != .choose {
            if let detail = visit.creatorDetail, detail.showsCounterpartRow(at: location) {
                CreatorCounterpartRow(peers: detail.counterparts, kind: detail.counterpartKind,
                                      localizer: localizer, onDestination: onDestination, onSearch: onSearch,
                                      leadingID: $visit.leadingCounterpartID)
            }
            UnifiedTopicResults(slots: slots(for: location), layout: visit.layout, page: visit.pageByLocation[location] ?? 1,
                                pageSize: visit.pageSize, catalog: store.catalog, titleDisplayMode: titleMode,
                                isTagTranslationEnabled: translatesTags, localizer: localizer, onSelectBook: onBook)
                .padding(.bottom, footerHeight + 8)
        }
    }

    private func slots(for location: UnifiedTopicLocation) -> [WorkTopicBookSlot] {
        location.slots(work: work, character: character, creator: visit.creatorDetail) ?? []
    }

    private func footer(_ location: UnifiedTopicLocation) -> some View {
        let count = slots(for: location).count
        let description: String
        switch location {
        case .overview, .creator, .profile: description = localizer.unifiedTotalBookCount(count)
        case .character(_, .unmatched): description = localizer.unifiedUnmatchedBookCount(count)
        case .character: description = localizer.unifiedWorkBookCount(count)
        }
        return UnifiedTopicFooter(page: Binding(get: { visit.pageByLocation[location] ?? 1 },
                                                set: { visit.pageByLocation[location] = $0 }),
                                  pageSize: $visit.pageSize, count: count, countLabel: description, localizer: localizer)
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                footerHeight = $0
            }
    }

    private func workChoices(_ detail: CharacterDetail, selection: UnifiedWorkScope) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localizer.string(.unifiedTopicWorkPicker))
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .accessibilityIdentifier("unified.scope")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(detail.sections) { section in
                        let scope = section.work.map { UnifiedWorkScope.work($0.id) } ?? .unmatched
                        let title = section.work?.displayText ?? localizer.string(.characterDetailUntaggedWork)
                        Button { request(.character(detail.character.id), scope: scope) } label: {
                            HStack(spacing: 4) {
                                if selection == scope { Image(systemName: "checkmark") }
                                Text(title).lineLimit(1)
                            }
                        }
                        .buttonStyle(.bordered)
                        .help(title)
                        .accessibilityLabel(title)
                        .accessibilityAddTraits(scope == selection ? .isSelected : [])
                        .accessibilityIdentifier(section.work.map { "unified.scope.work.\($0.id)" } ?? "unified.scope.unmatched")
                    }
                }
                .padding(.vertical, 3)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func unclassified(_ work: WorkDetail) -> some View {
        VStack {
            ScrollView {
                WorkTopicUnclassifiedView(books: work.unclassifiedBooks, characters: work.characters,
                                          workID: work.work.id, store: store, titleDisplayMode: titleMode,
                                          isTagTranslationEnabled: translatesTags, localizer: localizer) { book in
                    sheet = nil
                    onBook(book)
                }
            }
            if work.unclassifiedBooks.isEmpty { Text(localizer.string(.noBooks)).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button(localizer.string(.workCharacterDone)) { sheet = nil }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("unified.unclassified.done")
            }
        }
        .padding(20)
        .frame(minWidth: 460, minHeight: 320)
        .workTopicAssignmentFeedback(store: store, workID: work.work.id, localizer: localizer) {
            sheet = nil
            relations?.open(work.work, nil, nil)
        }
    }

    private var resolvedCreatorLocation: UnifiedTopicLocation? {
        guard case let .creator(id, kind, _) = visit.location,
              store.catalog.workDetailTranslationStates[id] == translatesTags,
              let work = store.catalog.workDetail(tagID: id) else { return nil }
        return .creator(work.work.id, kind, visit.creatorSelection(in: work, kind: kind))
    }

    private func reconcileCreatorSelection() {
        guard isActive, let work, let resolved = resolvedCreatorLocation, resolved != visit.location,
              case let .creator(_, kind, selection) = resolved else { return }
        visit.selectCreator(in: work, kind: kind, selection: selection)
    }

    private func loadCreator(_ read: CreatorRead) async {
        do {
            guard let entry = try await store.catalog.creatorTopic(tagID: read.id, translatesTags: read.translates),
                  entry.subject.namespace == read.kind.rawValue else { throw CreatorReadError.missing }
            guard !Task.isCancelled, read == creatorRead else { return }
            visit.applyCreator(entry)
            creatorUnavailable = false
        } catch {
            guard !Task.isCancelled, read == creatorRead else { return }
            visit.creatorDetail = nil
            visit.location = nil
            creatorUnavailable = true
        }
    }

    private enum CreatorReadError: Error { case missing }

    private func selectProfileChoice(_ choice: WorkCreatorSection.ID) {
        guard let detail = visit.creatorDetail, case let .profile(_, filter) = visit.location else { return }
        visit.selectFilter(CreatorTopicFilter(page: filter.page, selection: choice), in: detail)
    }

    private func selectPage(_ subpage: UnifiedTopicSubpage) {
        if let creator = visit.creatorDetail {
            visit.selectProfilePage(subpage, in: creator)
            return
        }
        guard let work else { return }
        switch subpage {
        case .work: return
        case .artist, .group:
            let kind: WorkCreatorKind = subpage == .artist ? .artist : .group
            let selection = visit.creatorSelection(in: work, kind: kind)
            pending = nil
            failure = nil
            visit.retainedWork = work
            visit.retainedCharacter = nil
            visit.artwork = nil
            visit.preparedArt = nil
            visit.selectCreator(in: work, kind: kind, selection: selection)
        case .character:
            let remembered = visit.selectedByWork[work.work.id].flatMap { work.section(for: $0)?.character }
            if let next = remembered ?? work.characters.first { request(.character(next.id), scope: .work(work.work.id)) }
        case .overview:
            request(.work(work.work.id))
        }
    }

    private func request(_ entry: UnifiedTopicEntry, scope: UnifiedWorkScope? = nil) {
        failure = nil
        pending = UnifiedTopicRequest(entry: entry, scope: scope)
    }

    private func retry(_ previous: UnifiedTopicRequest) -> some View {
        Button(localizer.string(.characterTopicRetry)) { request(previous.entry, scope: previous.scope) }
    }

    private func artworkRequest(_ tag: TagDisplaySummary) -> WorkTopicAvatarRequest? {
        guard let profile = tag.visualProfile, let path = profile.foregroundAssetPath,
              let url = store.catalog.tagVisualAssetURL(relativePath: path) else { return nil }
        return .init(url: url, revision: profile.updatedAt, pixels: Int(ceil(640 * scale)))
    }

    private func prepare(_ next: UnifiedTopicRequest) async {
        let catalog = store.catalog
        let language = translatesTags
        var nextCharacter: CharacterDetail?
        var nextArt: CharacterTopicArtwork?
        var artKey: WorkTopicAvatarRequest?
        let nextLocation: UnifiedTopicLocation
        switch next.entry {
        case .creator: return
        case .work(let id):
            nextLocation = .overview(id)
        case .character(let id):
            guard let detail = await catalog.characterDetailForSwitch(tagID: id, translatesTags: language)
            else { fail(next); return }
            let scope = next.scope ?? .initial(for: detail.sections, preferred: visit.preferredWorkID)
            if let id = scope.workID, !detail.sections.contains(where: { $0.work?.id == id }) { fail(next); return }
            nextCharacter = detail
            nextLocation = .character(id, scope)
            artKey = artworkRequest(detail.character)
            if let artKey { nextArt = try? await WorkTopicAvatarCache.characterArtwork(for: artKey) }
        }
        var nextWork: WorkDetail?
        if let id = nextLocation.scope.workID {
            guard let fetched = await catalog.workDetailForSwitch(tagID: id, translatesTags: language)
            else { fail(next); return }
            nextWork = fetched
        }
        guard !Task.isCancelled, isActive, pending == next else { return }
        if let nextCharacter, let id = nextWork?.work.id { visit.selectedByWork[id] = nextCharacter.character.id }
        // The carousel of roles and the glass animate their own properties. Animating
        // the vertical ScrollView here also animates its content size during restoration.
        if let location = visit.location, location != nextLocation { resultsOpacity = 0.55 }
        visit.retainedWork = nextWork
        visit.retainedCharacter = nextCharacter
        visit.preparedArt = artKey
        visit.artwork = nextArt
        visit.location = nextLocation
        pending = nil
    }

    private func fail(_ next: UnifiedTopicRequest) {
        guard !Task.isCancelled, pending == next else { return }
        failure = next
        pending = nil
    }

    private func resolveCurrentScope() {
        guard isActive, pending == nil, let character, let location = visit.location,
              let workID = location.scope.workID,
              !character.sections.contains(where: { $0.work?.id == workID }) else { return }
        request(.character(character.character.id))
    }

    private func refreshCaches() {
        guard isActive else { return }
        let catalog = store.catalog
        if let id = visit.location?.scope.workID, catalog.workDetailTranslationStates[id] != translatesTags,
           catalog.workDetailError(tagID: id) == nil {
            catalog.reloadWorkDetail(tagID: id, isTagTranslationEnabled: translatesTags)
        }
        if let id = visit.location?.characterID, catalog.characterDetailTranslationStates[id] != translatesTags,
           catalog.characterDetailError(tagID: id) == nil {
            catalog.reloadCharacterDetail(tagID: id, isTagTranslationEnabled: translatesTags)
        }
    }
}
