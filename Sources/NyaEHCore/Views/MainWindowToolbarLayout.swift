import SwiftUI

@MainActor
enum MainWindowToolbarLayout {
    // On macOS secondaryAction marks items as centered. Automatic actions follow
    // a flexible spacer in the detail section to align with its trailing edge.
    static let actionPlacement: ToolbarItemPlacement = .automatic
}

struct MainWindowActionItem: ToolbarContent {
    let id: String
    let title: String
    let systemImage: String
    var isEnabled = true
    let background: Visibility
    var standalone = false
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(id: id, placement: MainWindowToolbarLayout.actionPlacement) {
            if standalone {
                StandaloneToolbarButton(id: id, title: title, symbol: systemImage, action: action)
            } else {
                Button(action: action) {
                    RootToolbarMark.symbol(systemImage).label(title, item: id)
                }
                .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: id))
                .disabled(!isEnabled)
                .help(title)
                .accessibilityIdentifier(id)
            }
        }
        .sharedBackgroundVisibility(background)
    }
}

struct StandaloneToolbarButton: View {
    let id: String
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var button: RootToolbarButton

    init(id: String, title: String, symbol: String, action: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.action = action
        // The native toolbar item has the same stable identity as this button.
        _button = State(initialValue: RootToolbarButton(responderID: id + "-responder", accessibilityID: id))
    }

    var body: some View {
        Button(action: action) { Label(title, systemImage: symbol) }
            .buttonStyle(NativeRootToolbarButtonStyle(button: button, item: id, title: title,
                                                      symbol: symbol, geometry: .standalone, trigger: action))
            .help(title)
            .accessibilityIdentifier(id)
    }
}

/// Each neighbouring group owns the fixed gap towards the stable task slot.
struct MainWindowToolbarGroups<Group: Hashable, Actions: ToolbarContent, Anchor: ToolbarContent>: ToolbarContent {
    let groups: [Group]
    let anchor: Int
    @ToolbarContentBuilder let actions: (Group) -> Actions
    @ToolbarContentBuilder let anchoredActions: (Group) -> Anchor

    var body: some ToolbarContent {
        ToolbarSpacer(.flexible, placement: MainWindowToolbarLayout.actionPlacement)
        ForEach(groups[..<anchor], id: \.self) { group in
            actions(group)
            ToolbarSpacer(.fixed, placement: MainWindowToolbarLayout.actionPlacement)
        }
        anchoredActions(groups[anchor])
        ForEach(groups.suffix(from: anchor + 1), id: \.self) { group in
            ToolbarSpacer(.fixed, placement: MainWindowToolbarLayout.actionPlacement)
            actions(group)
        }
    }
}

/// Keep toolbar spacing in the content column, after the sidebar separator.
/// Attaching these actions to the outer split view puts spacers in the sidebar.
struct MainWindowSplitView<Sidebar: View, Detail: View, Actions: ToolbarContent>: View {
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let detail: () -> Detail
    @ToolbarContentBuilder let actions: () -> Actions

    var body: some View {
        NavigationSplitView {
            sidebar()
        } detail: {
            detail()
                .toolbar { actions() }
        }
    }
}

/// AppKit may replace an NSToolbarItem when native search moves in or out of
/// the trailing section. Keep the responder itself scoped to the window.
struct NativeRootToolbarButtonStyle: ButtonStyle {
    let button: RootToolbarButton
    let item: String
    let title: String
    let symbol: String
    let geometry: ToolbarButtonGeometry?
    var symbolRotation: Angle = .zero
    let trigger: () -> Void
    @Environment(\.rootToolbarGlass) private var glass
    @State private var pressed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(ToolbarButtonFace(geometry: geometry, pressed: pressed || configuration.isPressed || glass?.pressedItem == item,
                                        tracksHover: geometry != .standalone))
            .opacity(geometry == .standalone ? 0 : 1)
            .modifier(RootToolbarLabelMask())
            .accessibilityHidden(true)
            .modifier(RegisterToolbarArtwork(item: item, mark: .symbol(symbol)))
            .overlay {
                RootToolbarButtonHost(button: button, title: title,
                                      showsNativeFeedback: geometry == .standalone && glass?.moving != true,
                                      pressed: $pressed, trigger: trigger)
                    .overlay {
                        if geometry == .standalone && glass?.moving != true {
                            // A toolbar NSButton scales its own image up. Keep
                            // the native bezel and use the same glyph as Search.
                            Image(systemName: symbol)
                                .rotationEffect(symbolRotation)
                                .modifier(ToolbarButtonFace(geometry: .standalone))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            }
    }
}

class RootToolbarButton: NSButton {
    var trigger: (() -> Void)?
    var highlightChanged: ((Bool) -> Void)?

