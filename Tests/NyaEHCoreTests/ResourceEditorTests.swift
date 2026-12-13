import AppKit
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import NyaEHCore

struct ResourceEditorTests {
    @Test func previewCanCollapseFullyEvenWhenTheFormFitsWithoutScrolling() throws {
        for viewport: CGFloat in [280, 421.5, 612, 800, 1200] {
            let metrics = try #require(ResourcePreviewScrollMetrics(mode: .topic, viewportHeight: viewport))
            let travel = metrics.expanded - metrics.compact
            #expect(metrics.height(at: -20) == metrics.expanded)
            #expect(metrics.height(at: travel / 2) < metrics.expanded)
            #expect(metrics.height(at: travel / 2) > metrics.compact)
            for formHeight: CGFloat in [0, 180, 500, 1400] {
                let naturalHeight = metrics.expanded + 12 + formHeight
                let height = max(naturalHeight, metrics.minimumContentHeight)
                let end = height - viewport
                #expect(end >= travel)
                #expect(metrics.height(at: end) == metrics.compact)
                #expect(height == (naturalHeight >= viewport + travel ? naturalHeight : viewport + travel))
                let preview = ResourcePreviewGeometry(size: CGSize(width: 480, height: metrics.height(at: end)),
                                                      mode: .topic, character: false)
                #expect(preview.expansion == 0)
            }
        }
    }

    @Test func categoryCardsKeepTheirGridSizeWithoutHeroTravel() {
        for viewport: CGFloat in [90, 280, 612, 1200] {
            #expect(ResourcePreviewScrollMetrics(mode: .category, viewportHeight: viewport) == nil)
        }
        for character in [false, true] {
            let layout: TagSummaryCardLayout = character ? .characterPortrait : .landscape
            let size = layout.resourceCardSize
            #expect(size == (character ? CGSize(width: 210, height: 403) : CGSize(width: 240, height: 232)))
            let sheet = ResourcePreviewGeometry(size: CGSize(width: 680, height: 530), mode: .category, character: character)
            #expect(sheet.renderSize == size)
            #expect(sheet.scale == 1.25)
            let image = sheet.imageSize(kind: .foreground)
            #expect(image.width == size.width * sheet.scale)
            #expect(image.height == (size.height - layout.informationHeight - TagSummaryGridMetrics.cardInformationSpacing) * sheet.scale)
        }
    }

    @Test func workCardsReserveMostOfTheWidthForCommonBackgroundRatios() {
        #expect(ResourceEditorLayout(width: 424).workCanvasHeight == 140)
        #expect(ResourceEditorLayout(width: 1500).workCanvasHeight == 360)
        for width: CGFloat in [580, 720, 960] {
            let layout = ResourceEditorLayout(width: width)
            let usable = width - ResourceEditorLayout.workGap
            #expect(abs(layout.logoWidth - usable * 0.45) <= 0.5)
            let background = usable - layout.logoWidth - 2 * ResourceEditorLayout.cardPadding
            #expect(abs(layout.workCanvasHeight - background * 10 / 16) <= 0.5)
            for pixels: CGFloat in [1576, 1920] {
                // Both common landscape formats should fill nearly all the canvas without cropping.
                let ratio = pixels / 1080
                let canvas = background / layout.workCanvasHeight
                #expect(min(ratio / canvas, canvas / ratio) > 0.88)
            }
        }
    }

    @Test func portraitAndIntroReflowAtTheAvailableFormWidth() throws {
        for width: CGFloat in [180, 350, 415.5, 416, 424, 600, 1280] {
            let layout = ResourceEditorLayout(width: width)
            let canvas = layout.portraitWidth - 2 * ResourceEditorLayout.cardPadding
            #expect(layout.portraitCanvasHeight == canvas * 1.5)
            if width < 416 {
                #expect(!layout.sideBySide && layout.introColumnHeight == nil)
                #expect(layout.portraitWidth <= min(width, 232))
            } else {
                #expect(layout.sideBySide)
                let available = width - ResourceEditorLayout.characterGap
                #expect(available - layout.portraitWidth >= 240)
                #expect(layout.portraitWidth == min(320, (available * 0.4).rounded()))
                let height = try #require(layout.introColumnHeight)
                #expect(height > layout.portraitCanvasHeight && height > 150)
            }
        }
    }

