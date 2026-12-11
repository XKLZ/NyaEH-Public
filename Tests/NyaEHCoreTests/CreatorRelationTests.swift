import Testing
@testable import NyaEHCore

@Suite("Artist and group credit evidence")
struct CreatorRelationTests {
    private func credits(_ artists: Set<Int64>, _ groups: Set<Int64>) -> EditionCreatorCredits {
        EditionCreatorCredits(artists: artists, groups: groups)
    }

    @Test("One round uses disjoint direct pairs and preserves all supporting edition IDs")
    func directAndOneRound() {
        let rows: [Int64: EditionCreatorCredits] = [
            1: credits([1], [11]), 2: credits([1], [11]), 3: credits([2], [12]),
            4: credits([1, 2, 3], [11, 12, 13]), 5: credits([1, 3], [11, 13]),
            6: credits([3, 4], [13, 14]), 7: credits([5, 6], [15, 16]),
            8: credits([2, 7], [12]), 9: credits([8], [18, 19])
        ]
        let relations = CreatorRelation.resolve(rows)
        #expect(relations.count == 3)
        #expect(relations[.init(artist: 1, group: 11)]?.editions == [1, 2])
        #expect(relations[.init(artist: 1, group: 11)]?.inferred == false)
        #expect(relations[.init(artist: 3, group: 13)]?.editions == [4, 5])
        #expect(relations[.init(artist: 3, group: 13)]?.inferred == true)
        #expect(relations[.init(artist: 4, group: 14)] == nil)
    }

    @Test("Conflicting proposals, overlapping anchors and existing partners cannot establish a pair")
    func conflicts() {
        let rows: [Int64: EditionCreatorCredits] = [
            1: credits([1], [11]), 2: credits([1], [12]), 3: credits([2], [11]),
            4: credits([1, 3, 4], [11, 12, 14]), 5: credits([1, 2, 3], [11, 14, 15]),
            6: credits([5], [15]), 7: credits([1, 5], [11, 16]), 8: credits([1, 6], [11, 15]),
            9: credits([1, 7], [11, 17]), 10: credits([1, 7], [11, 18]),
            11: credits([1, 8], [11, 19]), 12: credits([1, 9], [11, 19])
        ]
        let relations = CreatorRelation.resolve(rows)
        #expect(relations.count == 4)
        #expect(relations.values.allSatisfy { !$0.inferred })
    }
}
