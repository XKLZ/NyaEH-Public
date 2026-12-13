// 本文件实现作品详情页，呈现作品介绍、角色选择和当前角色的书架。

import AppKit
import SwiftUI

struct WorkDetailView: View {
    @Bindable var store: TagDiscoveryStore
    let tagID: Tag.DatabaseID
    let isTagTranslationEnabled: Bool
    let titleDisplayMode: BookTitleDisplayMode
    let browsing: WorkTopicBrowsingState
    let usesExternalTransitionShell: Bool
    let localizer: AppLocalizer
    let onSelectBook: (LibraryBook) -> Void
    let onSelectCharacter: (TagDisplaySummary) -> Void
    let onSearchWork: (TagDisplaySummary) -> Void
    @State private var hasRequestedDetailLoad = false
    @State private var isManagingClaims = false
    @State var motion = WorkTopicMotionCoordinator()
    @Environment(\.displayScale) private var displayScale
    @Environment(\.bookCardFields) private var cardFields
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var detail: WorkDetail? {
        store.catalog.workDetail(tagID: tagID)
    }

    private var renderPhase: WorkDetailRenderPhase {
        WorkDetailRenderPhase.resolve(
            hasDetail: detail != nil,
            isLoading: store.catalog.isLoadingWorkDetail(tagID: tagID),
            hasRequestedLoad: hasRequestedDetailLoad,
            hasError: store.catalog.workDetailError(tagID: tagID) != nil
        )
    }

