import SwiftUI

/// Only a successful action in this button starts a pulse. The displayed
/// mark still comes from the catalog, including changes from other editions.
struct BookDetailFavoriteButton: View {
    let marked: Bool
    let compact: Bool
    let localizer: AppLocalizer
    let toggle: () -> Bool?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var pulse = 0
    @State private var adding = false

    private struct Motion {
        var scale: CGFloat = 1
        var burst: CGFloat = 1
    }

    var body: some View {
        Button {
            guard let saved = toggle(), !reduceMotion else { return }
            adding = saved
            pulse += 1
        } label: {
            Image(systemName: marked ? "heart.fill" : "heart")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(marked || hovering ? Color.red : Color.primary)
                .keyframeAnimator(initialValue: Motion(), trigger: pulse) { [reduceMotion, adding, marked] icon, motion in
                    icon.scaleEffect(reduceMotion ? 1 : motion.scale)
                        .overlay {
                            if adding && marked && !reduceMotion && motion.burst < 1 {
                                Self.sparks(progress: motion.burst)
                            }
                        }
                } keyframes: { [adding] _ in
                    KeyframeTrack(\.scale) {
                        MoveKeyframe(adding ? 0.84 : 1)
                        CubicKeyframe(adding ? 1.27 : 0.78, duration: 0.10)
                        CubicKeyframe(adding ? 0.95 : 1, duration: 0.12)
                        CubicKeyframe(1, duration: 0.14)
                    }
                    KeyframeTrack(\.burst) {
                        MoveKeyframe(adding ? 0 : 1)
                        LinearKeyframe(1, duration: 0.46)
                    }
                }
        }
        .buttonStyle(HeartStyle(hovering: hovering, compact: compact, reduceMotion: reduceMotion))
        .onHover { hovering = $0 }
        .accessibilityIdentifier(compact ? "detail.compact.favorite" : "detail.hero.favorite")
        .accessibilityLabel(localizer.string(.toggleFavorite))
        .accessibilityValue(localizer.string(marked ? .markedStatus : .marked))
        .help(localizer.string(.toggleFavorite))
    }

    nonisolated private static func sparks(progress: CGFloat) -> some View {
        let travel = 1 - (1 - progress) * (1 - progress)
        let intensity = min(progress / 0.27, (1 - progress) / 0.73)
        return ZStack {
            ForEach(0..<8, id: \.self) { index in
                let warm = index.isMultiple(of: 2)
                Image(systemName: "sparkle")
                    .font(.system(size: warm ? 8 : 6))
                    .foregroundStyle(warm ? Color.orange : .pink)
                    .scaleEffect(intensity)
                    .offset(y: -(10 + travel * (warm ? 17 : 14)))
                    .rotationEffect(.degrees(Double(index) * 45 + 16))
            }
        }
        .opacity(intensity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct HeartStyle: ButtonStyle {
        let hovering: Bool
        let compact: Bool
        let reduceMotion: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.84 : hovering ? 1.14 : 1))
                .frame(width: 30, height: compact ? 30 : 26)
                .background(.red.opacity(hovering ? 0.10 : 0), in: Circle())
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.14), value: hovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}
