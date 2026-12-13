import SwiftUI

struct ResourceObjectList: View {
    let store: ResourceManagementStore
    let browser: ResourceBrowserState
    let grid: Bool
    let compact: Bool
    let localizer: AppLocalizer
    @FocusState private var focused: Bool
    private var constrained: Bool { !store.query.isEmpty || store.filter != .all }

    var body: some View {
        VStack(spacing: 0) {
            if store.isLoading && store.rows.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.rows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: constrained ? "magnifyingglass" : "photo.on.rectangle.angled")
                        .font(.title).foregroundStyle(.secondary)
                    Text(localizer.string(constrained ? .advancedSearchNoResults : .resourceUIEmpty))
                        .multilineTextAlignment(.center)
                    if constrained {
                        Button(localizer.string(.resourceUIReset)) { store.query = ""; store.filter = .all }
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ResourceObjectScroller(store: store, browser: browser, section: store.section, grid: grid,
                                       localizer: localizer, choose: { id in
                    focused = true
                    store.select(id)
                    if compact { browser.listOpen = false }
                })
                .id(store.section)
                .focusable()
                .focused($focused)
                .onKeyPress(keys: [.upArrow, .downArrow, .return]) { key in
                    guard key.modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
                          !store.busyEditing, !store.rows.isEmpty else { return .ignored }
                    if key.key == .return {
                        if compact { browser.listOpen = false }
                        return .handled
                    }
                    let rows = store.rows
                    let current = rows.firstIndex { $0.id == store.selectedID }
                    let next = key.key == .upArrow ? (current ?? rows.endIndex) - 1 : (current ?? -1) + 1
                    if rows.indices.contains(next) { store.select(rows[next].id) }
                    return .handled
                }
            }
            footer
        }
        .onChange(of: browser.listFocusRequest) { _, _ in focused = true }
        .onAppear { if compact && !browser.searchExpanded { focused = true } }
        .accessibilityIdentifier("resource-objects")
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("\(localizer.string(store.section == .works ? .tagCategoryWork : .tagCategoryCharacter)) \(store.rows.count)")
                .lineLimit(1).monospacedDigit().layoutPriority(1)
                .accessibilityIdentifier("resource-count")
            Spacer(minLength: 2)
            if store.isChecking {
                ProgressView().controlSize(.mini)
                    .help(localizer.string(.resourceUIChecking)).accessibilityLabel(localizer.string(.resourceUIChecking))
            }
            if constrained {
                Button {
                    store.query = ""
                    store.filter = .all
                } label: {
                    HStack(spacing: 4) {
                        Text(store.filter == .all ? store.query : localizer.string(store.filter.uiTitle)).lineLimit(1)
                        Image(systemName: "xmark.circle.fill")
                    }
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(.tint.opacity(0.13), in: .capsule)
                }
                .buttonStyle(.plain)
                .help(localizer.string(.resourceUIReset))
                .accessibilityLabel(localizer.string(.resourceUIReset))
                .accessibilityIdentifier("resource-reset")
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
    }
}

private struct ResourceObjectScroller: View {
    let store: ResourceManagementStore
    let browser: ResourceBrowserState
    let section: ResourceSection
    let grid: Bool
    let localizer: AppLocalizer
    let choose: (Tag.DatabaseID) -> Void
    @State private var leading: Tag.DatabaseID?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [grid ? GridItem(.adaptive(minimum: 93), spacing: 6) : GridItem(.flexible())],
                          spacing: grid ? 8 : 3) {
                    ForEach(store.rows) { row in
                        ResourceObjectButton(row: row, grid: grid, selected: store.selectedID == row.id,
                                             service: store.catalog.resourceService, reviewRevision: store.imageReviewRevision,
                                             localizer: localizer,
                                             action: { choose(row.id) })
                            .disabled(store.busyEditing)
                    }
                }
                .scrollTargetLayout()
                .padding(8)
            }
            .scrollPosition(id: $leading, anchor: .top)
            .onChange(of: leading) { _, id in
                if let id { browser.leadingIDs[section] = id }
            }
            .onAppear {
                if let id = browser.leadingIDs[section], !store.canGoBack, store.rows.contains(where: { $0.id == id }) {
                    leading = id
                } else if let id = store.selectedID { proxy.scrollTo(id) }
            }
            .onChange(of: store.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: store.query) { _, _ in leading = store.rows.first?.id }
            .onChange(of: store.filter) { _, _ in leading = store.rows.first?.id }
            .onChange(of: store.sort) { _, _ in leading = store.rows.first?.id }
            .onChange(of: store.ascending) { _, _ in leading = store.rows.first?.id }
            .onChange(of: grid) { _, _ in
                if let id = store.selectedID { proxy.scrollTo(id) }
            }
        }
    }
}

