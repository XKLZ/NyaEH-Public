// 本文件管理标签视觉卡片的本地图片资产、裁剪信息和可重建调色板缓存。

import AppKit
import CoreImage
import Foundation
import ImageIO
import SwiftUI

struct TagVisualAssetService {
    static let assetRootDirectoryName = "TagAssets"
    static let foregroundFilename = "show.png"
    static let backgroundFilename = "bg.jpg"
    static let legacyBackgroundFilename = "bg.png"
    static let heroBlurBackgroundFilename = "bg.hero-blur.png"
    static let backgroundPaletteFilename = "bg.palette.json"
    static let backgroundPaletteVersion = ArtworkPalette.version
    static let maximumForegroundSize = NSSize(width: 1280, height: 1280)
    static let maximumBackgroundSize = NSSize(width: 1920, height: 1080)
    static let maximumHeroBlurBackgroundSize = NSSize(width: 960, height: 540)
    static let backgroundJPEGCompressionQuality: CGFloat = 0.94
    static let heroBlurRadius = 18.0

    let appDataRoot: URL
    let fileManager: FileManager

    init(appDataRoot: URL, fileManager: FileManager = .default) {
        self.appDataRoot = appDataRoot
        self.fileManager = fileManager
    }

    static func appDefault(fileManager: FileManager = .default) throws -> TagVisualAssetService {
        try TagVisualAssetService(appDataRoot: AppDataDirectory.rootURL(fileManager: fileManager), fileManager: fileManager)
    }

    func storeForegroundImage(imageData: Data, tag: TagVisualAssetTarget) throws -> StoredTagVisualAsset {
        return try storeEncodedImage(
            data: Self.prepareResourceImage(imageData, kind: .foreground),
            directoryRelativePath: relativeDirectoryPath(namespace: tag.namespace, name: tag.name, tagID: tag.tagID),
            filename: Self.foregroundFilename,
            refreshHeroBlurCache: false, foregroundSource: tag.namespace == "parody" ? .logo : .portrait,
            removesBackgroundSiblings: false
        )
    }

    func storeBackgroundImage(imageData: Data, tag: TagVisualAssetTarget) throws -> StoredTagVisualAsset {
        let data = try Self.prepareResourceImage(imageData, kind: .background)
        return try storeEncodedImage(
            data: data,
            directoryRelativePath: relativeDirectoryPath(namespace: tag.namespace, name: tag.name, tagID: tag.tagID),
            filename: Self.backgroundFilename(for: data),
            refreshHeroBlurCache: true,
            removesBackgroundSiblings: true
        )
    }

