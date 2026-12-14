import SwiftUI

struct HomeShuffleLayout {
    let center: CGPoint
    let cover: CGSize
    let landing: CGPoint
    let info: CGRect
    let stacked: Bool
    let stride: CGFloat

    init(_ size: CGSize) {
        let w = size.width, h = size.height
        center = CGPoint(x: w / 2, y: h / 2)
        stacked = w < 680
        if stacked {
            let height = max(1, min(420, h * 0.46, w * 0.88))
            cover = CGSize(width: height * 0.77, height: height)
            let top = max(24, (h - height - 340) / 2)
            landing = CGPoint(x: w / 2, y: top + height / 2)
            let y = top + height + 22
            info = CGRect(x: 28, y: y, width: max(1, w - 56), height: max(1, min(300, h - y - 20)))
        } else {
            let width = min(1080, w * 0.88)
            let gap = min(56, width * 0.065)
            let height = max(1, min(612, h * 0.74, width * 0.54))
            cover = CGSize(width: height * 0.77, height: height)
            let x = (w - width) / 2
            landing = CGPoint(x: x + cover.width / 2, y: h / 2)
            let block = min(max(300, height), max(1, h - 88))
            info = CGRect(x: x + cover.width + gap, y: (h - block) / 2,
                          width: width - gap - cover.width, height: block)
        }
        stride = min(w * 0.192, cover.width * 0.78)
    }
}

/// Drive the entire arc from elapsed time. The signed wrap happens out of
/// sight, including in small libraries where there are only two covers.
struct HomeShuffleMotion {
    let round: HomeShuffleRound
    let fan: Double
    let remaining: Double
    let reveal: Double
    let settle: Double
    let burst: Double

    init(round: HomeShuffleRound, progress: Double) {
        self.round = round
        fan = Self.ease(progress / 0.16)
        let travel = Self.ease((progress - 0.16) / 0.64)
        remaining = Double(round.steps) * pow(1 - travel, round.easing)
        reveal = Self.ease((progress - 0.77) / 0.11)
        settle = Self.ease((progress - 0.865) / 0.135)
        burst = min(1, max(0, (progress - 0.79) / 0.21))
    }

    static func ease(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    func distance(_ index: Int) -> Double {
        let period = Double(round.covers.count)
        let d = Double(index) - remaining
        return (d - period * (d / period).rounded()) * round.direction
    }

    func pose(_ index: Int, in layout: HomeShuffleLayout) -> Pose {
        let d = distance(index)
        let depth = abs(d)
        let winner = index == 0
        let lead = round.returning && index == round.steps % round.covers.count
        let home = winner ? settle : (lead ? 1 - fan : 0)
        let edge = min(Double(round.covers.count) / 2, layout.stacked ? 2.65 : 3.5)
        let visibility = Self.ease((edge - depth) / min(0.75, edge * 0.5))
        let opacity = visibility * (lead ? 1 : fan) * (winner ? 1 : 1 - reveal)
        let offset = d * layout.stride * (0.88 + 0.12 / (1 + depth)) * fan * (1 + 0.55 * reveal)
        let arc = min(depth, 3) * layout.cover.height * 0.041 * fan
        let x = layout.center.x + offset + (layout.landing.x - layout.center.x) * home
        let y = layout.center.y + arc + (layout.landing.y - layout.center.y) * home
        let flat = (layout.stacked ? 0.84 : 0.75) / (1 + depth * 0.21)
        let scale = flat + (1 - flat) * (winner ? reveal : home)
        return Pose(center: CGPoint(x: x, y: y), scale: scale, opacity: opacity, depth: depth,
                    tilt: -tanh(d) * 39 * fan, lift: winner ? sin(.pi * burst) * 0.048 : 0)
    }

    struct Pose {
        let center: CGPoint
        let scale, opacity, depth, tilt, lift: Double
    }
}

struct HomeShuffleStage<Information: View>: View {
    let layout: HomeShuffleLayout
    let round: HomeShuffleRound
    let books: [LibraryBook]
    let motion: HomeShuffleMotion
    let tint: Color
    let secondary: Color
    let revealed: Bool
    let title: String
    let open: () -> Void
    @ViewBuilder let information: () -> Information