private struct ResourceObjectButton: View {
    let row: ResourceRow
    let grid: Bool
    let selected: Bool
    let service: BookLibraryService
    let reviewRevision: Int
    let localizer: AppLocalizer
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.nyaehAccentColor) private var accent

    var body: some View {
        Button(action: action) {
            Group {
                if grid {
                    VStack(spacing: 5) {
                        thumb.frame(maxWidth: .infinity).frame(height: row.isWork ? 70 : 116)
                        names
                        Text(localizer.tagItemCount(row.tag.count)).font(.caption).foregroundStyle(.secondary)
                        indicators
                    }
                } else {
                    HStack(spacing: 9) {
                        thumb.frame(width: 52, height: 54)
                        VStack(alignment: .leading, spacing: 5) {
                            names
                            HStack(spacing: 6) {
                                Text(localizer.tagItemCount(row.tag.count)).lineLimit(1)
                                Spacer(minLength: 0)
                                indicators
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(grid ? 6 : 8)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(selected ? accent.opacity(0.18) : .primary.opacity(hovering ? 0.07 : 0))
                    .overlay { if selected { RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.7)) } }
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("resource-object-\(row.id)")
        .help(row.tag.displayText + " · " + row.tag.rawValue)
    }

    private var names: some View {
        VStack(alignment: grid ? .center : .leading, spacing: 2) {
            Text(verbatim: row.tag.displayText).font(.body.weight(.medium))
            if row.tag.name != row.tag.displayText {
                Text(verbatim: row.tag.name).font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).truncationMode(.middle)
    }

    private var thumb: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(.primary.opacity(0.045))
            .overlay {
                ResourceThumbnail(row: row, service: service, grid: grid).id(reviewRevision).padding(3)
            }
    }

    private var indicators: some View {
        HStack(spacing: 6) {
            indicator(row.foreground, title: row.isWork ? .resourceUILogo : .resourceUIPortrait,
                      missing: row.isWork ? .resourceUIMissingLogo : .resourceUIMissingPortrait,
                      symbol: row.isWork ? "seal" : "person.crop.square")
            if row.isWork {
                indicator(row.background, title: .resourceUIBackground, missing: .resourceUIMissingBackground, symbol: "photo")
            }
            indicator(row.hasIntro ? .ready : .missing, title: .resourceUIIntro, missing: .resourceUIMissingIntro,
                      symbol: "text.alignleft")
        }
        .font(.caption)
    }

    private func indicator(_ state: ResourceImageState, title: L10nKey, missing: L10nKey, symbol: String) -> some View {
        let hint = switch state {
        case .broken: localizer.string(title) + " · " + localizer.string(.resourceUIBroken)
        case .ready: localizer.string(title)
        case .missing: localizer.string(missing)
        }
        return Image(systemName: state == .broken ? "exclamationmark.triangle.fill" : symbol)
            .foregroundStyle(state == .broken ? Color.orange : state == .ready ? accent : Color.secondary.opacity(0.45))
            .overlay { if state == .missing { Rectangle().frame(height: 1).rotationEffect(.degrees(-40)).foregroundStyle(.secondary) } }
            .help(hint).accessibilityLabel(hint)
    }
}

private struct ResourceThumbnailKey: Equatable {
    let path: String
    let revision: Int64
    let pixels: Int
}

private struct ResourceThumbnail: View {
    let row: ResourceRow
    let service: BookLibraryService
    let grid: Bool
    @Environment(\.displayScale) private var scale
    @State private var thumbnail: CGImage?

    private var key: ResourceThumbnailKey? {
        guard row.foreground == .ready, let profile = row.tag.visualProfile, let path = profile.foregroundAssetPath else { return nil }
        return .init(path: path, revision: profile.updatedAt, pixels: min(384, Int((grid ? 144 : 60) * scale)))
    }

    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: scale).resizable().scaledToFit()
            } else {
                Image(systemName: row.isWork ? "books.vertical" : "person.crop.square")
                    .font(.title3).foregroundStyle(.tertiary)
            }
        }
        .accessibilityHidden(true)
        .task(id: key) {
            thumbnail = nil
            guard let key else { return }
            let result = await ResourceIO.shared.thumbnail(key, service: service)
            if !Task.isCancelled { thumbnail = result }
        }
    }
}

private extension ResourceIO {
    func thumbnail(_ key: ResourceThumbnailKey, service: BookLibraryService) async -> CGImage? {
        guard !Task.isCancelled, let url = try? service.tagVisualAssetURL(relativePath: key.path) else { return nil }
        return await WorkTopicAvatarCache.shared.image(for: .init(url: url, revision: key.revision, pixels: key.pixels))
    }
}
