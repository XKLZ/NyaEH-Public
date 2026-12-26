import SwiftUI

/// Only the topic floats over the form and needs extra travel when the form is short.
struct ResourcePreviewScrollMetrics {
    let expanded: CGFloat
    let compact: CGFloat
    let minimumContentHeight: CGFloat

    init?(mode: ResourcePreviewMode, viewportHeight: CGFloat) {
        guard mode == .topic else { return nil }
        expanded = min(300, max(154, (viewportHeight * 0.43).rounded()))
        compact = min(90, (expanded * 0.49).rounded())
        minimumContentHeight = viewportHeight + expanded - compact
    }

    func height(at offset: CGFloat) -> CGFloat {
        max(compact, expanded - max(0, offset.rounded()))
    }
}

/// Dimensions are local to the form, after the sidebar, object list and form insets.
struct ResourceEditorLayout {
    static let workGap: CGFloat = 12
    static let characterGap: CGFloat = 16
    static let cardPadding: CGFloat = 12
    static let cardSpacing: CGFloat = 8
    static let headerHeight: CGFloat = 22
    static let footerHeight: CGFloat = 18

    let logoWidth: CGFloat
    let workCanvasHeight: CGFloat
    let sideBySide: Bool
    let portraitWidth: CGFloat
    let portraitCanvasHeight: CGFloat

    init(width: CGFloat) {
        let available = max(0, width - Self.workGap)
        logoWidth = (available * 0.45).rounded()
        let backgroundWidth = available - logoWidth - 2 * Self.cardPadding
        workCanvasHeight = min(360, max(140, (backgroundWidth * 10 / 16).rounded()))

        sideBySide = width >= 416
        portraitWidth = sideBySide
            ? min(320, ((width - Self.characterGap) * 0.4).rounded())
            : min(232, max(0, width))
        portraitCanvasHeight = max(0, portraitWidth - 2 * Self.cardPadding) * 1.5
    }

    var introColumnHeight: CGFloat? {
        guard sideBySide else { return nil }
        return portraitCanvasHeight + 2 * (Self.cardPadding + Self.cardSpacing) + Self.headerHeight + Self.footerHeight
    }
}

struct ResourceEditorView: View {
    let store: ResourceManagementStore
    let preferences: AppPreferences
    let openTopic: (TagDisplaySummary) -> Void
    @State private var mode = ResourcePreviewMode.topic

    var body: some View {
        if let draft = store.draft {
            ResourceEditorContent(store: store, draft: draft, privacy: preferences.coverPrivacy.rule(for: .topic),
                                  openTopic: openTopic, mode: $mode)
                // A selection owns the media reads, keyboard focus and sheets. Draft edits retain all three.
                .id("\(draft.tag.id)-\(store.imageReviewRevision)")
        }
    }
}

private struct ResourceMediaState {
    var source: ResourceEditorSource?
    var image: ResourceEditorImage?

    func current(_ expected: ResourceEditorSource?) -> ResourceEditorImage? {
        source == expected ? image : nil
    }
}

private enum ResourceEditorSheet: Int, Identifiable {
    case preview, foreground, background
    var id: Int { rawValue }
    var kind: TagVisualDropImportKind? {
        switch self {
        case .preview: nil
        case .foreground: .foreground
        case .background: .background
        }
    }
}

private struct ResourceEditorContent: View {
    let store: ResourceManagementStore
    let draft: ResourceDraft
    let privacy: CoverPrivacyRule
    let openTopic: (TagDisplaySummary) -> Void
    @Binding var mode: ResourcePreviewMode
    @State private var sheet: ResourceEditorSheet?
    @State private var foreground = ResourceMediaState()
    @State private var background = ResourceMediaState()
    @State private var covers: TopicHeroCoverArtwork?
    @State private var inherited: LoadedAssetPalette?
    private var inheritedRequest: ArtworkAssetRequest? {
        work ? nil : ArtworkAssetRequest(store.work?.work.visualProfile)
    }

    private var l: AppLocalizer { store.localizer }
    private var work: Bool { draft.tag.namespace == "parody" }
    private var frontSource: ResourceEditorSource? { .init(draft, kind: .foreground) }
    private var backSource: ResourceEditorSource? { work ? .init(draft, kind: .background) : nil }

    private var coverSource: TopicHeroCoverRequest? {
        guard privacy.mode != .conceal, let detail = store.work else { return nil }
        if work {
            guard backSource == background.source, background.image == nil else { return nil }
        } else if detail.work.backgroundIdentity != nil { return nil }
        return TopicHeroCoverRequest(overview: detail.overviewSlots)
    }

