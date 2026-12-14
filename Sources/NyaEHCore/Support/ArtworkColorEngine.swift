import AppKit
import ImageIO

enum ArtworkSource: String, CaseIterable, Codable, Sendable {
    case cover, logo, background, portrait, wall
}

struct ArtworkTuning: Equatable, Hashable, Sendable {
    var colorWeight = 1.0
    var chroma = 1.0
    var lightness = 0.0
    var strength = 1.0
}

struct ArtworkCandidate: Codable, Equatable, Sendable {
    let hex: String
    let coverage: Double
    let score: Double
}

/// Store image colors only. Appearance and contrast adjustments belong to the renderer.
struct ArtworkPalette: Codable, Equatable, Sendable {
    static let version = 3
    var version: Int
    var sourceHexColors: [String]
    var source: ArtworkSource?
    var candidates: [ArtworkCandidate]

    init(sourceHexColors: [String], version: Int = Self.version, source: ArtworkSource? = nil,
         candidates: [ArtworkCandidate] = []) {
        self.version = version
        self.sourceHexColors = sourceHexColors
        self.source = source
        self.candidates = candidates
    }

    var isValid: Bool {
        version == Self.version && sourceHexColors.count == 3 &&
            sourceHexColors.allSatisfy { NSColor.nyaehColor(hex: $0) != nil }
    }

    var primary: String? { sourceHexColors.first }
    var hasColor: Bool { sourceHexColors.contains { (ArtworkLab(hex: $0)?.chroma ?? 0) > 0.026 } }
}

typealias TagVisualBackgroundPalette = ArtworkPalette

/// OKLab, with normalized sRGB input. Compress only chroma when OKLCH falls outside sRGB.
struct ArtworkLab: Sendable {
    let l, a, b: Double
    var chroma: Double { hypot(a, b) }
    var hue: Double { atan2(b, a) }
    init(_ l: Double, _ a: Double, _ b: Double) { self.l = l; self.a = a; self.b = b }

    init?(hex: String) {
        guard let c = NSColor.nyaehColor(hex: hex) else { return nil }
        self.init(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent)
    }

    static func linear(_ s: Double) -> Double {
        s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }

    init(red: Double, green: Double, blue: Double) {
        let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
        let x = cbrt(0.4122214708*r + 0.5363325363*g + 0.0514459929*b)
        let y = cbrt(0.2119034982*r + 0.6806995451*g + 0.1073969566*b)
        let z = cbrt(0.0883024619*r + 0.2817188376*g + 0.6299787005*b)
        self.init(0.2104542553*x + 0.793617785*y - 0.0040720468*z,
                  1.9779984951*x - 2.428592205*y + 0.4505937099*z,
                  0.0259040371*x + 0.7827717662*y - 0.808675766*z)
    }

    func color(lightness: Double? = nil, chroma scale: Double = 1) -> NSColor {
        let light = min(1, max(0, lightness ?? l))
        func rgb(_ factor: Double) -> SIMD3<Double> {
            let ax = a*factor, bx = b*factor
            let x = light + 0.3963377774*ax + 0.2158037573*bx
            let y = light - 0.1055613458*ax - 0.0638541728*bx
            let z = light - 0.0894841775*ax - 1.291485548*bx
            let p = x*x*x, q = y*y*y, s = z*z*z
            return .init(4.0767416621*p - 3.3077115913*q + 0.2309699292*s,
                         -1.2684380046*p + 2.6097574011*q - 0.3413193965*s,
                         -0.0041960863*p - 0.7034186147*q + 1.707614701*s)
        }
        func inside(_ c: SIMD3<Double>) -> Bool { c.min() >= -0.000001 && c.max() <= 1.000001 }
        var c = rgb(scale)
        if !inside(c) {
            var lo = 0.0, hi = scale
            for _ in 0..<12 {
                let mid = (lo + hi) * 0.5
                if inside(rgb(mid)) { lo = mid } else { hi = mid }
            }
            c = rgb(lo)
        }
        func encoded(_ x: Double) -> Double {
            let t = min(1, max(0, x))
            return t <= 0.0031308 ? t * 12.92 : 1.055 * pow(t, 1 / 2.4) - 0.055
        }
        return NSColor(srgbRed: encoded(c.x), green: encoded(c.y), blue: encoded(c.z), alpha: 1)
    }

