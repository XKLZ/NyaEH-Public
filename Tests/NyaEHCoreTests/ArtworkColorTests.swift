import SwiftUI
import Testing
@testable import NyaEHCore

struct ArtworkColorTests {
    private func palette(_ sample: ColorLabSample) throws -> ArtworkPalette {
        let input = sample.input()
        return try #require(ArtworkColorEngine.analyze(input.images, source: input.source))
    }

    @Test(arguments: ColorLabSample.allCases)
    func deterministicSamples(_ sample: ColorLabSample) throws {
        let value = try palette(sample)
        #expect(value.isValid)
        #expect(try value == palette(sample))
        #expect(value.hasColor == (sample != .gray))
        #expect(abs(value.candidates.map(\.coverage).reduce(0, +) - 1) < 0.0001)
        #expect(try JSONDecoder().decode(ArtworkPalette.self, from: JSONEncoder().encode(value)) == value)
        #expect(!ArtworkPalette(sourceHexColors: value.sourceHexColors, version: 2).isValid)
    }

    @Test func whiteMarginTinyPrintAndPortraitSkinDoNotDominate() throws {
        let white = try palette(.white)
        let blue = try #require(white.primary.flatMap(NSColor.nyaehColor(hex:)))
        #expect(blue.blueComponent > blue.redComponent + 0.5)
        let portrait = try palette(.portrait)
        let green = try #require(portrait.primary.flatMap(NSColor.nyaehColor(hex:)))
        #expect(green.greenComponent > green.redComponent)
        let legacy = try #require(LegacyArtworkReference.themeColor(from: NSImage(cgImage: ColorLabSample.white.input().images[0], size: .zero)))
        #expect(blue.saturationComponent > legacy.saturationComponent)
    }

