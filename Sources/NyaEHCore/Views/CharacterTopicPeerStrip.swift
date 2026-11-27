import SwiftUI

enum CharacterPortraitFraming {
    /// After transparent margins have been removed, keep the top third of tall art and fit wide art.
    static func headAndShouldersImageSize(in viewport: CGSize, aspect: CGFloat) -> CGSize {
        let aspect = max(0.01, aspect)
        let height = min(viewport.height * 3, viewport.width / aspect)
        return CGSize(width: height * aspect, height: height)
    }
}

struct CharacterTopicPeerStrip: View {
    let catalog: CatalogStore
    let work: TagDisplaySummary
    let current: TagDisplaySummary
    let height: CGFloat
    let translatesTags: Bool
    let localizer: AppLocalizer
    let pendingID: Tag.DatabaseID?
    let failedID: Tag.DatabaseID?
    let select: (Tag.DatabaseID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var pointerInside = false
    @State private var keyboardBrowsing = false
    @State private var highlighted: Tag.DatabaseID?
    @FocusState private var stripFocused: Bool
    @Namespace private var portraits

    private var characters: [TagDisplaySummary]? {
        guard catalog.workDetailTranslationStates[work.id] == translatesTags else { return nil }
        return catalog.workDetail(tagID: work.id)?.characters ?? []
    }
    private var diameter: CGFloat { min(64, max(36, height - 25)) }
    private var itemWidth: CGFloat { diameter + 14 }
    private var collapseDue: Bool { expanded && !pointerInside && !keyboardBrowsing }
    private var onlySelf: Bool { characters?.allSatisfy { $0.id == current.id } == true }
    private var stripLabel: String { "\(localizer.string(.characterTopicPeers))：\(work.displayText)" }
    private var animation: Animation { reduceMotion ? .easeOut(duration: 0.10) : .smooth(duration: 0.24) }

    var body: some View {
        GeometryReader { bounds in
            let stackCount = characters.map { min(3, max(1, $0.count)) } ?? 3
            let stackWidth = max(itemWidth, diameter + CGFloat(stackCount - 1) * diameter * 0.22 + 4)
            let rowWidth = characters.map { CGFloat(max(1, $0.count)) * (itemWidth + 8) } ?? 170
            let expandedWidth = onlySelf ? stackWidth + 168 : max(stackWidth, rowWidth)
            let width = min(bounds.size.width, expanded ? expandedWidth : stackWidth)
            ZStack(alignment: .leading) {
                if expanded, let characters, !onlySelf {
                    avatarRow(characters)
                        .transition(.opacity)
                } else {
                    stack(width: stackWidth)
                    if expanded && onlySelf {
                        Text(localizer.string(.characterTopicNoPeers))
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.leading, stackWidth + 6)
                    } else if expanded && characters == nil {
                        HStack(spacing: 6) {
                            if catalog.workDetailError(tagID: work.id) != nil {
                                Button { reload(force: true) } label: {
                                    Label(localizer.string(.characterTopicRetry), systemImage: "arrow.clockwise")
                                }
                                .help(catalog.workDetailError(tagID: work.id) ?? "")
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .padding(.leading, stackWidth + 6)
                    }
                }
            }
            .frame(width: width, height: height, alignment: .leading)
            .contentShape(Rectangle())
            .frame(width: bounds.size.width, height: height, alignment: .leading)
            .onContinuousHover { phase in
                let inside: Bool
                switch phase {
                case .active(let point): inside = CGRect(x: 0, y: 0, width: width, height: height).contains(point)
                case .ended: inside = false
                }
                guard inside != pointerInside else { return }
                pointerInside = inside
                if inside { keyboardBrowsing = false; open(keyboard: false) }
            }
        }
        .frame(height: height)
        // One persistent tab stop survives the stack unfolding and lazy cells moving off screen.
        .focusable()
        .focused($stripFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .return, .space, .escape]) { handleKey($0.key) }
        .task(id: collapseDue) {
            guard collapseDue else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, collapseDue else { return }
            close()
        }
        .task(id: expanded ? catalog.workDetailRevision : nil) {
            if expanded, characters == nil, catalog.workDetailError(tagID: work.id) == nil { reload() }
        }
        .onChange(of: stripFocused) { _, hasFocus in
            if !hasFocus { keyboardBrowsing = false }
        }
    }

    private func open(keyboard: Bool) {
        if keyboard {
            keyboardBrowsing = true
            highlighted = current.id
            stripFocused = true
        }
        if !expanded { withAnimation(animation) { expanded = true } }
    }

    private func close() {
        keyboardBrowsing = false
        highlighted = nil
        withAnimation(animation) { expanded = false }
    }

    private func handleKey(_ key: KeyEquivalent) -> KeyPress.Result {
        if key == .escape {
            guard expanded else { return .ignored }
            close()
            return .handled
        }
        guard expanded else { open(keyboard: true); return .handled }
        keyboardBrowsing = true
        let id = highlighted ?? current.id
        if key == .leftArrow || key == .rightArrow {
            guard let characters, let index = characters.firstIndex(where: { $0.id == id }) else { return .handled }
            let next = index + (key == .leftArrow ? -1 : 1)
            if characters.indices.contains(next) { highlighted = characters[next].id }
        } else if characters == nil && catalog.workDetailError(tagID: work.id) != nil {
            reload(force: true)
        } else if id != current.id || pendingID != nil {
            select(id)
        }
        return .handled
    }

    private func reload(force: Bool = false) {
        catalog.reloadWorkDetail(tagID: work.id, isTagTranslationEnabled: translatesTags, forceReload: force)
    }

    private func stack(width: CGFloat) -> some View {
        let others = characters?.lazy.filter { $0.id != current.id }.prefix(2)
        let back = others.map(Array.init) ?? []
        let layers = characters == nil ? 2 : back.count
        let label = onlySelf ? localizer.string(.characterTopicNoPeers) : stripLabel
        return Button { open(keyboard: !pointerInside) } label: {
            VStack(alignment: .leading, spacing: 3) {
                ZStack(alignment: .leading) {
                    ForEach((0..<layers).reversed(), id: \.self) { index in
                        Group {
                            if back.indices.contains(index) {
                                portrait(back[index], selected: false)
                            } else {
                                Color.clear.frame(width: diameter, height: diameter)
                                    .glassEffect(.regular, in: .circle)
                            }
                        }
                        .offset(x: CGFloat(index + 1) * diameter * 0.22)
                    }
                    portrait(current, selected: stripFocused)
                }
                .padding(.leading, 2)
                PeerName(text: current.displayText, active: pointerInside || stripFocused)
                    .frame(width: min(itemWidth, width))
            }
            .frame(width: width, height: height, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(stripLabel)
        .accessibilityValue(current.displayText)
        .accessibilityHint(label)
        .help(label)
    }

    private func avatarRow(_ characters: [TagDisplaySummary]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(characters) { character in
                        let failed = failedID == character.id
                        Button {
                            if pointerInside { keyboardBrowsing = false }
                            if character.id != current.id || pendingID != nil { select(character.id) }
                        } label: {
                            PeerTile(character: character, width: itemWidth, height: height, focused: keyboardBrowsing && highlighted == character.id) {
                                portrait(character, selected: (pendingID ?? current.id) == character.id)
                                    .overlay {
                                        if keyboardBrowsing && highlighted == character.id {
                                            Circle().strokeBorder(.primary, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                                        }
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        if failed {
                                            Image(systemName: "arrow.clockwise.circle.fill")
                                                .symbolRenderingMode(.palette).foregroundStyle(.white, .orange)
                                        }
                                    }
                            }
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .accessibilityLabel(character.displayText)
                        .accessibilityAddTraits(current.id == character.id ? .isSelected : [])
                        .help(failed ? "\(character.displayText) · \(localizer.string(.characterTopicRetry))" : character.displayText)
                        .id(character.id)
                    }
                }
                .padding(.horizontal, 3)
                .background { WorkTopicWheelBridge(onWheel: {}) }
            }
            .scrollIndicators(.hidden)
            .onAppear {
                if current.id != characters.first?.id { proxy.scrollTo(current.id, anchor: .center) }
            }
            .onChange(of: highlighted) { _, id in
                if keyboardBrowsing, let id { proxy.scrollTo(id) }
            }
        }
    }

    private func portrait(_ character: TagDisplaySummary, selected: Bool) -> some View {
        PeerPortrait(character: character, diameter: diameter, selected: selected,
                     assetURL: catalog.tagVisualAssetURL(relativePath:))
            .matchedGeometryEffect(id: character.id, in: portraits, properties: reduceMotion ? [] : .position)
    }
}

private struct PeerTile<Portrait: View>: View {
    let character: TagDisplaySummary
    let width: CGFloat
    let height: CGFloat
    let focused: Bool
    @ViewBuilder let portrait: () -> Portrait
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 3) {
            portrait()
            PeerName(text: character.displayText, active: hovered || focused)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

private struct PeerPortrait: View {
    let character: TagDisplaySummary
    let diameter: CGFloat
    let selected: Bool
    let assetURL: (String) -> URL?
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?
    @State private var loaded: WorkTopicAvatarRequest?

    private var request: WorkTopicAvatarRequest? {
        guard let profile = character.visualProfile, let path = profile.foregroundAssetPath,
              let url = assetURL(path) else { return nil }
        // The crop can magnify the upper third. Bucket requests to avoid redecoding during a resize.
        let pixels = Int(ceil(diameter * 3 * scale / 64)) * 64
        return WorkTopicAvatarRequest(url: url, revision: profile.updatedAt, pixels: pixels)
    }

    var body: some View {
        let request = request
        ZStack(alignment: .top) {
            if loaded == request, let image {
                let size = CharacterPortraitFraming.headAndShouldersImageSize(
                    in: CGSize(width: diameter, height: diameter), aspect: CGFloat(image.width) / CGFloat(image.height))
                Image(decorative: image, scale: scale)
                    .resizable().frame(width: size.width, height: size.height)
            } else {
                Text(String(character.displayText.prefix(1))).font(.system(size: diameter * 0.42, weight: .medium))
                    .frame(width: diameter, height: diameter)
            }
        }
        .frame(width: diameter, height: diameter, alignment: .top)
        .clipShape(.circle)
        .glassEffect(.regular, in: .circle)
        .overlay { if selected { Circle().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
        .accessibilityHidden(true)
        .task(id: request) {
            guard let request else { loaded = nil; image = nil; return }
            let result = await WorkTopicAvatarCache.shared.image(for: request)
            guard !Task.isCancelled else { return }
            image = result
            loaded = request
        }
    }
}

private struct PeerName: View {
    let text: String
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).fixedSize()
            if active && !reduceMotion {
                ScrollingPeerName(text: text)
            } else {
                Text(text).lineLimit(1)
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
        .frame(height: 16)
        .clipped()
        .help(text)
    }
}

private struct ScrollingPeerName: View {
    let text: String
    @State private var start = Date.now
    @State private var textWidth: CGFloat = 0

    var body: some View {
        GeometryReader { bounds in
            TimelineView(.animation(minimumInterval: 1 / 30)) { tick in
                let travel = max(0, textWidth - bounds.size.width)
                let duration = travel / 24
                let elapsed = max(0, tick.date.timeIntervalSince(start))
                let phase = elapsed.truncatingRemainder(dividingBy: 2 * (duration + 0.8))
                let offset = min(travel, max(0, min(phase - 0.8, 2 * duration + 1.6 - phase) * 24))
                Text(text).fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
                    .offset(x: -offset)
            }
        }
        .clipped()
    }
}
