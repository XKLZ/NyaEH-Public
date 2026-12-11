import SwiftUI

/// One stationary glass surface holds a horizontally paged work logo or title.
struct CreatorWorkSelector: View {
    let sections: [CreatorTopicSection]
    let selected: WorkCreatorSection.ID
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onSelect: (WorkCreatorSection.ID) -> Void
    let onSearch: (TagDisplaySummary) -> Void

    let listOpen: Bool
    let onOpenList: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var swipedTo: WorkCreatorSection.ID?

    var body: some View {
        GeometryReader { proxy in
            let index = sections.firstIndex { $0.id == selected } ?? 0
            let position = Binding<WorkCreatorSection.ID?>(get: { selected }, set: { id in
                if let id, id != selected {
                    swipedTo = id
                    onSelect(id)
                }
            })
            ZStack {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(sections) { section in
                                let face = CreatorWorkFace(tag: section.tag, title: section.title ?? localizer.string(.creatorUntaggedWork),
                                                           assetURL: assetURL, reservesArrows: sections.count > 1)
                                Group {
                                    if sections.count > 1 {
                                        Button(action: onOpenList) { face.contentShape(.rect) }
                                            .buttonStyle(.plain).focusable(false)
                                            .accessibilityLabel(section.title ?? localizer.string(.creatorUntaggedWork))
                                            .accessibilityHint(localizer.string(.unifiedTopicWorkPicker))
                                            .accessibilityIdentifier("creator.work.open." + section.id.accessibilitySuffix)
                                    } else { face }
                                }
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .accessibilityHidden(section.id != selected)
                                .id(section.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollPosition(id: position, anchor: .center)
                    .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
                    .scrollIndicators(.hidden)
                    .defaultScrollAnchor(UnitPoint(x: CGFloat(index) / CGFloat(max(1, sections.count - 1)), y: 0),
                                         for: .initialOffset)
                    .onChange(of: proxy.size.width, initial: true) {
                        reader.scrollTo(selected, anchor: .center)
                    }
                    .onChange(of: selected) { previous, next in
                        let swiped = swipedTo == next
                        swipedTo = nil
                        guard !swiped else { return }
                        let previousIndex = sections.firstIndex { $0.id == previous }
                        let adjacent = previousIndex.map { abs(index - $0) == 1 } ?? false
                        withAnimation(adjacent && !reduceMotion ? .easeInOut(duration: 0.20) : nil) {
                            reader.scrollTo(next, anchor: .center)
                        }
                    }
                }
                if sections.count > 1 {
                    HStack {
                        arrow("chevron.left", label: .previousPage, id: "previous", index: index - 1)
                        Spacer(minLength: 0)
                        arrow("chevron.right", label: .nextPage, id: "next", index: index + 1)
                    }.padding(.horizontal, 4)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(.rect)
            .focusable().focused($focused).focusEffectDisabled()
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .onChange(of: listOpen) { _, open in
                if !open { focused = true }
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                guard sections.count > 1 else { return .ignored }
                onOpenList()
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                let target = index + (key.key == .leftArrow ? -1 : 1)
                guard sections.indices.contains(target) else { return .ignored }
                select(target)
                return .handled
            }
            .contextMenu {
                if sections.indices.contains(index), let tag = sections[index].tag {
                    Button(localizer.string(.unifiedTopicSearch)) { onSearch(tag) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: 18))
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator.workSelector")
    }

    private func arrow(_ symbol: String, label: L10nKey, id: String, index: Int) -> some View {
        Button { select(index) } label: {
            Image(systemName: symbol).frame(width: 26, height: 36).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!sections.indices.contains(index))
        .accessibilityLabel(localizer.string(label))
        .accessibilityIdentifier("creator.work." + id)
    }

    private func select(_ index: Int) {
        guard sections.indices.contains(index) else { return }
        onSelect(sections[index].id)
    }
}

struct CreatorWorkFace: View {
    let tag: TagDisplaySummary?
    let title: String
    let assetURL: (String) -> URL?
    let reservesArrows: Bool
    @Environment(\.displayScale) private var scale
    @State private var logo: CGImage?
    @State private var loaded: WorkTopicAvatarRequest?

    private var request: WorkTopicAvatarRequest? {
        guard let profile = tag?.visualProfile, let path = profile.foregroundAssetPath,
              let url = assetURL(path) else { return nil }
        return .init(url: url, revision: profile.updatedAt, pixels: Int(ceil(320 * scale)))
    }

    var body: some View {
        let request = request
        Group {
            if let logo, loaded == request {
                Image(decorative: logo, scale: scale).resizable().scaledToFit()
            } else {
                Text(title).font(.headline).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, reservesArrows ? 33 : 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityIdentifier("creator.work.face." + (tag.map { String($0.id) } ?? "untagged"))
        .task(id: request) {
            guard let request else { loaded = nil; logo = nil; return }
            let image = await WorkTopicAvatarCache.shared.image(for: request)
            guard !Task.isCancelled else { return }
            logo = image
            loaded = request
        }
    }
}
