import AppKit
import ImageIO

struct WorkTopicAvatarRequest: Equatable, Sendable {
    let url: URL
    let revision: Int64
    let pixels: Int
}

struct CharacterTopicArtwork: Sendable {
    let image: CGImage
    let palette: TagVisualBackgroundPalette?
}

/// Decode only visible avatars. The actor serializes short thumbnail decodes outside
/// the main actor, with a bounded cache distinct from full-size portrait artwork.
actor WorkTopicAvatarCache {
    static let shared = WorkTopicAvatarCache()
    private static let portraits = WorkTopicAvatarCache(costLimit: 48 * 1024 * 1024, countLimit: 24)

    static func stageImage(for request: WorkTopicAvatarRequest) async -> CGImage? {
        await portraits.image(for: request)
    }

    static func characterArtwork(for request: WorkTopicAvatarRequest) async -> CharacterTopicArtwork? {
        await portraits.artwork(for: request)
    }

    private final class Entry {
        let image: CGImage
        var artwork: CharacterTopicArtwork?
        init(_ image: CGImage) { self.image = image }
    }

    private let cache = NSCache<NSString, Entry>()

    init(costLimit: Int = 8 * 1024 * 1024, countLimit: Int = 192) {
        cache.totalCostLimit = costLimit
        cache.countLimit = countLimit
    }

    func image(for request: WorkTopicAvatarRequest) -> CGImage? {
        entry(for: request)?.image
    }

    private func artwork(for request: WorkTopicAvatarRequest) -> CharacterTopicArtwork? {
        guard let entry = entry(for: request) else { return nil }
        if let artwork = entry.artwork { return artwork }
        let image = NSImage(cgImage: entry.image, size: .zero)
        let artwork = CharacterTopicArtwork(image: entry.image, palette: TagVisualAssetService.palette(from: image))
        guard !Task.isCancelled else { return nil }
        entry.artwork = artwork
        return artwork
    }

    private func entry(for request: WorkTopicAvatarRequest) -> Entry? {
        guard !Task.isCancelled, request.pixels > 0 else { return nil }
        let key = "\(request.url.path):\(request.revision):\(request.pixels)" as NSString
        if let existing = cache.object(forKey: key) { return existing }

        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(request.url as CFURL, options) else { return nil }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: request.pixels
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary),
              !Task.isCancelled, let portrait = Self.croppedPortrait(thumbnail) else { return nil }
        let entry = Entry(portrait)
        cache.setObject(entry, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
        return entry
    }

    private static func croppedPortrait(_ image: CGImage) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        let width = image.width, height = image.height
        let rowBytes = width * 4
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let visible = CharacterPortraitImageProcessor.visibleBounds(
            pixels: UnsafeBufferPointer(start: pixels, count: rowBytes * height), width: width, height: height,
            bytesPerRow: rowBytes, samplesPerPixel: 4, alphaIndex: 3
        ) else { return nil }
        let crop = CharacterPortraitImageProcessor.paddedBounds(visible, canvasWidth: width, canvasHeight: height)
        return image.cropping(to: crop)
    }
}
