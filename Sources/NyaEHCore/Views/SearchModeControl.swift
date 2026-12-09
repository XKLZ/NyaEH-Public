import AppKit
import SwiftUI

extension SearchMode {
    var toolbarSymbol: String { self == .broad ? "viewfinder" : "plus.viewfinder" }
}

/// Keeps value selection separate from the search field's suggestion key handling.
enum SearchModeKeyboardSelection {
    static func selection(for key: KeyEquivalent, focusedMode: SearchMode?) -> SearchMode? {
        guard let focusedMode else { return nil }
        switch key {
        case .leftArrow: return .broad
        case .rightArrow: return .exact
        case .space: return focusedMode
        default: return nil
        }
    }
}

struct SearchModeControl: ToolbarContent {
    @Binding var selection: SearchMode
    let localizer: AppLocalizer
    let backgroundVisibility: Visibility
    var isEnabled = true

    var body: some ToolbarContent {
        ToolbarItem(id: "search-mode-broad", placement: MainWindowToolbarLayout.actionPlacement) {
            SearchModeButton(mode: .broad, title: localizer.string(.advancedSearchBroad), selection: $selection)
                .disabled(!isEnabled)
        }
        .sharedBackgroundVisibility(backgroundVisibility)
        ToolbarItem(id: "search-mode-exact", placement: MainWindowToolbarLayout.actionPlacement) {
            SearchModeButton(mode: .exact, title: localizer.string(.advancedSearchExact), selection: $selection)
                .disabled(!isEnabled)
        }
        .sharedBackgroundVisibility(backgroundVisibility)
    }
}

private struct SearchModeButton: View {
    let mode: SearchMode
    let title: String
    @Binding var selection: SearchMode
    @FocusState private var isFocused: Bool

    var body: some View {
        Button {
            selection = mode
        } label: {
            RootToolbarMark.symbol(mode.toolbarSymbol).label(title, item: "search-mode-" + mode.rawValue, selected: selection == mode)
        }
        .buttonStyle(SearchToolbarButtonStyle(isSelected: selection == mode, showsHover: true, rootItem: "search-mode-" + mode.rawValue))
        .help(title)
        .accessibilityIdentifier("search-mode-" + mode.rawValue)
        .focused($isFocused)
        .accessibilityAddTraits(selection == mode ? .isSelected : [])
        .onKeyPress(keys: [.leftArrow, .rightArrow, .space], phases: .down) { press in
            guard let next = SearchModeKeyboardSelection.selection(for: press.key, focusedMode: mode) else {
                return .ignored
            }
            selection = next
            if next != mode { focusPeer(next) }
            return .handled
        }
    }

    // Separate toolbar items have separate SwiftUI focus scopes. Transfer the
    // window's key view after the current segment finishes handling its arrow.
    private func focusPeer(_ next: SearchMode) {
        guard let window = NSApp.keyWindow, let responder = window.firstResponder as? NSView,
              let items = window.toolbar?.items,
              let source = items.first(where: { $0.itemIdentifier.rawValue == "search-mode-" + mode.rawValue })?.view,
              responder === source || responder.isDescendant(of: source),
              let peer = items.first(where: { $0.itemIdentifier.rawValue == "search-mode-" + next.rawValue })?.view
        else { return }
        func keyView(in view: NSView) -> NSView? {
            for child in view.subviews.reversed() {
                if let key = keyView(in: child) { return key }
            }
            return view.acceptsFirstResponder ? view : nil
        }
        guard let key = keyView(in: peer) else { return }
        DispatchQueue.main.async { [weak window, weak key, weak responder] in
            guard let window, let key, window.firstResponder === responder, key.window === window else { return }
            window.makeFirstResponder(key)
        }
    }
}
