import SwiftUI
import UniformTypeIdentifiers

struct LibraryFileManagementView: View {
    @Bindable var store: LibraryFileStore
    @Bindable var preferences: AppPreferences
    var isVisible = true
    let onSelect: (LibraryBook) -> Void
    let onRead: (LibraryBook) -> Void
    let onImport: () -> Void

    @State private var showingReport = false
    @State private var editor: NameEditor?
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @FocusState private var browserFocused: Bool
    @State private var pickingFiles = false
    @State private var pickingRoot = false
    @State private var compactLayout = false
    @State private var anchor: String?
    private var l: AppLocalizer { preferences.localizer }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < LibraryToolbarSpace.inspectorThreshold
            VStack(spacing: 0) {
                if store.catalog.needsFileRecovery { LibraryFileRecoveryBanner(store: store, l: l, visible: isVisible) }
                if let issue = store.connectionIssue {
                    ContentUnavailableView {
                        Label(l.string(issue.key), systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(verbatim: store.savedPath ?? "").textSelection(.enabled)
                    } actions: {
                        Button(l.string(.filesReconnect)) { store.refresh(preferences) }
                            .disabled(!store.canRefresh).buttonStyle(.borderedProminent)
                        if issue == .permission {
                            Button(l.string(.filesGrant)) { pickingRoot = true }
                        }
                    }
                } else if store.rootURL == nil && (store.savedPath != nil || store.loading) {
                    VStack(spacing: 12) {
                        ProgressView(l.string(.filesConnecting))
                        Button(l.string(.cancel)) { store.cancelConnection() }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.rootURL == nil {
                    ContentUnavailableView {
                        Label(l.string(.libraryNotSelected), systemImage: "folder.badge.questionmark")
                    } actions: {
                        Button(l.string(.selectLibrary)) { pickingRoot = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    LibraryFilePanels(preferences: preferences, files: store, width: geometry.size.width) {
                        outline
                    } browser: {
                        browser
                    } inspector: {
                        if isVisible { LibraryFileInspector(store: store, items: store.selected, l: l, onSelect: onSelect, onRead: onRead) }
                    } status: {
                        LibraryFileStatus(store: store, preferences: preferences, showingReport: $showingReport, onImport: onImport)
                    }
                }
            }
            .onChange(of: store.inspectorRequest) { _, _ in toggleInspector(compact) }
            .onChange(of: compact, initial: true) { _, isCompact in
                compactLayout = isCompact
                store.compactInspectorOpen = false
            }
            .background { LibraryFileShortcuts(files: store) }
            .onKeyPress(phases: .down) { handle($0, compact: compact) }
        }
        .background { LibraryDropGeometry() }
        .coordinateSpace(name: "library-files")
        .environment(\.coverPrivacyRule, preferences.coverPrivacy.rule(for: nil))
        .onChange(of: isVisible, initial: true) { _, value in store.setVisible(value) }
        .onChange(of: preferences.libraryAccess, initial: true) { _, _ in store.configure(preferences) }
        .onChange(of: store.catalog.derivedDataRevision, initial: true) { _, _ in store.updateIndex() }
        .onChange(of: store.editRequest) { editName(nil) }
        .onChange(of: store.copyRequest) { pickingFiles = true }
        .onChange(of: store.rootURL) { cancelName() }
        .onDisappear {
            store.setVisible(false)
            cancelName()
            store.compactInspectorOpen = false
            store.focusSearch = nil
            store.searchExpanded = false
        }
        .task(id: isVisible ? store.revision : nil) {
            if isVisible { await store.load() }
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
            do { store.add(try result.get(), to: store.directory) } catch { store.report(error) }
        }
        .fileImporter(isPresented: $pickingRoot, allowedContentTypes: [.folder]) { result in
            do {
                let url = try result.get()
                if store.savedPath != nil { try store.authorizeOriginal(url, preferences: preferences) }
                else { try preferences.setLibraryRoot(url: url) }
            } catch { store.report(error) }
        }
        .sheet(isPresented: Binding(get: { store.review != nil }, set: { if !$0 { store.cancelReview() } })) {
            if let review = store.review { LibraryFileReviewView(store: store, review: review, l: l) }
        }
        .sheet(isPresented: $showingReport) {
            if let result = store.outcome { LibraryFileReportView(result: result, l: l) }
        }
        .alert(l.string(.filesManager), isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button(l.string(.close), role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    private func tool(_ key: L10nKey, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Label(l.string(key), systemImage: symbol) }
            .labelStyle(.iconOnly).help(l.string(key))
    }

    private var outline: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(store.tree) { item in
                    let node = item.node
                    HStack(spacing: 5) {
                        tool(.filesDirectories, store.expanded.contains(node.path) ? "chevron.down" : "chevron.right") {
                            store.toggle(node.path)
                        }.buttonStyle(.plain).font(.caption).frame(width: 14)
                        if editor?.tree == true && editor?.item?.id == node.id {
                            nameField
                        } else {
                            Button { store.go(node.path) } label: {
                                HStack {
                                    Image(systemName: "folder.fill").foregroundStyle(.tint)
                                    Text(node.name).lineLimit(1).truncationMode(.middle).help(node.name)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, CGFloat(min(item.depth, 5) * 12)).padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .background(store.directory == node.path ? Color.accentColor.opacity(0.16) : .clear, in: .rect(cornerRadius: 6))
                    .modifier(FileDrop(store: store, destination: node.mutable ? node.path : nil))
                    .contextMenu { actions([node], tree: true) }
                }
            }.padding(8)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var browser: some View {
        Group {
            if let error = store.listingError {
                ContentUnavailableView {
                    Label(l.string(.filesUnavailable), systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button(l.string(.filesUp)) { store.go(FilePath.parent(store.directory)) }
                        .disabled(store.directory == store.root)
                }
            } else if store.entries.isEmpty && editor == nil && (!store.query.isEmpty || store.filter != .all) {
                ContentUnavailableView(l.string(.advancedSearchNoResults), systemImage: "magnifyingglass")
            } else if store.entries.isEmpty && editor == nil {
                ContentUnavailableView {
                    Label(l.string(.filesEmpty), systemImage: "folder")
                } description: { Text(l.string(.filesHere)) }
            } else if preferences.libraryFileGrid {
                icons
            } else {
                // Native List claims mouse drags for range selection before a row can move.
                rows
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu { actions([]) }
        .modifier(FileDrop(store: store, destination: store.directory))
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    if editor?.isNew == true {
                        HStack {
                            Image(systemName: "folder.fill").foregroundStyle(.tint).font(.title2).frame(width: 28)
                            nameField
                        }.padding(6).id("new-folder")
                    }
                    ForEach(store.entries) { item in
                        if editing(item) {
                            HStack { symbol(item).font(.title2).frame(width: 28); nameField }.padding(6)
                        } else {
                            row(item)
                                .padding(.horizontal, 6).padding(.vertical, 4)
                                .background(store.selection.contains(item.id) ? Color.accentColor.opacity(0.18) : .clear,
                                            in: .rect(cornerRadius: 6))
                                .contentShape(Rectangle())
                                .accessibilityIdentifier(store.detailRevealID == item.id ? "detail.management.file" : "library.file")
                                .gesture(selectionGesture(item))
                                .contextMenu { actions(group(item)) }
                                .modifier(FileDrag(store: store, item: item))
                        }
                    }
                }.padding(8)
            }.focusable().focusEffectDisabled().focused($browserFocused)
            .onChange(of: store.detailRevealID, initial: true) { _, id in
                if let id, store.selection.contains(id) { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: editor?.isNew) { _, new in if new == true { proxy.scrollTo("new-folder", anchor: .top) } }
        }
    }

    private func row(_ item: LibraryFileEntry) -> some View {
        HStack(spacing: 8) {
            symbol(item).font(.title2).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if store.searchingSubfolders {
                    Text(FilePath.parent(item.path)).lineLimit(1).truncationMode(.head).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if store.index[item.source] != nil { Image(systemName: "books.vertical").help(l.string(.filesIndexed)) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Text(item.sizeText).frame(width: 72, alignment: .trailing)
                    Text(item.dateText).frame(width: 140, alignment: .trailing)
                }.fixedSize()
                Text(item.sizeText).fixedSize()
                Color.clear.frame(width: 0)
            }.font(.caption).foregroundStyle(.secondary)
        }
        .frame(minHeight: 31).contentShape(Rectangle()).help(item.path)
    }

    private var icons: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 10) {
                    if editor?.isNew == true {
                        VStack {
                            Image(systemName: "folder.fill").foregroundStyle(.tint).font(.system(size: 48)).frame(height: 92)
                            nameField
                        }.id("new-folder")
                    }
                    ForEach(store.entries) { item in
                        if editing(item) {
                            VStack { icon(item); nameField }
                        } else {
                            VStack {
                                icon(item)
                                Text(item.name).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: 146).padding(4)
                            .background(store.selection.contains(item.id) ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 9))
                            .contentShape(Rectangle()).help(item.path)
                            .accessibilityIdentifier(store.detailRevealID == item.id ? "detail.management.file" : "library.file")
                            .gesture(selectionGesture(item))
                            .contextMenu { actions(group(item)) }
                            .modifier(FileDrag(store: store, item: item))
                            .anchorPreference(key: LibraryIconBounds.self, value: .bounds) { [item.id: $0] }
                        }
                    }
                }.padding(12)
                .backgroundPreferenceValue(LibraryIconBounds.self) { bounds in
                    LibraryIconSelection(bounds: bounds, selection: $store.selection)
                }
            }.focusable().focusEffectDisabled().focused($browserFocused)
            .onChange(of: store.detailRevealID, initial: true) { _, id in
                if let id, store.selection.contains(id) { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: editor?.isNew) { _, new in if new == true { proxy.scrollTo("new-folder", anchor: .top) } }
        }
    }

    @ViewBuilder private func icon(_ item: LibraryFileEntry) -> some View {
        if let book = store.index[item.source], book.coverPath != nil {
            BookCoverThumbnail(book: book, width: 76, height: 92, cornerRadius: 5, fitsEntireImage: true)
        } else { symbol(item).font(.system(size: 48)).frame(height: 92) }
    }

    private func symbol(_ item: LibraryFileEntry) -> some View {
        Image(systemName: item.isFolder ? "folder.fill" : item.kind == .archive ? "doc.zipper" : item.kind == .restricted ? "lock.doc" : "doc")
            .foregroundStyle(item.isFolder ? Color.accentColor : Color.secondary)
    }

    @ViewBuilder private func actions(_ items: [LibraryFileEntry], tree: Bool = false) -> some View {
        if let first = items.first {
            if items.count == 1 {
                Button(l.string(.filesOpen)) { open(first) }
                if let book = store.index[first.source] { Button(l.string(.cardDirectRead)) { onRead(book) } }
            }
            Button(l.string(.managementShowInFinder)) { store.reveal(items) }
                .disabled(items.contains { $0.source.isEmpty || $0.change == .copy || $0.kind == .restricted })
            Button(l.string(.filesPath)) {
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
            }
            if store.canEdit && items.allSatisfy({ $0.mutable && $0.path != store.root }) {
                Divider()
                if items.count == 1 { Button(l.string(.filesRename)) { editName(first, tree: tree) } }
                Menu(l.string(.filesMoveTo)) {
                    ForEach(store.tree) { branch in
                        Button(String(repeating: "  ", count: branch.depth) + branch.node.name) {
                            store.move(items, to: branch.node.path)
                        }.disabled(!branch.node.mutable)
                    }
                }
                Button(l.string(.moveToTrash), role: .destructive) { store.trash(items) }
            }
        }
        if store.canEdit {
            Divider()
            Button(l.string(.filesNew)) { editName(nil) }
            Button(l.string(.filesCopyIn)) { pickingFiles = true }
        }
    }

    private struct NameEditor {
        let item: LibraryFileEntry?
        let tree: Bool
        var isNew: Bool { item == nil }
    }

    @State private var nameSelection: TextSelection?

    private func editing(_ item: LibraryFileEntry) -> Bool {
        editor?.tree == false && editor?.item?.id == item.id
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                TextField(l.string(.filesName), text: $name, selection: $nameSelection)
                    .focused($nameFocused)
                    .onSubmit { saveName() }
                    .onExitCommand { cancelName() }
                    .task {
                        await Task.yield()
                        guard !Task.isCancelled, editor != nil else { return }
                        nameFocused = true
                        nameSelection = TextSelection(range: name.startIndex..<name.endIndex)
                    }
                    .onChange(of: nameFocused) { _, focused in if !focused { cancelName() } }
                if let item = editor?.item, !item.isFolder {
                    Text("." + (item.name as NSString).pathExtension).foregroundStyle(.secondary)
                }
            }
            if (try? FilePath.checkName(name)) == nil {
                Text(l.string(.filesInvalidName)).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func editName(_ item: LibraryFileEntry?, tree: Bool = false) {
        guard store.canEdit else { return }
        if let item {
            guard item.mutable, item.path != store.root else { return }
            name = item.isFolder ? item.name : (item.name as NSString).deletingPathExtension
        } else {
            name = l.string(.filesUntitled)
            store.query = ""
            store.filter = .all
        }
        editor = NameEditor(item: item, tree: tree)
        store.editingName = true
    }

    private func cancelName() {
        guard editor != nil else { return }
        nameFocused = false
        editor = nil
        store.editingName = false
        browserFocused = true
    }

    private func saveName() {
        guard let editor, (try? FilePath.checkName(name)) != nil else { return }
        cancelName()
        if let item = editor.item { store.rename(item, to: name) }
        else { store.create(name) }
    }

    // Match modifiers on the click itself. A single click may be delivered after the
    // double-click interval, when the user has already released Shift or Command.
    private func selectionGesture(_ item: LibraryFileEntry) -> some Gesture {
        let extend = TapGesture().modifiers(.shift).onEnded { select(item, keys: .shift) }
        let toggle = TapGesture().modifiers(.command).onEnded { select(item, keys: .command) }
        let activate = TapGesture(count: 2).onEnded { open(item) }
        let single = TapGesture().onEnded { select(item, keys: []) }
        return extend.exclusively(before: toggle).exclusively(before: activate.exclusively(before: single))
    }

    private func select(_ node: LibraryFileEntry, keys: EventModifiers) {
        if keys.contains(.shift), let a = store.entries.firstIndex(where: { $0.id == anchor }),
           let b = store.entries.firstIndex(of: node) {
            store.selection = Set(store.entries[min(a,b)...max(a,b)].map(\.id))
        } else {
            if keys.contains(.command) {
                if !store.selection.insert(node.id).inserted { store.selection.remove(node.id) }
            } else { store.selection = [node.id] }
            anchor = node.id
        }
    }

    private func group(_ item: LibraryFileEntry) -> [LibraryFileEntry] {
        store.selection.contains(item.id) ? store.selected : [item]
    }

    private func open(_ item: LibraryFileEntry) {
        guard !store.editingName else { return }
        if item.isFolder { store.go(item.path) }
        else if let book = store.index[item.source] { onSelect(book) }
        else {
            store.selection = [item.id]
            if compactLayout { store.compactInspectorOpen = true }
            else { preferences.libraryFileInspectorVisible = true }
        }
    }

    private func toggleInspector(_ compact: Bool) {
        if compact { store.compactInspectorOpen.toggle() } else { preferences.libraryFileInspectorVisible.toggle() }
    }

    private func handle(_ key: KeyPress, compact: Bool) -> KeyPress.Result {
        guard !store.editingName, !(NSApp.keyWindow?.firstResponder is NSTextView), !store.working else { return .ignored }
        let command = key.modifiers.contains(.command)
        let items = store.selected
        switch key.key {
        case .escape where !store.query.isEmpty: store.query = ""
        case .upArrow where command: store.go(FilePath.parent(store.directory))
        case .downArrow where command && items.count == 1: open(items[0])
        case .space where !command: toggleInspector(compact)
        case "a" where command: store.selection = Set(store.entries.map(\.id))
        case .return where store.canEdit && items.count == 1 && items[0].mutable: editName(items[0])
        default: return .ignored
        }
        return .handled
    }
}

private struct LibraryIconBounds: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// The gesture starts only in grid gaps, leaving file drags on the icons untouched.
private struct LibraryIconSelection: View {
    let bounds: [String: Anchor<CGRect>]
    @Binding var selection: Set<String>
    @State private var rectangle: CGRect?
    @State private var initial = Set<String>()

    var body: some View {
        GeometryReader { proxy in
            Color.clear.contentShape(Rectangle())
                .onTapGesture { selection = [] }
                .gesture(DragGesture(minimumDistance: 4).onChanged { event in
                    if rectangle == nil { initial = NSApp.currentEvent?.modifierFlags.contains(.command) == true ? selection : [] }
                    let area = CGRect(origin: event.startLocation, size: event.translation).standardized
                    rectangle = area
                    selection = initial.union(bounds.compactMap { id, anchor in
                        area.intersects(proxy[anchor]) ? id : nil
                    })
                }.onEnded { _ in rectangle = nil })
            if let rectangle {
                Rectangle().fill(Color.accentColor.opacity(0.12))
                    .overlay { Rectangle().stroke(Color.accentColor, lineWidth: 1) }
                    .frame(width: rectangle.width, height: rectangle.height)
                    .position(x: rectangle.midX, y: rectangle.midY).allowsHitTesting(false)
            }
        }
    }
}

extension LibraryFileStore.Filter {
    var title: L10nKey {
        switch self {
        case .all: .importInboxFilterAll
        case .archive: .filesArchive
        case .folder: .filesFolder
        case .other: .filesOther
        case .indexed: .filesIndexed
        case .unindexed: .filesUnindexed
        }
    }
}

extension LibraryFileEntry {
    var sizeText: String { isFolder ? "—" : ByteCountFormatter.string(fromByteCount: identity.bytes, countStyle: .file) }
    var dateText: String {
        identity.modified == 0 ? "—" : Date(timeIntervalSince1970: identity.modified).formatted(date: .abbreviated, time: .shortened)
    }
}
