import SwiftUI

/// The list and the sheet use the same visible editions and revalidated commands.
/// Neither owns the route or changes the group's primary.
struct BookDetailEditions {
    let current: LibraryBook
    let books: [LibraryBook]
    let catalog: CatalogStore
    let onSelect: (LibraryBook, _ read: Bool) -> Void
    let onCompare: () -> Void
    let onManage: (() -> Void)?

    func backCovers(behind front: LibraryBook) -> [LibraryBook] {
        Array(books.lazy.filter { $0.id != front.id }.prefix(2))
    }
}

/// Only cover rendering reads this transient selection. Commands always use
/// the actual edition, including while the pointer is over a different row.
struct BookDetailVersionPreview {
    private var owner: LibraryBook.ID?
    private var hovered: LibraryBook.ID?

    mutating func hover(_ id: LibraryBook.ID, inside: Bool, current: LibraryBook.ID) {
        if inside {
            guard owner != current || hovered != id else { return }
            owner = current
            hovered = id
        } else if owner == current && hovered == id {
            clear()
        }
    }

    mutating func clear() { self = Self() }

    func front(current: LibraryBook, visible: [LibraryBook]) -> LibraryBook {
        guard owner == current.id, let hovered, hovered != current.id else { return current }
        return visible.first { $0.id == hovered } ?? current
    }
}

struct BookDetailVersionPicker: View {
    let editions: BookDetailEditions
    let localizer: AppLocalizer
    @Binding var preview: BookDetailVersionPreview
    let availableWidth: CGFloat
    let columnWidth: CGFloat
    @State private var showing = false

    var body: some View {
        let current = editions.current
        let caption = [language(current), labels(current)].compactMap { $0 }.joined(separator: " · ")
        Button {
            showing.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(caption).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 3)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .help(caption + "\n" + localizer.versionBookCount(editions.books.count))
        .accessibilityLabel(localizer.string(.otherVersions))
        .accessibilityValue(caption)
        .accessibilityIdentifier("detail.versions.picker")
        .onChange(of: showing) { if !showing { preview.clear() } }
        .onDisappear { preview.clear() }
        .frame(width: columnWidth)
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            VStack(spacing: 10) {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(editions.books) { book in
                                row(book).id(book.id)
                            }
                        }
                    }
                    .frame(height: min(344, CGFloat(editions.books.count * 73 - 3)))
                    .onAppear { scroll.scrollTo(current.id, anchor: .center) }
                }
                Divider()
                HStack {
                    Button(localizer.string(.managementCompare), systemImage: "rectangle.split.3x1") {
                        showing = false
                        editions.onCompare()
                    }
                    .accessibilityIdentifier("detail.versions.compare")
                    Spacer(minLength: 8)
                    BookDetailManageVersionsButton(editions: editions, localizer: localizer) { showing = false }
                }
                .padding(.horizontal, 5)
                .buttonStyle(.link)
            }
            .padding(12)
            .frame(width: min(382, max(274, availableWidth)))
        }
    }

    private func row(_ book: LibraryBook) -> some View {
        let selected = book.id == editions.current.id
        let status = BookDetailReadingStatus(book: book, state: editions.catalog.readingState(for: book))
        let label = labels(book)
        let pageCount = [book.fileCount, book.pages].compactMap { $0 }.first { $0 > 0 }
        let summary = [pageCount.map(localizer.bookPageCount), status.description(localizer, compact: true)]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 5) {
            Button {
                showing = false
                editions.onSelect(book, false)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").fontWeight(.semibold)
                        .foregroundStyle(.tint).opacity(selected ? 1 : 0).accessibilityHidden(true)
                    BookCoverThumbnail(book: book, width: 36, height: 51, cornerRadius: 4,
                                       fitsEntireImage: true, showsFitBackground: false)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(language(book)).fontWeight(.semibold)
                            if book.isPrimaryVersion {
                                Text(localizer.string(.primaryVersion)).font(.caption.bold()).foregroundStyle(.tint)
                            }
                        }
                        Text(label ?? book.title).font(.callout)
                        Text(summary).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 70)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help([book.title, label, summary].compactMap { $0 }.joined(separator: "\n"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("detail.related.version.\(book.id)")
            Button {
                showing = false
                editions.onSelect(book, true)
            } label: {
                Label(localizer.string(.readerOpen), systemImage: "play.fill")
                    .labelStyle(.iconOnly).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(localizer.string(.readerOpen) + " · " + book.title)
            .accessibilityIdentifier("detail.versions.read.\(book.id)")
        }
        .padding(.horizontal, 8)
        .background(.tint.opacity(selected ? 0.13 : 0), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .onContinuousHover { phase in
            guard showing else { return }
            switch phase {
            case .active:
                preview.hover(book.id, inside: true, current: editions.current.id)
            case .ended:
                preview.hover(book.id, inside: false, current: editions.current.id)
            }
        }
    }

    private func language(_ book: LibraryBook) -> String {
        BookCardMetadata(book: book).language.map {
            BookCardLanguageLabel($0, interfaceLanguage: localizer.language).fullName
        } ?? localizer.string(.unknown)
    }

    private func labels(_ book: LibraryBook) -> String? {
        VersionLabelFormatter.displayText(for: VersionLabelFormatter.labels(from: book.versionLabel))
    }
}

private struct BookDetailManageVersionsButton: View {
    let editions: BookDetailEditions
    let localizer: AppLocalizer
    let close: () -> Void

    var body: some View {
        if let manage = editions.onManage {
            Button(localizer.string(.cardManageVersions), systemImage: "slider.horizontal.3") {
                close()
                manage()
            }
            .accessibilityIdentifier("detail.versions.manage")
        }
    }
}

struct BookDetailVersionComparison: View {
    let editions: BookDetailEditions
    let titleMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let close: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(localizer.string(.managementCompare)).font(.title2.bold())
                Spacer()
                BookDetailManageVersionsButton(editions: editions, localizer: localizer, close: close)
                Button(localizer.string(.close), action: close)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("detail.versions.close")
            }
            VersionComparisonView(
                books: editions.books, titleDisplayMode: titleMode, localizer: localizer,
                onSelect: { close(); editions.onSelect($0, false) },
                detailBookID: editions.current.id, selectedID: editions.current.id,
                onOpenReader: { close(); editions.onSelect($0, true) }
            )
        }
        .padding(20)
        .frame(minWidth: 490, idealWidth: 856, minHeight: 370, idealHeight: 678)
    }
}
