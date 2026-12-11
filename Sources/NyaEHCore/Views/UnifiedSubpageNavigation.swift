import SwiftUI

enum UnifiedTopicSubpage: String, Hashable {
    case overview, work, character, artist, group
    static let workPages: [Self] = [.overview, .character, .artist, .group]
    static let artistPages: [Self] = [.overview, .work, .character, .group]

    static let groupPages: [Self] = [.overview, .work, .character, .artist]

    func titleKey(in pages: [Self]) -> L10nKey {
        switch self {
        case .work: .tagCategoryParody
        case .overview: pages == Self.workPages ? .unifiedTopicOverview : .creatorOverview
        case .character: .tagCategoryCharacter
        case .artist: .tagNamespaceArtist
        case .group: .tagNamespaceGroup
        }
    }

    var symbol: String {
        switch self {
        case .work: "rectangle.stack"
        case .overview: "square.grid.2x2"
        case .character: "person.2"
        case .artist: "paintbrush.pointed"
        case .group: "person.3"
        }
    }
}

/// Keep the glass shell and keyboard focus mounted as the destination buttons unfold.
struct UnifiedSubpageNavigation: View {
    var pages = UnifiedTopicSubpage.workPages
    let current: UnifiedTopicSubpage
    let expandedWidth: CGFloat
    let hasWork: Bool
    let hasPeers: Bool
    let open: Bool
    let visible: Bool
    let localizer: AppLocalizer
    let onOpen: () -> Void
    let onExit: () -> Void
    let onClose: () -> Void
    let onPage: (UnifiedTopicSubpage) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovered: UnifiedTopicSubpage?
    @State private var keyboardOption: UnifiedTopicSubpage?
    @State private var ignoreHoverUntilExit = false
    @State private var pointerInside = false
    @State private var pressedWhileFolded = false