    var body: some View {
        let coverSource = coverSource
        let artwork = covers?.request == coverSource ? covers : nil
        let scene = ResourcePreviewScene(store: store, draft: draft, foreground: foreground.current(frontSource),
                                         background: background.current(backSource), covers: artwork, privacy: privacy,
                                         inheritedPalette: inherited?.value(for: inheritedRequest))
        VStack(spacing: 8) {
            heading
            ResourcePreviewScroll(scene: scene, mode: mode, enlarge: { sheet = .preview }) { layout in
                VStack(alignment: .leading, spacing: 20) {
                    if work {
                        HStack(alignment: .top, spacing: ResourceEditorLayout.workGap) {
                            foregroundCard(scene, height: layout.workCanvasHeight)
                                .frame(width: layout.logoWidth)
                            ResourceEditorImageCard(store: store, tagID: draft.tag.id, kind: .background,
                                                    title: l.string(.resourceEditBackground),
                                                    canvasHeight: layout.workCanvasHeight, image: scene.background,
                                                    hasSource: backSource != nil,
                                                    loading: background.source != backSource) { sheet = .background }
                        }
                        ResourceIntroEditor(store: store, draft: draft, columnHeight: nil)
                    } else {
                        // AnyLayout preserves the TextEditor and image controls across live resize.
                        let columns = layout.sideBySide
                            ? AnyLayout(HStackLayout(alignment: .top, spacing: ResourceEditorLayout.characterGap))
                            : AnyLayout(VStackLayout(spacing: ResourceEditorLayout.characterGap))
                        columns {
                            foregroundCard(scene, height: layout.portraitCanvasHeight)
                                .frame(width: layout.portraitWidth)
                            ResourceIntroEditor(store: store, draft: draft, columnHeight: layout.introColumnHeight)
                        }
                    }
                    Divider()
                    ResourceThemeEditor(store: store, draft: draft, automaticHex: scene.automaticHex)
                    if TagOpenDestinationResolver.destination(for: draft.tag) != .search {
                        Divider()
                        RelationTopicLinks(subject: draft.tag,
                            extra: work ? store.work?.additionalCharacters ?? [] : store.character?.additionalWorks ?? [],
                            localizer: l, open: openTopic)
                        if work, let detail = store.work {
                            ResourceRelatedCharacters(store: store, characters: detail.characters)
                        } else if !work, let character = store.character {
                            ScrollView(.horizontal) {
                                HStack {
                                    ForEach(character.sections.compactMap(\.work)) { tag in
                                        Button(tag.displayText) { openTopic(tag) }.buttonStyle(.glass)
                                    }
                                }
                            }
                        }
                    }
                }
                .disabled(store.isProcessingImage)
                .padding(.bottom, 16)
            }
        }
        .padding(.horizontal, 6)
        .sheet(item: $sheet) { selection in
            ResourceFramingSheet(scene: scene, kind: selection.kind, mode: mode)
        }
        .task(id: frontSource) {
            let request = frontSource
            let image = await request?.load(store: store, foreground: true, logo: work)
            guard !Task.isCancelled else { return }
            foreground = ResourceMediaState(source: request, image: image)
        }
        .task(id: backSource) {
            let request = backSource
            let image = await request?.load(store: store, foreground: false)
            guard !Task.isCancelled else { return }
            background = ResourceMediaState(source: request, image: image)
        }
        .task(id: inheritedRequest) {
            guard let request = inheritedRequest else { return }
            let palette = await request.load(service: store.catalog.resourceService)
            guard !Task.isCancelled, request == inheritedRequest else { return }
            inherited = .init(request: request, palette: palette)
        }
        .task(id: coverSource) {
            guard let coverSource else { covers = nil; return }
            let result = await coverSource.load()
            guard !Task.isCancelled else { return }
            covers = result
        }
    }

    private func foregroundCard(_ scene: ResourcePreviewScene, height: CGFloat) -> some View {
        ResourceEditorImageCard(store: store, tagID: draft.tag.id, kind: .foreground,
                                title: l.string(work ? .resourceEditLogo : .resourceEditPortrait),
                                canvasHeight: height, image: scene.foreground, hasSource: frontSource != nil,
                                loading: foreground.source != frontSource) { sheet = .foreground }
    }

    private var heading: some View {
        let search = TagOpenDestinationResolver.destination(for: draft.tag) == .search
        let title = l.string(search ? .unifiedTopicSearch : .resourceEditJump)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.tag.displayText).font(.title3.bold())
                    .accessibilityIdentifier("detail.management.resource.\(draft.tag.id)")
                    .lineLimit(1).truncationMode(.middle).help(draft.tag.displayText)
                Text(draft.tag.rawValue).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(draft.tag.rawValue)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            ResourcePreviewPicker(l: l, mode: $mode)
            Button { openTopic(draft.tag) } label: {
                Image(systemName: search ? "magnifyingglass" : "arrow.up.right").frame(width: 22, height: 22)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityIdentifier("resources.openTopic")
            .disabled(draft.tag.count == 0)
            .help(title).accessibilityLabel(title)
        }
        .padding(.horizontal, 4)
    }
}

