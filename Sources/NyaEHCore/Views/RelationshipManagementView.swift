import SwiftUI

struct RelationshipManagementView: View {
    @Bindable var store: RelationshipManagementStore
    let preferences: AppPreferences
    let active: Bool
    let openBook: (LibraryBook) -> Void
    let openTopic: (TagDisplaySummary) -> Void
    @FocusState private var resultsFocused: Bool
    @GestureState private var resize: CGFloat = 0
    private var l: AppLocalizer { preferences.localizer }

    var body: some View {
        let read = active ? store.read(preferences.isTagTranslationEnabled) : nil
        let filter = active ? store.filter : nil
        GeometryReader { geo in
            let layout = ResourcePaneLayout(width: geo.size.width, preferred: preferences.relationshipListWidth)
            let floating = layout.compact && store.browser.listOpen
            HStack(spacing: 0) {
                if !layout.compact {
                    objects.frame(width: layout.resized(by: resize))
                    Color.clear.frame(width: ResourcePaneLayout.gap).contentShape(.rect)
                        .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                        .gesture(DragGesture().updating($resize) { value, drag, _ in drag = value.translation.width }
                            .onEnded { preferences.relationshipListWidth = layout.resized(by: $0.translation.width) })
                }
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .focusable(active && !floating)
                    .focusEffectDisabled()
                    .focused($resultsFocused)
                    .onChange(of: store.browser.listFocusRequest) { _, request in
                        if active, request != nil { resultsFocused = true }
                    }
                    .allowsHitTesting(!floating).accessibilityHidden(floating)
            }
            .overlay(alignment: .leading) {
                if floating {
                    Color.clear.contentShape(.rect).onTapGesture { store.browser.listOpen = false }
                    objects.frame(width: layout.list)
                }
            }
            .padding(ResourcePaneLayout.gap)
            .disabled(store.saving)
            .onChange(of: layout.compact, initial: true) { _, compact in
                store.browser.listOpen = compact && (store.browser.searchExpanded || store.browse.subject == nil)
            }
            .onChange(of: store.browser.searchExpanded) { _, expanded in
                if layout.compact && expanded { store.browser.listOpen = true }
            }
        }
        .background { if active { RelationshipKeys(store: store) } }
        .task(id: read) {
            guard let read else { return }
            store.localizer = l
            await store.load(read)
        }
        .task(id: filter) { if let filter { await store.project(filter) } }
        .sheet(isPresented: $store.adding) { RelationshipPicker(store: store, l: l) }
        .modifier(RelationFeedback(store: store, presented: !store.adding, l: l))
        .onDisappear { if active { store.browser.deactivate() } }
    }