    private static let height: CGFloat = 38
    private static let inset: CGFloat = 3
    static func expandedWidth(for localizer: AppLocalizer, pages: [UnifiedTopicSubpage] = UnifiedTopicSubpage.workPages) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let longest = pages.map {
            (localizer.string($0.titleKey(in: pages)) as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        return CGFloat(pages.count) * max(76, ceil(longest) + 37) + 2 * inset
    }

    private var optionWidth: CGFloat { (expandedWidth - 2 * Self.inset) / CGFloat(pages.count) }
    private var target: UnifiedTopicSubpage { keyboardOption ?? hovered ?? current }
    private var width: CGFloat { open ? expandedWidth : Self.height }

    var body: some View {
        ZStack(alignment: .leading) {
            visualShell
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.30, bounce: 0.08), value: open)
                .accessibilityHidden(true)
                .allowsHitTesting(false)

            // Hit targets and focus take their final geometry immediately. Only the
            // artwork springs between widths, so a fading expanded shell can never
            // masquerade as the new 38 pt trigger in AppKit's accessibility tree.
            if open {
                HStack(spacing: 0) {
                    ForEach(pages, id: \.self) { optionButton($0) }
                }
                .padding(.horizontal, Self.inset)
            } else {
                Button {
                    pressedWhileFolded = false
                    keyboardOpen()
                } label: {
                    Color.clear.frame(width: Self.height, height: Self.height).contentShape(.circle)
                }
                .buttonStyle(.plain).focusable(false)
                .frame(width: Self.height, height: Self.height)
                .accessibilityLabel(localizer.string(current.titleKey(in: pages)))
                .accessibilityIdentifier("unified.nav")
                .help(localizer.string(current.titleKey(in: pages)))
            }
        }
        .frame(width: width, height: Self.height, alignment: .leading)
        .focusable(visible)
        .focused($focused)
        .focusEffectDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("unified.nav.shell")
        .background {
            CharacterPeerHoverArea(onMove: { inside in
                pointerInside = inside
                if inside {
                    if visible && !ignoreHoverUntilExit { onOpen() }
                } else {
                    ignoreHoverUntilExit = false
                    hovered = nil
                    if keyboardOption == nil { onExit() }
                }
            }, onOutsideClick: { keyboardOption = nil; hovered = nil; onExit() },
                onResignKey: { keyboardOption = nil; hovered = nil; onClose() },
                onPoint: { point in
                    guard visible else { return }
                    if !open && !ignoreHoverUntilExit { onOpen() }
                    let index = Int((point.x - Self.inset) / optionWidth)
                    let value = pages[min(max(0, index), pages.count - 1)]
                    if open && keyboardOption == nil && hovered != value { hovered = value }
                }, onInsideMouseDown: {
                    guard visible else { return }
                    pressedWhileFolded = !open
                    ignoreHoverUntilExit = false
                    if !open { keyboardOpen() }
                }, onFocusedKeyDown: { event in
                    guard visible else { return false }
                    switch event.keyCode {
                    case 53: return handle(.escape)
                    case 123: return handle(.leftArrow)
                    case 124: return handle(.rightArrow)
                    case 36, 76: return handle(.return)
                    case 49: return handle(.space)
                    default: return false
                    }
                }, isEnabled: visible)
        }
        .onChange(of: visible) { _, value in
            if !value {
                ignoreHoverUntilExit = false
                keyboardOption = nil
                hovered = nil
                focused = false
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .return, .space, .escape, .tab]) { key in
            if key.key == .tab {
                keyboardOption = nil
                onExit()
                return .ignored
            }
            return handle(key.key) ? .handled : .ignored
        }
        .onChange(of: open) { _, value in
            if !value { hovered = nil; keyboardOption = nil }
        }
        // The containing shell owns keyboard focus in BOTH states. It survives
        // replacing its current-icon button with the destination buttons.
        .transaction { $0.animation = nil }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
    }

    private var visualShell: some View {
        ZStack(alignment: .leading) {
            if open {
                highlight
                HStack(spacing: 0) {
                    ForEach(pages, id: \.self) { optionLabel($0) }
                }
                .padding(.horizontal, Self.inset)
                .transition(.opacity)
            } else {
                Image(systemName: current.symbol)
                    .frame(width: Self.height, height: Self.height)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: Self.height, alignment: .leading)
        .clipShape(.capsule)
        .glassEffect(.regular, in: .capsule)
        .overlay {
            if focused {
                Capsule().strokeBorder(.primary.opacity(0.28), lineWidth: 1)
            }
        }
    }

    private var highlight: some View {
        let index = pages.firstIndex(of: target) ?? 0
        return Capsule().fill(.primary.opacity(0.10))
            .overlay { Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 0.65) }
            .frame(width: optionWidth, height: Self.height - 2 * Self.inset)
            .offset(x: Self.inset + CGFloat(index) * optionWidth)
            .animation(reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.10), value: target)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func optionLabel(_ page: UnifiedTopicSubpage) -> some View {
        Group {
            if expandedWidth < Self.expandedWidth(for: localizer, pages: pages) {
                Image(systemName: page.symbol)
            } else {
                Label(localizer.string(page.titleKey(in: pages)), systemImage: page.symbol)
            }
        }
            .font(.system(size: NSFont.systemFontSize, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(available(page) ? .primary : .secondary)
            .frame(width: optionWidth, height: Self.height - 2 * Self.inset)
    }

    private func optionButton(_ page: UnifiedTopicSubpage) -> some View {
        let hint: L10nKey = switch page {
        case .overview: .unifiedTopicChooseWork
        case .character: .unifiedTopicNoCharacters
        case .work, .artist, .group: .unifiedTopicWorkPicker
        }
        let description = localizer.string(available(page) ? page.titleKey(in: pages) : hint)
        return Button {
            if pressedWhileFolded || page == current {
                pressedWhileFolded = false
                keyboardOpen()
            } else { select(page) }
        } label: {
            Color.clear.frame(width: optionWidth, height: Self.height - 2 * Self.inset)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain).focusable(false)
        .disabled(!available(page))
        .accessibilityLabel(localizer.string(page.titleKey(in: pages)))
        .accessibilityAddTraits(page == current ? .isSelected : [])
        .accessibilityIdentifier("unified.nav." + page.rawValue)
        .accessibilityHint(description)
        .help(description)
    }

    private func select(_ page: UnifiedTopicSubpage) {
        guard available(page) else { return }
        ignoreHoverUntilExit = pointerInside
        keyboardOption = nil
        hovered = nil
        onClose()
        if page != current { onPage(page) }
    }

    private func handle(_ key: KeyEquivalent) -> Bool {
        pressedWhileFolded = false
        if key == .escape {
            guard open else { return false }
            ignoreHoverUntilExit = pointerInside
            keyboardOption = nil
            hovered = nil
            onClose()
        } else if key == .leftArrow || key == .rightArrow {
            let pages = self.pages.filter(available)
            if let index = pages.firstIndex(of: keyboardOption ?? current) {
                let next = min(max(0, index + (key == .rightArrow ? 1 : -1)), pages.count - 1)
                keyboardOption = pages[next]
            }
            onOpen()
        } else if key == .return || key == .space {
            if open { select(target) } else { keyboardOpen() }
        } else { return false }
        return true
    }

    private func available(_ page: UnifiedTopicSubpage) -> Bool {
        page == current || (page == .character ? hasPeers : hasWork)
    }

    private func keyboardOpen() {
        keyboardOption = current
        hovered = nil
        focused = true
        onOpen()
    }
}