    var body: some View {
        ZStack {
            switch renderPhase {
            case .loadingShell:
                WorkDetailTransitionShell(detail: nil, browsing: browsing, fallbackTitle: localizer.string(.detailWorks), localizer: localizer)
                    .transition(renderPhaseTransition)
                    .onAppear {
                        NavigationPerformanceTracer.workDetailShellDidAppear(tagID: tagID)
                    }
            case .error:
                let error = store.catalog.workDetailError(tagID: tagID) ?? localizer.string(.workDetailUnavailableDescription)
                ContentUnavailableView(
                    localizer.string(.workDetailUnavailable),
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(renderPhaseTransition)
            case .content:
                if let detail {
                    detailContent(detail)
                        .transition(renderPhaseTransition)
                }
            case .unavailable:
                ContentUnavailableView(
                    localizer.string(.workDetailUnavailable),
                    systemImage: "rectangle.stack",
                    description: Text(localizer.string(.workDetailUnavailableDescription))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(renderPhaseTransition)
            }
        }
        .animation(renderPhaseAnimation, value: renderPhase)
        .navigationTitle(detail?.work.displayText ?? localizer.string(.detailWorks))
        .task(id: "\(tagID)-\(isTagTranslationEnabled)-\(store.catalog.workDetailRevision)") {
            // WorkDetail 数据由 Store 缓存并按标签翻译开关区分；视图只声明需要，不直接拼 repository 查询。
            hasRequestedDetailLoad = true
            store.catalog.reloadWorkDetail(
                tagID: tagID,
                isTagTranslationEnabled: isTagTranslationEnabled
            )
        }
        .onDisappear {
            motion.clear()
            NavigationPerformanceTracer.workDetailDidDisappear(tagID: tagID)
        }
        .workTopicAssignmentFeedback(store: store, workID: tagID, localizer: localizer, onManage: { isManagingClaims = true })
        .sheet(isPresented: $isManagingClaims) {
            WorkCharacterManagementSheet(
                store: store,
                workID: tagID,
                isTagTranslationEnabled: isTagTranslationEnabled,
                localizer: localizer
            )
        }
    }

    private var renderPhaseTransition: AnyTransition {
        usesExternalTransitionShell ? .identity : .opacity
    }

    private var renderPhaseAnimation: Animation? {
        usesExternalTransitionShell ? nil : .easeInOut(duration: 0.18)
    }

    private func detailContent(_ detail: WorkDetail) -> some View {
        let selection = browsing.resolvedSelection(in: detail)
        let section = selection.flatMap { value -> WorkCharacterBookSection? in
            guard case let .character(id) = value else { return nil }
            return detail.section(for: id)
        }
        let portrait = section.flatMap(portraitRequest)
        return WorkTopicLayout(browsing: browsing) { presentation, expand in
            WorkDetailHero(
                detail: detail, presentation: presentation, browsing: browsing,
                assetURL: store.catalog.tagVisualAssetURL(relativePath:),
                localizer: localizer, onImportTagImage: importDroppedTagImage,
                onDropError: { store.catalog.loadError = $0 },
                onSearchWork: { onSearchWork(detail.work) }, onExpand: expand
            )
        } selector: {
            WorkTopicSelector(
                characters: detail.characters,
                selectedCharacterID: section?.character?.id,
                unclassifiedCount: detail.unclassifiedBooks.count,
                isShowingUnclassified: selection == .unclassified,
                assetURL: store.catalog.tagVisualAssetURL(relativePath:),
                localizer: localizer, position: browsing.selector, motion: motion,
                onSelect: { id in
                    if let next = detail.section(for: id) {
                        show(next, request: portraitRequest(for: next), restore: false)
                    }
                },
                onUnclassified: {
                    motion.clear()
                    browsing.selection = .unclassified
                },
                onManage: { isManagingClaims = true }
            )
        } content: {
            switch selection {
            case .character:
                if let section {
                    WorkCharacterShelf(
                        section: section, shelfSection: motion.shelfID.flatMap(detail.section),
                        shelfPosition: motion.shelfID.map(browsing.shelf),
                        titleDisplayMode: titleDisplayMode, localizer: localizer,
                        onImportTagImage: importDroppedTagImage, onDropError: { store.catalog.loadError = $0 },
                        onSelectCharacter: onSelectCharacter, onSelectBook: onSelectBook,
                        workID: tagID, motion: motion
                    )
                }
            case .unclassified:
                WorkTopicUnclassifiedView(
                    books: detail.unclassifiedBooks, characters: detail.characters, workID: tagID, store: store,
                    titleDisplayMode: titleDisplayMode, isTagTranslationEnabled: isTagTranslationEnabled,
                    localizer: localizer, onSelectBook: onSelectBook
                )
                .modifier(WorkTopicReadableContent())
            case nil:
                ContentUnavailableView(
                    localizer.string(.workDetailNoBooks), systemImage: "books.vertical",
                    description: Text(localizer.string(.workDetailNoBooksDescription))
                )
                .frame(maxWidth: .infinity, minHeight: 260)
                .modifier(WorkTopicReadableContent())
            }
        }
        .workTopicFlightOverlay(motion) { character in
            WorkTopicCharacterNameplate(character: character, bookCount: detail.section(for: character.id)?.bookCount ?? 0,
                                       localizer: localizer, onSelectCharacter: onSelectCharacter)
        }
        .background {
            WorkDetailBackground(work: detail.work,
                                 fallbackHex: TagVisualAssetService.effectiveBackgroundHex(for: detail.work),
                                 paletteLoader: store.catalog.tagVisualBackgroundPalette(relativeBackgroundPath:))
        }
        .onChange(of: PortraitSelection(stored: browsing.selection, resolved: selection, request: portrait), initial: true) { _, current in
            if browsing.returnCharacterID != nil {
                browsing.selection = selection
                browsing.returnCharacterID = nil
            }
            if let section, let character = section.character {
                // A committed click already has its image. In particular, leave a newer
                // queued click alone when SwiftUI observes the earlier route selection.
                if current.stored != nil && current.stored != current.resolved { motion.clear() }
                if motion.active?.character.id != character.id || motion.active?.request != current.request {
                    show(section, request: current.request, restore: current.stored != nil)
                }
            } else {
                motion.clear()
                browsing.selection = current.resolved
            }
        }
        .onAppear { NavigationPerformanceTracer.workDetailContentReady(tagID: tagID, sectionCount: detail.sections.count) }
    }

    private struct PortraitSelection: Equatable {
        let stored: WorkTopicSelection?
        let resolved: WorkTopicSelection?
        let request: WorkTopicAvatarRequest?
    }

    private func portraitRequest(for section: WorkCharacterBookSection) -> WorkTopicAvatarRequest? {
        guard let profile = section.character?.visualProfile, let path = profile.foregroundAssetPath,
              let url = store.catalog.tagVisualAssetURL(relativePath: path) else { return nil }
        let longEdge = max(WorkTopicStageLayout.maximumPortraitWidth, WorkTopicStageLayout.panelHeight(fields: cardFields))
        return WorkTopicAvatarRequest(url: url, revision: profile.updatedAt, pixels: Int(ceil(longEdge * displayScale)))
    }

    private func show(_ section: WorkCharacterBookSection, request: WorkTopicAvatarRequest?, restore: Bool) {
        guard let character = section.character else { return }
        motion.show(character, request: request, restore: restore, reduceMotion: reduceMotion) { [browsing] id in
            browsing.selection = .character(id)
        }
    }

    private func importDroppedTagImage(
        kind: TagVisualDropImportKind,
        imageData: Data,
        tag: TagVisualAssetTarget
    ) {
        store.catalog.importDroppedTagImage(kind: kind, imageData: imageData, tag: tag)
    }
}

enum WorkDetailRenderPhase: Equatable {
    case loadingShell
    case error
    case content
    case unavailable

    static func resolve(
        hasDetail: Bool,
        isLoading: Bool,
        hasRequestedLoad: Bool,
        hasError: Bool
    ) -> WorkDetailRenderPhase {
        if hasDetail {
            return .content
        }
        if hasError {
            return .error
        }
        if isLoading || !hasRequestedLoad {
            return .loadingShell
        }
        return .unavailable
    }
}

private struct WorkTopicSearchLabel: Layout {
    let fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let icon = subviews[0].sizeThatFits(.unspecified)
        let title = subviews[1].sizeThatFits(.unspecified)
        return .init(width: icon.width + (7 + title.width) * fraction, height: max(icon.height, title.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let iconWidth = subviews[0].sizeThatFits(.unspecified).width
        subviews[0].place(at: .init(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: .init(x: bounds.minX + iconWidth + 7 * fraction, y: bounds.midY),
                          anchor: .leading, proposal: .unspecified)
    }
}

extension TagDisplaySummary {
    var assetTarget: TagVisualAssetTarget {
        TagVisualAssetTarget(
            tagID: id,
            namespace: namespace,
            name: name,
            rawValue: rawValue
        )
    }
}

struct WorkDetailSectionRenderBudget: Equatable {
    static let initialUnlockedCount = 3
    static let prefetchDistance = 2

    private(set) var unlockedCount = 0

    struct UnlockResult: Equatable {
        let previousCount: Int
        let unlockedCount: Int

        var didUnlock: Bool {
            unlockedCount > previousCount
        }
    }

    func isUnlocked(index: Int) -> Bool {
        index < unlockedCount
    }

    mutating func reset() {
        unlockedCount = 0
    }

    mutating func unlockInitial(totalCount: Int) -> UnlockResult {
        unlock(upTo: Self.initialUnlockedCount, totalCount: totalCount)
    }

    mutating func unlockThroughVisibleIndex(_ index: Int, totalCount: Int) -> UnlockResult {
        unlock(upTo: index + 1 + Self.prefetchDistance, totalCount: totalCount)
    }

    private mutating func unlock(upTo targetCount: Int, totalCount: Int) -> UnlockResult {
        let previousCount = unlockedCount
        unlockedCount = min(max(unlockedCount, targetCount), max(totalCount, 0))
        return UnlockResult(previousCount: previousCount, unlockedCount: unlockedCount)
    }
}

struct WorkCharacterShelfPlaceholder: View {
    let slots: [WorkTopicBookSlot]?
    let position: WorkTopicScrollMemory?

    var body: some View {
        WorkCharacterShelfFrame {
            let glass = WorkTopicCharacterGlass(expansion: 1)
            glass.overlay { glass.clippedNameplate { WorkTopicNameplatePlaceholder() } }
        } carousel: { stage in
            TopicShelfSkeleton(layout: TopicShelfLayout(count: slots?.count ?? 1, usableWidth: stage.usableShelfWidth),
                               width: stage.width, leading: stage.firstCoverX, trailing: stage.trailingInset,
                               position: position, slots: slots ?? [])
        }
        .accessibilityHidden(true)
    }
}

private struct WorkDetailHero: View {
    let detail: WorkDetail
    let presentation: WorkTopicHeaderMetrics
    let browsing: WorkTopicBrowsingState
    let assetURL: (String) -> URL?
    let localizer: AppLocalizer
    let onImportTagImage: (TagVisualDropImportKind, Data, TagVisualAssetTarget) -> Void
    let onDropError: (String) -> Void
    let onSearchWork: () -> Void
    let onExpand: () -> Void

    @State private var foreground: NSImage?

    var body: some View {
        ZStack {
            WorkHeroBackground(work: detail.work, assetURL: assetURL)
                .opacity(presentation.artworkOpacity)
                .allowsHitTesting(false)
            WorkHeroDropCaptureOverlay(detail: detail, localizer: localizer,
                                       onImportTagImage: onImportTagImage, onDropError: onDropError)
            if presentation.canExpand {
                Button(action: onExpand) {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizer.string(.workTopicExpandIntroduction))
                .onKeyPress(.return) { onExpand(); return .handled }
            }
            WorkTopicHeroControls(presentation: presentation) {
                identity
                WorkTopicHeroCounts(characterCount: detail.characterCount, bookCount: detail.totalBookCount, localizer: localizer)
                    .allowsHitTesting(false)
                Text(introText)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineSpacing(3)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .opacity(presentation.introductionOpacity)
                    .accessibilityHidden(presentation.introductionOpacity == 0)
                    .help(introText)
                    .allowsHitTesting(!presentation.canExpand)
                TopicHeroSearchButton(presentation: presentation, label: localizer.string(.workDetailSearchWork), action: onSearchWork)
            }
        }
        .task(id: detail.work.foregroundIdentity) {
            foreground = nil
            guard let path = detail.work.visualProfile?.foregroundAssetPath, let url = assetURL(path) else { return }
            let image = await TagVisualImageCache.shared.portraitImage(for: url, version: detail.work.visualProfile?.updatedAt ?? 0)
            guard !Task.isCancelled else { return }
            foreground = image
        }
    }

    @ViewBuilder
    private var identity: some View {
        if let foreground {
            Button { browsing.prefersTitle.toggle() } label: {
                GeometryReader { proxy in
                    if browsing.prefersTitle {
                        title
                    } else {
                        Image(nsImage: foreground)
                            .resizable().scaledToFit()
                            .scaleEffect(detail.work.visualProfile?.foregroundScale ?? 1)
                            .offset(x: (detail.work.visualProfile?.foregroundOffsetX ?? 0) * proxy.size.width,
                                    y: (detail.work.visualProfile?.foregroundOffsetY ?? 0) * proxy.size.height)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(detail.work.displayText)
            .help("\(detail.work.displayText) · \(localizer.string(.workTopicSwitchTitle))")
            .accessibilityHint(localizer.string(.workTopicSwitchTitle))
        } else {
            title.onTapGesture { if presentation.canExpand { onExpand() } }
        }
    }

    private var title: some View {
        TopicHeroTitle(title: detail.work.displayText, presentation: presentation)
    }

    private var introText: String {
        let trimmed = detail.work.effectiveIntro?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? localizer.string(.workDetailNoIntro) : trimmed
    }
}

struct TopicHeroSearchButton: View {
    let presentation: WorkTopicHeaderMetrics
    let label: String
    var systemImage = "magnifyingglass"
    var placesIconAfterLabel = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if placesIconAfterLabel {
                    HStack(spacing: 7) {
                        Text(label).lineLimit(1)
                        Image(systemName: systemImage)
                    }
                } else {
                    WorkTopicSearchLabel(fraction: presentation.searchLabelSpace) {
                        Image(systemName: systemImage)
                        Text(label)
                            .fixedSize()
                            .opacity(presentation.searchLabelOpacity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(.capsule)
        }
        .buttonStyle(WorkTopicSearchButtonStyle())
        .onKeyPress(.return) { action(); return .handled }
        .help(label)
        .accessibilityLabel(label)
    }

}

private struct WorkTopicSearchButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let feedback = WorkTopicSearchFeedback(hovered: hovered, focused: focused, pressed: configuration.isPressed)
        // The stationary capsule owns hover and clicks while its visible glass responds to the pointer.
        Color.clear
            .overlay {
                configuration.label
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .glassEffect(.regular, in: .capsule)
                    .overlay {
                        Capsule().strokeBorder(.primary.opacity(feedback.edgeOpacity), lineWidth: 1)
                    }
                    .scaleEffect(feedback.scale(reduceMotion: reduceMotion))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: feedback)
                    .allowsHitTesting(false)
            }
            .contentShape(.capsule)
            .onHover { hovered = $0 }
    }
}

enum WorkTopicSearchFeedback: Equatable {
    case resting, focused, hovered, pressed

    init(hovered: Bool, focused: Bool, pressed: Bool) {
        if pressed { self = .pressed }
        else if hovered { self = .hovered }
        else if focused { self = .focused }
        else { self = .resting }
    }

    var edgeOpacity: Double {
        switch self {
        case .resting: 0.10
        case .focused, .hovered: 0.34
        case .pressed: 0.48
        }
    }

    func scale(reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion else { return 1 }
        switch self {
        case .resting, .focused: return 1
        case .hovered: return 1.035
        case .pressed: return 0.96
        }
    }
}

struct WorkTopicHeroCounts: View {
    private let topicCount: Int
    private let topicLabel: String
    private let icon: String
    let bookCount: Int
    let localizer: AppLocalizer

    init(characterCount: Int, bookCount: Int, localizer: AppLocalizer) {
        topicCount = characterCount
        topicLabel = localizer.workDetailCharacterCount(characterCount)
        icon = "person.2"
        self.bookCount = bookCount
        self.localizer = localizer
    }

    init(workCount: Int, bookCount: Int, localizer: AppLocalizer) {
        topicCount = workCount
        topicLabel = localizer.characterDetailWorkCount(workCount)
        icon = "rectangle.stack"
        self.bookCount = bookCount
        self.localizer = localizer
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                pill(topicLabel, icon: icon, horizontalPadding: 9)
                pill(localizer.workDetailBookCount(bookCount), icon: "books.vertical", horizontalPadding: 9)
            }
            HStack(spacing: 8) {
                pill(topicCount.formatted(), icon: icon, horizontalPadding: 3)
                pill(bookCount.formatted(), icon: "books.vertical", horizontalPadding: 3)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(topicLabel + ", " + localizer.workDetailBookCount(bookCount))
    }

    private func pill(_ text: String, icon: String, horizontalPadding: CGFloat) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 5)
            .overlay { Capsule().strokeBorder(.secondary.opacity(0.65), lineWidth: 1) }
    }
}

extension TagDisplaySummary {
    var foregroundIdentity: String {
        "\(id)-\(visualProfile?.foregroundAssetPath ?? "")-\(visualProfile?.updatedAt ?? 0)"
    }

    var backgroundIdentity: String? {
        guard let profile = visualProfile, let path = profile.backgroundAssetPath, !path.isEmpty else { return nil }
        return "\(id)-\(path)-\(profile.updatedAt)"
    }
}

struct WorkHeroDropCaptureOverlay: View {
    let detail: WorkDetail
    let localizer: AppLocalizer
    let onImportTagImage: (TagVisualDropImportKind, Data, TagVisualAssetTarget) -> Void
    let onDropError: (String) -> Void

    @State private var targetedKind: TagVisualDropImportKind?
    @State private var pendingDrop: WorkHeroPendingVisualDrop?
    @Environment(\.tagVisualDropTargetsEnabled) private var areTagVisualDropTargetsEnabled

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let routing = WorkHeroVisualDropRouting.resolve(size: size)

            ZStack {
                if areTagVisualDropTargetsEnabled {
                    WorkHeroDropCaptureBridge(
                        size: size,
                        routing: routing,
                        targetedKind: $targetedKind,
                        onDrop: handlePasteboardDrop(_:kind:)
                    )
                    .frame(width: size.width, height: size.height)

                    if let targetedKind,
                       let frame = routing.highlightFrame(for: targetedKind),
                       !frame.isEmpty {
                        TagVisualDropHighlight(
                            kind: targetedKind,
                            cornerRadius: WorkDetailSurfaceRole.hero.cornerRadius
                        )
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .allowsHitTesting(false)
                    }
                }
            }
            .onAppear {
                if areTagVisualDropTargetsEnabled {
                    TagVisualDropDiagnostics.log("hero overlay attached width=\(Int(size.width)) height=\(Int(size.height))")
                }
            }
        }
        .animation(.snappy(duration: 0.16), value: targetedKind)
        .confirmationDialog(
            localizer.string(pendingDrop?.kind.replaceConfirmationTitleKey ?? .tagCardReplaceImageConfirmationTitle),
            isPresented: Binding(
                get: { pendingDrop != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingDrop = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button(localizer.string(.tagCardReplaceImage), role: .destructive) {
                if let pendingDrop {
                    onImportTagImage(pendingDrop.kind, pendingDrop.data, detail.work.assetTarget)
                    TagVisualDropDiagnostics.log("hero import confirmed route=\(pendingDrop.kind.diagnosticName)")
                }
                pendingDrop = nil
            }

            Button(localizer.string(.cancel), role: .cancel) {
                pendingDrop = nil
            }
        } message: {
            Text(localizer.string(pendingDrop?.kind.replaceConfirmationMessageKey ?? .tagCardReplaceImageConfirmationMessage))
        }
    }

    private func handlePasteboardDrop(_ pasteboard: NSPasteboard, kind: TagVisualDropImportKind) {
        Task {
            do {
                let imageData = try await TagPasteboardImageLoader.imageData(from: pasteboard)
                await MainActor.run {
                    TagVisualDropDiagnostics.log("hero pasteboard load success route=\(kind.diagnosticName)")
                    importOrConfirm(imageData, kind: kind)
                }
            } catch {
                await MainActor.run {
                    TagVisualDropDiagnostics.log("hero pasteboard load failed route=\(kind.diagnosticName)")
                    onDropError("\(localizer.string(.tagCardDropImageFailed)): \(error.localizedDescription)")
                }
            }
        }
    }

    private func importOrConfirm(_ imageData: Data, kind: TagVisualDropImportKind) {
        if hasExistingAsset(kind: kind) {
            pendingDrop = WorkHeroPendingVisualDrop(kind: kind, data: imageData)
        } else {
            onImportTagImage(kind, imageData, detail.work.assetTarget)
            TagVisualDropDiagnostics.log("hero import route=\(kind.diagnosticName)")
        }
    }

    private func hasExistingAsset(kind: TagVisualDropImportKind) -> Bool {
        switch kind {
        case .foreground:
            detail.work.visualProfile?.foregroundAssetPath != nil
        case .background:
            detail.work.visualProfile?.backgroundAssetPath != nil
        }
    }


}

private struct WorkHeroPendingVisualDrop {
    var kind: TagVisualDropImportKind
    var data: Data
}

private struct WorkHeroDropCaptureBridge: NSViewRepresentable {
    let size: CGSize
    let routing: WorkHeroVisualDropRouting
    @Binding var targetedKind: TagVisualDropImportKind?
    let onDrop: (NSPasteboard, TagVisualDropImportKind) -> Void

    func makeNSView(context: Context) -> DropView {
        let view = DropView()
        view.size = size
        view.routing = routing
        view.onTargetedKindChange = { targetedKind = $0 }
        view.onDrop = onDrop
        return view
    }

    func updateNSView(_ nsView: DropView, context: Context) {
        nsView.size = size
        nsView.routing = routing
        nsView.onTargetedKindChange = { targetedKind = $0 }
        nsView.onDrop = onDrop
    }

    final class DropView: NSView {
        var size: CGSize = .zero
        var routing = WorkHeroVisualDropRouting.resolve(size: .zero)
        var onTargetedKindChange: (TagVisualDropImportKind?) -> Void = { _ in }
        var onDrop: (NSPasteboard, TagVisualDropImportKind) -> Void = { _, _ in }
        override var isFlipped: Bool { true }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            registerForDraggedTypes(TagPasteboardImageLoader.readablePasteboardTypes)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard TagVisualPasteboardDropHitPolicy.acceptsHit(for: window?.currentEvent?.type) else {
                return nil
            }
            return super.hitTest(point)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            updateTargetedKind(sender, phase: "entered")
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            updateTargetedKind(sender, phase: "updated")
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            TagVisualDropDiagnostics.log("hero exited")
            onTargetedKindChange(nil)
        }

        override func draggingEnded(_ sender: NSDraggingInfo) {
            onTargetedKindChange(nil)
        }

        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
            kind(for: sender) != nil
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard let kind = kind(for: sender) else {
                TagVisualDropDiagnostics.log("hero perform route=nil")
                onTargetedKindChange(nil)
                return false
            }
            TagVisualDropDiagnostics.log("hero perform route=\(kind.diagnosticName)")
            onTargetedKindChange(nil)
            onDrop(sender.draggingPasteboard, kind)
            return true
        }

        private func updateTargetedKind(_ sender: NSDraggingInfo, phase: String) -> NSDragOperation {
            guard let kind = kind(for: sender) else {
                TagVisualDropDiagnostics.log("hero \(phase) route=nil")
                onTargetedKindChange(nil)
                return []
            }
            TagVisualDropDiagnostics.log("hero \(phase) route=\(kind.diagnosticName)")
            onTargetedKindChange(kind)
            return .copy
        }

        private func kind(for sender: NSDraggingInfo) -> TagVisualDropImportKind? {
            let localPoint = convert(sender.draggingLocation, from: nil)
            return routing.kind(at: CGPoint(x: localPoint.x, y: localPoint.y))
        }
    }
}

private struct WorkCharacterShelf: View {
    let section: WorkCharacterBookSection
    let shelfSection: WorkCharacterBookSection?
    let shelfPosition: WorkTopicScrollMemory?
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onImportTagImage: (TagVisualDropImportKind, Data, TagVisualAssetTarget) -> Void
    let onDropError: (String) -> Void
    let onSelectCharacter: (TagDisplaySummary) -> Void
    let onSelectBook: (LibraryBook) -> Void
    let workID: Tag.DatabaseID
    let motion: WorkTopicMotionCoordinator
    @Environment(\.bookCardFields) private var fields

