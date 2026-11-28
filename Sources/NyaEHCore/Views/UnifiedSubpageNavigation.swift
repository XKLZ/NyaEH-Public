import SwiftUI

/// A single glass shell stays anchored to the leading edge while its two destinations open.
struct UnifiedSubpageNavigation: View {
    let isCharacter: Bool
    let hasWork: Bool
    let hasPeers: Bool
    let open: Bool
    let visible: Bool
    let localizer: AppLocalizer
    let onOpen: () -> Void
    let onExit: () -> Void
    let onClose: () -> Void
    let onPage: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovered: Bool?
    @State private var keyboardOption: Bool?
    @State private var ignoreHoverUntilExit = false
    @State private var pointerInside = false
    @State private var pressedWhileFolded = false

    private static let height: CGFloat = 38
    private static let inset: CGFloat = 3
    static func expandedWidth(for localizer: AppLocalizer) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let longest = [localizer.string(.unifiedTopicOverview), localizer.string(.tagCategoryCharacter)].map {
            ($0 as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        return 2 * max(76, ceil(longest) + 37) + 2 * inset
    }

    private var optionWidth: CGFloat { (Self.expandedWidth(for: localizer) - 2 * Self.inset) / 2 }
    private var target: Bool { keyboardOption ?? hovered ?? isCharacter }
    private var width: CGFloat { open ? Self.expandedWidth(for: localizer) : Self.height }

    var body: some View {
        ZStack(alignment: .leading) {
            visualShell
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.30, bounce: 0.08), value: open)
                .accessibilityHidden(true)
                .allowsHitTesting(false)

            // Hit targets and focus take their final geometry immediately. Only the
            // artwork springs between widths, so a fading 158 pt shell can never
            // masquerade as the new 38 pt trigger in AppKit's accessibility tree.
            if open {
                HStack(spacing: 0) {
                    optionButton(false)
                    optionButton(true)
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
                .accessibilityLabel(title(isCharacter))
                .accessibilityIdentifier("unified.nav")
                .help(title(isCharacter))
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
                    let value = point.x >= Self.inset + optionWidth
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
        // replacing its current-icon button with the two clickable segments.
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
                    optionLabel(false)
                    optionLabel(true)
                }
                .padding(.horizontal, Self.inset)
                .transition(.opacity)
            } else {
                Image(systemName: symbol(isCharacter))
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
        let left: CGFloat = target ? optionWidth : 0
        let right: CGFloat = target ? 0 : optionWidth
        let reach: Animation? = reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.12)
        let follow: Animation? = reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.18)
        return HStack(spacing: 0) {
            Color.clear.frame(width: left).animation(target ? follow : reach, value: target)
            Capsule().fill(.primary.opacity(0.10))
                .overlay { Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 0.65) }
            Color.clear.frame(width: right).animation(target ? reach : follow, value: target)
        }
        .padding(Self.inset)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func optionLabel(_ character: Bool) -> some View {
        Label(title(character), systemImage: symbol(character))
            .font(.system(size: NSFont.systemFontSize, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(available(character) ? .primary : .secondary)
            .frame(width: optionWidth, height: Self.height - 2 * Self.inset)
    }

    private func optionButton(_ character: Bool) -> some View {
        let reason = localizer.string(character ? .unifiedTopicNoCharacters : .unifiedTopicChooseWork)
        return Button {
            if pressedWhileFolded || character == isCharacter {
                pressedWhileFolded = false
                keyboardOpen()
            } else { select(character) }
        } label: {
            Color.clear.frame(width: optionWidth, height: Self.height - 2 * Self.inset)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain).focusable(false)
        .disabled(!available(character))
        .accessibilityLabel(title(character))
        .accessibilityAddTraits(character == isCharacter ? .isSelected : [])
        .accessibilityIdentifier(character ? "unified.nav.character" : "unified.nav.overview")
        .accessibilityHint(available(character) ? title(character) : reason)
        .help(available(character) ? title(character) : reason)
    }

    private func select(_ character: Bool) {
        guard available(character) else { return }
        ignoreHoverUntilExit = pointerInside
        keyboardOption = nil
        hovered = nil
        onClose()
        if character != isCharacter { onPage(character) }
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
            let next = key == .rightArrow
            keyboardOption = available(next) ? next : isCharacter
            onOpen()
        } else if key == .return || key == .space {
            if open { select(target) } else { keyboardOpen() }
        } else { return false }
        return true
    }

    private func available(_ character: Bool) -> Bool {
        character == isCharacter || (character ? hasPeers : hasWork)
    }

    private func title(_ character: Bool) -> String {
        localizer.string(character ? .tagCategoryCharacter : .unifiedTopicOverview)
    }

    private func symbol(_ character: Bool) -> String { character ? "person.2" : "square.grid.2x2" }

    private func keyboardOpen() {
        keyboardOption = isCharacter
        hovered = nil
        focused = true
        onOpen()
    }
}