/// Keep one scroll view and form identity so switching preview modes preserves the editor.
private struct ResourcePreviewScroll<Content: View>: View {
    let scene: ResourcePreviewScene
    let mode: ResourcePreviewMode
    let enlarge: () -> Void
    @ViewBuilder let content: (ResourceEditorLayout) -> Content
    @State private var offset: CGFloat = 0
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        GeometryReader { proxy in
            let hero = ResourcePreviewScrollMetrics(mode: mode, viewportHeight: proxy.size.height)
            let inset: CGFloat = 4
            ScrollView {
                VStack(spacing: 12) {
                    if mode == .category {
                        ResourceCategoryCard(scene: scene, profile: scene.draft.profile)
                            .overlay { enlargeButton }
                            .padding(.top, 6)
                    }
                    content(ResourceEditorLayout(width: proxy.size.width - 2 * inset))
                        .padding(.horizontal, inset)
                }
                .padding(.top, hero.map { $0.expanded + 12 } ?? 0)
                .frame(maxWidth: .infinity, minHeight: hero?.minimumContentHeight, alignment: .top)
            }
            .scrollPosition($position)
            .onChange(of: mode) {
                offset = 0
                position.scrollTo(edge: .top)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                guard let hero else { return 0 }
                return min(hero.expanded - hero.compact, max(0, geometry.contentOffset.y + geometry.contentInsets.top)).rounded()
            } action: { _, next in offset = next }
            .overlay(alignment: .top) {
                if let hero {
                    ResourceEditorPreview(scene: scene, profile: scene.draft.profile, mode: .topic)
                        .frame(height: hero.height(at: offset))
                        .overlay { enlargeButton }
                        .padding(.bottom, 6)
                        .background(.background)
                }
            }
        }
    }

    private var enlargeButton: some View {
        Button(action: enlarge) {
            Color.clear
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.bold()).padding(7)
                        .background(.regularMaterial, in: .circle).padding(6)
                }
                .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(scene.l.string(.resourceEditEnlarge))
        .help(scene.l.string(.resourceEditEnlarge))
        .accessibilityIdentifier("resources.preview.expand")
    }
}