    var body: some View {
        WorkCharacterShelfFrame {
            if let character = section.character {
                dropTarget(
                    WorkTopicCharacterCard(character: character, image: motion.image(for: character.id), expansion: 1) {
                        WorkTopicCharacterNameplate(character: character, bookCount: section.bookCount, localizer: localizer,
                                                    onSelectCharacter: onSelectCharacter)
                    }
                )
                .workTopicPortraitStage(characterID: character.id, motion: motion)
            }
        } carousel: { layout in
            if let shelfSection, let character = shelfSection.character, let shelfPosition {
                let shelf = TopicShelfLayout(count: shelfSection.bookCount, usableWidth: layout.usableShelfWidth)
                WorkTopicBookCarousel(section: shelfSection, shelf: shelf, height: shelf.height(fields: fields),
                                      layout: layout, position: shelfPosition, titleDisplayMode: titleDisplayMode,
                                      localizer: localizer, onSelectBook: onSelectBook, motion: motion)
                    .onAppear {
                        motion.shelfDidAppear(character.id)
                        NavigationPerformanceTracer.workTopicShelfVisibility(workID: workID, characterID: character.id, visible: true)
                    }
                    .onDisappear {
                        motion.shelfDidDisappear(character.id)
                        NavigationPerformanceTracer.workTopicShelfVisibility(workID: workID, characterID: character.id, visible: false)
                    }
                    .id(character.id)
                    .transition(.identity)
            }
        }
    }

