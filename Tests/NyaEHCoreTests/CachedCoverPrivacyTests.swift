import AppKit
import SwiftUI
import Testing
@testable import NyaEHCore

@Suite("First frame of a cached cover")
struct CachedCoverPrivacyTests {
    @MainActor @Test(arguments: [128, 256])
    func detailHeroKeepsTheDirectoryImageUntilTheLargeCoverIsReady(bucket: Int) throws {
        let path = UUID().uuidString
        let book = LibraryBook(title: "Series", coverPath: path, hash: path, filepath: path)
        let cache = CoverImageCache.shared
        defer { cache.removeImage(for: path) }
        func store(_ color: Color, _ size: Int) throws {
            let image = try #require(ImageRenderer(content: color.frame(width: 48, height: 72)).nsImage)
            cache.store(image, for: path, pixelBucket: size, cost: 48 * 72 * 4)
        }
        func firstFrame(_ mode: CoverPrivacyMode = .off) throws -> NSColor {
            let layout = BookDetailHeroMotionMetrics.layout(containerWidth: 840, progress: 0)
            let hero = BookDetailHeroCover(book: book, editions: nil, layout: layout, localizer: AppLocalizer(language: .en))
                .frame(width: 840, height: layout.cardFrame.maxY)
                .environment(\.coverPrivacyRule, CoverPrivacyRule(mode: mode))
            let bitmap = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: hero).cgImage))
            let frame = layout.coverFrame
            return try #require(bitmap.colorAt(x: Int(frame.midX - frame.width / 4), y: Int(frame.midY))?.usingColorSpace(.sRGB))
        }

        if bucket == 256 { try store(.green, 128) }
        try store(.red, bucket)
        let preview = try firstFrame()
        #expect(preview.alphaComponent > 0.95 && preview.redComponent - preview.blueComponent > 0.5)
        #expect(cache.largestCachedImage(for: path)?.pixelBucket == bucket)
        #expect(cache.cachedImage(for: path, minimumPixelBucket: 512) == nil)
        let concealed = try firstFrame(.conceal)
        #expect(concealed.alphaComponent > 0.95 && abs(concealed.redComponent - concealed.blueComponent) < 0.05)
        try store(.blue, 512)
        let full = try firstFrame()
        #expect(full.blueComponent - full.redComponent > 0.5)
    }

    @MainActor @Test(arguments: [ColorScheme.light, .dark])
    func detailHeroLeavesTransparentCoverAreasClear(scheme: ColorScheme) throws {
        let path = UUID().uuidString
        let book = LibraryBook(title: "Hero", coverPath: path, hash: path, filepath: path)
        let source = try #require(ImageRenderer(content: HStack(spacing: 0) {
            Color.red
            Color.clear
        }.frame(width: 140, height: 200)).nsImage)
        CoverImageCache.shared.store(source, for: path, pixelBucket: 512, cost: 140 * 200 * 4)
        defer { CoverImageCache.shared.removeImage(for: path) }

        let layout = BookDetailHeroMotionMetrics.layout(containerWidth: 840, progress: 0)
        let hero = BookDetailHeroCover(book: book, editions: nil, layout: layout, localizer: AppLocalizer(language: .en))
            .frame(width: 840, height: layout.cardFrame.maxY)
            .environment(\.colorScheme, scheme)
        let bitmap = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: hero).cgImage))
        let frame = layout.coverFrame
        let y = Int(frame.midY)
        let offset = frame.width / 4
        #expect(try #require(bitmap.colorAt(x: Int(frame.midX - offset), y: y)).alphaComponent > 0.9)
        #expect(try #require(bitmap.colorAt(x: Int(frame.midX + offset), y: y)).alphaComponent < 0.05)
    }

    @MainActor @Test(arguments: [CoverPrivacyMode.blur, .conceal, .off])
    func fittedCoverLeavesSideMarginClear(mode: CoverPrivacyMode) throws {
        let path = UUID().uuidString
        let book = LibraryBook(title: "Fit", coverPath: path, hash: path, filepath: path)
        let source = try #require(ImageRenderer(content: Color.red.frame(width: 30, height: 60)).nsImage)
        CoverImageCache.shared.store(source, for: path, pixelBucket: 512, cost: 7200)
        defer { CoverImageCache.shared.removeImage(for: path) }
        let cover = BookCoverThumbnail(book: book, width: 100, height: 60, cornerRadius: 4,
                                       fitsEntireImage: true, showsFitBackground: false)
            .environment(\.coverPrivacyRule, CoverPrivacyRule(mode: mode))
        let image = try #require(ImageRenderer(content: cover).cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        #expect(try #require(bitmap.colorAt(x: 14, y: 30)).alphaComponent > 0.9)
        #expect(try #require(bitmap.colorAt(x: 35, y: 30)).alphaComponent < 0.01)
    }

    @MainActor @Test(arguments: [ColorScheme.light, .dark])
    func concealmentIsOpaqueOnFirstRender(scheme: ColorScheme) throws {
        let path = "privacy-fixture-" + UUID().uuidString
        let book = LibraryBook(title: "Synthetic cover", coverPath: path, hash: path, filepath: path)
        let source = try #require(ImageRenderer(content: Color.red.frame(width: 40, height: 40)).nsImage)
        CoverImageCache.shared.store(source, for: path, pixelBucket: 512, cost: 40 * 40 * 4)
        defer { CoverImageCache.shared.removeImage(for: path) }

        func sample(_ mode: CoverPrivacyMode) throws -> NSColor {
            let thumbnail = BookCoverThumbnail(book: book, width: 40, height: 40, cornerRadius: 3)
                .environment(\.coverPrivacyRule, CoverPrivacyRule(mode: mode, revealDelay: 0))
                .environment(\.colorScheme, scheme)
            let image = try #require(ImageRenderer(content: thumbnail).cgImage)
            let bitmap = NSBitmapImageRep(cgImage: image)
            return try #require(bitmap.colorAt(x: 6, y: 6)?.usingColorSpace(.sRGB))
        }

        let original = try sample(.off)
        #expect(original.redComponent - original.greenComponent > 0.5)
        let protected = try sample(.conceal)
        #expect(protected.alphaComponent > 0.99)
        #expect(abs(protected.redComponent - protected.greenComponent) < 0.04)
        #expect(abs(protected.redComponent - protected.blueComponent) < 0.04)
    }
}