    @Test func alphaIsUnpremultipliedAndInvisiblePixelsAreExcluded() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
                                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let blank = try #require(ctx.makeImage())
        #expect(ArtworkColorEngine.analyze([blank], source: .logo) == nil)
        ctx.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 0.25)
        ctx.fill(CGRect(x: 24, y: 24, width: 12, height: 12))
        let image = try #require(ctx.makeImage())
        let palette = try #require(ArtworkColorEngine.analyze([image], source: .logo))
        let primary = try #require(palette.primary.flatMap(NSColor.nyaehColor(hex:)))
        #expect(primary.redComponent > 0.98)
        #expect(abs(primary.greenComponent - 0.5) < 0.02)
        #expect(Set(palette.sourceHexColors).count == 3)
    }

    @Test func manualColorAndReadability() throws {
        let value = try palette(.cover)
        for scheme in [ColorScheme.light, .dark] {
            let red = ArtworkPalette.solid("#F24E61FF")
            let reference = ArtworkThemeResolver.theme(red, style: .natural, scheme: scheme, usage: .topic, manual: true)
            #expect(reference.primary.nyaehHexString == red.primary)
            var depths = Set<String>()
            for style in ArtworkStyle.allCases {
                let manual = ArtworkThemeResolver.theme(red, style: style, scheme: scheme, usage: .topic, manual: true)
                #expect(manual.mesh.map(\.nyaehHexString) == reference.mesh.map(\.nyaehHexString))
                for usage in ArtworkUsage.allCases {
                    let theme = ArtworkThemeResolver.theme(value, style: style, scheme: scheme, usage: usage)
                    if usage == .topic { depths.insert(theme.mesh[0].nyaehHexString) }
                    for text in [theme.foreground, theme.secondaryForeground, theme.accent] {
                        for background in theme.mesh + [theme.surface, theme.background] {
                            #expect(ArtworkThemeResolver.contrast(text, background) >= 4.5)
                        }
                    }
                }
            }
            #expect(depths.count == 3)
        }
    }

    @MainActor @Test func prioritiesAndPrivacy() throws {
        let logo = try palette(.logo), wall = try palette(.wall), portrait = try palette(.portrait)
        let background = try palette(.scenery)
        var monochrome = try palette(.gray)
        monochrome.source = .logo
        #expect(ArtworkColorEngine.workPalette(asset: logo, covers: wall) == logo)
        #expect(ArtworkColorEngine.workPalette(asset: monochrome, covers: wall) == wall)
        #expect(ArtworkColorEngine.workPalette(asset: background, covers: wall) == background)
        #expect(ArtworkColorEngine.workPalette(asset: logo, covers: nil) == logo)
        #expect(ArtworkColorEngine.homeSource("path", privacy: .conceal) == nil)
        #expect(ArtworkColorEngine.homeSource("path", privacy: .blur) == "path")
        let profile = TagVisualProfile(tagID: 3, backgroundColorHex: "#00AA66FF", backgroundColorSource: .manual)
        let manual = TopicBackground(page: .character, profile: nil, portrait: portrait, covers: wall,
                                     characterProfile: profile, workPalette: logo)
        #expect(manual.manual && manual.palette == nil && manual.fallback == profile.backgroundColorHex)
        let automatic = TopicBackground(page: .character, profile: profile, portrait: portrait, covers: wall, workPalette: logo)
        #expect(!automatic.manual && automatic.palette == portrait)
    }

    @Test func labUsesOnlySelectedLocalImagesAndLimitsWallSize() throws {
        let root = TestRunResources.directory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "cover.png")
        let image = try #require(ColorLabSample.white.input().images.first)
        let bytes = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try bytes.write(to: url)
        let sample = try ColorLabInput.files([url])
        #expect(sample.source == .cover)
        #expect(sample.images.count == 1)
        let wall = try ColorLabInput.files(Array(repeating: url, count: 10))
        #expect(wall.source == .wall)
        #expect(wall.images.count == 9)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["cover.png"])
    }

    @Test func cacheIsBoundedAndRevisionScoped() async throws {
        let cache = ArtworkColorCache(capacity: 2)
        let palette = try palette(.logo)
        for revision in 1...3 {
            let key = ArtworkColorCache.Key.asset("a", Int64(revision), .logo)
            let value = await cache.load(key) { { palette } }
            #expect(value == palette)
            let reused = await cache.load(key) { { nil } }
            #expect(reused == palette)
        }
        #expect(cache.cached(.asset("a", 1, .logo)) == nil)
        #expect(cache.cached(.asset("a", 3, .background)) == nil)
        cache.removeAll()
        #expect(cache.cached(.asset("a", 3, .logo)) == nil)
    }

    @Test func sharedWorkSurvivesOneCancellationAndRejectsOrphans() async throws {
        let cache = ArtworkColorCache()
        let key = ArtworkColorCache.Key.cover("cover")
        let palette = try palette(.cover)
        let gate = AsyncStream<CheckedContinuation<Void, Never>>.makeStream()
        var stream = gate.stream.makeAsyncIterator()
        func start() -> Task<ArtworkPalette?, Never> {
            Task {
                await cache.load(key) {
                    await withCheckedContinuation { gate.continuation.yield($0) }
                    return { palette }
                }
            }
        }
        let first = start()
        let hold = await stream.next()
        let second = Task { await cache.load(key) { { nil } } }
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        while cache.waiterCount(key) < 2 && ContinuousClock.now < end { await Task.yield() }
        #expect(cache.waiterCount(key) == 2)
        first.cancel()
        hold?.resume()
        #expect(await first.value == nil)
        #expect(await second.value == palette)
        cache.removeAll()
        let obsolete = start()
        let held = await stream.next()
        obsolete.cancel()
        #expect(cache.waiterCount(key) == 0)
        let current = try self.palette(.white)
        let replacement = await cache.load(key) { { current } }
        held?.resume()
        #expect(replacement == current)
        #expect(await obsolete.value == nil)
        #expect(cache.cached(key) == current)
        gate.continuation.finish()
    }
}
