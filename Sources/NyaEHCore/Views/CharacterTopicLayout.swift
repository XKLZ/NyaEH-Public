import SwiftUI

/// The expansion range is part of the native scroll document. Only the selected work receives its height.
struct CharacterTopicLayout<Content: View>: View {
    let browsing: CharacterTopicBrowsingState
    let firstID: String
    var placeholder = false
    @ViewBuilder let content: (CharacterPanelPresentation) -> Content

    var body: some View {
        GeometryReader { viewport in
            GeometryReader { extended in
                if viewport.size.height > 0 {
                    let sidebar = max(0, extended.size.width - viewport.size.width)
                    let page = TopicPageGeometry(width: viewport.size.width + sidebar, sidebar: sidebar, height: viewport.size.height)
                    CharacterPanelScroll(browsing: browsing, firstID: firstID, page: page, placeholder: placeholder, content: content)
                        .environment(\.topicPageGeometry, page)
                        .environment(\.workTopicSidebarUnderlap, sidebar)
                }
            }
            .ignoresSafeArea(.container, edges: .leading)
        }
    }
}

struct CharacterPanelPresentation {
    let page: TopicPageGeometry
    let geometry: CharacterPanelScrollGeometry
    let expandedID: String
    let progress: CGFloat
    let open: (_ sectionID: String, _ compactOrigin: CGFloat, _ nameplateHeight: CGFloat) -> Void
    let close: () -> Void

    func expansion(for sectionID: String) -> CGFloat { sectionID == expandedID ? progress : 0 }
}

private struct CharacterPanelScroll<Content: View>: View {
    let browsing: CharacterTopicBrowsingState
    let firstID: String
    let page: TopicPageGeometry
    let placeholder: Bool
    @ViewBuilder let content: (CharacterPanelPresentation) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scroll: ScrollPosition
    @State private var offset: CGFloat
    @State private var needsRestore = true

    private var geometry: CharacterPanelScrollGeometry { CharacterPanelScrollGeometry(viewportHeight: page.height) }

    init(browsing: CharacterTopicBrowsingState, firstID: String, page: TopicPageGeometry, placeholder: Bool,
         @ViewBuilder content: @escaping (CharacterPanelPresentation) -> Content) {
        self.browsing = browsing
        self.firstID = firstID
        self.page = page
        self.placeholder = placeholder
        self.content = content
        let entry = browsing.verticalOffset ?? CharacterPanelScrollGeometry(viewportHeight: page.height).travel
        _scroll = State(initialValue: ScrollPosition(y: entry))
        _offset = State(initialValue: entry)
    }

    var body: some View {
        let progress = geometry.expansion(offset: offset, anchor: browsing.localHero)
        let lift = browsing.localHero?.additionalLift(in: geometry, progress: progress, offset: offset) ?? 0
        let presentation = CharacterPanelPresentation(page: page, geometry: geometry,
                                                      expandedID: browsing.localHero?.sectionID ?? firstID,
                                                      progress: progress, open: open, close: close)
        ScrollView {
            VStack(spacing: 0) {
                Color.clear.frame(height: geometry.travel * (1 - progress))
                    .accessibilityHidden(true)
                content(presentation)
                    .padding(.top, WorkTopicHeaderMetrics.topInset - lift)
                    .padding(.bottom, 14 + lift)
            }
            .frame(minHeight: page.height + geometry.travel, alignment: .top)
        }
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: Snapshot.self) { snapshot in
            Snapshot(y: max(0, snapshot.contentOffset.y + snapshot.contentInsets.top),
                     limit: max(0, snapshot.contentSize.height + snapshot.contentInsets.top + snapshot.contentInsets.bottom - snapshot.containerSize.height),
                     ready: snapshot.contentSize.height > 0 && snapshot.containerSize.height > 0)
        } action: { previous, next in
            guard next.ready else { return }
            if needsRestore {
                needsRestore = false
                let target = min(next.limit, browsing.verticalOffset ?? geometry.travel)
                if abs(target - next.y) > 1 {
                    offset = target
                    scroll.scrollTo(y: target)
                    return
                }
            }
            if !placeholder {
                if let anchor = browsing.localHero, next.y >= anchor.compactOffset - 1, previous.y < next.y {
                    browsing.localHero = nil
                }
                browsing.verticalOffset = next.y
            }
            offset = next.y
        }
        .onChange(of: browsing.scrollAdjustment) { _, adjustment in
            guard !placeholder, let adjustment else { return }
            offset = adjustment.offset
            scroll.scrollTo(y: adjustment.offset)
        }
        .onChange(of: geometry.travel) { old, new in
            guard !needsRestore else { return }
            let delta = new - old
            if var anchor = browsing.localHero {
                anchor.compactOffset += delta
                if !placeholder { browsing.localHero = anchor }
                scroll.scrollTo(y: max(0, offset + delta))
            } else if offset >= old - 1 {
                scroll.scrollTo(y: max(0, offset + delta))
            } else {
                scroll.scrollTo(y: new * offset / old)
            }
        }
    }

    private func open(_ sectionID: String, _ origin: CGFloat, _ nameplateHeight: CGFloat) {
        guard !placeholder else { return }
        let destination: CGFloat
        if sectionID == firstID {
            browsing.localHero = nil
            destination = 0
        } else {
            let previous = browsing.localHero
            let anchor: CharacterPanelScrollAnchor
            if let previous, previous.sectionID == sectionID {
                anchor = previous
            } else {
                anchor = geometry.anchor(for: sectionID, origin: origin, nameplateHeight: nameplateHeight,
                                         currentOffset: offset, viewportHeight: page.height)
            }
            browsing.localHero = anchor
            destination = anchor.compactOffset - anchor.distance(in: geometry)
        }
        move(to: destination)
    }

    private func close() {
        move(to: browsing.localHero?.compactOffset ?? geometry.travel)
    }

    private func move(to target: CGFloat) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.34)) {
            scroll.scrollTo(y: max(0, target))
        }
    }

    private struct Snapshot: Equatable {
        let y: CGFloat
        let limit: CGFloat
        let ready: Bool
    }
}
