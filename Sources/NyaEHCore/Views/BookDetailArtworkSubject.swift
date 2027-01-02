import SwiftUI

/// An exit from an adjacent cell may arrive after entry into the new one.
struct DetailArtworkSpotlight: Equatable {
    private(set) var active: Tag.DatabaseID?
    private(set) var introduction: Tag.DatabaseID?
    private(set) var scrolling = false

    mutating func hover(_ id: Tag.DatabaseID, inside: Bool) {
        guard !scrolling, inside || active == id else { return }
        let next = inside ? id : nil
        guard active != next else { return }
        active = next
        introduction = nil
    }

    mutating func reveal(_ id: Tag.DatabaseID) {
        if !scrolling && active == id { introduction = id }
    }

    func preview(for tag: TagDisplaySummary?) -> TagDisplaySummary? {
        guard let tag, tag.id == introduction, tag.id == active, tag.effectiveIntro != nil else { return nil }
        return tag
    }

    mutating func setScrolling(_ moving: Bool) {
        scrolling = moving
        if moving { active = nil; introduction = nil }
    }
}

enum ArtworkSubjectStyle: Equatable {
    case logo, workPill, portrait(hasImage: Bool), characterPill
}

struct ArtworkSubject<Content: View>: View {
    let tag: TagDisplaySummary
    let workID: Tag.DatabaseID?
    let claim: WorkCharacterClaim?
    let bookID: LibraryBook.ID
    let actions: BookDetailArtworkActions
    let style: ArtworkSubjectStyle
    let highlighted: Bool
    let onHoverSubject: (Bool) -> Void
    @ViewBuilder let content: () -> Content

    private enum Focus { case subject, follow }
    @Environment(\.bookDetailManagement) private var management
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Focus?
    @State private var awaitingFollow: Bool?
    @State private var feedback = 0

    private var isCharacter: Bool { tag.namespace == "character" }
    private var hasTopic: Bool {
        tag.id > 0 && TagOpenDestinationResolver.destination(for: tag) != .search
    }
    private var favoriteTitle: String {
        let key: L10nKey = isCharacter
            ? (tag.isFollowed ? .detailUnfavoriteCharacter : .detailFavoriteCharacter)
            : (tag.isFollowed ? .detailUnfavoriteWork : .detailFavoriteWork)
        return localizer.string(key)
    }
    private var localizer: AppLocalizer { actions.localizer }
    private var identifier: String { "detail.artwork.\(isCharacter ? "character" : "work").\(tag.id)" }
    private var showsHeart: Bool { tag.isFollowed || highlighted || focus != nil }
    private var evidence: String? {
        claim.map { WorkCharacterClaimBadge.description(for: $0, localizer: localizer) }
    }

    var body: some View {
        ZStack(alignment: isCharacter ? .bottom : .topTrailing) {
            Button(action: open) {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focus, equals: .subject)
            .accessibilityIdentifier(identifier)
            .accessibilityLabel(tag.displayText)
            .accessibilityHint([tag.rawValue, evidence, tag.effectiveIntro].compactMap { $0 }.joined(separator: "\n"))
            if isCharacter {
                nameRow(reservingSpace: false)
            } else if tag.id > 0 {
                follow
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active: onHoverSubject(true)
            case .ended: onHoverSubject(false)
            }
        }
        .onDisappear { onHoverSubject(false) }
        .help(tag.effectiveIntro == nil ? tag.rawValue : "")
        .contextMenu {
            if hasTopic {
                Button(localizer.string(isCharacter ? .detailViewCharacter : .detailViewWork),
                       systemImage: "arrow.up.right", action: open)
            }
            Button(localizer.string(isCharacter ? .detailSearchCharacter : .detailSearchWork),
                   systemImage: "magnifyingglass") { actions.search(tag) }
            Divider()
            Button(localizer.string(.detailCopyName), systemImage: "doc.on.doc") { actions.copy(tag.displayText) }
            Button(localizer.string(.detailCopyTag), systemImage: "number") { actions.copy(tag.rawValue) }
            if tag.id > 0 {
                Divider()
                Button(favoriteTitle, systemImage: tag.isFollowed ? "heart.slash" : "heart", action: toggleFavorite)
            }
            if let management, hasTopic {
                Button(localizer.string(.detailManageArtwork), systemImage: "photo") {
                    management.open(bookID, .resource(tag.id))
                }
                Button(localizer.string(.detailManageRelations), systemImage: "link") {
                    management.open(bookID, .relationship(tag.id, peer: workID))
                }
            }
        }
    }

    private func open() {
        onHoverSubject(false)
        actions.select(tag, workID)
    }

    private func toggleFavorite() {
        guard actions.follow(tag) else { return }
        awaitingFollow = !tag.isFollowed
    }

    @ViewBuilder private var label: some View {
        switch style {
        case .logo:
            content().clipped()
        case .workPill:
            Text(tag.displayText)
                .font(.headline)
                .lineLimit(3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(highlighted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.08), in: Capsule())
                .padding(.top, 10)
                .padding(.trailing, 12)
        case .characterPill:
            nameRow(reservingSpace: true)
                .background(.primary.opacity(0.08), in: Capsule())
        case .portrait(let hasImage):
            VStack(spacing: 0) {
                if hasImage {
                    content().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                }
                nameRow(reservingSpace: true)
            }
        }
    }

    /// Both labels measure the same way. Keep the heart outside the navigation
    /// button and reserve its space even while it is hidden.
    private func nameRow(reservingSpace: Bool) -> some View {
        let pill = style == .characterPill
        return HStack(spacing: 3) {
            if claim?.source == .automatic {
                Image(systemName: "sparkles")
                    .font(.caption).foregroundStyle(.tint)
                    .help(evidence ?? tag.rawValue)
                    .accessibilityHidden(true)
            }
            Text(tag.displayText)
                .font(.callout.weight(.medium))
                .lineLimit(2).multilineTextAlignment(.center)
                .foregroundStyle(highlighted || focus == .subject ? Color.accentColor : .primary)
                .overlay(alignment: .bottom) {
                    Capsule().fill(.tint)
                        .frame(width: 18, height: 2)
                        .offset(y: 3)
                        .opacity(highlighted || focus == .subject ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: highlighted)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if tag.id > 0 {
                if reservingSpace { Color.clear.frame(width: 24, height: 24) }
                else { follow }
            }
        }
        .padding(.leading, tag.id > 0 ? (pill ? 14 : 24) : 5)
        .padding(.trailing, 5)
        .padding(.vertical, pill ? 3 : 0)
        .frame(height: pill ? nil : 46)
        .opacity(reservingSpace ? 0 : 1)
    }

    private var follow: some View {
        Button(action: toggleFavorite) {
            Image(systemName: tag.isFollowed ? "heart.fill" : "heart")
                .foregroundStyle(tag.isFollowed ? Color.red : Color.primary)
                .symbolEffect(.bounce, value: feedback)
                .opacity(showsHeart ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: showsHeart)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focus, equals: .follow)
        .help(favoriteTitle)
        .accessibilityLabel(favoriteTitle + " · " + tag.displayText)
        .accessibilityIdentifier(identifier + ".follow")
        .onChange(of: tag.isFollowed) {
            guard awaitingFollow == tag.isFollowed else { return }
            awaitingFollow = nil
            if !reduceMotion { feedback += 1 }
        }
    }
}
