import SwiftUI

struct LibraryFileNavigationToolbar: ToolbarContent {
    let files: LibraryFileStore
    let preferences: AppPreferences
    let pathWidth: CGFloat
    let background: Visibility

    var body: some ToolbarContent {
        ToolbarItem(id: "file-back", placement: MainWindowToolbarLayout.actionPlacement) {
            historyButton(back: true)
                .overlay(alignment: .trailing) { Rectangle().fill(.secondary.opacity(0.5)).frame(width: 1, height: 17).allowsHitTesting(false) }
        }.sharedBackgroundVisibility(background)
        ToolbarItem(id: "file-forward", placement: MainWindowToolbarLayout.actionPlacement) {
            historyButton(back: false)
        }.sharedBackgroundVisibility(background)
        ToolbarSpacer(.fixed, placement: MainWindowToolbarLayout.actionPlacement)
        ToolbarItem(id: "file-path", placement: MainWindowToolbarLayout.actionPlacement) {
            LibraryFileBreadcrumbs(files: files, width: pathWidth, localizer: preferences.localizer)
        }.sharedBackgroundVisibility(background)
    }

    private func historyButton(back: Bool) -> some View {
        let item = back ? "file-back" : "file-forward"
        let title = preferences.localizer.string(back ? .back : .filesForward)
        return Button { files.travel(backwards: back) } label: {
            RootToolbarMark.symbol(back ? "chevron.left" : "chevron.right").label(title, item: item)
        }
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: item))
        .disabled(files.plan == nil || files.editingName || (back ? files.back : files.forward).isEmpty)
        .help(title).accessibilityIdentifier(item)
    }
}

struct LibraryFileToolbar: ToolbarContent {
    let group: RootToolbarGroup
    let files: LibraryFileStore
    let preferences: AppPreferences
    let space: LibraryToolbarSpace
    let background: Visibility

    var body: some ToolbarContent {
        ForEach(group.items, id: \.self) { item in
            ToolbarItem(id: item, placement: MainWindowToolbarLayout.actionPlacement) {
                LibraryToolbarControl(id: item, files: files, preferences: preferences, space: space)
                    .accessibilityIdentifier(item)
            }
            .sharedBackgroundVisibility(background)
        }
    }
}

// Each native toolbar item hosts its own SwiftUI root. Read the observable
// values inside that view, so changes update the face and the transition art.
private struct LibraryToolbarControl: View {
    let id: String
    @Bindable var files: LibraryFileStore
    @Bindable var preferences: AppPreferences
    let space: LibraryToolbarSpace
    private var l: AppLocalizer { preferences.localizer }

    var body: some View {
        switch id {
        case "file-list", "file-grid":
            let grid = id == "file-grid"
            button(id, grid ? .filesGrid : .filesList, grid ? "square.grid.2x2" : "list.bullet",
                   selected: grid == preferences.libraryFileGrid) { preferences.libraryFileGrid = grid }
                .disabled(files.editingName)
        case "file-view-menu":
            menu(id, .filesView, .choice(preferences.libraryFileGrid ? "square.grid.2x2" : "list.bullet"), value: preferences.libraryFileGrid ? .filesGrid : .filesList) {
                Picker(l.string(.filesView), selection: $preferences.libraryFileGrid) {
                    Label(l.string(.filesList), systemImage: "list.bullet").tag(false)
                    Label(l.string(.filesGrid), systemImage: "square.grid.2x2").tag(true)
                }.pickerStyle(.inline).labelsHidden()
            }.disabled(files.editingName)
        case "file-query":
            LibraryToolbarSearchField(files: files, placeholder: l.string(.search))
                .frame(width: space.wide ? 160 : 119, height: 36)
                .modifier(RootToolbarLabelMask())
                .modifier(RegisterToolbarArtwork(item: id, mark: .symbol("magnifyingglass")))
        case "file-search":
            button(id, .search, "magnifyingglass", selected: !files.query.isEmpty) { files.requestSearch() }
        case "file-sort":
            menu(id, .filesSort, .choice(files.sort.symbol), value: files.sort.title) {
                Picker(l.string(.filesSort), selection: $files.sort) {
                    ForEach(LibraryFileStore.Sort.allCases, id: \.self) { sort in
                        Label(l.string(sort.title), systemImage: sort.symbol).tag(sort)
                    }
                }.pickerStyle(.inline).labelsHidden()
            }
        case "file-direction":
            ToolbarSortDirectionButton(rootItem: id, direction: Binding(
                get: { files.ascending ? .ascending : .descending },
                set: { files.ascending = $0 == .ascending }), localizer: l)
        case "file-more":
            menu(id, .managementMoreActions, .symbol("ellipsis")) {
                Button { files.editRequest = UUID() } label: { Label(l.string(.filesNew), systemImage: "folder.badge.plus") }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!files.canEdit)
                Button { files.copyRequest = UUID() } label: { Label(l.string(.filesCopyIn), systemImage: "square.and.arrow.down") }
                    .disabled(!files.canEdit)
                Divider()
                Menu(l.string(.type)) {
                    Picker(l.string(.type), selection: $files.filter) {
                        ForEach(LibraryFileStore.Filter.allCases, id: \.self) { scope in
                            Text(l.string(scope.title)).tag(scope)
                        }
                    }.pickerStyle(.inline).labelsHidden()
                }.menuStyle(.automatic)
                Divider()
                Toggle(l.string(.filesRecursive), isOn: $files.recursive)
                Toggle(l.string(.filesHidden), isOn: $files.hidden)
            }
        case "file-preview":
            let visible = space.compactPreview ? files.compactInspectorOpen : preferences.libraryFileInspectorVisible
            button(id, .filesInspector, "sidebar.right", selected: visible) { files.inspectorRequest = UUID() }
                .disabled(files.rootURL == nil)
        default: EmptyView()
        }
    }

    private func button(_ id: String, _ key: L10nKey, _ symbol: String, selected: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RootToolbarMark.symbol(symbol).label(l.string(key), item: id, selected: selected)
        }
        .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, rootItem: id))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(l.string(key))
    }

    private func menu<Items: View>(_ id: String, _ key: L10nKey, _ mark: RootToolbarMark, value: L10nKey? = nil,
                                  @ViewBuilder content: () -> Items) -> some View {
        Menu {
            content().buttonStyle(.automatic).labelStyle(.titleAndIcon)
        } label: {
            mark.label(l.string(key), item: id)
        }
        .menuStyle(.button)
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: id))
        .menuIndicator(.hidden).tint(.primary).help(l.string(value ?? key))
        .accessibilityValue(value.map { l.string($0) } ?? "")
        .accessibilityLabel(l.string(key))
    }
}

extension LibraryFileStore.Sort {
    var symbol: String {
        switch self {
        case .name: "character.text.justify"
        case .size: "scalemass"
        case .modified: "clock.badge"
        case .kind: "xmark.triangle.circle.square"
        }
    }

    var title: L10nKey {
        switch self {
        case .name: .filesName
        case .modified: .filesModified
        case .size: .fileSize
        case .kind: .type
        }
    }
}
