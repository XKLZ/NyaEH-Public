import SwiftUI

struct BookDetailArtworkActions {
    let localizer: AppLocalizer
    let select: (TagDisplaySummary, Tag.DatabaseID?) -> Void
    let search: (TagDisplaySummary) -> Void
    let follow: (TagDisplaySummary) -> Bool
    let copy: (String) -> Void
}

struct BookDetailArtworkSection: View {
    let snapshot: BookDetailArtworkSnapshot
    let catalog: CatalogStore
    let visit: BookDetailVisit
    let actions: BookDetailArtworkActions

    @Environment(\.bookDetailManagement) private var management
    @State private var width: CGFloat = 0
    @State private var failures = Set<String>()

    private var localizer: AppLocalizer { actions.localizer }

    var body: some View {
        let selection = visit.artwork
        let ids = snapshot.works.map(\.id)
        let selected = snapshot.works.first { $0.id == selection.selectedID } ?? snapshot.works.first
        let all = ids.count > 1 && selection.expanded
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(localizer.string(ids.isEmpty ? .tagNamespaceCharacter : .worksAndCharacters),
                      systemImage: "person.2")
                    .font(.headline)
                if ids.count > 1 {
                    Spacer()
                    Button(localizer.string(all ? .detailCollapseWorks : .detailExpandWorks),
                           systemImage: all ? "chevron.up" : "chevron.down") {
                        selection.expanded.toggle()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("detail.artwork.expand")
                }
            }
            if ids.count > 1, !all, let selected {
                switcher(selected.id)
            }
            ForEach(all ? snapshot.works : selected.map { [$0] } ?? []) { work in
                panel(work.tag, work.characters)
            }
            if !snapshot.unmatched.isEmpty {
                if !snapshot.works.isEmpty {
                    HStack {
                        Text(localizer.string(.detailUnmatchedCharacters)).font(.subheadline.bold())
                        Spacer()
                        if let management {
                            Menu(localizer.string(.relManage)) {
                                ForEach(snapshot.unmatched) { character in
                                    Button(character.tag.displayText) {
                                        management.open(snapshot.bookID, .relationship(character.id))
                                    }
                                    .disabled(character.id <= 0)
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
                panel(nil, snapshot.unmatched)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onChange(of: ids, initial: true) { selection.reconcile(ids) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded(.down) } action: { width = $0 }
    }

    private func switcher(_ current: Tag.DatabaseID) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(snapshot.works) { work in
                        let active = current == work.id
                        Button {
                            visit.artwork.selectedID = work.id
                        } label: {
                            Text(work.tag.displayText)
                                .lineLimit(1).truncationMode(.middle)
                                .font(.callout.weight(.medium))
                                .frame(maxWidth: min(280, max(100, width * 0.56)))
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background {
                                    if active { Capsule().strokeBorder(.tint).background(.tint.opacity(0.17), in: Capsule()) }
                                    else { Capsule().fill(.secondary.opacity(0.08)) }
                                }
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .help(work.tag.displayText)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("detail.artwork.choose.\(work.id)")
                        .id(work.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .onChange(of: current, initial: true) { proxy.scrollTo(current) }
        }
    }

    private func panel(_ work: TagDisplaySummary?, _ characters: [BookDetailArtworkSnapshot.Character]) -> some View {
        DetailArtworkPanel(work: work, characters: characters, bookID: snapshot.bookID, width: width, failures: $failures,
                           memory: visit.characters(for: work?.id), catalog: catalog, actions: actions)
    }
}

private struct DetailArtworkPanel: View {
    let work: TagDisplaySummary?
    let characters: [BookDetailArtworkSnapshot.Character]
    let bookID: LibraryBook.ID
    let width: CGFloat
    @Binding var failures: Set<String>
    let memory: BookDetailRailMemory
    let catalog: CatalogStore
    let actions: BookDetailArtworkActions
    @State private var spotlight = DetailArtworkSpotlight()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var localizer: AppLocalizer { actions.localizer }

    var body: some View {
        let layout = DetailArtworkLayout(work: work, characters: characters, failures: failures)
        let size = DetailArtworkMetrics(width: width, format: layout.format, hasLogo: layout.hasLogo,
                                        hasIntro: work?.effectiveIntro != nil)
        let active = spotlight.active.flatMap { id in
            work?.id == id ? work : characters.first { $0.id == id }?.tag
        }
        let preview = spotlight.preview(for: active)
        let tracking = active != nil
        HStack(spacing: 0) {
            brand(layout, size)
                .frame(width: size.brandWidth, height: size.height)
                .artworkPreview(preview?.namespace == "character" ? preview : nil)
            cast(layout, size)
                .frame(width: size.castWidth)
                .frame(minHeight: size.height)
                .artworkPreview(preview?.namespace == "parody" ? preview : nil)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        // Grouping the contents and surface in the same GlassEffectContainer
        // can put the glass above the images on macOS. Isolate the backdrop.
        .background { GlassEffectContainer { DetailArtworkSurface() } }
        .task(id: active?.id) {
            guard let active, active.effectiveIntro != nil, layout.format != .workOnly else { return }
            do {
                try await Task.sleep(for: .milliseconds(TagHoverExplanationDelay.defaultMilliseconds))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                    spotlight.reveal(active.id)
                }
            } catch { return }
        }
        .onGeometryChange(for: CGFloat?.self) { proxy in
            tracking ? proxy.frame(in: .global).minY.rounded() : nil
        } action: { old, new in
            if old != nil, new != nil, let id = spotlight.active {
                spotlight.hover(id, inside: false)
            }
        }
        // The last broken portrait can replace a moving rail with pills,
        // cancelling its settling task before it clears the scrolling flag.
        .onChange(of: layout.format) { spotlight = DetailArtworkSpotlight() }
        .onDisappear { spotlight = DetailArtworkSpotlight() }
    }

    @ViewBuilder private func brand(_ layout: DetailArtworkLayout, _ size: DetailArtworkMetrics) -> some View {
        if let work {
            ArtworkSubject(tag: work, workID: nil, claim: nil, bookID: bookID, actions: actions,
                           style: layout.hasLogo ? .logo : .workPill,
                           highlighted: spotlight.active == work.id,
                           onHoverSubject: { hover(work.id, inside: $0) }) {
                image(work)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 24)
            }
            .padding(.horizontal, min(16, size.brandWidth * 0.09))
            .padding(.vertical, 10)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "person.2").font(.title2)
                Text(localizer.workDetailCharacterCount(characters.count))
                    .font(.headline).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func cast(_ layout: DetailArtworkLayout, _ size: DetailArtworkMetrics) -> some View {
        switch layout.format {
        case .workOnly:
            if let work { DetailArtworkIntroduction(tag: work, showName: layout.hasLogo) }
        case .names:
            BookDetailTagFlowLayout(spacing: 7, lineSpacing: 7, itemWidthLimit: min(280, max(1, size.castWidth - 30))) {
                ForEach(characters) { character in
                    subject(character, style: .characterPill)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
        case .portraits:
            if width > 0 {
                DetailArtworkRail(ids: characters.map(\.id), width: size.castWidth, height: size.height,
                                  memory: memory, scope: work?.id, localizer: localizer,
                                  spotlight: $spotlight) { index in
                    let character = characters[index]
                    subject(character, style: .portrait(hasImage: layout.portraitIDs.contains(character.id)))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .frame(height: size.height)
            }
        }
    }

    private func subject(_ character: BookDetailArtworkSnapshot.Character, style: ArtworkSubjectStyle) -> some View {
        ArtworkSubject(tag: character.tag, workID: work?.id, claim: character.claim,
                       bookID: bookID, actions: actions, style: style,
                       highlighted: spotlight.active == character.id,
                       onHoverSubject: { hover(character.id, inside: $0) }) {
            image(character.tag)
                .padding(.top, 16).padding(.horizontal, 4)
        }
    }

    private func image(_ tag: TagDisplaySummary) -> some View {
        DetailArtworkImage(tag: tag, catalog: catalog, highlighted: spotlight.active == tag.id,
                           failed: { failures.insert($0) })
            .id(tag.foregroundIdentity)
    }

    private func hover(_ id: Tag.DatabaseID, inside: Bool) {
        guard !spotlight.scrolling, inside != (spotlight.active == id) else { return }
        spotlight.hover(id, inside: inside)
    }
}

private extension View {
    /// Keep the rail mounted, including its scroll position, while covering it.
    func artworkPreview(_ tag: TagDisplaySummary?) -> some View {
        opacity(tag == nil ? 1 : 0)
            .allowsHitTesting(tag == nil)
            .accessibilityHidden(tag != nil)
            .disabled(tag != nil)
            .overlay {
                if let tag { DetailArtworkIntroduction(tag: tag, showName: true) }
            }
    }
}

private struct DetailArtworkIntroduction: View {
    let tag: TagDisplaySummary
    let showName: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if showName {
                Text(tag.displayText).font(.headline).lineLimit(2)
            }
            Text(tag.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            if let text = tag.effectiveIntro {
                Text(text).font(.callout).lineLimit(6).layoutPriority(-1)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail.artwork.intro.\(tag.id)")
    }
}