    private var objects: some View {
        VStack(spacing: 9) {
            Picker(l.string(.relPick), selection: Binding(get: { store.direction.reverse }, set: {
                store.selectDirection(.init(space: store.direction.space, reverse: $0))
            })) {
                ForEach([false, true], id: \.self) { reverse in
                    Text(l.string(RelationDirection(space: store.direction.space, reverse: reverse).title)).tag(reverse)
                }
            }.pickerStyle(.segmented).labelsHidden()
            VStack(spacing: 2) {
                ForEach(RelationScope.allCases, id: \.self) { scope in
                    Button { store.scope(scope) } label: {
                        HStack {
                            Image(systemName: scope.symbol).frame(width: 18).foregroundStyle(scope.tint)
                            Text(l.string(scope.title))
                            Spacer()
                            Text(store.allRows.count { $0.matches(scope) }.formatted()).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).frame(minHeight: 28).contentShape(.rect)
                        .background(store.browse.scope == scope && store.browse.source == nil ? Color.accentColor.opacity(0.14) : .clear, in: .rect(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
            Divider()
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(store.rows) { row in
                        Button {
                            if store.reviewing { store.finishReview() }
                            store.focusPeers = false
                            store.select(row.id)
                        } label: {
                            HStack(spacing: 8) {
                                RelationPortrait(store: store, tag: row.tag, size: 31)
                                Text(row.tag.displayText).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                if row.conflicts > 0 || row.pending > 0 {
                                    Image(systemName: row.conflicts > 0 ? "exclamationmark.triangle.fill" : "questionmark.circle.fill")
                                        .foregroundStyle(row.conflicts > 0 ? Color.red : .orange)
                                        .help(l.string(row.conflicts > 0 ? .relConflicts : .relPending))
                                }
                                Text(row.linked.formatted()).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 7).frame(minHeight: 45)
                            .background(store.browse.subject == row.id ? Color.accentColor.opacity(0.19) : .clear, in: .rect(cornerRadius: 10))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain).help(row.tag.rawValue).id(row.id)
                        .accessibilityAddTraits(row.id == store.browse.subject ? .isSelected : [])
                    }
                }.scrollTargetLayout()
            }
            .scrollPosition(id: $store.browse.listAnchor)
            .overlay { if store.rows.isEmpty && !store.loading { Text(l.string(.advancedSearchNoResults)).foregroundStyle(.secondary) } }
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    @ViewBuilder private var detail: some View {
        VStack(spacing: 12) {
            if store.reviewing { reviewBar }
            if (store.saving || store.loading) && store.subject == nil { ProgressView().controlSize(.small) }
            if store.reviewing && store.currentReview == nil {
                ContentUnavailableView(l.string(.relComplete), systemImage: "checkmark.circle")
            } else if let subject = store.subject {
                header(subject)
                if !store.reviewing {
                    ViewThatFits(in: .horizontal) {
                        tabPicker(subject).pickerStyle(.segmented).fixedSize()
                        tabPicker(subject).pickerStyle(.menu)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                RelationshipRows(store: store, subject: subject, openBook: openBook, openTopic: openTopic, l: l)
                    .id(subject.id)
            } else if !store.loading {
                ContentUnavailableView {
                    Label(l.string(.relPick), systemImage: "point.3.connected.trianglepath.dotted")
                } actions: {
                    if store.browser.listOpen == false && !store.rows.isEmpty {
                        Button(l.string(.relPick)) { store.select(store.rows.first?.id) }
                    }
                    Button(l.string(.resourceUIReset), action: store.resetFilters)
                }
            }
        }.padding(.horizontal, 6).padding(.top, 6)
    }

    private func tabPicker(_ subject: TagDisplaySummary) -> some View {
        Picker(l.string(.relFilter), selection: Binding(get: { store.browse.tab }, set: store.tab)) {
            ForEach(RelationTab.allCases, id: \.self) { tab in
                let count = tab == .conflicts ? store.data.conflictsByTag[subject.id]?.count ?? 0 : store.peers(tab).count
                Text("\(l.string(tab.title)) \(count)").tag(tab)
            }
        }.labelsHidden()
    }

    private func header(_ tag: TagDisplaySummary) -> some View {
        HStack(spacing: 12) {
            RelationPortrait(store: store, tag: tag, size: 58)
            VStack(alignment: .leading, spacing: 4) {
                Text(tag.displayText).font(.title2.bold()).lineLimit(2)
                    .accessibilityIdentifier("detail.management.relationship.\(tag.id)")
                Text(tag.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("\(l.string(.relLinked)) \(store.peers(.linked).count) · \(l.workDetailBookCount(store.data.count(store.data.booksByTag[tag.id] ?? [])))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if store.saving || store.loading { ProgressView().controlSize(.small) }
            Button { openTopic(tag) } label: { Image(systemName: "arrow.up.right") }
                .buttonStyle(.glass).buttonBorderShape(.circle).help(l.string(.relTopic)).accessibilityLabel(l.string(.relTopic))
            Button { store.adding = true } label: { Label(l.string(.relAdd), systemImage: "plus") }
                .buttonStyle(.glassProminent).fixedSize().accessibilityIdentifier("relationships.add")
        }
    }

    private var reviewBar: some View {
        HStack {
            Button { store.advance(-1) } label: { Image(systemName: "chevron.left") }
                .disabled(store.reviewIndex == 0).help(l.string(.reviewPrevious))
            Text("\(min(store.reviewIndex + 1, store.reviewTotal)) / \(store.reviewTotal)").monospacedDigit()
            ProgressView(value: Double(store.reviewIndex), total: Double(max(1, store.reviewTotal)))
            Button(l.string(.filesSkip)) { store.advance(1) }.disabled(store.currentReview == nil)
            Button(l.string(.relFinish), action: store.finishReview)
        }
        .padding(9).glassEffect(.regular, in: .capsule)
    }
}

private extension RelationScope {
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .pending: "questionmark.circle"
        case .conflicts: "exclamationmark.triangle"
        case .unlinked: "link.badge.plus"
        }
    }
    var tint: Color {
        switch self {
        case .all: .accentColor
        case .pending: .orange
        case .conflicts: .red
        case .unlinked: .secondary
        }
    }
}

struct RelationPortrait: View {
    let store: RelationshipManagementStore
    let tag: TagDisplaySummary
    let size: CGFloat
    var body: some View {
        Group {
            if tag.namespace == "character" {
                PeerPortrait(character: tag, diameter: size, selected: false, loadImage: true, assetURL: store.assetURL, usesGlass: false)
            } else if tag.namespace == "parody" {
                ResourceThumbnail(row: ResourceRow(tag: tag), service: store.service, grid: false)
            } else {
                Image(systemName: tag.namespace == "artist" ? "person" : "person.3")
                    .font(.system(size: size * 0.47)).foregroundStyle(.secondary)
                    .frame(width: size, height: size).background(.quaternary, in: .circle)
            }
        }.frame(width: size, height: size)
    }
}