    var body: some View {
        let focus = motion.pose(0, in: layout)
        let glow = max(layout.cover.width, layout.cover.height)
        ZStack {
            RadialGradient(colors: [tint.opacity(0.62), secondary.opacity(0.22), .clear],
                           center: .center, startRadius: 0, endRadius: glow * 0.88)
                .frame(width: glow * 1.8, height: glow * 1.8)
                .scaleEffect(0.64 + 0.36 * motion.reveal)
                .position(focus.center)
                .opacity(motion.reveal)
                .allowsHitTesting(false)
            ForEach(books) { book in
                if let i = round.covers.firstIndex(of: book.id) {
                    let pose = motion.pose(i, in: layout)
                    let selected = i == 0
                    let cover = ShuffleArtwork(book: book, size: layout.cover,
                                               hero: selected || i == round.steps % round.covers.count,
                                               interactive: selected && revealed, shine: selected ? motion.burst : 0)
                    Group {
                        if selected && revealed {
                            Button(action: open) { cover }
                                .buttonStyle(.plain)
                                .accessibilityLabel(title)
                                .accessibilityIdentifier("home.shuffle.cover")
                        } else {
                            cover.accessibilityHidden(true).allowsHitTesting(false)
                        }
                    }
                    .shadow(color: .black.opacity(0.26), radius: 18, y: 14)
                    .rotation3DEffect(.degrees(pose.tilt), axis: (0, 1, 0), perspective: 0.46)
                    .scaleEffect(pose.scale + pose.lift)
                    .blur(radius: min(4, max(0, pose.depth - 0.7) * 1.55))
                    .opacity(pose.opacity * (1 - min(0.26, pose.depth * 0.09)))
                    .position(pose.center)
                    .zIndex(8 - pose.depth)
                }
            }
            if motion.burst > 0 && motion.burst < 1 {
                ShuffleSparks(progress: motion.burst, tint: tint)
                    .frame(width: glow * 1.8, height: glow * 1.8)
                    .position(focus.center)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(9)
            }
            information()
                .frame(width: layout.info.width, height: layout.info.height)
                .position(x: layout.info.midX, y: layout.info.midY)
                .allowsHitTesting(revealed)
                .accessibilityHidden(!revealed)
                .disabled(!revealed)
                .zIndex(10)
        }
    }
}

private struct ShuffleArtwork: View {
    let book: LibraryBook
    let size: CGSize
    let hero: Bool
    let interactive: Bool
    let shine: Double
    @Environment(\.coverPrivacyRevealAllowed) private var revealAllowed
    @Environment(\.nyaehAccentColor) private var accent

    var body: some View {
        if book.coverPath == nil {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(LinearGradient(colors: [accent.opacity(0.36), accent.opacity(0.09)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "book.closed")
                        .font(.system(size: size.width * 0.20, weight: .light))
                        .foregroundStyle(.secondary)
                }
                .frame(width: size.width, height: size.height)
        } else {
            thumbnail
        }
    }

    private var thumbnail: some View {
        // The decoys use a fixed thumbnail bucket even while moving towards the centre.
        let ratio = hero ? 1 : min(1, 128 / size.height)
        return BookCoverThumbnail(book: book, width: size.width * ratio, height: size.height * ratio,
                                  cornerRadius: 10 * ratio, fitsEntireImage: true, showsFitBackground: false,
                                  perspectivePreview: interactive, reservesCanvas: false)
            .environment(\.coverPrivacyRevealAllowed, interactive && revealAllowed)
            .overlay {
                if shine > 0 && shine < 0.82 {
                    GeometryReader { box in
                        LinearGradient(colors: [.clear, .white.opacity(0.12), .white.opacity(0.52), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: box.size.width * 0.55, height: box.size.height * 1.5)
                            .rotationEffect(.degrees(18))
                            .offset(x: box.size.width * (shine * 2.8 - 0.85), y: -box.size.height * 0.25)
                    }
                    .clipShape(.rect(cornerRadius: 10))
                    .allowsHitTesting(false)
                }
            }
            .scaleEffect(1 / ratio)
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
    }
}

private struct ShuffleSparks: View {
    let progress: Double
    let tint: Color

    var body: some View {
        Canvas { context, size in
            for i in 0..<28 {
                let angle = Double(i) * 2.39996
                let distance = (0.25 + 0.23 * (1 - pow(1 - progress, 3))) * (0.8 + 0.05 * Double(i % 5))
                let x = size.width * (0.5 + 0.84 * cos(angle) * distance)
                let y = size.height * (0.5 + sin(angle) * distance)
                let radius = (1.2 + Double(i % 4) * 0.6) * sin(.pi * progress)
                let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(i.isMultiple(of: 3) ? tint : .white))
            }
        }
    }
}
