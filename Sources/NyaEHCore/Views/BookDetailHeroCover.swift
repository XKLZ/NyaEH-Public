import SwiftUI

struct BookDetailHeroSurface: View {
    let layout: BookDetailHeroMotionMetrics.Layout
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
        Group {
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Color.clear.glassEffect(.regular, in: shape)
            }
        }
        .overlay { if contrast == .increased { shape.strokeBorder(.primary.opacity(0.4)) } }
        .frame(width: layout.cardFrame.width, height: layout.cardFrame.height)
        .position(x: layout.cardFrame.midX, y: layout.cardFrame.midY)
        .allowsHitTesting(false)
    }
}

struct BookDetailHeroCover: View {
    let book: LibraryBook
    let editions: BookDetailEditions?
    let layout: BookDetailHeroMotionMetrics.Layout
    let localizer: AppLocalizer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let cover = layout.coverFrame
        let depth = layout.secondaryOpacity
        ZStack(alignment: .topLeading) {
            // Keep the thumbnail request at its expanded size through the whole scroll.
            stack(depth: depth)
                .scaleEffect(cover.width / layout.expandedCoverSize.width)
                .position(x: cover.midX, y: cover.midY)
            if let editions, depth > 0 {
                BookDetailVersionPicker(editions: editions, localizer: localizer)
                    .frame(maxWidth: layout.expandedCoverSize.width + 12)
                    .opacity(depth)
                    .position(x: cover.midX, y: cover.maxY + 30)
                    .allowsHitTesting(!layout.isCompact)
                    .accessibilityHidden(layout.isCompact)
            }
        }
    }

    private func stack(depth: CGFloat) -> some View {
        let size = layout.expandedCoverSize
        let radius = min(15, size.width * 0.055)
        return ZStack {
            if let editions, depth > 0 {
                ForEach(Array(editions.backCovers.enumerated()), id: \.element.id) { index, back in
                    let side: CGFloat = index == 0 ? 1 : -1
                    BookCoverThumbnail(book: back, width: size.width, height: size.height, cornerRadius: radius,
                                       showsFitBackground: false)
                        .scaleEffect(0.94)
                        .rotationEffect(.degrees(5 * side * depth))
                        .offset(x: side * min(12, size.width * 0.06) * depth, y: -5 * depth)
                        .opacity(depth)
                        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            BookCoverThumbnail(book: book, width: size.width, height: size.height, cornerRadius: radius,
                               fitsEntireImage: true, showsFitBackground: false, perspectivePreview: !reduceMotion,
                               reservesCanvas: false)
                .rotation3DEffect(.degrees(-5 * depth), axis: (0, 1, 0), perspective: 0.4)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 7)
                .allowsHitTesting(!layout.isCompact)
        }
        .frame(width: size.width, height: size.height)
    }
}