private struct ResourceIntroEditor: View {
    let store: ResourceManagementStore
    let draft: ResourceDraft
    let columnHeight: CGFloat?
    @FocusState private var focused: Bool
    @Environment(\.nyaehAccentColor) private var accent
    @State private var showsTranslation = false
    private var l: AppLocalizer { store.localizer }
    private var translation: String? {
        let text = draft.tag.translationIntro?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
    private var hasCustom: Bool {
        draft.profile.customIntro?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
    private var source: L10nKey {
        if hasCustom { return .resourceEditCustom }
        return translation == nil ? .resourceEditMissing : .resourceEditTranslated
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l.string(.resourceEditIntro)).font(.headline)
                Text(l.string(source)).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.quaternary, in: .capsule)
                Spacer()
                if let translation {
                    Button { showsTranslation = true } label: {
                        ViewThatFits(in: .horizontal) {
                            Text(l.string(.resourceEditShowTranslation)).fixedSize()
                            Image(systemName: "translate")
                        }
                    }
                    .help(l.string(.resourceEditShowTranslation))
                    .accessibilityLabel(l.string(.resourceEditShowTranslation))
                    .controlSize(.small)
                    .popover(isPresented: $showsTranslation) {
                        VStack(alignment: .leading, spacing: 12) {
                            ScrollView { Text(translation).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                .frame(maxHeight: 220)
                            Button(l.string(.resourceEditUseTranslation)) {
                                setIntro(translation)
                                showsTranslation = false
                                focused = true
                            }
                        }.padding(16).frame(width: 340)
                    }
                }
            }
            TextEditor(text: Binding(get: { draft.profile.customIntro ?? "" }, set: setIntro))
                .font(.body)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(7)
                .frame(minHeight: 106, idealHeight: 120, maxHeight: columnHeight == nil ? 150 : .infinity)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 11))
                .overlay(alignment: .topLeading) {
                    if draft.profile.customIntro?.isEmpty != false, !focused {
                        Text(translation ?? l.string(.resourceEditIntroHint))
                            .lineLimit(5).foregroundStyle(.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 8).allowsHitTesting(false)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(focused ? accent.opacity(0.8) : .secondary.opacity(0.25),
                                      lineWidth: focused ? 2 : 1).allowsHitTesting(false)
                }
                .accessibilityLabel(l.string(.resourceEditIntro))
                .accessibilityIdentifier("resources.intro")
            if translation != nil {
                HStack {
                    Text(l.string(.resourceEditIntroFallback)).foregroundStyle(.secondary).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if hasCustom {
                        Button(l.string(.resourceEditResetIntro)) { setIntro("") }.buttonStyle(.link)
                            .accessibilityIdentifier("resources.intro.restore")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: columnHeight, alignment: .top)
    }

    private func setIntro(_ value: String) {
        guard store.selectedID == draft.tag.id else { return }
        store.edit { $0.profile.customIntro = value.isEmpty ? nil : value }
    }
}

private struct ResourceThemeEditor: View {
    let store: ResourceManagementStore
    let draft: ResourceDraft
    private var l: AppLocalizer { store.localizer }
    let automaticHex: String?
    private var manual: Bool { draft.profile.backgroundColorSource == .manual }
    private var color: Binding<Color> {
        Binding(get: {
            let hex = (manual ? nil : automaticHex) ?? draft.profile.backgroundColorHex ?? TagVisualAssetService.generatedBackgroundHex(
                tagID: draft.tag.id, rawValue: draft.tag.rawValue)
            return Color(nsColor: NSColor.nyaehColor(hex: hex) ?? .controlAccentColor)
        }, set: { color in
            guard store.selectedID == draft.tag.id else { return }
            let hex = NSColor(color).nyaehHexString
            store.edit { current in
                current.profile.backgroundColorSource = .manual
                current.profile.backgroundColorHex = hex
            }
        })
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(l.string(.resourceEditTheme)).font(.headline)
            ColorPicker(l.string(.resourceEditTheme), selection: color, supportsOpacity: false)
                .labelsHidden().accessibilityIdentifier("resources.theme")
            Text(l.string(manual ? .resourceEditCustom : .resourceEditAuto))
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            if manual {
                Button(l.string(.resourceEditAuto), systemImage: "wand.and.stars") { store.resetColor() }
                    .accessibilityIdentifier("resources.theme.auto")
            }
        }
    }
}

private struct ResourceRelatedCharacters: View {
    let store: ResourceManagementStore
    let characters: [TagDisplaySummary]
    private var l: AppLocalizer { store.localizer }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l.string(.resourceEditRelated)).font(.headline)
                Text(characters.count.formatted()).foregroundStyle(.secondary).monospacedDigit()
            }
            if characters.isEmpty {
                Text(l.string(.resourceEditNoRelated)).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        ForEach(characters) { character in
                            ResourceRelatedCharacter(store: store, character: character)
                                .id(character.foregroundIdentity)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

enum ResourcePortraitStatus {
    case checking, ready, missing, broken

    init(hasPath: Bool, available: Bool?) {
        guard hasPath else { self = .missing; return }
        guard let available else { self = .checking; return }
        self = available ? .ready : .broken
    }

    var label: (key: L10nKey, symbol: String, color: Color) {
        switch self {
        case .checking: (.resourceUIChecking, "ellipsis.circle", .secondary)
        case .ready: (.resourceEditReady, "checkmark.circle.fill", .green)
        case .missing: (.resourceEditMissingArt, "minus.circle.fill", .red)
        case .broken: (.resourceUIBroken, "exclamationmark.triangle.fill", .orange)
        }
    }
}

private struct ResourceRelatedCharacter: View {
    let store: ResourceManagementStore
    let character: TagDisplaySummary
    @State private var available: Bool?
    @State private var hovered = false

    var body: some View {
        let path = character.visualProfile?.foregroundAssetPath
        let status = ResourcePortraitStatus(hasPath: path?.isEmpty == false, available: available).label
        Button { store.openCharacter(character) } label: {
            VStack(spacing: 5) {
                PeerPortrait(character: character, diameter: 48, selected: false,
                             loadImage: true, assetURL: store.assetURL, usesGlass: false,
                             onImageAvailability: { available = $0 })
                Text(character.displayText).font(.callout.weight(.medium)).lineLimit(1)
                HStack(spacing: 3) {
                    Image(systemName: status.symbol).accessibilityHidden(true)
                    Text(store.localizer.string(status.key)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(status.color)
            }
            .frame(width: 106).padding(.vertical, 8)
            .background(.primary.opacity(hovered ? 0.07 : 0), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(character.displayText)
        .accessibilityIdentifier("resources.character.\(character.id)")
    }
}
