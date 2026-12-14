import Testing
@testable import NyaEHCore

struct CollectionManagementStatusTests {
    @Test func movementAvailabilityMatchesActualOrderChanges() {
        let ids = ["a", "b", "c", "d", "e"]
        for mask in 0..<(1 << ids.count) {
            let selected = Set(ids.indices.filter { mask & (1 << $0) != 0 }.map { ids[$0] })
            let movement = CollectionMemberMovement(orderedIDs: ids, selectedIDs: selected)
            #expect(movement.up == (movement.shifted(.up) != ids))
            #expect(movement.down == (movement.shifted(.down) != ids))
            #expect(movement.up == (movement.movedToBoundary(true) != ids))
            #expect(movement.down == (movement.movedToBoundary(false) != ids))
        }
    }
}
