import SwiftUI

/// Value-only artwork can survive the outgoing view. Responders and actions
/// stay with the real toolbar items throughout the transition.
enum RootToolbarMark: Equatable, View {
    case symbol(String)
    case path([String], width: CGFloat)
    case choice(String, abbreviation: String? = nil)
    case direction(ascending: Bool)
    case category([CategoryToolbarSegment], namespace: String?)
    case segment(CategoryToolbarSegment)

    var body: some View {
        switch self {
        case let .path(labels, width):
            Text(verbatim: labels.joined(separator: "  ›  ")).font(.system(size: 13))
                .lineLimit(1).truncationMode(.middle).frame(width: max(0, width - 16))
        case .symbol(let name):
            Image(systemName: name)
        case .segment(let segment):
            segment
        case let .choice(name, abbreviation):
            HStack(spacing: 5) {
                if let abbreviation { Text(verbatim: abbreviation).font(.system(size: 14, weight: .semibold)) }
                else { Image(systemName: name) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
            }
        case .direction(let ascending):
            ToolbarSortDirectionSymbol(ascending: ascending)
        case let .category(segments, namespace):
            HStack(spacing: 2) {
                ForEach(segments, id: \.symbol) { segment in
                    segment.modifier(ToolbarButtonFace(geometry: segment.geometry, selected: segment.selected))
                }
                if let namespace {
                    Divider().frame(height: 17)
                    RootToolbarMark.choice(namespace).modifier(ToolbarButtonFace(geometry: .menu))
                }
            }
            .padding(.horizontal, 3)
            .fixedSize()
        }
    }

    func label(_ title: String, item: String, selected: Bool = false) -> some View {
        Label { Text(title) } icon: { self }
            .modifier(RegisterToolbarArtwork(item: item, mark: self, selected: selected))
    }
}

struct CategoryToolbarSegment: Equatable, View {
    let symbol: String
    let title: String?
    let selected: Bool

    var geometry: ToolbarButtonGeometry { title == nil ? .segment : .textSegment }
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            if let title { Text(title).font(.body) }
        }
    }
}

struct RootToolbarArtwork: Equatable, View {
    let mark: RootToolbarMark
    let geometry: ToolbarButtonGeometry?
    let selected: Bool
    let enabled: Bool

    var body: some View {
        Group {
            if case .category = mark { mark }
            else if case .path = mark { mark }
            else { mark.modifier(ToolbarButtonFace(geometry: geometry, selected: selected)) }
        }
        .opacity(enabled ? 1 : 0.4)
    }
}

struct RegisterToolbarArtwork: ViewModifier {
    let item: String
    let mark: RootToolbarMark
    var selected = false
    @Environment(\.rootToolbarGlass) private var glass
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        let artwork = RootToolbarArtwork(mark: mark, geometry: glass?.layout?.geometry(for: item),
                                        selected: selected, enabled: enabled)
        content.onChange(of: artwork, initial: true) { _, value in
            if let glass, glass.layout == nil || glass.layout?.group(for: item) != nil, glass.artwork[item] != value {
                glass.artwork[item] = value
            }
        }
    }
}