    @Test func relatedPortraitStatusRequiresAVerifiedImage() {
        let missing = ResourcePortraitStatus(hasPath: false, available: nil)
        let pending = ResourcePortraitStatus(hasPath: true, available: nil)
        let ready = ResourcePortraitStatus(hasPath: true, available: true)
        let broken = ResourcePortraitStatus(hasPath: true, available: false)
        #expect(missing.label.key == .resourceEditMissingArt && missing.label.color == .red)
        #expect(pending.label.key == .resourceUIChecking && pending.label.color == .secondary)
        #expect(ready.label.key == .resourceEditReady && ready.label.color == .green)
        #expect(broken.label.key == .resourceUIBroken && broken.label.color == .orange)
        #expect(Set([missing, pending, ready, broken].map { $0.label.symbol }).count == 4)
        #expect(ResourcePortraitStatus(hasPath: false, available: false) == .missing)
    }

    @Test func unsavedRemovalNeverReusesTheCommittedImage() {
        let profile = TagVisualProfile(tagID: 5, foregroundAssetPath: "logo.png",
                                       backgroundAssetPath: "bg.jpg", updatedAt: 29)
        let tag = TagDisplaySummary(id: 5, namespace: "parody", name: "Theme", rawValue: "parody:theme",
                                    displayName: "Theme", count: 1, visualProfile: profile)
        var draft = ResourceDraft(tag: tag)
        #expect(ResourceEditorSource(draft, kind: .foreground) == .saved(path: "logo.png", revision: 29))
        draft.setImage(.remove, kind: .foreground)
        draft.setImage(.replace(Data([1])), kind: .background)
        #expect(ResourceEditorSource(draft, kind: .foreground) == nil)
        #expect(ResourceEditorSource(draft, kind: .background) == .replacement(Data([1])))
        #expect(draft.tag.visualProfile == profile)
    }

    @Test func compositionSharedBetweenTopicAndCategoryLeavesAvatarAndBackgroundAlone() {
        var profile = TagVisualProfile(tagID: 1, backgroundScale: 2, backgroundOffsetX: 0.125)
        let frame = CGSize(width: 300, height: 600)
        var pose = ResourceFraming().moved(by: .init(width: -75, height: 60), in: frame)
        pose.scale = 1.5
        pose.apply(to: &profile, kind: .foreground)
        #expect(profile.backgroundScale == 2 && profile.backgroundOffsetX == 0.125)
        let expanded = CharacterPortraitPlacement(profile: profile, expansion: 1)
        #expect(expanded == CharacterPortraitPlacement(profile: profile))
        #expect(expanded.offset(in: frame) == CGSize(width: -75, height: 60))
        #expect(CharacterPortraitPlacement(profile: profile, expansion: 0) == CharacterPortraitPlacement(profile: nil))
        let partial = CharacterPortraitPlacement(profile: profile, expansion: 0.5)
        #expect(partial.scale == 1.25 && partial.offsetX == -0.125)
        ResourceFraming().apply(to: &profile, kind: .background)
        #expect(profile.backgroundScale == 1 && profile.backgroundOffsetX == 0)
        #expect(ResourceFraming(profile: profile, kind: .foreground) == pose)
    }

