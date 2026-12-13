import SwiftUI

struct RelationFeedback: ViewModifier {
    @Bindable var store: RelationshipManagementStore
    let presented: Bool
    let l: AppLocalizer

    func body(content: Content) -> some View {
        content.alert(l.string(.relImpact), isPresented: Binding(
            get: { presented && store.confirmation != nil },
            set: { if !$0 { store.confirmation = nil } }
        ), presenting: store.confirmation) { confirmation in
            Button(l.string(.relApply), role: confirmation.title == .relExclude ? .destructive : nil) {
                store.commit(confirmation.patch)
            }
            Button(l.string(.cancel), role: .cancel) {}
        } message: { confirmation in
            let count = confirmation.patch.changes.count - confirmation.patch.clearedAssignments
            let title = l.string(confirmation.title) + " · " + count.formatted()
            let names = confirmation.names.prefix(5).joined(separator: "\n") + (confirmation.names.count > 5 ? "\n…" : "")
            let cleared = l.string(.relRemoved) + " · " + confirmation.patch.clearedAssignments.formatted()
            let replaced = l.string(.relReplaced) + " · " + confirmation.replaced.formatted()
            Text([title, names, cleared, replaced].joined(separator: "\n"))
        }
        .alert(l.string(.relPage), isPresented: Binding(get: { presented && store.error != nil }, set: {
            if !$0 { store.error = nil }
        })) {
            Button(l.string(.refresh)) { store.reload() }
            Button(l.string(.close), role: .cancel) {}
        } message: { Text(store.error ?? "") }
    }
}

