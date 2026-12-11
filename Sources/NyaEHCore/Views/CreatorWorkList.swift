import SwiftUI

struct CreatorWorkAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Keep the opening row over its plaque. When later rows extend past the bottom,
/// the space above the first row scrolls away so the column can reach the window top.
struct CreatorWorkListLayout {
    static let gap: CGFloat = 6
    let frame: CGRect
    let topPadding: CGFloat
    let initialScrollFraction: CGFloat
    let reversed: Bool

    init(anchor: CGRect, viewport: CGSize, index: Int, count: Int) {
        let stride = anchor.height + Self.gap
        let above = anchor.minY
        let below = viewport.height - anchor.maxY
        // At an endpoint with no room in the natural direction, unfold toward
        // the available side. The nearest neighbour is still one card away.
        reversed = (index == count - 1 && above < stride && below > above)
            || (index == 0 && below < stride && above > below)
        let row = reversed ? count - 1 - index : index
        let top = anchor.minY - CGFloat(row) * stride
        let contentHeight = CGFloat(count) * stride - Self.gap
        let bottom = top + contentHeight
        let y = bottom > viewport.height ? 0 : max(0, top)
        topPadding = max(0, top - y)
        let height = max(0, min(viewport.height, bottom) - y)
        frame = CGRect(x: anchor.minX, y: y, width: anchor.width, height: height)
        let overflow = topPadding + contentHeight - height
        initialScrollFraction = overflow > 0 ? min(1, max(0, (y - top) / overflow)) : 0
    }
}

struct CreatorWorkList: View {
    let sections: [CreatorTopicSection]
    let selected: WorkCreatorSection.ID
    let anchor: CGRect
    let viewport: CGSize
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onChoose: (WorkCreatorSection.ID) -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var keyboardChoice: WorkCreatorSection.ID?
    @State private var unfolded = false

    var body: some View {
        let index = sections.firstIndex { $0.id == selected } ?? 0
        let layout = CreatorWorkListLayout(anchor: anchor, viewport: viewport, index: index, count: sections.count)
        let order = layout.reversed ? Array(sections.reversed()) : sections
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(.rect).onTapGesture(perform: onClose).accessibilityHidden(true)
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    LazyVStack(spacing: CreatorWorkListLayout.gap) {
                        ForEach(order) { section in option(section) }
                    }
                    .padding(.top, layout.topPadding)
                    .background(alignment: .top) {
                        if layout.topPadding > 0 {
                            Color.clear.frame(height: layout.topPadding)
                                .contentShape(.rect).onTapGesture(perform: onClose)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(UnitPoint(x: 0, y: layout.initialScrollFraction), for: .initialOffset)
                .frame(width: layout.frame.width, height: layout.frame.height)
                .mask(alignment: .top) {
                    Rectangle()
                        .frame(height: unfolded ? layout.frame.height : anchor.height)
                        .offset(y: unfolded ? 0 : anchor.minY - layout.frame.minY)
                }
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                    let current = order.firstIndex { $0.id == (keyboardChoice ?? selected) } ?? 0
                    let next = current + (key.key == .upArrow ? -1 : 1)
                    guard order.indices.contains(next) else { return .handled }
                    keyboardChoice = order[next].id
                    reader.scrollTo(order[next].id)
                    return .handled
                }
                .onKeyPress(keys: [.return, .space]) { _ in
                    onChoose(keyboardChoice ?? selected)
                    return .handled
                }
                .onKeyPress(.escape) { onClose(); return .handled }
                .onExitCommand(perform: onClose)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(localizer.string(.unifiedTopicWorkPicker))
                .accessibilityIdentifier("creator.work.list")
                .position(x: layout.frame.midX, y: layout.frame.midY)
            }
        }
        .background {
            // A click in the toolbar or sidebar lies outside this topic's dismissal surface.
            CharacterPeerHoverArea(onMove: { _ in }, onOutsideClick: onClose, onResignKey: onClose)
        }
        .onChange(of: sections.map(\.id)) { onClose() }
        .onAppear {
            focused = true
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { unfolded = true }
        }
    }

    private func option(_ section: CreatorTopicSection) -> some View {
        let title = section.title ?? localizer.string(.creatorUntaggedWork)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { onChoose(section.id) } label: {
            CreatorWorkFace(tag: section.tag, title: title, assetURL: assetURL, reservesArrows: false)
                .frame(width: anchor.width, height: anchor.height)
                .contentShape(shape)
        }
        .buttonStyle(.plain).focusable(false)
        .glassEffect(.regular.interactive(), in: shape)
        .overlay {
            if section.id == selected || section.id == keyboardChoice {
                shape.strokeBorder(.primary.opacity(section.id == keyboardChoice ? 0.75 : 0.4),
                                   lineWidth: section.id == keyboardChoice ? 2 : 1.5)
                    .allowsHitTesting(false)
            }
        }
        .id(section.id)
        .accessibilityLabel(title)
        .accessibilityAddTraits(section.id == selected ? .isSelected : [])
        .accessibilityIdentifier("creator.work.option." + section.id.accessibilitySuffix)
    }
}
