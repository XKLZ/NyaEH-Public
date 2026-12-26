import SwiftUI

extension RelationSource {
    var tint: Color {
        switch self {
        case .manual: .green
        case .indexed: .blue
        case .inferred: .purple
        case .edition: .teal
        case .excluded: .secondary
        }
    }
    var symbol: String {
        switch self {
        case .manual: "checkmark.seal.fill"
        case .indexed: "tag.fill"
        case .inferred: "wand.and.stars"
        case .edition: "book.closed"
        case .excluded: "nosign"
        }
    }
}

struct RelationshipRows: View {
    @Bindable var store: RelationshipManagementStore
    let subject: TagDisplaySummary
    let openBook: (LibraryBook) -> Void
    let openTopic: (TagDisplaySummary) -> Void
    let l: AppLocalizer
    @State private var showCommon = false
    @State private var showIgnored = false

    var body: some View {
        let peers = store.peers(store.browse.tab).filter { !store.reviewing || $0.id == store.expanded }
        let conflicts = (store.data.conflictsByTag[subject.id] ?? []).sorted()
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if let id = store.focusedBook, store.browse.tab != .conflicts {
                    VStack(alignment: .leading) {
                        HStack {
                            Text(l.string(.relEdition)).font(.headline)
                                .accessibilityIdentifier("detail.management.edition.\(id)")
                            Spacer()
                            Button { store.focusedBook = nil } label: { Image(systemName: "xmark.circle") }.help(l.string(.close))
                        }
                        RelationEvidence(store: store, pairs: store.expanded.map { [store.data.pair(subject.id, $0)] } ?? [], ids: [id], l: l, open: openBook)
                    }.padding(12).background(Color.accentColor.opacity(0.06), in: .rect(cornerRadius: 12))
                }
                if !store.reviewing && store.browse.tab == .linked {
                    if let ignored = store.data.ignoredByTag[subject.id], !ignored.isEmpty {
                        DisclosureGroup(l.string(.relIgnored) + " · " + ignored.count.formatted(), isExpanded: $showIgnored) {
                            if showIgnored {
                                RelationEvidence(store: store, pairs: [], ids: ignored.sorted(by: >), l: l, open: openBook)
                            }
                        }.padding(8)
                    }
                    if let books = store.data.booksByTag[subject.id], !books.isEmpty {
                        DisclosureGroup(l.string(.relTogether), isExpanded: $showCommon) {
                            if showCommon {
                                let ids = books.filter { id in
                                    guard let entry = store.data.editions[id] else { return false }
                                    return !entry.left.isEmpty && !entry.right.isEmpty
                                }.sorted(by: >)
                                Text(l.string(.relCoexist)).font(.caption).foregroundStyle(.secondary)
                                RelationEvidence(store: store, pairs: [], ids: ids, l: l, open: openBook)
                            }
                        }.padding(8)
                    }
                }
                if store.browse.tab == .conflicts {
                    ForEach(conflicts.filter { store.focusedBook == nil || store.focusedBook == $0 }, id: \.self) { id in
                        RelationEvidence(store: store, pairs: Array(store.data.conflicts[id] ?? []), ids: [id], l: l, open: openBook)
                            .padding(12).background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 14))
                    }
                } else {
                    ForEach(peers) { peer in
                        let pair = store.data.pair(subject.id, peer.id)
                        if let link = store.data.links[pair] {
                            VStack(alignment: .leading, spacing: 8) {
                                row(peer, link, peers)
                                if store.expanded == peer.id && store.focusedBook == nil {
                                    let common = store.data.common(pair)
                                    let ids = link.editions.sorted(by: >) + common.subtracting(link.editions).sorted(by: >)
                                    RelationEvidence(store: store, pairs: [pair], ids: ids, l: l, open: openBook)
                                        .padding(.horizontal, 12).padding(.bottom, 10)
                                }
                            }
                            .background(store.selection.contains(peer.id) ? Color.accentColor.opacity(0.14) :
                                            Color.primary.opacity(0.035), in: .rect(cornerRadius: 13))
                            .id(peer.id)
                        }
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $store.browse.rowAnchor)
        .overlay {
            if store.focusedBook == nil && !(store.browse.tab == .linked && (showCommon || showIgnored)) && (store.browse.tab == .conflicts ? conflicts.isEmpty : peers.isEmpty) {
                ContentUnavailableView(l.string(.relEmpty), systemImage: "link").allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if store.selection.count > 1 {
                HStack {
                    Text(store.selection.count.formatted()).monospacedDigit().bold()
                    actions(store.selection)
                    Button { store.clearSelection() } label: { Image(systemName: "xmark") }.help(l.string(.cancel))
                }.controlSize(.small).padding(10).glassEffect(.regular, in: .capsule)
            }
        }
    }

    private func row(_ peer: TagDisplaySummary, _ link: RelationLink, _ peers: [TagDisplaySummary]) -> some View {
        HStack(spacing: 8) {
            Button {
                guard !store.reviewing else { return }
                store.focusedBook = nil
                store.toggle(peer.id, ids: peers.map(\.id), flags: NSApp.currentEvent?.modifierFlags ?? [])
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: store.expanded == peer.id ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).foregroundStyle(.secondary).frame(width: 12)
                    RelationPortrait(store: store, tag: peer, size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(peer.displayText).font(.body.weight(.medium)).lineLimit(2)
                        Text(peer.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    ViewThatFits(in: .horizontal) {
                        Label(l.string(link.source.title), systemImage: link.source.symbol).fixedSize()
                        Image(systemName: link.source.symbol).accessibilityLabel(l.string(link.source.title))
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(link.source.tint)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(link.source.tint.opacity(0.10), in: .capsule)
                    .help(l.string(link.source.title))
                    Text(l.workDetailBookCount(store.data.count(link.editions))).foregroundStyle(.secondary)
                        .monospacedDigit().fixedSize()
                }.contentShape(.rect)
            }.buttonStyle(.plain)
            Menu {
                actions([peer.id])
                Divider()
                Button(l.string(.relTopic)) { openTopic(peer) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(l.string(.managementMoreActions))
        }.padding(10)
    }

    @ViewBuilder private func actions(_ ids: Set<Int64>) -> some View {
        let pairs = Set(ids.map { store.data.pair(subject.id, $0) })
        Button(l.string(.relConfirm)) { store.decidePairs(pairs, .confirmed) }
            .disabled(pairs.allSatisfy { store.data.links[$0]?.source == .manual })
        Button(l.string(.relExclude), role: .destructive) { store.decidePairs(pairs, .excluded) }
            .disabled(store.browse.tab == .excluded)
        Button(l.string(.relReset)) { store.decidePairs(pairs, nil) }
            .disabled(!pairs.contains { store.data.records[.global($0)] != nil })
    }
}

private struct RelationEvidence: View {
    let store: RelationshipManagementStore
    let pairs: [RelationPair]
    let ids: [Int64]
    let l: AppLocalizer
    let open: (LibraryBook) -> Void
    @State private var books: [LibraryBook] = []
    @State private var limit = 8
    @State private var failure: String?

    var body: some View {
        let visible = Array(ids.prefix(limit))
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            if store.browse.tab == .conflicts {
                Label(l.string(store.direction.space == .works ? .relConflictWork : .relConflictCreator),
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if let pair = pairs.first {
                HStack {
                    Text(l.string(.relEvidence)).font(.headline)
                    Spacer()
                    if store.data.links[pair]?.source != .manual {
                        Button(l.string(.relConfirm)) { store.decidePairs([pair], .confirmed) }
                            .buttonStyle(.borderedProminent)
                    }
                    if store.data.links[pair]?.source != .excluded {
                        Button(l.string(.relExclude), role: .destructive) { store.decidePairs([pair], .excluded) }
                    }
                    if store.data.records[.global(pair)] != nil {
                        Button(l.string(.relReset)) { store.decidePairs([pair], nil) }
                    }
                }.controlSize(.small)
            }
            if ids.isEmpty { Text(l.string(.relNoBooks)).foregroundStyle(.secondary) }
            if let failure { Text(failure).foregroundStyle(.red) }
            ForEach(books) { book in
                if let id = book.databaseID, let edition = store.data.editions[id] {
                    HStack(alignment: .top, spacing: 12) {
                        Button { open(book) } label: {
                            BookCoverThumbnail(book: book, width: 60, height: 84, cornerRadius: 6, fitsEntireImage: true)
                        }.buttonStyle(.plain).help(book.title)
                        VStack(alignment: .leading, spacing: 6) {
                            Button { open(book) } label: {
                                Text(book.title + (book.versionLabel.map { " · " + $0 } ?? ""))
                                    .lineLimit(2).multilineTextAlignment(.leading)
                            }.buttonStyle(.link)
                            explanation(id, edition)
                            if pairs.isEmpty {
                                editionLinks(id, edition)
                            }
                            if store.direction.space == .works {
                                assignments(id, edition)
                            } else if store.browse.tab == .conflicts {
                                ForEach(pairs, id: \.self) { p in
                                    HStack {
                                        Text(name(p)).lineLimit(2)
                                        Button(l.string(.relConfirm)) { store.decidePairs([p], .confirmed) }
                                        Button(l.string(.relExclude)) { store.decidePairs([p], .excluded) }
                                    }.controlSize(.small)
                                }
                            }
                            DisclosureGroup(l.string(.relTogether)) {
                                Text(labels(edition.left) + "\n" + labels(edition.right)).textSelection(.enabled)
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            if limit < ids.count { Button(l.string(.relMore)) { limit += 12 } }
        }
        .task(id: visible) {
            do {
                failure = nil
                let result = try await store.evidence(visible)
                if !Task.isCancelled { books = result }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    @ViewBuilder private func editionLinks(_ id: Int64, _ edition: RelationEdition) -> some View {
        if let subject = store.subject {
            let options = store.direction.reverse ? edition.left : edition.right
            ForEach(options.sorted(), id: \.self) { other in
                let p = store.data.pair(subject.id, other)
                let source = store.data.links[p]?.source
                HStack {
                    Text(labels([other])).lineLimit(2)
                    if let source {
                        Label(l.string(source.title), systemImage: source.symbol).foregroundStyle(source.tint)
                    }
                    Spacer()
                    Menu(l.string(.relGlobal)) {
                        Button(l.string(.relConfirm)) { store.decidePairs([p], .confirmed) }.disabled(source == .manual)
                        Button(l.string(.relExclude)) { store.decidePairs([p], .excluded) }.disabled(source == .excluded)
                        if store.data.records[.global(p)] != nil {
                            Button(l.string(.relReset)) { store.decidePairs([p], nil) }
                        }
                    }.fixedSize()
                }.font(.callout).controlSize(.small)
                if let anchors = store.data.links[p]?.anchors[id] {
                    Text(l.string(.relInferredBy) + " · " + anchors.map(name).sorted().joined(separator: ", "))
                        .font(.caption).foregroundStyle(.purple)
                }
            }
        }
    }

    private func labels(_ ids: Set<Int64>) -> String {
        ids.compactMap { store.data.tags[$0]?.displayText }.sorted().joined(separator: " · ")
    }
    private func name(_ p: RelationPair) -> String { labels([p.left]) + " ↔ " + labels([p.right]) }

    @ViewBuilder private func explanation(_ id: Int64, _ edition: RelationEdition) -> some View {
        if let p = pairs.first, let link = store.data.links[p] {
            if let anchors = link.anchors[id] {
                Text(l.string(.relInferredBy) + " · " + anchors.map(name).sorted().joined(separator: ", "))
                    .font(.callout).foregroundStyle(.purple)
            } else if !link.editions.contains(id) {
                Text(l.string(.relCoexist)).font(.caption).foregroundStyle(.secondary)
            } else if store.direction.space == .works && store.data.records[.assignment(book: id, character: p.right)]?.target == p.left {
                Text(l.string(.relEdition)).foregroundStyle(.teal)
            } else if edition.left.count == 1 && (store.direction.space == .works || edition.right.count == 1) {
                Text(l.string(store.direction.space == .works ? .relDirectWork : .relDirectCreator)).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(name(p) + " · " + l.string(link.source.title)).font(.caption).foregroundStyle(link.source.tint)
            }
        } else {
            Text(labels(edition.left) + " · " + labels(edition.right)).font(.caption)
        }
    }

    @ViewBuilder private func assignments(_ id: Int64, _ edition: RelationEdition) -> some View {
        let characters = pairs.isEmpty ? edition.right : Set(pairs.map(\.right))
        ForEach(characters.sorted(), id: \.self) { c in
            let key = RelationKey.assignment(book: id, character: c)
            let target = store.data.records[key]?.target
            HStack {
                Menu {
                    ForEach(edition.left.sorted(), id: \.self) { work in
                        Button(labels([work])) { store.local(key, work) }
                            .disabled(store.data.records[.global(.init(work, c))]?.excluded == true || target == work)
                    }
                    if target != nil { Button(l.string(.relClear)) { store.local(key, nil) } }
                } label: {
                    Text(labels([c]) + " · " + (target.map { labels([$0]) } ?? l.string(.relAssign)))
                }.fixedSize(horizontal: false, vertical: true)
                ForEach(edition.left.sorted(), id: \.self) { work in
                    let p = RelationPair(work, c)
                    let ignored = RelationKey.ignored(book: id, pair: p)
                    if store.data.records[ignored] != nil {
                        Button(l.string(.relRestore) + " · " + labels([work])) { store.local(ignored, nil) }
                    } else if store.data.links[p]?.anchors[id] != nil {
                        Button(l.string(.relIgnore)) { store.local(ignored, work) }
                    }
                }
            }.controlSize(.small)
        }
    }
}