struct RelationshipPicker: View {
    @Bindable var store: RelationshipManagementStore
    let l: AppLocalizer
    @State private var query = ""
    @State private var choice = Set<Int64>()
    @State private var candidates: [[TagDisplaySummary]] = []
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l.string(.relAdd) + " · " + (store.subject?.displayText ?? "")).font(.title2.bold())
            TextField(l.string(.relSearch), text: $query).textFieldStyle(.roundedBorder).focused($focused)
            List {
                ForEach(candidates.indices, id: \.self) { index in
                    if !candidates[index].isEmpty {
                        let title: L10nKey = [.relSuggested, .relOther, .relLinked, .relExcluded][index]
                        Section(l.string(title)) {
                            ForEach(candidates[index]) { tag in
                                Toggle(isOn: Binding(get: { index == 2 || choice.contains(tag.id) }, set: {
                                    if $0 { choice.insert(tag.id) } else { choice.remove(tag.id) }
                                })) {
                                    HStack {
                                        RelationPortrait(store: store, tag: tag, size: 28)
                                        Text(tag.displayText)
                                        Text(tag.rawValue).foregroundStyle(.secondary).font(.caption)
                                    }
                                }.toggleStyle(.checkbox).disabled(index == 2)
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(l.string(.cancel)) { store.adding = false }.keyboardShortcut(.cancelAction)
                Button("\(l.string(.relAdd)) · \(choice.count)") { store.decide(choice, .confirmed) }
                    .keyboardShortcut(.defaultAction).disabled(choice.isEmpty)
            }
        }.padding(20).frame(minWidth: 470, idealWidth: 520, minHeight: 400, idealHeight: 540)
        .disabled(store.saving).interactiveDismissDisabled(store.saving)
        .onAppear { focused = true }
        .task(id: query) {
            guard let subject = store.subject else { return }
            do {
                let result = try await Task.detached { [data = store.data, other = store.direction.other, query] in
                    var groups = [[TagDisplaySummary]](repeating: [], count: 4)
                    for tag in data.tags.values where tag.namespace == other {
                        try Task.checkCancellation()
                        guard tag.matchesRelationship(query) else { continue }
                        let pair = data.pair(subject.id, tag.id)
                        let index: Int = switch data.links[pair]?.source {
                        case .excluded: 3
                        case .manual, .indexed: 2
                        case .edition, .inferred: 0
                        case nil: 1
                        }
                        groups[index].append(tag)
                    }
                    return groups.map { $0.sorted { $0.displayText.localizedStandardCompare($1.displayText) == .orderedAscending } }
                }.cancellableValue
                if !Task.isCancelled { candidates = result }
            } catch { if !Task.isCancelled { store.error = error.localizedDescription } }
        }
        .modifier(RelationFeedback(store: store, presented: true, l: l))
    }
}

extension RelationshipManagementStore {
    func escape() -> Bool {
        if browser.listOpen { browser.listOpen = false }
        else if reviewing { finishReview() }
        else if !selection.isEmpty || expanded != nil || focusedBook != nil { clearSelection() }
        else { return false }
        return true
    }

    func toggle(_ id: Int64, ids: [Int64], flags: NSEvent.ModifierFlags) {
        focusPeers = true
        if flags.contains(.shift), let anchor = ids.firstIndex(where: { selection.contains($0) }), let end = ids.firstIndex(of: id) {
            selection = Set(ids[min(anchor, end)...max(anchor, end)])
            expanded = nil
        } else if flags.contains(.command) {
            if !selection.insert(id).inserted { selection.remove(id) }
            expanded = nil
        } else {
            selection = [id]
            expanded = expanded == id ? nil : id
        }
    }

    func handle(_ event: NSEvent, compact: Bool = false) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let letter = event.charactersIgnoringModifiers?.lowercased()
        // The sidebar can still own focus before AppKit first validates the action menu.
        if modifiers == .command && letter == "f" {
            browser.requestSearch(compact: compact)
            return true
        }
        if modifiers == .command && letter == "z" && canUndo { undo(); return true }
        if modifiers == [.command, .shift] && letter == "z" && canRedo { redo(); return true }
        guard !saving, !loading else { return false }
        if modifiers == .command && letter == "n" && subject != nil { adding = true; return true }
        if modifiers == .command && letter == "a" {
            guard !reviewing else { return true }
            focusPeers = true
            selection = Set(peers(browse.tab).map(\.id))
            expanded = nil
            return true
        }
        guard modifiers.isEmpty else { return false }
        if !reviewing, event.keyCode == 49, let id = selection.first ?? peers(browse.tab).first?.id {
            toggle(id, ids: [], flags: [])
            browse.rowAnchor = id
            return true
        }
        guard event.keyCode == 125 || event.keyCode == 126 else { return false }
        if reviewing { advance(event.keyCode == 125 ? 1 : -1); return true }
        let focus = focusPeers && !browser.listOpen && browse.tab != .conflicts
        let ids = focus ? peers(browse.tab).map(\.id) : rows.map(\.id)
        guard !ids.isEmpty else { return false }
        let index = ids.firstIndex { $0 == (focus ? selection.first : browse.subject) }
        let id = ids[event.keyCode == 125 ? min((index ?? -1) + 1, ids.count - 1) : max((index ?? 1) - 1, 0)]
        if focus {
            selection = [id]
            if expanded != nil { expanded = id }
            browse.rowAnchor = id
        } else {
            let floating = browser.listOpen
            select(id)
            browser.listOpen = floating
            browse.listAnchor = id
        }
        return true
    }
}

// Key commands stay local to the visible page and leave the AppKit field editor alone.
struct RelationshipKeys: NSViewRepresentable {
    let store: RelationshipManagementStore
    @Environment(\.rootToolbarGlass) private var glass
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) { view.store = store; view.glass = glass }
    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: NSView {
        weak var store: RelationshipManagementStore?
        weak var glass: RootToolbarGlass?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil, !self.isHiddenOrHasHiddenAncestor,
                      let layout = self.glass?.layout, layout.group(for: "relation-filter") == .relationSort,
                      !(window.firstResponder is NSTextView), let store = self.store else { return event }
                return store.handle(event, compact: layout.items.contains("relation-picker")) ? nil : event
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
