import SwiftUI

/// NSSearchToolbarItem migrates to the trailing edge when expanded. Keep the
/// native field in its own slot before the view buttons and reuse IME handling.
struct LibraryToolbarSearchField: View {
    let files: LibraryFileStore
    let placeholder: String

    var body: some View {
        NativeToolbarSearchField(text: Bindable(files).query, placeholder: placeholder, item: "file-query",
                                 expanded: Bindable(files).searchExpanded, focusRequest: Bindable(files).focusSearch,
                                 onCommit: files.submitSearch)
    }
}

struct NativeToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let item: String
    @Binding var expanded: Bool
    @Binding var focusRequest: UUID?
    let onCommit: () -> Void

    private func input(_ field: NSSearchField?) -> NativeSearchField {
        NativeSearchField(text: $text, placeholder: placeholder,
                          activeTokenRange: .constant(nil), isActive: true,
                          onEditingChanged: { _, active in
                              expanded = active
                              if !active { focusRequest = nil }
                          }, onCommit: onCommit, onMoveSuggestion: { _ in false },
                          onDismissSuggestions: { [weak field] in
                              // endEditing publishes the editor's final string synchronously.
                              field?.currentEditor()?.string = ""
                              field?.stringValue = ""
                              text = ""
                              field?.window?.makeFirstResponder(nil)
                              return true
                          })
    }

    func makeCoordinator() -> NativeSearchField.Coordinator { input(nil).makeCoordinator() }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        // Keep the native bezel. AppKit uses it to inset the field editor
        // past the search icon, including when the field has marked text.
        _ = input(field).makeSearchField(coordinator: context.coordinator, using: field)
        field.setAccessibilityIdentifier(item)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.synchronize(field, parent: input(field))
        if field.request != focusRequest {
            field.request = focusRequest
            field.scheduleFocus()
        }
    }

    static func dismantleNSView(_ field: Field, coordinator: NativeSearchField.Coordinator) {
        field.request = nil
        NativeSearchField.dismantleNSView(field, coordinator: coordinator)
    }

    final class Field: NSSearchField {
        var request: UUID?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleFocus()
        }

        func scheduleFocus() {
            guard let request, window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == request, let window = self.window, self.currentEditor() == nil else { return }
                window.makeFirstResponder(self)
            }
        }
    }
}

/// After a sheet or inline editor closes, focus can return to the toolbar or
/// the window itself. Only handle file shortcuts in this visible root window.
struct LibraryFileShortcuts: NSViewRepresentable {
    let files: LibraryFileStore
    @Environment(\.rootToolbarGlass) private var glass

    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) {
        view.files = files
        view.glass = glass
    }
    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: NSView {
        weak var files: LibraryFileStore?
        weak var glass: RootToolbarGlass?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil, !self.isHiddenOrHasHiddenAncestor,
                      self.glass?.layout?.group(for: "file-back") == .fileHistory,
                      let files = self.files, !files.editingName, !files.searchExpanded,
                      !(window.firstResponder is NSTextView), !event.isARepeat else { return event }
                let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if files.compactInspectorOpen, flags.isEmpty, event.keyCode == 53 || event.keyCode == 49 {
                    files.compactInspectorOpen = false
                    return nil
                }
                if event.charactersIgnoringModifiers?.lowercased() == "z",
                   flags == .command || flags == [.command, .shift] {
                    files.undo(redo: flags.contains(.shift))
                    return nil
                }
                if event.charactersIgnoringModifiers?.lowercased() == "n",
                   flags == [.command, .shift], files.canEdit {
                    files.editRequest = UUID()
                    return nil
                }
                if event.keyCode == 51, flags == .command, files.canEdit, !files.selected.isEmpty {
                    files.trash(files.selected)
                    return nil
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
