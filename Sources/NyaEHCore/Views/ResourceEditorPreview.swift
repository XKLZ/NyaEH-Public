import SwiftUI

enum ResourcePreviewMode: Int, CaseIterable {
    case topic, category

    var key: L10nKey { self == .topic ? .resourceEditTopic : .resourceEditCategory }
}

extension TagSummaryCardLayout {
    var resourceCardSize: CGSize {
        let width = columnWidthRange.lowerBound
        return CGSize(width: width, height: width / aspectRatio + informationHeight + TagSummaryGridMetrics.cardInformationSpacing)
    }
}

/// The same frame information drives both the visible crop and the drag distance.
struct ResourcePreviewGeometry {
    static let cardMagnification: CGFloat = 1.25
    static let inset: CGFloat = 12

    let mode: ResourcePreviewMode
    let character: Bool
    let scale: CGFloat
    let renderSize: CGSize
    let expansion: CGFloat

    init(size: CGSize, mode: ResourcePreviewMode, character: Bool) {
        self.mode = mode
        self.character = character
        let width = max(1, size.width - 2 * Self.inset)
        let height = max(1, size.height - 2 * Self.inset)
        if mode == .topic {
            // Use the topic's compact header and automatic avatar when the preview
            // collapses rather than shrinking the entire description to a few pixels.
            expansion = min(1, max(0, (size.height - 90) / 64))
            let target = UnifiedTopicViewport.compactHeight
            let expanded = min(312, max(225, height + 42))
            scale = min(1, width / 540, height / (target + (expanded - target) * expansion))
            renderSize = CGSize(width: width / scale, height: height / scale)
        } else {
            expansion = 1
            let layout: TagSummaryCardLayout = character ? .characterPortrait : .landscape
            renderSize = layout.resourceCardSize
            scale = min(Self.cardMagnification, width / renderSize.width, height / renderSize.height)
        }
    }

    func imageSize(kind: TagVisualDropImportKind) -> CGSize {
        let bounds: CGSize
        if mode == .category {
            let layout: TagSummaryCardLayout = character ? .characterPortrait : .landscape
            bounds = CGSize(width: renderSize.width, height: renderSize.width / layout.aspectRatio)
        } else if kind == .background {
            bounds = WorkHeroBackgroundLayout.resolve(size: renderSize).imageFrame.size
        } else {
            let hero = HeroFrames(size: renderSize, progress: expansion, character: character)
            bounds = character ? hero.portrait.size : hero.logo.size
        }
        return CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
}

@MainActor
struct ResourcePreviewScene {
    let store: ResourceManagementStore
    let draft: ResourceDraft
    let foreground: ResourceEditorImage?
    let background: ResourceEditorImage?
    let covers: TopicHeroCoverArtwork?
    let privacy: CoverPrivacyRule
    var inheritedPalette: ArtworkPalette?

    var workPalette: ArtworkPalette? { isCharacter ? inheritedPalette : (background?.palette ?? foreground?.palette) }

    var automaticHex: String? {
        if isCharacter, let color = foreground?.palette?.primary { return color }
        if isCharacter, let work = store.work?.work.visualProfile, work.backgroundColorSource == .manual {
            return work.backgroundColorHex
        }
        return ArtworkColorEngine.workPalette(asset: workPalette, covers: covers?.palette)?.primary
    }

    var isCharacter: Bool { draft.tag.namespace == "character" }
    var layout: TagSummaryCardLayout { isCharacter ? .characterPortrait : .landscape }
    var l: AppLocalizer { store.localizer }
    var images: TopicPreviewArtwork {
        TopicPreviewArtwork(foreground: foreground?.nsImage, background: background?.nsImage)
    }

    func tag(profile: TagVisualProfile) -> TagDisplaySummary {
        var tag = draft.tag
        tag.visualProfile = profile
        return tag
    }
}

/// The editor displays the category face at its native size. Only the sheet scales it.
struct ResourceCategoryCard: View {
    let scene: ResourcePreviewScene
    let profile: TagVisualProfile