    private func dropTarget<V: View>(_ view: V) -> some View {
        view.tagVisualImageDropTarget(
            kind: .foreground, localizer: localizer, isEnabled: section.character != nil,
            cornerRadius: WorkDetailSurfaceRole.shelf.cornerRadius,
            hasExistingAsset: { section.character?.visualProfile?.foregroundAssetPath != nil },
            onImport: { data in
                if let tag = section.character { onImportTagImage(.foreground, data, tag.assetTarget) }
            }, onError: onDropError
        )
    }
}

private struct WorkTopicBookCarousel: View {
    let section: WorkCharacterBookSection
    let shelf: TopicShelfLayout
    let height: CGFloat
    let layout: WorkTopicStageLayout
    let position: WorkTopicScrollMemory
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelectBook: (LibraryBook) -> Void
    let motion: WorkTopicMotionCoordinator

    @State private var appeared = false
    @State private var entranceFinished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entering = motion.animateShelfEntrance && !appeared
        let exiting = motion.shelfIsExiting
        TopicBookCarousel(slots: section.slots, shelf: shelf, height: height,
                          viewportWidth: layout.usableShelfWidth, leadingInset: layout.firstCoverX,
                          trailingInset: layout.trailingInset,
                          panelRight: layout.panelRight, backArrowX: layout.backArrowX, forwardInset: layout.trailingInset,
                          position: position, titleDisplayMode: titleDisplayMode, localizer: localizer, onSelectBook: onSelectBook)
        .id(shelf.reflowKey)
        .scaleEffect(exiting && !reduceMotion ? 0.94 : 1)
        .opacity(exiting || (entering && reduceMotion) ? 0 : 1)
        .animation(.easeInOut(duration: motion.shelfExitDuration), value: exiting)
        .offset(x: entering && !reduceMotion ? layout.width : 0)
        .allowsHitTesting(entranceFinished && !exiting)
        .accessibilityHidden(!entranceFinished || exiting)
        .task {
            if motion.animateShelfEntrance {
                // Keep the initial, off-window position through one layout pass.
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.30)) {
                    appeared = true
                } completion: {
                    entranceFinished = true
                }
            } else {
                appeared = true
                entranceFinished = true
            }
        }
    }

}