    func distanceSquared(_ p: Self) -> Double {
        let x = l-p.l, y = a-p.a, z = b-p.b
        return x*x + y*y + z*z
    }
}

private struct ArtworkSample {
    let color: ArtworkLab
    let area: Double
    let weight: Double
}

private enum ArtworkColorSampler {
    static func samples(_ image: CGImage, source: ArtworkSource) -> [ArtworkSample] {
        let longest = source == .wall ? 48.0 : 128.0
        let scale = min(1, longest / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width)*scale).rounded()))
        let height = max(1, Int((Double(image.height)*scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        ctx.interpolationQuality = .high
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Merge nearby pixels before clustering. Normalize each cover by its own visible area.
        var bins = [Int: SIMD4<Double>]()
        var total = 0.0
        for i in stride(from: 0, to: width*height*4, by: 4) {
            if i % 2048 == 0, Task.isCancelled { return [] }
            let alpha = Double(data[i+3])
            guard alpha > 0 else { continue }
            let key = (Int(data[i])*31/Int(alpha)) << 10 | (Int(data[i+1])*31/Int(alpha)) << 5 | (Int(data[i+2])*31/Int(alpha))
            bins[key, default: .zero] += SIMD4(Double(data[i]), Double(data[i+1]), Double(data[i+2]), alpha)
            total += alpha
        }
        return bins.keys.sorted().compactMap { key in
            guard let v = bins[key] else { return nil }
            let lab = ArtworkLab(red: v.x/v.w, green: v.y/v.w, blue: v.z/v.w)
            var weight = min(1, 0.12 + lab.chroma*8)
            if lab.l < 0.14 || lab.l > 0.965 { weight *= 0.35 }
            if source == .portrait, lab.l > 0.64, lab.chroma < 0.115, (0.43...1.32).contains(lab.hue) {
                weight *= 0.52
            }
            return ArtworkSample(color: lab, area: v.w/total, weight: weight*v.w/total)
        }
    }
}

private enum ArtworkColorClustering {
    private struct Cluster {
        var sum = SIMD3<Double>.zero
        var weight = 0.0, area = 0.0
        var color: ArtworkLab { ArtworkLab(sum.x/weight, sum.y/weight, sum.z/weight) }
        mutating func add(_ sample: ArtworkSample) {
            let p = sample.color
            sum += SIMD3(p.l, p.a, p.b) * sample.weight
            weight += sample.weight
            area += sample.area
        }
    }

    static func ranked(_ samples: [ArtworkSample], source: ArtworkSource, colorWeight: Double) -> [ArtworkCandidate] {
        guard let first = samples.max(by: { $0.weight < $1.weight }) else { return [] }
        var centers = [first.color]
        var distances = Array(repeating: Double.infinity, count: samples.count)
        while centers.count < 8, let last = centers.last {
            var best = 0.0, index = 0
            for (i, s) in samples.enumerated() {
                distances[i] = min(distances[i], s.color.distanceSquared(last))
                let score = distances[i] * sqrt(s.weight)
                if score > best { best = score; index = i }
            }
            if distances[index] < 0.0016 || best == 0 || Task.isCancelled { break }
            centers.append(samples[index].color)
        }
        var clusters = [Cluster]()
        for _ in 0..<12 {
            if Task.isCancelled { return [] }
            clusters = Array(repeating: Cluster(), count: centers.count)
            for s in samples {
                var closest = 0, distance = Double.infinity
                for (i, center) in centers.enumerated() {
                    let d = s.color.distanceSquared(center)
                    if d < distance { closest = i; distance = d }
                }
                clusters[closest].add(s)
            }
            clusters.removeAll { $0.weight == 0 }
            let moved = clusters.count != centers.count || zip(clusters, centers).contains { $0.color.distanceSquared($1) > 0.000003 }
            centers = clusters.map(\.color)
            if !moved { break }
        }
        var merged = [Cluster]()
        for c in clusters.sorted(by: { $0.weight > $1.weight }) {
            if let index = merged.firstIndex(where: { $0.color.distanceSquared(c.color) < 0.0049 }) {
                merged[index].area += c.area
                merged[index].sum += c.sum
                merged[index].weight += c.weight
            } else { merged.append(c) }
        }
        return merged.map { c in
            let p = c.color
            let vitality = min(1, p.chroma/0.16)
            let area = pow(c.area, source == .background || source == .wall ? 0.66 : 0.53)
            let score = area * (c.weight/c.area) * (0.45 + vitality*colorWeight) * (1 - abs(p.l-0.60)*0.6)
            return ArtworkCandidate(hex: p.color().nyaehHexString, coverage: c.area, score: score)
        }.sorted { $0.score == $1.score ? $0.hex < $1.hex : $0.score > $1.score }
    }
}

enum ArtworkColorEngine {
    /// Use the same orientation, color profile and pixel decoding for editing and saved artwork.
    static func displayImage(_ source: CGImageSource, maximumSize: Int = 2048) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maximumSize,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard !Task.isCancelled,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return image
    }

    static func analyzeAsset(_ data: Data, source: ArtworkSource) -> ArtworkPalette? {
        guard let file = CGImageSourceCreateWithData(data as CFData, nil), let image = displayImage(file) else { return nil }
        if source == .portrait {
            guard let cropped = try? WorkTopicAvatarCache.croppedPortrait(image) else { return nil }
            return analyze([cropped], source: source)
        }
        return analyze([image], source: source)
    }

    static func homeSource(_ path: String?, privacy: CoverPrivacyMode) -> String? {
        privacy == .conceal ? nil : path
    }

    static func workPalette(asset: ArtworkPalette?, covers: ArtworkPalette?) -> ArtworkPalette? {
        guard let asset, asset.isValid else { return covers }
        if asset.source == .logo, !asset.hasColor, let covers, covers.isValid { return covers }
        return asset
    }

    static func analyze(_ images: [CGImage], source: ArtworkSource, colorWeight: Double = 1) -> ArtworkPalette? {
        let samples = images.prefix(source == .wall ? 9 : 1).map { ArtworkColorSampler.samples($0, source: source) }.filter { !$0.isEmpty }
        guard !samples.isEmpty, !Task.isCancelled else { return nil }
        let ranked = ArtworkColorClustering.ranked(samples.flatMap { $0 }, source: source, colorWeight: colorWeight)
        guard !Task.isCancelled, !ranked.isEmpty else { return nil }
        let candidates = ranked.map { ArtworkCandidate(hex: $0.hex, coverage: $0.coverage/Double(samples.count), score: $0.score) }
        let substantial = candidates.filter { $0.coverage >= (source == .logo ? 0.005 : 0.018) }
        let colorful = substantial.filter { (ArtworkLab(hex: $0.hex)?.chroma ?? 0) > 0.026 }
        let eligible = colorful.isEmpty ? substantial : colorful
        guard let main = eligible.first, let base = ArtworkLab(hex: main.hex) else { return nil }
        var colors = [main.hex]
        for item in eligible.dropFirst() {
            guard let c = ArtworkLab(hex: item.hex),
                  colors.allSatisfy({ hex in
                      guard let other = ArtworkLab(hex: hex) else { return false }
                      return c.distanceSquared(other) > 0.010
                  }) else { continue }
            colors.append(item.hex)
            if colors.count == 3 { break }
        }
        while colors.count < 3 {
            let shift = colors.count == 1 ? 0.13 : -0.11
            colors.append(base.color(lightness: min(0.95, max(0.08, base.l + shift))).nyaehHexString)
        }
        return ArtworkPalette(sourceHexColors: colors, source: source, candidates: candidates)
    }

    static func analyze(_ image: NSImage, source: ArtworkSource) -> ArtworkPalette? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return analyze([cg], source: source)
    }
}
