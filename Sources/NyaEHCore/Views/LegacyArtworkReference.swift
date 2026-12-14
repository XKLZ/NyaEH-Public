import AppKit
import SwiftUI

// Historic reference, used exclusively by DevelopmentColorLab for side-by-side comparisons.
enum LegacyArtworkReference {
    private static let maximumPaletteSampleSize = NSSize(width: 96, height: 96)
    static func themeColor(from image: NSImage) -> NSColor? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let width = 1
        let height = 1
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let red = CGFloat(pixel[0]) / 255
        let green = CGFloat(pixel[1]) / 255
        let blue = CGFloat(pixel[2]) / 255
        let alpha = CGFloat(pixel[3]) / 255
        guard alpha > 0.05 else {
            return nil
        }

        return NSColor(
            calibratedHue: NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1).hueComponent,
            saturation: max(0.28, NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1).saturationComponent),
            brightness: max(0.38, NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1).brightnessComponent),
            alpha: 1
        )
    }
    private static func resizedBitmap(from image: NSImage, maximumSize: NSSize) -> NSBitmapImageRep? {
        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0 else {
            return nil
        }

        let scale = min(maximumSize.width / imageSize.width, maximumSize.height / imageSize.height, 1)
        let outputSize = NSSize(
            width: max(1, round(imageSize.width * scale)),
            height: max(1, round(imageSize.height * scale))
        )

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(outputSize.width),
            pixelsHigh: Int(outputSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        bitmap.size = outputSize

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        context.imageInterpolation = .high
        NSGraphicsContext.current = context
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: outputSize).fill()
        image.draw(
            in: NSRect(origin: .zero, size: outputSize),
            from: NSRect(origin: .zero, size: imageSize),
            operation: .copy,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }
    static func palette(from image: NSImage) -> TagVisualBackgroundPalette? {
        guard let bitmap = resizedBitmap(from: image, maximumSize: maximumPaletteSampleSize) else {
            return nil
        }

        let colors = dominantPaletteColors(from: bitmap)
        guard !colors.isEmpty else {
            return nil
        }

        return TagVisualBackgroundPalette(sourceHexColors: colors.map(\.nyaehHexString))
    }

    /// Sample the same decoded covers as the Hero. Give each cover equal area in the
    /// histogram and prefer recurring colors over small, highly saturated labels.
    static func coverPalette(from covers: [LoadedCoverState]) -> TagVisualBackgroundPalette? {
        var buckets: [PaletteBucketKey: PaletteBucket] = [:]
        for cover in covers {
            guard !Task.isCancelled else { return nil }
            guard let bitmap = resizedBitmap(from: cover.image, maximumSize: NSSize(width: 32, height: 32))
            else { continue }
            let weight = 1 / CGFloat(bitmap.pixelsWide * bitmap.pixelsHigh)
            addSamples(from: bitmap, to: &buckets, weight: weight)
        }
        let candidates = buckets.values
            .filter { $0.weight > 0 && $0.averageColor.saturationComponent >= 0.10 }
            .sorted {
                if $0.weight != $1.weight { return $0.weight > $1.weight }
                return $0.averageColor.nyaehHexString < $1.averageColor.nyaehHexString
            }
            .map(\.averageColor)
        let colors = distinctPaletteColors(candidates)
        guard !colors.isEmpty else { return nil }
        return TagVisualBackgroundPalette(sourceHexColors: colors.map(\.nyaehHexString))
    }

    private static func dominantPaletteColors(from bitmap: NSBitmapImageRep) -> [NSColor] {
        var buckets: [PaletteBucketKey: PaletteBucket] = [:]
        addSamples(from: bitmap, to: &buckets, weight: 1)
        let candidates = buckets.values
            .filter { $0.weight > 0 }
            .map { $0.averageColor }
            .sorted { lhs, rhs in
                let lhsScore = lhs.saturationComponent * 0.55 + lhs.brightnessComponent * 0.35
                let rhsScore = rhs.saturationComponent * 0.55 + rhs.brightnessComponent * 0.35
                return lhsScore > rhsScore
            }
        return distinctPaletteColors(candidates)
    }

    private static func addSamples(from bitmap: NSBitmapImageRep, to buckets: inout [PaletteBucketKey: PaletteBucket],
                                   weight sampleWeight: CGFloat) {
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      color.alphaComponent > 0.08 else {
                    continue
                }

                let saturation = color.saturationComponent
                let brightness = color.brightnessComponent
                guard brightness > 0.08 else {
                    continue
                }

                let key = PaletteBucketKey(
                    hue: Int((color.hueComponent * 12).rounded(.down)),
                    saturation: Int((saturation * 4).rounded(.down)),
                    brightness: Int((brightness * 4).rounded(.down))
                )
                let weight = max(0.1, saturation) * max(0.18, brightness)
                buckets[key, default: PaletteBucket()].add(color: color, weight: weight * sampleWeight)
            }
        }
    }

    private static func distinctPaletteColors(_ candidates: [NSColor]) -> [NSColor] {
        var selected: [NSColor] = []
        for candidate in candidates {
            guard selected.allSatisfy({ paletteDistance($0, candidate) >= 0.18 }) else {
                continue
            }
            selected.append(candidate)
            if selected.count == 3 {
                break
            }
        }

        if selected.isEmpty, let first = candidates.first {
            selected.append(first)
        }

        while selected.count < 3, let base = selected.first {
            selected.append(base.rotatingHue(by: CGFloat(selected.count) * 0.08))
        }

        return Array(selected.prefix(3))
    }

    private static func paletteDistance(_ lhs: NSColor, _ rhs: NSColor) -> CGFloat {
        let hueDelta = abs(lhs.hueComponent - rhs.hueComponent)
        let circularHueDelta = min(hueDelta, 1 - hueDelta)
        return circularHueDelta * 1.5
            + abs(lhs.saturationComponent - rhs.saturationComponent) * 0.5
            + abs(lhs.brightnessComponent - rhs.brightnessComponent) * 0.35
    }
    static func adaptedColor(_ sourceColor: NSColor, colorScheme: ColorScheme) -> NSColor {
        let color = sourceColor.usingColorSpace(.sRGB) ?? sourceColor
        switch colorScheme {
        case .dark:
            return NSColor(
                calibratedHue: color.hueComponent,
                saturation: min(max(color.saturationComponent * 0.48, 0.14), 0.46),
                brightness: min(max(color.brightnessComponent * 0.32 + 0.12, 0.18), 0.40),
                alpha: 1
            )
        default:
            return NSColor(
                calibratedHue: color.hueComponent,
                saturation: min(max(color.saturationComponent * 0.55, 0.18), 0.48),
                brightness: min(max(color.brightnessComponent * 0.42 + 0.52, 0.72), 0.94),
                alpha: 1
            )
        }
    }
}

private struct PaletteBucketKey: Hashable {
    var hue: Int
    var saturation: Int
    var brightness: Int
}

private struct PaletteBucket {
    private(set) var red: CGFloat = 0
    private(set) var green: CGFloat = 0
    private(set) var blue: CGFloat = 0
    private(set) var weight: CGFloat = 0

    mutating func add(color: NSColor, weight: CGFloat) {
        red += color.redComponent * weight
        green += color.greenComponent * weight
        blue += color.blueComponent * weight
        self.weight += weight
    }

    var averageColor: NSColor {
        guard weight > 0 else {
            return .white
        }
        return NSColor(
            srgbRed: red / weight,
            green: green / weight,
            blue: blue / weight,
            alpha: 1
        )
    }
}

private extension NSColor {
    func rotatingHue(by amount: CGFloat) -> NSColor {
        let color = usingColorSpace(.sRGB) ?? self
        var hue = color.hueComponent + amount
        while hue > 1 {
            hue -= 1
        }
        return NSColor(
            calibratedHue: hue,
            saturation: color.saturationComponent,
            brightness: color.brightnessComponent,
            alpha: color.alphaComponent
        )
    }
}