struct TopicBookCarousel: View {
    let slots: [WorkTopicBookSlot]
    let shelf: TopicShelfLayout
    let height: CGFloat
    let viewportWidth: CGFloat
    let leadingInset: CGFloat
    let trailingInset: CGFloat
    var panelRight: CGFloat = 0
    var backArrowX: CGFloat = 4
    var forwardInset: CGFloat = 4
    let position: WorkTopicScrollMemory
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelectBook: (LibraryBook) -> Void

    @State private var scroll = ScrollPosition(edge: .leading)
    @State private var needsRestore = true
    @State private var edges = (back: false, forward: false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var metrics: BookCardMetrics { shelf.metrics }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: shelf.spacing) {
                ForEach(0..<shelf.columns, id: \.self) { column in
                    VStack(spacing: WorkCharacterShelfMetrics.doubleRowSpacing) {
                        ForEach(shelf.indices(column: column).map { slots[$0] }) { slot in
                            BookCardButton(book: slot.book, titleDisplayMode: titleDisplayMode, localizer: localizer,
                                           metrics: metrics, action: onSelectBook)
                                .overlay(alignment: .topLeading) {
                                    if let claim = slot.claim, claim.source == .automatic {
                                        WorkCharacterClaimBadge(claim: claim, localizer: localizer).padding(5)
                                    }
                                }
                                .workCharacterClaimHint(slot.claim, localizer: localizer)
                        }
                    }
                }
            }
            .padding(.vertical, WorkCharacterShelfMetrics.verticalCardPadding / 2)
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .frame(minHeight: height, alignment: .topLeading)
        }
        .scrollPosition($scroll)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: ShelfScrollGeometry.self) { ShelfScrollGeometry(geometry: $0) } action: { _, value in
            if needsRestore {
                let expectedOverflow = CGFloat(shelf.columns) * shelf.stride - shelf.spacing - viewportWidth
                guard value.maxOffsetX > 0 || expectedOverflow <= 1 else { return }
                needsRestore = false
                let target = position.restoredOffset(in: shelf, slots: slots, limit: value.maxOffsetX)
                if abs(target - value.offsetX) > 1 {
                    scroll.scrollTo(x: target)
                    return
                }
            }
            position.offset = value.offsetX
            position.reflowKey = shelf.reflowKey
            position.firstSlot = shelf.firstIndex(offset: value.offsetX).map { slots[$0].id }
            let next = (value.canScrollBackward, value.canScrollForward)
            if edges != next { edges = next }
        }
        .mask { WorkTopicShelfEdge(panelRight: panelRight) }
        .overlay(alignment: .leading) {
            if edges.back {
                arrow(forward: false, viewport: viewportWidth)
                    .padding(.leading, backArrowX)
            }
        }
        .overlay(alignment: .trailing) {
            if edges.forward {
                arrow(forward: true, viewport: viewportWidth)
                    .padding(.trailing, forwardInset)
            }
        }
        .frame(height: height)
    }

    private func arrow(forward: Bool, viewport: CGFloat) -> some View {
        WorkDetailCarouselArrowButton(systemImage: forward ? "chevron.right" : "chevron.left",
                                     help: localizer.string(forward ? .nextPage : .previousPage)) {
            let distance = max(metrics.cardWidth, viewport - metrics.cardWidth * 0.25)
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
                scroll.scrollTo(x: max(position.offset + (forward ? distance : -distance), 0))
            }
        }
    }
}