    var body: some View {
        let size = scene.layout.resourceCardSize
        TagSummaryCardFace(tag: scene.tag(profile: profile), layout: scene.layout, localizer: scene.l,
                           assetURL: { _ in nil }, preview: scene.images)
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct ResourceEditorPreview: View {
    let scene: ResourcePreviewScene
    let profile: TagVisualProfile
    let mode: ResourcePreviewMode

    var body: some View {
        GeometryReader { proxy in
            let metrics = ResourcePreviewGeometry(size: proxy.size, mode: mode, character: scene.isCharacter)
            Group {
                if mode == .category {
                    ResourceCategoryCard(scene: scene, profile: profile)
                } else {
                    topic(scene.tag(profile: profile), images: scene.images, metrics: metrics)
                }
            }
            .frame(width: metrics.renderSize.width, height: metrics.renderSize.height)
            .scaleEffect(metrics.scale)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .background {
            if mode == .topic {
                TopicBackground(page: scene.isCharacter ? .character : .overview,
                                profile: scene.isCharacter ? scene.store.work?.work.visualProfile : profile,
                                portrait: scene.isCharacter ? scene.foreground?.palette : nil,
                                covers: scene.covers?.palette, characterProfile: scene.isCharacter ? profile : nil,
                                workPalette: scene.workPalette)
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .environment(\.coverPrivacyRule, scene.privacy)
        .environment(\.tagVisualDropTargetsEnabled, false)
        .environment(\.characterTopicRouteIsActive, false)
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func topic(_ tag: TagDisplaySummary, images: TopicPreviewArtwork, metrics: ResourcePreviewGeometry) -> some View {
        var work = scene.store.work
        var character = scene.store.character
        if scene.isCharacter {
            if character == nil { character = .init(character: tag, sections: []) }
            character?.character = tag
        } else {
            if work == nil { work = .init(work: tag, sections: []) }
            work?.work = tag
        }
        let location: UnifiedTopicLocation = scene.isCharacter
            ? .character(tag.id, work.map { .work($0.work.id) } ?? .unmatched) : .overview(tag.id)
        let portrait = scene.isCharacter ? scene.foreground.map {
            CharacterTopicArtwork(image: $0.display, palette: $0.palette)
        } : nil
        return UnifiedTopicHero(work: work, character: character, artwork: portrait,
                                entry: scene.isCharacter ? .character(tag.id) : .work(tag.id),
                                location: location, expansion: metrics.expansion,
                                expandedHeight: max(225, metrics.renderSize.height),
                                localizer: scene.l, assetURL: scene.store.assetURL,
                                onPage: { _ in }, onPeer: { _ in }, onCreator: { _, _, _ in },
                                onToggleExpansion: {}, onUnclassified: {}, onManage: {}, onSearch: { _ in },
                                onImport: { _, _, _ in }, onDropError: { _ in },
                                covers: scene.covers?.covers ?? [], preview: images)
    }
}

struct ResourcePreviewPicker: View {
    let l: AppLocalizer
    @Binding var mode: ResourcePreviewMode

    var body: some View {
        Picker(l.string(.resourceEditPreview), selection: $mode) {
            ForEach(ResourcePreviewMode.allCases, id: \.self) { choice in
                Text(l.string(choice.key)).tag(choice)
            }
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
        .accessibilityIdentifier("resources.preview.mode")
    }
}

struct ResourceFraming: Equatable {
    static let zoomRange = 0.4...4.0
    static let offsetRange = -1.5...1.5

    var scale: Double = 1
    var x: Double = 0
    var y: Double = 0

    init() {}

    init(profile: TagVisualProfile, kind: TagVisualDropImportKind) {
        let foreground = kind == .foreground
        scale = foreground ? profile.foregroundScale : profile.backgroundScale
        x = foreground ? profile.foregroundOffsetX : profile.backgroundOffsetX
        y = foreground ? profile.foregroundOffsetY : profile.backgroundOffsetY
    }

    func apply(to profile: inout TagVisualProfile, kind: TagVisualDropImportKind) {
        switch kind {
        case .foreground:
            profile.foregroundScale = scale
            profile.foregroundOffsetX = x
            profile.foregroundOffsetY = y
        case .background:
            profile.backgroundScale = scale
            profile.backgroundOffsetX = x
            profile.backgroundOffsetY = y
        }
    }

    func moved(by translation: CGSize, in size: CGSize) -> Self {
        guard translation != .zero else { return self }
        var result = self
        let range = Self.offsetRange
        result.x = min(range.upperBound, max(range.lowerBound, x + translation.width / max(1, size.width)))
        result.y = min(range.upperBound, max(range.lowerBound, y + translation.height / max(1, size.height)))
        return result
    }

    func magnified(by factor: CGFloat) -> Self {
        guard factor.isFinite, factor > 0, factor != 1 else { return self }
        var result = self
        let range = Self.zoomRange
        result.scale = min(range.upperBound, max(range.lowerBound, scale * Double(factor)))
        return result
    }
}

/// Framing belongs to a single presentation. Only Apply creates an undo step in the editor.
struct ResourceFramingSheet: View {
    let scene: ResourcePreviewScene
    let kind: TagVisualDropImportKind?
    @Environment(\.dismiss) private var dismiss
    @State private var mode: ResourcePreviewMode
    @State private var framing: ResourceFraming
    @GestureState private var drag: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1

    private var preferredHeight: CGFloat {
        guard kind == nil else { return 620 }
        guard mode == .category else { return 480 }
        let cardHeight = scene.layout.resourceCardSize.height * ResourcePreviewGeometry.cardMagnification
        // Leave room for the sheet's heading, actions and padding outside the canvas.
        return max(480, cardHeight.rounded(.up) + 2 * ResourcePreviewGeometry.inset + 128)
    }

    init(scene: ResourcePreviewScene, kind: TagVisualDropImportKind?, mode: ResourcePreviewMode) {
        self.scene = scene
        self.kind = kind
        _mode = State(initialValue: kind == .background ? .topic : mode)
        _framing = State(initialValue: ResourceFraming(profile: scene.draft.profile, kind: kind ?? .foreground))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(scene.draft.tag.displayText).font(.title3.bold()).lineLimit(1)
                Spacer()
                if kind != .background { ResourcePreviewPicker(l: scene.l, mode: $mode) }
            }
            GeometryReader { proxy in
                if let kind {
                    let metrics = ResourcePreviewGeometry(size: proxy.size, mode: mode, character: scene.isCharacter)
                    let bounds = metrics.imageSize(kind: kind)
                    let pose = framing.moved(by: drag, in: bounds).magnified(by: magnification)
                    let profile = adjustedProfile(pose, kind)
                    Color.clear
                        .background { ResourceEditorPreview(scene: scene, profile: profile, mode: mode) }
                        .contentShape(.rect)
                        .gesture(DragGesture(minimumDistance: 1)
                            .updating($drag) { value, delta, _ in delta = value.translation }
                            .onEnded { value in framing = framing.moved(by: value.translation, in: bounds) })
                        .simultaneousGesture(MagnifyGesture()
                            .updating($magnification) { value, factor, _ in factor = value.magnification }
                            .onEnded { value in framing = framing.magnified(by: value.magnification) })
                        .accessibilityIdentifier("resources.framing.canvas")
                } else {
                    ResourceEditorPreview(scene: scene, profile: scene.draft.profile, mode: mode)
                }
            }
            .frame(minHeight: 280)
            if let kind {
                Text(scene.l.string(kind == .background ? .resourceEditBackgroundHint : .resourceEditFrameHint))
                    .font(.callout).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                    control(.resourceEditZoom, value: Binding(
                        get: { framing.magnified(by: magnification).scale },
                        set: { framing.scale = $0 }
                    ), range: ResourceFraming.zoomRange)
                    control(.resourceEditOffsetX, value: $framing.x, range: ResourceFraming.offsetRange)
                    control(.resourceEditOffsetY, value: $framing.y, range: ResourceFraming.offsetRange)
                }
            }
            HStack {
                if kind != nil {
                    Button(scene.l.string(.resourceEditReset)) { framing = ResourceFraming() }
                }
                Spacer()
                Button(scene.l.string(kind == nil ? .close : .cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                if let kind {
                    Button(scene.l.string(.resourceEditApply)) {
                        guard scene.store.selectedID == scene.draft.tag.id else { dismiss(); return }
                        scene.store.edit { framing.apply(to: &$0.profile, kind: kind) }
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("resources.framing.apply")
                }
            }
        }
        .padding(20)
        .frame(minWidth: 530, idealWidth: 720, maxWidth: 1000,
               minHeight: kind == nil ? 380 : 540, idealHeight: preferredHeight, maxHeight: 850)
    }

    private func adjustedProfile(_ value: ResourceFraming, _ kind: TagVisualDropImportKind) -> TagVisualProfile {
        var profile = scene.draft.profile
        value.apply(to: &profile, kind: kind)
        return profile
    }

    private func control(_ title: L10nKey, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        GridRow {
            Text(scene.l.string(title))
            Slider(value: value, in: range, step: 0.01) { Text(scene.l.string(title)) }.labelsHidden()
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                .font(.body.monospacedDigit())
                .frame(width: 64, alignment: .trailing)
        }
    }
}
