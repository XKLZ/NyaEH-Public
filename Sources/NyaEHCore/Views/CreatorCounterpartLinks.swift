import SwiftUI

/// A link always opens a topic. The current subject's shelf stays intact.
struct CreatorCounterpartButton: View {
    let peer: CreatorCounterpart
    let kind: WorkCreatorKind
    let inHero: Bool
    let localizer: AppLocalizer
    let onDestination: (TagDisplaySummary) -> Void
    let onSearch: (TagDisplaySummary) -> Void

    @State private var hovered = false

    var body: some View {
        let name = peer.tag.displayText
        let destination = localizer.string(kind == .artist ? .unifiedTopicGoToArtist : .unifiedTopicGoToGroup)
        let hint = peer.evidence.inferred ? destination + " · " + localizer.string(.creatorInferredRelation) : destination
        let note = peer.evidence.manual && peer.evidence.editions.isEmpty ? localizer.string(.relNoBooks)
            : peer.evidence.inferred ? localizer.string(.relInferred) : nil
        Button {
            onDestination(peer.tag)
        } label: {
            if inHero {
                Label(note.map { name + " · " + $0 } ?? name, systemImage: kind.navigationItem.symbol)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .foregroundStyle(hovered ? .primary : .secondary)
                    .contentShape(.rect)
                    .onHover { hovered = $0 }
            } else {
                HStack(spacing: 6) {
                    Text(verbatim: name).font(.callout.weight(.medium))
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 30)
                .glassEffect(.regular.interactive(), in: .capsule)
                .contentShape(.capsule)
            }
        }
        .buttonStyle(.plain)
        .help(name + " · " + hint)
        .accessibilityLabel(name)
        .accessibilityHint(hint)
        .accessibilityIdentifier("creator.link.\(kind.rawValue).\(peer.id)")
        .contextMenu {
            Button(localizer.string(.unifiedTopicSearch)) { onSearch(peer.tag) }
                .accessibilityIdentifier("creator.link.search")
        }
    }
}

struct CreatorCounterpartRow: View {
    let peers: [CreatorCounterpart]
    let kind: WorkCreatorKind
    let localizer: AppLocalizer
    let onDestination: (TagDisplaySummary) -> Void
    let onSearch: (TagDisplaySummary) -> Void
    @Binding var leadingID: Tag.DatabaseID?

    var body: some View {
        HStack(spacing: 12) {
            Text(localizer.string(kind.navigationItem.title))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 1) {
                    HStack(spacing: 8) {
                        ForEach(peers) { peer in
                            CreatorCounterpartButton(peer: peer, kind: kind, inHero: false, localizer: localizer,
                                                     onDestination: onDestination, onSearch: onSearch)
                        }
                    }
                    .scrollTargetLayout()
                }
                .padding(.vertical, 4)
            }
            .scrollPosition(id: $leadingID, anchor: .leading)
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(CreatorScrollFades())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.links")
    }
}