    static func prepareResourceImage(_ data: Data, kind: TagVisualDropImportKind) throws -> Data {
        try Task.checkCancellation()
        guard let image = NSImage(data: data) else { throw NyaEHError.tagVisualAssetInvalid }
        let encoded: Data?
        switch kind {
        case .foreground: encoded = foregroundImageData(from: image, sourceData: data)
        case .background: encoded = backgroundImageData(from: image, sourceData: data)
        }
        try Task.checkCancellation()
        guard let encoded, let source = CGImageSourceCreateWithData(encoded as CFData, nil),
              CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw NyaEHError.tagVisualAssetInvalid }
        return encoded
    }

    static func backgroundFilename(for data: Data) -> String {
        sourceDataLooksLikePNG(data) ? legacyBackgroundFilename : backgroundFilename
    }

    func storeEncodedImage(
        data: Data,
        directoryRelativePath: String,
        filename: String,
        refreshHeroBlurCache: Bool,
        foregroundSource: ArtworkSource = .portrait,
        removesBackgroundSiblings: Bool
    ) throws -> StoredTagVisualAsset {
        let relativePath = directoryRelativePath + "/" + filename
        let fileURL = try checkedURL(relativePath: relativePath)
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        try data.write(to: fileURL, options: .atomic)
        if removesBackgroundSiblings {
            try removeBackgroundSiblings(in: directory, keeping: filename)
        }
        let themeColorHex: String?
        if refreshHeroBlurCache {
            try? writeHeroBlurCache(backgroundImageData: data, backgroundURL: fileURL)
            themeColorHex = try? writeBackgroundPaletteCache(backgroundImageData: data, backgroundURL: fileURL).primary
        } else {
            themeColorHex = ArtworkColorEngine.analyzeAsset(data, source: foregroundSource)?.primary
        }
        return StoredTagVisualAsset(
            relativePath: relativePath,
            themeColorHex: themeColorHex
        )
    }

    func resolvedURL(relativePath: String) -> URL {
        appDataRoot.appendingPathComponent(relativePath)
    }

    func heroBlurBackgroundURL(relativeBackgroundPath: String) throws -> URL {
        let backgroundURL = try checkedURL(relativePath: relativeBackgroundPath)
        let folder = (relativeBackgroundPath as NSString).deletingLastPathComponent
        let blurURL = try checkedURL(relativePath: folder + "/" + Self.heroBlurBackgroundFilename)

        if try needsHeroBlurRefresh(backgroundURL: backgroundURL, blurURL: blurURL) {
            let data = try Data(contentsOf: backgroundURL)
            try writeHeroBlurCache(backgroundImageData: data, backgroundURL: backgroundURL)
        }

        return blurURL
    }

    func backgroundPalette(relativeBackgroundPath: String) throws -> TagVisualBackgroundPalette? {
        let backgroundURL = try checkedURL(relativePath: relativeBackgroundPath)
        let folder = (relativeBackgroundPath as NSString).deletingLastPathComponent
        let paletteURL = try checkedURL(relativePath: folder + "/" + Self.backgroundPaletteFilename)

        if try needsDerivedAssetRefresh(backgroundURL: backgroundURL, derivedURL: paletteURL) {
            let data = try Data(contentsOf: backgroundURL)
            try writeBackgroundPaletteCache(backgroundImageData: data, backgroundURL: backgroundURL)
        }

        do {
            let data = try Data(contentsOf: paletteURL)
            let palette = try JSONDecoder().decode(TagVisualBackgroundPalette.self, from: data)
            if palette.isValid {
                return palette
            }
            let backgroundData = try Data(contentsOf: backgroundURL)
            try writeBackgroundPaletteCache(backgroundImageData: backgroundData, backgroundURL: backgroundURL)
        } catch {
            let data = try Data(contentsOf: backgroundURL)
            try writeBackgroundPaletteCache(backgroundImageData: data, backgroundURL: backgroundURL)
        }

        let repairedData = try Data(contentsOf: paletteURL)
        let repairedPalette = try JSONDecoder().decode(TagVisualBackgroundPalette.self, from: repairedData)
        return repairedPalette.isValid ? repairedPalette : nil
    }

    static func generatedBackgroundHex(tagID: Tag.DatabaseID, rawValue: String) -> String {
        let seed = "\(tagID):\(rawValue)"
        let hash = seed.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { partial, byte in
            (partial ^ UInt64(byte)) &* 1_099_511_628_211
        }
        let hue = CGFloat(hash % 360) / 360
        let saturation = CGFloat(62 + (hash >> 9) % 18) / 100
        let brightness = CGFloat(72 + (hash >> 17) % 14) / 100
        return NSColor(calibratedHue: hue, saturation: saturation, brightness: brightness, alpha: 1).nyaehHexString
    }

    static func effectiveBackgroundHex(for tag: TagDisplaySummary) -> String {
        if let profileHex = tag.visualProfile?.backgroundColorHex,
           NSColor.nyaehColor(hex: profileHex) != nil {
            return profileHex
        }
        return generatedBackgroundHex(tagID: tag.id, rawValue: tag.rawValue)
    }

    static func slug(namespaceOrName value: String) -> String {
        let lowercased = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = ""
        var lastWasSeparator = false

        for scalar in lowercased.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                lastWasSeparator = false
            } else if !lastWasSeparator {
                result.append("-")
                lastWasSeparator = true
            }
        }

        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(trimmed.prefix(80)).isEmpty ? "tag" : String(trimmed.prefix(80))
    }

    func relativeDirectoryPath(namespace: String, name: String, tagID: Tag.DatabaseID) -> String {
        [
            Self.assetRootDirectoryName,
            Self.slug(namespaceOrName: namespace),
            "\(Self.slug(namespaceOrName: name))-\(tagID)"
        ].joined(separator: "/")
    }

    private func heroBlurURL(forBackgroundURL backgroundURL: URL) -> URL {
        backgroundURL
            .deletingLastPathComponent()
            .appendingPathComponent(Self.heroBlurBackgroundFilename)
    }

    private func paletteURL(forBackgroundURL backgroundURL: URL) -> URL {
        backgroundURL
            .deletingLastPathComponent()
            .appendingPathComponent(Self.backgroundPaletteFilename)
    }

    private func needsHeroBlurRefresh(backgroundURL: URL, blurURL: URL) throws -> Bool {
        try needsDerivedAssetRefresh(backgroundURL: backgroundURL, derivedURL: blurURL)
    }

    private func needsDerivedAssetRefresh(backgroundURL: URL, derivedURL: URL) throws -> Bool {
        guard fileManager.fileExists(atPath: backgroundURL.path) else {
            throw NyaEHError.tagVisualAssetInvalid
        }
        guard fileManager.fileExists(atPath: derivedURL.path) else {
            return true
        }

        let backgroundDate = try modificationDate(for: backgroundURL)
        let derivedDate = try modificationDate(for: derivedURL)
        return derivedDate < backgroundDate
    }

    private func modificationDate(for url: URL) throws -> Date {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        return attributes[.modificationDate] as? Date ?? .distantPast
    }

    private func removeBackgroundSiblings(in directory: URL, keeping filename: String) throws {
        for candidate in [Self.backgroundFilename, Self.legacyBackgroundFilename] where candidate != filename {
            let url = directory.appendingPathComponent(candidate)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
    }

    private func writeHeroBlurCache(backgroundImageData: Data, backgroundURL: URL) throws {
        guard let blurredData = Self.blurredPNGData(from: backgroundImageData) else {
            throw NyaEHError.tagVisualAssetInvalid
        }
        let blurURL = heroBlurURL(forBackgroundURL: backgroundURL)
        try fileManager.createDirectory(at: blurURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try blurredData.write(to: blurURL, options: .atomic)
    }

    @discardableResult
    private func writeBackgroundPaletteCache(backgroundImageData: Data, backgroundURL: URL) throws -> ArtworkPalette {
        guard let palette = Self.palette(from: backgroundImageData), palette.isValid else {
            throw NyaEHError.tagVisualAssetInvalid
        }
        let paletteURL = paletteURL(forBackgroundURL: backgroundURL)
        let data = try JSONEncoder().encode(palette)
        try fileManager.createDirectory(at: paletteURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: paletteURL, options: .atomic)
        return palette
    }

    private static func foregroundImageData(from image: NSImage, sourceData: Data) -> Data? {
        if sourceDataLooksLikePNG(sourceData),
           let dimensions = sourcePixelSize(sourceData),
           fits(dimensions, within: maximumForegroundSize) {
            return sourceData
        }

        return resizedBitmap(from: image, maximumSize: maximumForegroundSize)?
            .representation(using: .png, properties: [:])
    }

    private static func backgroundImageData(from image: NSImage, sourceData: Data) -> Data? {
        if sourceDataLooksLikeJPEG(sourceData),
           let dimensions = sourcePixelSize(sourceData),
           fits(dimensions, within: maximumBackgroundSize) {
            return sourceData
        }

        guard let bitmap = resizedBitmap(from: image, maximumSize: maximumBackgroundSize) else {
            return nil
        }

        if bitmapContainsVisibleAlpha(bitmap) {
            if sourceDataLooksLikePNG(sourceData), let dimensions = sourcePixelSize(sourceData),
               fits(dimensions, within: maximumBackgroundSize) {
                return sourceData
            }
            return bitmap.representation(using: .png, properties: [:])
        }

        if let jpegData = bitmap.representation(
            using: .jpeg,
            properties: [.compressionFactor: backgroundJPEGCompressionQuality]
        ) {
            return jpegData
        }

        return bitmap.representation(using: .png, properties: [:])
    }

    private static func sourceDataLooksLikeJPEG(_ data: Data) -> Bool {
        data.starts(with: [0xFF, 0xD8, 0xFF])
    }

    private static func sourceDataLooksLikePNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    private static func sourcePixelSize(_ data: Data) -> NSSize? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = pixelDimension(properties[kCGImagePropertyPixelWidth]),
           let height = pixelDimension(properties[kCGImagePropertyPixelHeight]),
           width > 0,
           height > 0 {
            return NSSize(width: width, height: height)
        }

        guard let bitmap = NSBitmapImageRep(data: data),
              bitmap.pixelsWide > 0,
              bitmap.pixelsHigh > 0 else {
            return nil
        }
        return NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
    }

    private static func pixelDimension(_ value: Any?) -> CGFloat? {
        if let value = value as? CGFloat {
            return value
        }
        if let value = value as? Double {
            return CGFloat(value)
        }
        if let value = value as? Int {
            return CGFloat(value)
        }
        if let value = value as? NSNumber {
            return CGFloat(truncating: value)
        }
        return nil
    }

    private static func fits(_ size: NSSize, within maximumSize: NSSize) -> Bool {
        size.width <= maximumSize.width && size.height <= maximumSize.height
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

    private static func bitmapContainsVisibleAlpha(_ bitmap: NSBitmapImageRep) -> Bool {
        guard bitmap.hasAlpha else {
            return false
        }

        if bitmap.bitsPerSample == 8,
           !bitmap.isPlanar,
           bitmap.samplesPerPixel >= 4,
           let data = bitmap.bitmapData {
            let alphaIndex = bitmap.bitmapFormat.contains(.alphaFirst) ? 0 : bitmap.samplesPerPixel - 1
            for y in 0..<bitmap.pixelsHigh {
                let rowOffset = y * bitmap.bytesPerRow
                for x in 0..<bitmap.pixelsWide {
                    if data[rowOffset + x * bitmap.samplesPerPixel + alphaIndex] < 255 {
                        return true
                    }
                }
            }
            return false
        }

        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                if let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent,
                   alpha < 0.999 {
                    return true
                }
            }
        }
        return false
    }

    private static func blurredPNGData(from imageData: Data) -> Data? {
        guard let sourceImage = CIImage(data: imageData) else {
            return nil
        }
        let sourceExtent = sourceImage.extent
        guard sourceExtent.width > 0, sourceExtent.height > 0 else {
            return nil
        }

        let scale = min(
            maximumHeroBlurBackgroundSize.width / sourceExtent.width,
            maximumHeroBlurBackgroundSize.height / sourceExtent.height,
            1
        )
        let inputImage = sourceImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let inputExtent = inputImage.extent.integral

        let filter = CIFilter(name: "CIGaussianBlur")
        filter?.setValue(inputImage.clampedToExtent(), forKey: kCIInputImageKey)
        filter?.setValue(heroBlurRadius, forKey: kCIInputRadiusKey)

        guard let outputImage = filter?.outputImage?.cropped(to: inputExtent) else {
            return nil
        }

        let context = CIContext(options: nil)
        guard let cgImage = context.createCGImage(outputImage, from: inputExtent) else {
            return nil
        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        return bitmap.representation(using: .png, properties: [:])
    }

    private static func palette(from imageData: Data) -> TagVisualBackgroundPalette? {
        ArtworkColorEngine.analyzeAsset(imageData, source: .background)
    }

    static func coverPalette(from covers: [LoadedCoverState]) -> ArtworkPalette? {
        let images = covers.compactMap { $0.image.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        return ArtworkColorEngine.analyze(images, source: .wall)
    }

    static func backgroundMeshPalette(palette: ArtworkPalette?, fallbackHex: String?,
                                      manual: Bool = false) -> WorkDetailBackgroundPalette {
        if let palette, palette.isValid { return .init(raw: palette) }
        guard let hex = fallbackHex, NSColor.nyaehColor(hex: hex) != nil else { return .white }
        return .init(raw: .solid(hex), manual: manual)
    }
}
