import CoreGraphics
import Testing
@testable import NyaEHCore

struct CharacterSectionHeroTests {
    @Test("a narrow character card fits its full name before applying a two-line ellipsis")
    func narrowCharacterName() {
        let name = "北境观测站的海岸绘图师阿澪"
        let card = TopicHeroTitleLayout(title: name, expandedWidth: 208, compactWidth: 78, fitsCharacterName: true)
        #expect(card.expanded.count == 2)
        #expect(card.expanded.joined() == name)
        #expect(card.expandedPointSize >= 28 && card.expandedPointSize < 48)
        let work = TopicHeroTitleLayout(title: name, expandedWidth: 208, compactWidth: 78)
        #expect(work.expandedPointSize == 48)
        #expect(work.expanded.last?.hasSuffix("…") == true)
    }

    @Test("the plaque clears the growing glass and the two fixed titles wait for clearance")
    func portraitAndPlaqueClearance() {
        for width: CGFloat in [240, 340, 800, 1280] {
            for row: CGFloat in [64, 96] {
                let plateWidth = CharacterSectionHeroGeometry.maximumPlateWidth(in: width)
                let full: CGFloat = 440
                var previous = CGFloat.zero
                for step in 0...100 {
                    let p = CGFloat(step) / 100
                    let geometry = CharacterSectionHeroGeometry(width: width, plateWidth: plateWidth, compactHeight: row,
                                                               expandedHeight: full, expansion: p, peerCount: 8, open: true)
                    let plate = CGRect(x: 0, y: geometry.plateY, width: plateWidth, height: row)
                    #expect(!geometry.card.intersects(plate))
                    if geometry.compactTitleOpacity > 0 {
                        #expect(geometry.compactTitle.minY >= geometry.card.maxY)
                        #expect(geometry.expandedTitleOpacity == 0)
                    }
                    if geometry.expandedTitleOpacity > 0 {
                        #expect(geometry.card.contains(geometry.expandedTitle))
                        #expect(geometry.expandedTitle.minX >= geometry.portrait.maxX)
                    }
                    #expect(geometry.card.insetBy(dx: -0.01, dy: -0.01).contains(geometry.portrait))
                    #expect(geometry.portrait.height >= previous)
                    #expect(geometry.peers.minX >= 0 && geometry.peers.maxX <= width + 0.01)
                    if step < 100 { #expect(geometry.peers.minY >= plate.minY) }
                    previous = geometry.portrait.height
                }
            }
        }
    }

    @Test("the head crop, whole figure and peer stack have distinct endpoint positions")
    func sectionEndpoints() {
        let width = CGFloat(800)
        func at(_ progress: CGFloat, peerCount: Int = 5) -> CharacterSectionHeroGeometry {
            .init(width: width, plateWidth: 164, compactHeight: 80, expandedHeight: 440,
                  expansion: progress, peerCount: peerCount, open: false)
        }
        let start = at(0), half = at(0.5), full = at(1)
        #expect(start.card == start.portrait)
        #expect(start.card.width == start.card.height)
        #expect(start.radius == start.card.height / 2)
        #expect(start.compactTitle.minY >= start.portrait.maxY)
        #expect(start.compactTitle.midX == start.portrait.midX)
        #expect(start.compactTitle == half.compactTitle)
        #expect(half.expandedTitle == full.expandedTitle)
        #expect(start.peers.minX < start.portrait.maxX)
        #expect(half.portrait.height > start.portrait.height * 2 && half.portrait.height < full.portrait.height)
        #expect(half.detailOpacity == 0)
        #expect(half.peers.minY >= half.plateY)
        #expect(full.card == CGRect(x: 0, y: 0, width: width, height: 440))
        #expect(full.plateY == full.card.maxY + 8)
        #expect(full.portrait.contains(full.peers))
        #expect(full.peers.minX == full.portrait.minX + 12)
        #expect(full.peers.maxY == full.portrait.maxY - 12)
        #expect(full.details.minX >= full.portrait.maxX)
        #expect(full.detailOpacity == 1)
        #expect(at(1, peerCount: 0).portrait == full.portrait)
        #expect(at(0, peerCount: 30).peers == start.peers)
    }

    @Test("the expanded peer rail keeps the original hover target and the gap to its first button")
    func stationaryPointerStaysInside() {
        for progress: CGFloat in [0, 0.25, 0.5, 0.99, 1] {
            func rail(open: Bool) -> CharacterSectionHeroGeometry {
                .init(width: 690, plateWidth: 120, compactHeight: 64, expandedHeight: 470,
                      expansion: progress, peerCount: 5, open: open)
            }
            let collapsed = rail(open: false), opened = rail(open: true)
            #expect(opened.peers.contains(collapsed.peers))
            #expect(opened.peers.contains(CGPoint(x: opened.peers.minX + opened.peerContentInset, y: opened.peers.midY)))
        }
    }
}
