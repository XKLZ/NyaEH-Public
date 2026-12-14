import SwiftUI
import Testing
@testable import NyaEHCore

struct TopicHeroCoverWallTests {
    @Test(arguments: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 14])
    func composition(count: Int) {
        for size in [CGSize(width: 440, height: 540), CGSize(width: 1180, height: 360)] {
            let layout = TopicHeroCoverLayout(size: size, count: count)
            #expect(layout.tiles.count == min(count, 9))
            #expect(abs(layout.rotation.degrees - (count > 1 ? 12 : 0)) < 0.001)
            #expect(abs(layout.wall.minX - size.width * 0.4) < 0.001)
            #expect(layout.wall.maxX == size.width)
            let columns = Dictionary(grouping: layout.tiles, by: \.minX)
            #expect(columns.count == (count < 2 ? count : count < 6 ? 2 : 3))
            if count == 1 {
                #expect(layout.tiles.first?.size == layout.wall.size)
            } else if count > 1 {
                let centers = columns.values.compactMap { $0.first?.midY }
                #expect(centers.min() != centers.max())
            }
            for column in columns.values {
                for (a, b) in zip(column, column.dropFirst()) {
                    #expect(abs(b.minY - a.maxY - 8) < 0.001)
                }
            }
        }
    }

    private func slot(_ id: Int64, _ path: String?, hash: String? = nil) -> WorkTopicBookSlot {
        let book = LibraryBook(databaseID: id, title: "Sample", coverPath: path, hash: String(id),
                               filepath: "/sample-\(id)", coverHash: hash)
        return WorkTopicBookSlot(id: .init(book), book: book, claim: nil)
    }

    @Test func failedAndDuplicateCoversAreReplacedInOverviewOrder() async {
        let loader = CoverImageLoader(maxConcurrentDecodes: 1, decoder: { path, bucket in
            guard path != "broken" else { return nil }
            return DecodedCoverImage(image: NSImage(size: NSSize(width: 16, height: 24)), cost: 1536)
        }, cache: CoverImageCacheClient(image: { _, _ in nil }, store: { _, _, _, _ in }))
        let slots = [slot(1, nil), slot(2, " "), slot(3, "broken", hash: "same"),
                     slot(4, "first", hash: "same"), slot(5, "copy", hash: "same"), slot(6, "first")]
        let small = await TopicHeroCoverRequest(overview: slots).load(using: loader)
        #expect(small?.covers.map(\.path) == ["first"])
        let many = slots + (7...20).map { slot($0, String($0)) }
        let loaded = await TopicHeroCoverRequest(overview: many).load(using: loader)
        #expect(loaded?.covers.map(\.path) == ["first", "7", "8", "9", "10", "11", "12", "13", "14"])
        let missing = await TopicHeroCoverRequest(overview: [slot(1, "broken")]).load(using: loader)
        #expect(missing == nil)
    }

    @MainActor @Test func visitPreservesCoversUntilTheOverviewChanges() throws {
        let tag = TagDisplaySummary(id: 1, namespace: "artist", name: "Artist", rawValue: "artist:one",
                                    displayName: "Artist", count: 1)
        func detail(_ path: String) -> CreatorTopicDetail {
            CreatorTopicDetail(subject: tag, overview: [slot(1, path)], works: [], characters: [], counterparts: [])
        }
        let routes = WorkDetailRouteScrollOffsetStore()
        let route = LibraryRoute.creatorDetail(.artist, tag.id)
        let visit = try #require(routes.topicVisit(for: route))
        visit.applyCreator(detail("a"))
        let location = try #require(visit.location)
        let key = try #require(visit.coverRequest(for: location, work: nil, privacy: .off))
        let cover = LoadedCoverState(image: NSImage(size: .init(width: 8, height: 12)), path: "a", pixelBucket: 512)
        visit.coverArtwork = .init(request: key, covers: [cover], palette: nil)
        visit.selectProfilePage(.work, in: detail("a"))
        let next = try #require(visit.location)
        #expect(visit.coverRequest(for: next, work: nil, privacy: .blur) == key)
        #expect(visit.coverRequest(for: next, work: nil, privacy: .conceal) == nil)
        visit.selectProfilePage(.overview, in: detail("a"))
        let path = [route, LibraryRoute.bookDetail("1")]
        routes.pruneAfterPathChange(oldPath: [route], newPath: path)
        routes.pruneAfterPathChange(oldPath: path, newPath: [route])
        let restored = try #require(routes.topicVisit(for: route))
        restored.applyCreator(detail("a"))
        let same = restored.coverRequest(for: location, work: nil, privacy: .off)
        #expect(restored.coverArtwork(for: same)?.covers.map(\.path) == ["a"])
        restored.applyCreator(detail("b"))
        let changed = restored.coverRequest(for: location, work: nil, privacy: .off)
        #expect(restored.coverArtwork(for: changed) == nil)
    }

    @MainActor @Test func workUsesWholeOverviewOnlyWhenBackgroundIsUnavailable() throws {
        let tag = TagDisplaySummary(id: 5, namespace: "parody", name: "Example", rawValue: "parody:example",
                                    displayName: "Example", count: 2)
        let books = [slot(1, "a").book, slot(2, "b").book]
        var work = WorkDetail(work: tag, sections: [.init(character: nil, books: books)])
        let visit = UnifiedTopicVisit(entry: .work(tag.id))
        let main = UnifiedTopicLocation.overview(tag.id)
        let key = try #require(visit.coverRequest(for: main, work: work, privacy: .off))
        #expect(key == TopicHeroCoverRequest(overview: work.overviewSlots))
        work.work.visualProfile = .init(tagID: tag.id, foregroundAssetPath: "logo.png", updatedAt: 1)
        for page in [main, .creator(tag.id, .artist, .untagged), .creator(tag.id, .group, .tag(10)),
                     .character(4, .work(tag.id))] {
            #expect(visit.coverRequest(for: page, work: work, privacy: .blur) == key)
            #expect(visit.coverRequest(for: page, work: work, privacy: .conceal) == nil)
        }
        work.work.visualProfile?.backgroundAssetPath = "bg.jpg"
        #expect(visit.coverRequest(for: main, work: work, privacy: .off) == nil)
        visit.failedWorkBackground = work.work.backgroundIdentity
        #expect(visit.coverRequest(for: main, work: work, privacy: .off) == key)
        work.work.visualProfile?.updatedAt = 2
        #expect(visit.coverRequest(for: main, work: work, privacy: .off) == nil)
    }

    @MainActor @Test func palettePrefersColorAndKeepsMonochromeNeutral() throws {
        func sample(_ color: Color, _ width: CGFloat) throws -> LoadedCoverState {
            let image = try #require(ImageRenderer(content: color.frame(width: width, height: 50)).nsImage)
            return .init(image: image, path: "sample-\(width)", pixelBucket: 128)
        }
        let red = try sample(.red, 12)
        let blue = try sample(.blue, 40)
        let gray = try sample(Color(white: 0.75), 50)
        let palette = try #require(TagVisualAssetService.coverPalette(from: [red, blue, gray]))
        #expect(palette.isValid)
        let colors = palette.sourceHexColors.compactMap(NSColor.nyaehColor(hex:))
        #expect(colors.contains { $0.redComponent > $0.blueComponent + 0.4 })
        #expect(colors.contains { $0.blueComponent > $0.redComponent + 0.4 })
        let neutral = try #require(TagVisualAssetService.coverPalette(from: [gray]))
        #expect(!neutral.hasColor)
        #expect(TagVisualAssetService.coverPalette(from: [red, blue, gray]) == palette)
    }

    @MainActor @Test func palettePriorityAcrossSubpages() {
        let wall = TagVisualBackgroundPalette(sourceHexColors: ["#FF0000FF", "#00FF00FF", "#0000FFFF"])
        let portrait = TagVisualBackgroundPalette(sourceHexColors: ["#FFFF00FF", "#00FFFFFF", "#FF00FFFF"])
        var profile = TagVisualProfile(tagID: 5, backgroundColorHex: "#654321FF", backgroundColorSource: .image)
        for page in [UnifiedTopicSubpage.overview, .work, .artist, .group] {
            #expect(TopicBackground(page: page, profile: profile, portrait: portrait, covers: wall).palette == wall)
        }
        #expect(TopicBackground(page: .character, profile: profile, portrait: nil, covers: wall).palette == wall)
        #expect(TopicBackground(page: .character, profile: profile, portrait: portrait, covers: wall).palette == portrait)
        profile.backgroundColorSource = .manual
        let custom = TopicBackground(page: .overview, profile: profile, portrait: nil, covers: wall)
        #expect(custom.palette == nil && custom.fallback == profile.backgroundColorHex)
    }

    @MainActor @Test(arguments: [ColorScheme.light, .dark])
    func decorationAndPrivacy(scheme: ColorScheme) throws {
        let size = CGSize(width: 400, height: 180)
        let stripes = HStack(spacing: 0) { Color.red; Color.blue }.frame(width: 240, height: 180)
        let source = try #require(ImageRenderer(content: stripes).nsImage)
        let cover = LoadedCoverState(image: source, path: "sample", pixelBucket: 512)
        func sample(_ mode: CoverPrivacyMode, expansion: CGFloat = 1, overview: Bool = true) throws -> NSBitmapImageRep {
            let view = TopicHeroCoverWall(covers: [cover], expandedSize: size, expansion: expansion, isOverview: overview)
                .environment(\.coverPrivacyRule, CoverPrivacyRule(mode: mode, strength: 100, revealDelay: 0))
                .environment(\.colorScheme, scheme)
                .frame(width: size.width, height: size.height)
                .background(.black)
            return NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: view).cgImage))
        }
        func pixel(_ image: NSBitmapImageRep, _ x: Int) throws -> NSColor {
            try #require(image.colorAt(x: x, y: 90)?.usingColorSpace(.sRGB))
        }
        let visible = try sample(.off)
        #expect(try pixel(visible, 145).redComponent < 0.02)
        #expect(try pixel(visible, 210).redComponent < pixel(visible, 270).redComponent)
        #expect(try pixel(visible, 370).blueComponent > 0.5)
        #expect(try pixel(sample(.off, expansion: 0.5), 370).blueComponent < pixel(visible, 370).blueComponent)
        #expect(try pixel(sample(.blur), 277).blueComponent > pixel(visible, 277).blueComponent + 0.1)
        #expect(try pixel(sample(.conceal), 370).blueComponent < 0.02)
        #expect(try pixel(sample(.off, expansion: 0), 370).blueComponent < 0.02)
        #expect(try pixel(sample(.off, overview: false), 370).blueComponent < 0.02)
    }
}