    @Test func dragGeometryTracksActualCropAtMultipleWidths() {
        for size in [CGSize(width: 444, height: 166), CGSize(width: 840, height: 430)] {
            let metrics = ResourcePreviewGeometry(size: size, mode: .topic, character: false)
            let bg = metrics.imageSize(kind: .background)
            let logo = metrics.imageSize(kind: .foreground)
            #expect(abs(bg.width - (size.width - 24) * 0.6) < 0.001)
            #expect(logo.width > 0 && logo.width < bg.width && logo.height > 0 && logo.height < bg.height)
            let frame = ResourcePreviewGeometry(size: size, mode: .category, character: true).imageSize(kind: .foreground)
            #expect(abs(frame.width / frame.height - TagSummaryCardLayout.characterPortrait.aspectRatio) < 0.001)
            let beyond = ResourceFraming().moved(by: .init(width: 1000, height: -3000), in: frame)
            #expect(beyond.x == 1.5 && beyond.y == -1.5)
        }
    }

    @Test func pinchUsesPersistedZoomLimitsAndRetainsExistingOffsets() {
        let original = TagVisualProfile(tagID: 1, foregroundScale: 3.8, foregroundOffsetX: 1.25,
                                        foregroundOffsetY: -1.5, backgroundScale: 0.42,
                                        backgroundOffsetX: -1.375, backgroundOffsetY: 0.875)
        for kind in [TagVisualDropImportKind.foreground, .background] {
            let pose = ResourceFraming(profile: original, kind: kind)
            let idle = pose.moved(by: .zero, in: .zero).magnified(by: 1)
            var profile = original
            idle.apply(to: &profile, kind: kind)
            #expect(profile == original)
            let maximum = pose.magnified(by: 10)
            let minimum = pose.magnified(by: 0.05)
            #expect(maximum.scale == 4 && minimum.scale == 0.4)
            #expect(maximum.x == pose.x && minimum.y == pose.y)
            #expect(maximum.magnified(by: 0.5).scale == 2)
            #expect(pose.magnified(by: .nan) == pose)
        }
    }

    @MainActor @Test func characterManualColorOverridesArtworkOnlyOnTheCharacterPage() {
        let work = TagVisualProfile(tagID: 1, backgroundColorHex: "#ABCDEF", backgroundColorSource: .manual)
        var role = TagVisualProfile(tagID: 2, backgroundColorHex: "#123456", backgroundColorSource: .manual)
        let art = TagVisualBackgroundPalette(sourceHexColors: ["#FFFF00", "#00FFFF", "#FF00FF"])
        let custom = TopicBackground(page: .character, profile: work, portrait: art, covers: nil, characterProfile: role)
        #expect(custom.palette == nil && custom.fallback == role.backgroundColorHex)
        let overview = TopicBackground(page: .overview, profile: work, portrait: art, covers: nil, characterProfile: role)
        #expect(overview.palette == nil && overview.fallback == work.backgroundColorHex)
        role.backgroundColorSource = .image
        let automatic = TopicBackground(page: .character, profile: work, portrait: art, covers: nil, characterProfile: role)
        #expect(automatic.palette == art)
    }

    @Test func transparentPaddingIsOnlyRemovedFromDisplayedForeground() throws {
        let bitmap = try #require(CGContext(data: nil, width: 80, height: 80, bitsPerComponent: 8,
                                            bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray: 0.7, alpha: 1))
        bitmap.fill(CGRect(x: 8, y: 50, width: 10, height: 20))
        let image = try #require(bitmap.makeImage())
        let data = NSMutableData()
        let sink = try #require(CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(sink, image, nil)
        #expect(CGImageDestinationFinalize(sink))
        let front = try ResourceEditorImage(bytes: data as Data, foreground: true)
        let back = try ResourceEditorImage(bytes: data as Data, foreground: false)
        #expect(front.bytes == data as Data && front.type == .png)
        #expect(front.original.width == 80 && front.display.width == 14 && front.display.height == 24)
        #expect(back.display.width == 80 && back.display.height == 80)
        #expect(throws: NyaEHError.self) { try ResourceEditorImage(bytes: Data(), foreground: true) }
    }
}
