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
    var drawsRootGlass = false
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(id: id, placement: MainWindowToolbarLayout.actionPlacement) {
            Button(action: action) { Label(title, systemImage: systemImage) }
                .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: drawsRootGlass ? id : nil))
                .disabled(!isEnabled)
                .help(title)
                .accessibilityIdentifier(id)
        }
        .sharedBackgroundVisibility(drawsRootGlass ? .hidden : .automatic)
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
struct RootTaskButtonStyle: ButtonStyle {
    let button: RootTaskButton
    let title: String
    let trigger: () -> Void
    @State private var pressed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 17))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .frame(minWidth: 30, minHeight: 30)
            .modifier(SearchToolbarHighlight(selected: false, pressed: pressed || configuration.isPressed, tracksHover: true))
            .modifier(RootToolbarLabelMask(item: "root-task-center"))
            .accessibilityHidden(true)
            .overlay {
                RootTaskButtonHost(button: button, title: title, pressed: $pressed, trigger: trigger)
            }
    }
}

final class RootTaskButton: NSButton {
    var trigger: (() -> Void)?
    var highlightChanged: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        isTransparent = true
        setButtonType(.momentaryPushIn)
        identifier = .init("root-task-responder")
        setAccessibilityIdentifier("task-center-button")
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

private struct RootTaskButtonHost: NSViewRepresentable {
    let button: RootTaskButton
    let title: String
    @Binding var pressed: Bool
    let trigger: () -> Void

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ host: Host, context: Context) {
        host.button = button
        host.configure = {
            button.trigger = trigger
            button.highlightChanged = { pressed = $0 }
            button.setAccessibilityLabel(title)
            button.toolTip = title
        }
        host.attach()
    }

    static func dismantleNSView(_ host: Host, coordinator: ()) {
        guard let button = host.button, button.superview === host else { return }
        button.trigger = nil
        button.highlightChanged = nil
        button.removeFromSuperview()
    }

    final class Host: NSView {
        weak var button: RootTaskButton?
        var configure: (() -> Void)?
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
