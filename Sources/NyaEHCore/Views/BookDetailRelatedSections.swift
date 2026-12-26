import SwiftUI

struct BookDetailSeriesNavigation {
    let collection: BookCollection
    let members: BookDetailSeries
    let index: Int
    let catalog: CatalogStore
    let scope: BookDetailVisit.SeriesScope
    let memory: BookDetailRailMemory
    let titleMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onOpen: () -> Void
    let onSelect: (LibraryBook) -> Void
    let onManage: (() -> Void)?
}

/// Narrow layouts reserve one row in the measured column. The popover uses
/// the same logical selection and scroll memory as the wide directory.
struct BookDetailSeriesBar: View {
    let series: BookDetailSeriesNavigation
    let compact: Bool
    @State private var showing = false

    var body: some View {
        HStack(spacing: 8) {
            Button { showing.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet")
                    Text(series.collection.name).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption)
                }
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(series.collection.name)
            .accessibilityIdentifier("detail.series.picker")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                BookDetailSeriesDirectory(series: series, dismiss: { showing = false })
                    .id(series.scope)
                    .frame(width: 320, height: min(400, 80 + CGFloat(series.members.books.count) * 88))
                    .padding(12)
            }
            SeriesStepper(series: series, abbreviated: true, select: series.onSelect)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.primary.opacity(0.055), in: .rect(cornerRadius: 10))
        .onChange(of: compact) { if compact { showing = false } }
        .onChange(of: series.scope) { showing = false }
    }
}

struct BookDetailSeriesDirectory: View {
    let series: BookDetailSeriesNavigation
    var dismiss: () -> Void = {}
    @State private var position = ScrollPosition(edge: .top)
    private let rowHeight: CGFloat = 82
    private let spacing: CGFloat = 6
    private let inset: CGFloat = 2

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button(action: open) {
                    Label(series.collection.name, systemImage: "rectangle.stack")
                        .font(.headline).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help(series.collection.name)
                .accessibilityIdentifier("detail.series.open")
                Spacer(minLength: 0)
                Menu {
                    Button(series.localizer.string(.cardViewSeries), systemImage: "rectangle.stack", action: open)
                    if let manage = series.onManage {
                        Button(series.localizer.string(.cardManageSeries), systemImage: "slider.horizontal.3") {
                            dismiss()
                            manage()
                        }
                        .accessibilityIdentifier("detail.series.manage")
                    }
                } label: {
                    Label(series.localizer.string(.managementMoreActions), systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("detail.series.more")
            }
            .padding(.horizontal, 4)
            SeriesStepper(series: series, abbreviated: false, select: select)
            ScrollView(.vertical) {
                LazyVStack(spacing: spacing) {
                    ForEach(series.members.books, id: \.groupedCoverKey) { book in
                        SeriesMemberRow(
                            book: book, series: series,
                            current: book.id == series.members.books[series.index].id,
                            select: select
                        )
                        .frame(height: rowHeight)
                    }
                }
                .padding(.vertical, inset)
                .padding(.trailing, 6)
            }
            .bookDetailRail(series.memory, position: $position, axis: .vertical,
                            group: series.scope.collectionID, selectedIndex: series.index,
                            itemLength: rowHeight, spacing: spacing, inset: inset)
            .accessibilityIdentifier("detail.series.directory")
        }
    }

    private func select(_ book: LibraryBook) {
        dismiss()
        series.onSelect(book)
    }

    private func open() {
        dismiss()
        series.onOpen()
    }
}

private struct SeriesStepper: View {
    let series: BookDetailSeriesNavigation
    let abbreviated: Bool
    let select: (LibraryBook) -> Void

    var body: some View {
        let count = series.members.books.count
        let position = String(format: series.localizer.string(.detailSeriesPosition), series.index + 1, count)
        HStack(spacing: 4) {
            arrow(previous: true)
            Text(abbreviated ? "\(series.index + 1) / \(count)" : position)
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityLabel(position)
                .frame(maxWidth: abbreviated ? nil : .infinity)
            arrow(previous: false)
        }
    }

    private func arrow(previous: Bool) -> some View {
        let target = previous ? series.members.previous : series.members.next
        let title = series.localizer.string(previous ? .detailPreviousBook : .detailNextBook)
        return Button {
            if let target { select(target) }
        } label: {
            Label(title, systemImage: previous ? "chevron.left" : "chevron.right")
                .labelStyle(.iconOnly)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(target == nil)
        .help(title)
        .accessibilityIdentifier(previous ? "detail.series.previous" : "detail.series.next")
    }
}

private struct SeriesMemberRow: View {
    let book: LibraryBook
    let series: BookDetailSeriesNavigation
    let current: Bool
    let select: (LibraryBook) -> Void
    @State private var hovered = false
    @Environment(\.nyaehAccentColor) private var accent
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let title = BookTitleFormatter.displayTitle(for: book, mode: series.titleMode)
        let reading = BookDetailReadingStatus(book: book, state: series.catalog.readingState(for: book))
        let shape = RoundedRectangle(cornerRadius: 11)
        Button { select(book) } label: {
            HStack(spacing: 10) {
                BookCoverThumbnail(book: book, width: 46, height: 66, cornerRadius: 5,
                                   fitsEntireImage: true, showsFitBackground: false, reservesCanvas: false)
                    .frame(width: 46, height: 66)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.callout.weight(current ? .semibold : .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    DetailReadingIndicator(reading: reading, localizer: series.localizer)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                if current { shape.fill(accent.opacity(0.13)) }
                else if hovered { shape.fill(.primary.opacity(0.07)) }
            }
            .overlay {
                if current { shape.strokeBorder(accent, lineWidth: contrast == .increased ? 2.5 : 1.5) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("detail.related.series.\(book.id)")
    }
}

private struct DetailReadingIndicator: View {
    let reading: BookDetailReadingStatus
    let localizer: AppLocalizer
    @Environment(\.nyaehAccentColor) private var accent

    var body: some View {
        HStack(spacing: 5) {
            if reading.state?.isCompleted == true {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let progress = reading.progress {
                ProgressView(value: progress).tint(accent).controlSize(.small)
            }
            Text(reading.description(localizer, compact: true)).monospacedDigit()
                .lineLimit(1).layoutPriority(1)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
