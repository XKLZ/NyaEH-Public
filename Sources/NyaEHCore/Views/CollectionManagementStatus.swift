import SwiftUI

/// A selection at an edge can still move if it contains a gap.
struct CollectionMemberMovement {
    let orderedIDs: [LibraryBook.ID]
    let selectedIDs: Set<LibraryBook.ID>

    var up: Bool {
        !selectedIDs.isEmpty && !orderedIDs.prefix(selectedIDs.count).allSatisfy(selectedIDs.contains)
    }
    var down: Bool {
        !selectedIDs.isEmpty && !orderedIDs.suffix(selectedIDs.count).allSatisfy(selectedIDs.contains)
    }

    func shifted(_ direction: CollectionMoveDirection) -> [LibraryBook.ID] {
        CollectionMemberOrderPlanner.shifted(orderedIDs, selectedIDs: selectedIDs, direction: direction)
    }

    func movedToBoundary(_ atStart: Bool) -> [LibraryBook.ID] {
        CollectionMemberOrderPlanner.movedToBoundary(orderedIDs, selectedIDs: selectedIDs, atStart: atStart)
    }
}

struct CollectionManagementStatus: View {
    let localizer: AppLocalizer
    let count: Int
    let movement: CollectionMemberMovement
    let canMoveToAnother: Bool
    let onOrder: ([LibraryBook.ID]) -> Void
    let onMove: () -> Void
    let onRemove: () -> Void
    let onClear: () -> Void

    var body: some View {
        if movement.selectedIDs.count < 2 {
            Text(localizer.collectionBookCount(count))
                .font(.callout).monospacedDigit()
                .padding(.horizontal, 13)
                .frame(height: 34)
                .glassEffect(.regular, in: .capsule)
                .accessibilityIdentifier("series-count")
        } else {
            ViewThatFits(in: .horizontal) {
                actions(compact: false).fixedSize()
                actions(compact: true)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .glassEffect(.regular, in: .capsule)
        }
    }

    private func actions(compact: Bool) -> some View {
        HStack(spacing: 6) {
            Text(localizer.selectedBookCount(movement.selectedIDs.count))
                .font(.callout).monospacedDigit()
                .accessibilityIdentifier("series-selection-count")
            Divider().frame(height: 16)
            tool(.moveUp, "arrow.up", "up") { onOrder(movement.shifted(.up)) }
                .disabled(!movement.up)
            tool(.moveDown, "arrow.down", "down") { onOrder(movement.shifted(.down)) }
                .disabled(!movement.down)
            if !compact {
                tool(.managementMoveToTop, "arrow.up.to.line", "top") { onOrder(movement.movedToBoundary(true)) }
                    .disabled(!movement.up)
                tool(.managementMoveToBottom, "arrow.down.to.line", "bottom") { onOrder(movement.movedToBoundary(false)) }
                    .disabled(!movement.down)
                Divider().frame(height: 16)
                moveAndRemove
            } else {
                Menu {
                    Button(localizer.string(.managementMoveToTop)) { onOrder(movement.movedToBoundary(true)) }
                        .disabled(!movement.up)
                    Button(localizer.string(.managementMoveToBottom)) { onOrder(movement.movedToBoundary(false)) }
                        .disabled(!movement.down)
                    Divider()
                    moveAndRemove
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("series-batch-more")
                .accessibilityLabel(localizer.string(.managementMoreActions))
                .help(localizer.string(.managementMoreActions))
            }
            tool(.batchDeselect, "xmark", "clear", onClear)
        }
        .font(.callout)
        .buttonStyle(.plain)
        .lineLimit(1)
    }

    @ViewBuilder
    private var moveAndRemove: some View {
        Button(localizer.string(.managementMoveToCollection), action: onMove)
            .accessibilityIdentifier("series-batch-move")
            .disabled(!canMoveToAnother)
        Button(role: .destructive, action: onRemove) {
            Text(localizer.string(.managementRemoveFromCollection)).foregroundStyle(.red)
        }
        .accessibilityIdentifier("series-batch-remove")
    }

    private func tool(_ key: L10nKey, _ symbol: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 28)
                .contentShape(.rect)
        }
        .help(localizer.string(key))
        .accessibilityLabel(localizer.string(key))
        .accessibilityIdentifier("series-batch-\(id)")
    }
}
