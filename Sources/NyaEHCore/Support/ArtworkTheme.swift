import SwiftUI

enum ArtworkStyle: String, CaseIterable, Sendable {
    case natural, vivid, immersive
    var title: L10nKey {
        switch self {
        case .natural: .artNatural
        case .vivid: .artVivid
        case .immersive: .artImmersive
        }
    }
}

extension EnvironmentValues {
    @Entry var artworkStyle: ArtworkStyle = .vivid
}

enum ArtworkUsage: CaseIterable { case home, detail, topic }

struct ArtworkTheme {
    let primary, secondary, accent: NSColor
    let background, surface, foreground, secondaryForeground: NSColor
    let mesh: [NSColor]
    let coverage: Double
}

enum ArtworkThemeResolver {
    static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        func luminance(_ input: NSColor) -> Double {
            let c = input.usingColorSpace(.sRGB) ?? input
            return 0.2126*ArtworkLab.linear(c.redComponent) + 0.7152*ArtworkLab.linear(c.greenComponent) + 0.0722*ArtworkLab.linear(c.blueComponent)
        }
        let x = luminance(a), y = luminance(b)
        return (max(x, y)+0.05)/(min(x, y)+0.05)
    }

    static func theme(_ palette: ArtworkPalette, style: ArtworkStyle, scheme: ColorScheme,
                      usage: ArtworkUsage, manual: Bool = false, tuning: ArtworkTuning = .init()) -> ArtworkTheme {
        let dark = scheme == .dark
        let style = manual ? ArtworkStyle.vivid : style
        let params: (chroma: Double, depth: Double, coverage: Double) = switch style {
        case .natural: (0.74, 0.13, 0.63)
        case .vivid: (1.08, 0.20, 0.86)
        case .immersive: (1.28, 0.26, 1)
        }
        let labs = palette.sourceHexColors.compactMap(ArtworkLab.init(hex:))
        let base = labs.first ?? ArtworkLab(0.6, 0, 0)
        let other = labs.count > 1 ? labs[1] : base
        let spot = labs.count > 2 && palette.candidates.count > 2 ? labs[2] : base
        let scale = manual ? 1 : params.chroma*tuning.chroma
        let depth = params.depth * (usage == .detail ? 0.78 : 1)
        let fg = dark ? NSColor.white : NSColor.black
        let surface = NSColor(srgbRed: dark ? 0.085 : 1, green: dark ? 0.09 : 1, blue: dark ? 0.105 : 1, alpha: 1)
        let coverage = min(1, params.coverage * tuning.strength)
        let mesh = (0..<3).map { index -> NSColor in
            let lab = labs.indices.contains(index) ? labs[index] : base
            let offset = [0.0, 0.065, -0.038][index]
            let light = (dark ? 0.205+depth : 1-depth) + offset + (lab.l-0.55)*0.12 + tuning.lightness
            var l = min(dark ? 0.515 : 0.975, max(dark ? 0.18 : 0.71, light))
            var result = lab.color(lightness: l, chroma: scale)
            while contrast(fg, result) < 5.0 && l > 0.12 && l < 0.98 {
                l += dark ? -0.015 : 0.015
                result = lab.color(lightness: l, chroma: scale)
            }
            return result
        }
        let back = base.color(lightness: dark ? 0.17 : 0.968, chroma: 0.28*scale)
        let backgrounds = mesh + [back, surface]
        func readable(_ lab: ArtworkLab, from initial: Double) -> NSColor {
            var l = initial
            for _ in 0..<24 {
                let c = lab.color(lightness: l, chroma: scale)
                if backgrounds.allSatisfy({ contrast(c, $0) >= 4.5 }) { return c }
                l += dark ? 0.024 : -0.024
            }
            return fg
        }
        return ArtworkTheme(primary: base.color(chroma: scale), secondary: other.color(chroma: scale),
                            accent: readable(spot, from: dark ? 0.79 : 0.46), background: back,
                            surface: surface, foreground: fg,
                            secondaryForeground: readable(ArtworkLab(0.5, 0, 0), from: dark ? 0.72 : 0.48),
                            mesh: mesh, coverage: coverage)
    }
}

struct WorkDetailBackgroundPalette: Equatable {
    let raw: ArtworkPalette?
    var manual = false
    static let white = Self(raw: nil)
    var isWhiteFallback: Bool { raw == nil }
    func baseColor(colorScheme: ColorScheme) -> NSColor {
        colorScheme == .dark ? NSColor(srgbRed: 0.055, green: 0.057, blue: 0.064, alpha: 1) : .white
    }
    func meshColors(colorScheme: ColorScheme, style: ArtworkStyle = .vivid) -> [NSColor] {
        guard let raw else { return Array(repeating: baseColor(colorScheme: colorScheme), count: 3) }
        return ArtworkThemeResolver.theme(raw, style: style, scheme: colorScheme, usage: .topic, manual: manual).mesh
    }
}

extension ArtworkPalette {
    static func solid(_ hex: String) -> Self {
        .init(sourceHexColors: Array(repeating: hex, count: 3))
    }
}

/// Shared by the production pages, the settings sample and the palette lab.
struct ArtworkBackdrop: View {
    let theme: ArtworkTheme
    let usage: ArtworkUsage

    var body: some View {
        let colors = theme.mesh.map(Color.init(nsColor:))
        let base = Color(nsColor: theme.background)
        ZStack {
            Color(nsColor: theme.surface)
            switch usage {
            case .topic:
                MeshGradient(width: 3, height: 3, points: [
                    .init(0, 0), .init(0.48, 0), .init(1, 0),
                    .init(0, 0.46), .init(0.54, 0.4), .init(1, 0.52),
                    .init(0, 1), .init(0.52, 1), .init(1, 1)
                ], colors: [colors[0], colors[1], base, colors[2], colors[0], colors[1], base, colors[2], colors[0]])
                .opacity(theme.coverage)
            case .home:
                // The large cover occupies the leading quarter. Keep the dominant color visible beside it.
                LinearGradient(stops: [
                    .init(color: colors[0], location: 0.34),
                    .init(color: colors[1].opacity(0.76), location: 0.68),
                    .init(color: base, location: 1)
                ], startPoint: .leading, endPoint: .bottomTrailing)
                .overlay {
                    LinearGradient(colors: [colors[2].opacity(0.66), .clear, .clear],
                                   startPoint: .topTrailing, endPoint: .bottomLeading)
                }
                .opacity(theme.coverage)
            case .detail:
                LinearGradient(colors: [colors[0], colors[1].opacity(0.56), colors[2].opacity(0.17), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(theme.coverage * 0.84)
            }
        }
    }
}