struct TopicShelfCardPlaceholder: View {
    let metrics: BookCardMetrics
    let fields: BookCardFields

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.contentSpacing) {
            RoundedRectangle(cornerRadius: 8)
                .fill(.secondary.opacity(0.16))
                .frame(width: metrics.cardWidth, height: metrics.coverHeight)
            RoundedRectangle(cornerRadius: 6)
                .fill(.secondary.opacity(0.18))
                .frame(width: metrics.cardWidth * 0.86, height: metrics.titleHeight)
                .frame(height: metrics.regularTitleHeight, alignment: .top)
            if !fields.isDisjoint(with: .metadata) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(.secondary.opacity(0.12))
                    .frame(width: metrics.cardWidth * 0.72, height: metrics.infoRowHeight)
            }
            if metrics.showsRatingRow(for: fields) || !fields.isDisjoint(with: .reading) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(.secondary.opacity(0.14))
                    .frame(width: metrics.cardWidth * 0.64, height: metrics.ratingHeight)
            }
        }
        .frame(width: metrics.cardWidth, height: metrics.cardHeight(for: fields), alignment: .topLeading)
    }
}

enum WorkCharacterShelfMetrics {
    static func cardMetrics(usesDoubleRow: Bool) -> BookCardMetrics {
        BookCardMetrics(width: usesDoubleRow ? 136 : 168)
    }