    init(responderID: String, accessibilityID: String) {
        super.init(frame: .zero)
        isTransparent = true
        setButtonType(.momentaryPushIn)
        bezelStyle = .toolbar
        borderShape = .circle
        isBordered = true
        showsBorderOnlyWhileMouseInside = true
        title = ""
        imagePosition = .noImage
        identifier = .init(responderID)
        setAccessibilityIdentifier(accessibilityID)
        target = self
        action = #selector(activate)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func activate() { trigger?() }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        highlightChanged?(flag)
    }
}

final class RootTaskButton: RootToolbarButton {
    private weak var temporaryParent: NSView?

    init() { super.init(responderID: "root-task-responder", accessibilityID: "task-center-button") }
    required init?(coder: NSCoder) { nil }

    // SwiftUI can discard an outgoing item before its replacement has a
    // window. Keep this same actionable NSButton at its last window position.
    func keepInWindow(from host: NSView) -> Bool {
        guard superview === host, let window = host.window, window.isVisible,
              let frameView = window.contentView?.superview else { return false }
        let slot = convert(bounds, to: frameView)
        let focused = window.firstResponder === self
        temporaryParent = frameView
        frameView.addSubview(self)
        isTransparent = true
        autoresizingMask = []
        frame = slot
        if focused { window.makeFirstResponder(self) }
        return true
    }

    func removeTemporaryPlacement() {
        if let temporaryParent, superview === temporaryParent { removeFromSuperview() }
        temporaryParent = nil
    }

    func attachToCurrentItem(_ view: NSView) {
        guard let window = view.window, !isDescendant(of: view) else { return }
        func findHost(in parent: NSView) -> RootToolbarButtonHost.Host? {
            if let host = parent as? RootToolbarButtonHost.Host, host.button === self { return host }
            return parent.subviews.lazy.compactMap { findHost(in: $0) }.first
        }
        if let host = findHost(in: view), host.window === window { host.attach() }
    }
}

private struct RootToolbarButtonHost: NSViewRepresentable {
    let button: RootToolbarButton
    let title: String
    let showsNativeFeedback: Bool
    @Binding var pressed: Bool
    let trigger: () -> Void

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ host: Host, context: Context) {
        host.button = button
        host.configure = {
            if button.isTransparent == showsNativeFeedback {
                button.isTransparent = !showsNativeFeedback
            }
            button.trigger = trigger
            button.highlightChanged = { pressed = $0 }
            button.setAccessibilityLabel(title)
            button.toolTip = title
        }
        host.attach()
    }

    static func dismantleNSView(_ host: Host, coordinator: ()) {
        guard let button = host.button, button.superview === host else { return }
        if let task = button as? RootTaskButton, task.keepInWindow(from: host) { return }
        button.trigger = nil
        button.highlightChanged = nil
        button.removeFromSuperview()
    }

    final class Host: NSView {
        weak var button: RootToolbarButton?
        var configure: (() -> Void)?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, let task = button as? RootTaskButton { _ = task.keepInWindow(from: self) }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        func attach() {
            guard let window, let button else { return }
            if button.superview !== self {
                let focused = window.firstResponder === button
                addSubview(button)
                button.autoresizingMask = [.width, .height]
                button.frame = bounds
                if focused { window.makeFirstResponder(button) }
            }
            configure?()
        }
    }
}
