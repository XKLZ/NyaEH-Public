import AppKit
import SwiftUI

struct SettingsView: View {
    let preferences: AppPreferences
    let store: MaintenanceStore
    let localHighlightServer: LocalHighlightServerController
    let updateManager: UpdateManager?
    @Bindable var navigation: SettingsNavigation
    let development: Bool
    var files: LibraryFileStore?
    @State private var connections = SettingsConnectionTests()
    @State private var backupState = BackupSettingsState()
    @State private var inspectedRecommendations = false
    @FocusState private var searching: Bool

    private var localizer: AppLocalizer { preferences.localizer }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 4) {
                searchField
                SettingsSidebar(localizer: localizer, selection: navigation.search.isEmpty ? navigation.page : nil) { page in
                    searching = false
                    navigation.open(page)
                }
            }
            .frame(minWidth: 202, idealWidth: 202)
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(202)
        } detail: {
            Group {
                if navigation.search.isEmpty {
                    settingsForm
                } else {
                    searchResults
                }
            }
            .navigationTitle(localizer.string(navigation.search.isEmpty ? navigation.page.title : .settingsMatches))
            .environment(\.defaultMinListRowHeight, 44)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 730, idealWidth: 860, maxWidth: .infinity,
               minHeight: 500, idealHeight: 640, maxHeight: .infinity)
        .background { SettingsWindowResizeSupport().allowsHitTesting(false) }
        .onChange(of: navigation.page, initial: true) { _, page in
            if page == .backups { backupState.visit() }
            guard page == .recommendations || page == .advanced, !inspectedRecommendations else { return }
            inspectedRecommendations = true
            store.catalog.refreshSemanticTitleVectorStats()
            if development && !store.isUpdatingCoverVectors { store.catalog.refreshCoverVectorStats() }
        }
        .onReceive(NotificationCenter.default.publisher(for: BackupInventory.didChange).receive(on: RunLoop.main)) { _ in
            backupState.inventoryChanged()
        }
        .task(id: backupState.revision) { [revision = backupState.revision] in
            guard revision > 0, revision == backupState.revision else { return }
            await backupState.reload(from: store.backups)
        }
        .onChange(of: preferences.galleryMetadataFetchConfiguration) { _, _ in connections.cancel() }
        .onChange(of: store.semanticTitleVectorStats.isReady) { wasReady, ready in
            if ready && !wasReady && preferences.isSemanticSeriesRecommendationEnabled {
                store.catalog.refreshCollectionRecommendations(useSemanticSimilarity: true, localizer: localizer)
            }
        }
        .onDisappear {
            inspectedRecommendations = false
            backupState = BackupSettingsState()
            navigation.query = ""
            navigation.clearTarget()
            connections.cancel()
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(localizer.string(.settingsSearch), text: $navigation.query)
                .textFieldStyle(.plain)
                .focused($searching)
                .accessibilityIdentifier("settings.search")
                .onExitCommand { navigation.query = "" }
                .onChange(of: navigation.query) { _, value in
                    if !value.isEmpty { navigation.clearTarget() }
                }
            if !navigation.query.isEmpty {
                Button { navigation.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizer.string(.advancedSearchClear))
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(.quaternary, in: .rect(cornerRadius: 10))
        .padding(.horizontal, 10).padding(.top, 7)
    }

    private var searchResults: some View {
        let matches = SettingsPage.allCases.compactMap { page -> [SettingsItem]? in
            let hits = page.items(development: development, updates: updateManager != nil)
                .filter { $0.matches(navigation.search, localizer: localizer) }
            return hits.isEmpty ? nil : hits
        }
        return Form {
            ForEach(matches, id: \.first?.page) { group in
                if let page = group.first?.page {
                    Section(localizer.string(page.title)) {
                        ForEach(group) { item in
                            Button {
                                searching = false
                                navigation.open(page, item: item)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(localizer.string(item.key))
                                        if let shortcut = item.shortcut {
                                            Text(localizer.string(shortcut.scope.title) + " · " +
                                                 localizer.string(shortcut.hint ?? shortcut.group))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if let shortcut = item.shortcut {
                                        ShortcutKeycaps(shortcut: shortcut, localizer: localizer)
                                    }
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 32).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("settings.result." + item.id)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if matches.isEmpty {
                ContentUnavailableView(localizer.string(.settingsEmpty), systemImage: "magnifyingglass")
            }
        }
    }

    private var settingsForm: some View {
        ScrollViewReader { proxy in
            Form { pageContent }
                .formStyle(.grouped)
                .environment(\.settingsHighlight, navigation.target)
                .task(id: navigation.target) {
                    guard let target = navigation.target else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(target, anchor: .center)
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    if navigation.target == target { navigation.clearTarget() }
                }
        }
        .id(navigation.page)
    }

    @ViewBuilder private var pageContent: some View {
        switch navigation.page {
        case .general:
            GeneralSettingsPane(preferences: preferences, localizer: localizer)
        case .cards:
            CardSettingsPane(preferences: preferences, localizer: localizer)
        case .reading:
            ReadingSettingsPane(preferences: preferences, localizer: localizer)
        case .privacy:
            CoverPrivacySettings(preferences: preferences, localizer: localizer)
        case .shortcuts:
            ShortcutSettingsPane(navigation: navigation, localizer: localizer)
        case .location:
            LibrarySettingsPane(preferences: preferences, store: store, localizer: localizer, files: files)
        case .metadata:
            MetadataSettingsPane(preferences: preferences, store: store, localizer: localizer)
        case .recommendations:
            RecommendationSettingsPane(preferences: preferences, store: store, localizer: localizer)
        case .backups:
            BackupSettingsSection(store: store, localizer: localizer, state: backupState)
        case .network:
            NetworkSettingsPane(preferences: preferences, localizer: localizer, navigation: navigation, tests: connections)
        case .browser:
            BrowserSettingsPane(preferences: preferences, localHighlightServer: localHighlightServer, localizer: localizer)
        case .advanced:
            AdvancedSettingsPane(preferences: preferences, store: store, localizer: localizer,
                                 navigation: navigation, development: development)
        case .about:
            AboutSettingsPane(localizer: localizer, updateManager: updateManager)
        }
    }
}

// A macOS sidebar List takes its selection color and row height from system settings.
// Keep the native split view but draw the buttons with the app's own accent.
private struct SettingsSidebar: View {
    let localizer: AppLocalizer
    let selection: SettingsPage?
    let select: (SettingsPage) -> Void
    @Environment(\.nyaehAccentColor) private var accent
    @Environment(\.self) private var environment
    @FocusState private var focused: SettingsPage?
    @State private var hovered: SettingsPage?

    private var selectedInk: Color {
        let color = accent.resolve(in: environment)
        return BookCardMetrics.prefersDarkInk(linearRed: color.linearRed, green: color.linearGreen,
                                              blue: color.linearBlue) ? .black : .white
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(SettingsSection.allCases, id: \.self) { section in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(localizer.string(section.title))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 9).frame(minHeight: 20)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(section.pages) { page in row(page) }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .onChange(of: selection, initial: true) { _, page in
                if let page { proxy.scrollTo(page) }
            }
            .onMoveCommand { direction in
                guard let current = focused ?? selection,
                      let index = SettingsPage.allCases.firstIndex(of: current),
                      direction == .up || direction == .down else { return }
                let next = index + (direction == .up ? -1 : 1)
                guard SettingsPage.allCases.indices.contains(next) else { return }
                focused = SettingsPage.allCases[next]
                select(SettingsPage.allCases[next])
            }
        }
    }

    private func row(_ page: SettingsPage) -> some View {
        let selected = page == selection
        return Button { select(page) } label: {
            HStack(spacing: 8) {
                Image(systemName: page.symbol.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 21, height: 21)
                    .background(page.symbol.color.gradient, in: .rect(cornerRadius: 5))
                    .accessibilityHidden(true)
                Text(localizer.string(page.title))
                    .foregroundStyle(selected ? selectedInk : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(selected ? accent : Color.primary.opacity(hovered == page ? 0.07 : 0), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused, equals: page)
        .onHover { inside in
            if inside { hovered = page } else if hovered == page { hovered = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings.page." + page.rawValue)
        .id(page)
    }
}

// The native Settings scene can omit the resizable style even with contentMinSize.
// Leave sizing and placement to SwiftUI, and only opt this window into edge resizing.
private struct SettingsWindowResizeSupport: NSViewRepresentable {
    func makeNSView(context: Context) -> Attachment { Attachment() }
    func updateNSView(_ view: Attachment, context: Context) {}

    final class Attachment: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !window.styleMask.contains(.resizable) else { return }
            window.styleMask.insert(.resizable)
        }
    }
}

private extension SettingsPage {
    var symbol: (name: String, color: Color) {
        switch self {
        case .general: ("gearshape.fill", .gray)
        case .cards: ("rectangle.grid.2x2.fill", .indigo)
        case .reading: ("book.fill", .orange)
        case .privacy: ("eye.slash.fill", .teal)
        case .shortcuts: ("keyboard", .gray)
        case .location: ("folder.fill", .blue)
        case .metadata: ("tag.fill", .purple)
        case .recommendations: ("sparkles", .indigo)
        case .backups: ("clock.arrow.circlepath", .green)
        case .network: ("globe", .blue)
        case .browser: ("safari.fill", .cyan)
        case .advanced: ("slider.horizontal.3", .gray)
        case .about: ("info.circle.fill", .blue)
        }
    }
}

extension EnvironmentValues {
    @Entry var settingsHighlight: L10nKey? = nil
}

private struct SettingsAnchor: ViewModifier {
    let key: L10nKey
    @Environment(\.settingsHighlight) private var highlight
    @Environment(\.nyaehAccentColor) private var accent

    func body(content: Content) -> some View {
        content
            .frame(minHeight: 24)
            .background {
                if highlight == key {
                    RoundedRectangle(cornerRadius: 7).fill(accent.opacity(0.19))
                        .padding(-5).allowsHitTesting(false)
                }
            }
            .accessibilityIdentifier("settings.item." + key.rawValue)
    }
}

extension View {
    func setting(_ key: L10nKey) -> some View { modifier(SettingsAnchor(key: key)).id(key) }
}