    static let verticalCardPadding: CGFloat = 20
    static let doubleRowSpacing: CGFloat = 12

    static func carouselHeight(metrics: BookCardMetrics, usesDoubleRow: Bool, fields: BookCardFields = .all) -> CGFloat {
        if usesDoubleRow {
            return metrics.cardHeight(for: fields) * 2 + doubleRowSpacing + verticalCardPadding
        }
        return metrics.cardHeight(for: fields) + verticalCardPadding
    }
}

enum WorkDetailSurfaceRole: Equatable {
    case hero
    case shelf

    var cornerRadius: CGFloat {
        switch self {
        case .hero:
            16
        case .shelf:
            15
        }
    }

}

struct WorkHeroBackground: View {
    let work: TagDisplaySummary
    let assetURL: (String) -> URL?
    var onFailureChange: (String?) -> Void = { _ in }
    var preview: TopicPreviewArtwork?
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { proxy in
            let layout = WorkHeroBackgroundLayout.resolve(size: proxy.size)
            let frame = layout.imageFrame
            ZStack(alignment: .trailing) {
                Color.clear
                if let image = (preview == nil ? image : preview?.background) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(work.visualProfile?.backgroundScale ?? 1)
                        .offset(x: (work.visualProfile?.backgroundOffsetX ?? 0) * frame.width,
                                y: (work.visualProfile?.backgroundOffsetY ?? 0) * frame.height)
                        .frame(width: frame.width, height: frame.height)
                        .clipped()
                        .mask {
                            HStack(spacing: 0) {
                                LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: layout.edgeFadeWidth)
                                Rectangle()
                            }
                        }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .mask {
                LinearGradient(stops: [.init(color: .white, location: 0.90), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .allowsHitTesting(false)
        .task(id: work.backgroundIdentity) {
            image = nil
            guard preview == nil else { return }
            guard let key = work.backgroundIdentity, let path = work.visualProfile?.backgroundAssetPath,
                  let url = assetURL(path) else {
                onFailureChange(work.backgroundIdentity)
                return
            }
            let loaded = await TagVisualImageCache.shared.image(for: url, version: work.visualProfile?.updatedAt ?? 0)
            guard !Task.isCancelled else { return }
            image = loaded
            onFailureChange(loaded == nil ? key : nil)
        }
    }
}

struct WorkHeroBackgroundLayout: Equatable {
    var imageFrame: CGRect
    var edgeFadeWidth: CGFloat

    static func resolve(size: CGSize) -> Self {
        let width = max(size.width, 0)
        let frame = CGRect(x: width * 0.4, y: 0, width: width * 0.6, height: max(size.height, 0))
        return Self(imageFrame: frame, edgeFadeWidth: min(width * 0.24, frame.width))
    }
}

struct WorkHeroVisualDropRouting: Equatable {
    var foregroundFrame: CGRect
    var backgroundFrame: CGRect

    static func resolve(size: CGSize) -> WorkHeroVisualDropRouting {
        let width = max(size.width, 0)
        let height = max(size.height, 0)
        let backgroundLayout = WorkHeroBackgroundLayout.resolve(size: size)
        let horizontalInset = min(max(width * 0.04, 16), 58)
        let verticalInset = min(height * 0.12, max(34, height * 0.08))
        let gap: CGFloat = 18
        let foregroundMaxX = min(
            max(backgroundLayout.imageFrame.minX - gap, horizontalInset),
            width - horizontalInset
        )
        let foregroundFrame = CGRect(
            x: horizontalInset,
            y: verticalInset,
            width: max(foregroundMaxX - horizontalInset, 0),
            height: max(height - verticalInset * 2, 0)
        )

        return WorkHeroVisualDropRouting(
            foregroundFrame: foregroundFrame,
            backgroundFrame: backgroundLayout.imageFrame
        )
    }

    func kind(at point: CGPoint) -> TagVisualDropImportKind? {
        if backgroundFrame.contains(point) {
            return .background
        }
        if foregroundFrame.contains(point) {
            return .foreground
        }
        return nil
    }

    func highlightFrame(for kind: TagVisualDropImportKind) -> CGRect? {
        switch kind {
        case .foreground:
            foregroundFrame.isEmpty ? nil : foregroundFrame
        case .background:
            backgroundFrame.isEmpty ? nil : backgroundFrame
        }
    }
}

private struct WorkDetailBackground: View {
    let work: TagDisplaySummary
    let fallbackHex: String
    let paletteLoader: (String) async -> TagVisualBackgroundPalette?

    @State private var palette = WorkDetailBackgroundPalette.white

    var body: some View {
        WorkDetailMeshBackground(palette: palette)
            .ignoresSafeArea()
            .task(id: backgroundAssetIdentity) {
                guard let backgroundAssetPath else {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        palette = .white
                    }
                    return
                }
                let loadedPalette = await paletteLoader(backgroundAssetPath)
                let nextPalette = TagVisualAssetService.backgroundMeshPalette(
                    palette: loadedPalette,
                    fallbackHex: fallbackHex
                )
                withAnimation(.easeInOut(duration: 0.22)) {
                    palette = nextPalette
                }
            }
    }

    private var backgroundAssetPath: String? {
        work.visualProfile?.backgroundAssetPath
    }

    private var backgroundAssetIdentity: String {
        "\(backgroundAssetPath ?? "none"):\(work.visualProfile?.updatedAt ?? 0)"
    }
}

struct WorkDetailMeshBackground: View {
    let palette: WorkDetailBackgroundPalette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let baseColor = Color(nsColor: palette.baseColor(colorScheme: colorScheme))
        let colors = palette.meshColors(colorScheme: colorScheme)

        ZStack {
            Rectangle()
                .fill(baseColor)

            if !palette.isWhiteFallback {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        .init(0.00, 0.00), .init(0.48, 0.00), .init(1.00, 0.00),
                        .init(0.00, 0.46), .init(0.54, 0.40), .init(1.00, 0.52),
                        .init(0.00, 1.00), .init(0.52, 1.00), .init(1.00, 1.00)
                    ],
                    colors: [
                        meshColor(colors, 0), meshColor(colors, 1), baseColor,
                        meshColor(colors, 2), meshColor(colors, 0), meshColor(colors, 1),
                        baseColor, meshColor(colors, 2), meshColor(colors, 0)
                    ]
                )
            }
        }
    }

    private func meshColor(_ colors: [NSColor], _ index: Int) -> Color {
        Color(nsColor: colors[index % colors.count])
    }
}

private struct WorkDetailCarouselArrowButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 38, height: 38)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.20), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .help(help)
    }
}
