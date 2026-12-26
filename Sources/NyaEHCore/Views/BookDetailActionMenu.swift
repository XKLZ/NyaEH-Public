import SwiftUI

/// The native toolbar outlives individual detail views. Deliver an edition-scoped
/// request to the active visit without storing a view or any of its callbacks.
@MainActor @Observable
final class BookDetailActionRequests {
    struct Request: Equatable {
        let id = UUID()
        let action: BookDetailAction
        let bookID: LibraryBook.ID
    }
    private(set) var latest: Request?

    func send(_ action: BookDetailAction, to bookID: LibraryBook.ID) {
        latest = Request(action: action, bookID: bookID)
    }
}

enum BookDetailAction: Equatable {
    case copyTitle, editMetadata, fetchMetadata, rescanCover, revealFile, locateFile, openGallery, copyURL, toggleHidden, trash
}

/// The toolbar keeps its native item across edition changes. Observe the route
/// and the catalog inside the hosted view so that its menu follows both updates.
struct BookDetailToolbarMenu: View {
    @Binding var path: [LibraryRoute]
    let visits: WorkDetailRouteScrollOffsetStore
    let maintenance: BookDetailMaintenanceActions

    var body: some View {
        if case let .bookDetail(id) = path.last, let book = maintenance.store.catalog.book(id: id) {
            let visit = visits.bookVisit(in: path, at: path.count - 1)
            BookDetailActionMenu(book: book, maintenance: maintenance) { action in
                guard path.last == .bookDetail(id),
                      visits.bookVisit(in: path, at: path.count - 1) === visit else { return }
                visit.actions.send(action, to: id)
            }
            .id(id)
        }
    }
}

struct BookDetailActionMenu: View {
    let book: LibraryBook
    let maintenance: BookDetailMaintenanceActions
    let perform: (BookDetailAction) -> Void

    private var localizer: AppLocalizer { maintenance.localizer }

    var body: some View {
        Menu {
            item(.copyTitle, .copyTitle, "doc.on.doc")
            Divider()
            item(.editMetadata, .editMetadata, "square.and.pencil")
            item(.fetchMetadata, .fetchMetadata, "arrow.down.doc")
                .disabled(!maintenance.canFetchMetadataCommand(for: book))
            item(.rescanCover, .rescanCover, "photo.badge.arrow.down")
                .disabled(!maintenance.canRescanCoverCommand)
            Divider()
            item(.revealFile, .managementShowInFinder, "folder.badge.magnifyingglass")
            item(.locateFile, .detailLocateFile, "folder")
            if BookCardMetadata(book: book).url != nil {
                item(.openGallery, .detailOpenGallery, "safari")
                item(.copyURL, .copyLink, "link")
            }
            Divider()
            item(.toggleHidden, book.isUserHidden ? .batchUnhide : .batchHide, book.isUserHidden ? "eye" : "eye.slash")
                .disabled(maintenance.store.catalog.isDeletingBook)
            Button(localizer.string(.trashBookTitle), systemImage: "trash", role: .destructive) {
                perform(.trash)
            }
            .disabled(maintenance.store.catalog.isDeletingBook)
        } label: {
            RootToolbarMark.symbol("ellipsis")
                .label(localizer.string(.managementMoreActions), item: "book-more")
                .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .help(localizer.string(.managementMoreActions))
        .accessibilityIdentifier("detail.toolbar.more")
    }

    private func item(_ action: BookDetailAction, _ title: L10nKey, _ symbol: String) -> some View {
        Button(localizer.string(title), systemImage: symbol) { perform(action) }
    }
}
