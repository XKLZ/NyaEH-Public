import SwiftUI

@MainActor @Observable
final class BookDetailFileState {
    var expanded = false
}

/// This section only formats catalog values. In particular, accessibility and
/// file existence are checked by explicit actions, never by opening the disclosure.
struct BookDetailFileSection: View {
    let book: LibraryBook
    @Bindable var state: BookDetailFileState
    let maintenance: BookDetailMaintenanceActions
    let perform: (BookDetailAction) -> Void
    let copy: (String) -> Void
    let onExpandedLayout: () -> Void

    private var catalog: CatalogStore { maintenance.store.catalog }
    private var localizer: AppLocalizer { maintenance.localizer }
    private var url: URL? { BookCardMetadata(book: book).url }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $state.expanded) {
                VStack(alignment: .leading, spacing: 16) {
                    details
                    BookDetailTagFlowLayout(spacing: 8, lineSpacing: 8) {
                        Button(localizer.string(.managementShowInFinder), systemImage: "folder.badge.magnifyingglass") {
                            perform(.revealFile)
                        }
                        .accessibilityIdentifier("detail.files.finder")
                        Button(localizer.string(.detailLocateFile), systemImage: "folder") { perform(.locateFile) }
                            .accessibilityIdentifier("detail.files.locate")
                        if url != nil {
                            Button(localizer.string(.detailOpenGallery), systemImage: "safari") { perform(.openGallery) }
                            Button(localizer.string(.copyLink), systemImage: "link") { perform(.copyURL) }
                        }
                    }
                    Divider()
                    BookDetailTagFlowLayout(spacing: 8, lineSpacing: 8) {
                        Button(localizer.string(.editMetadata), systemImage: "square.and.pencil") { perform(.editMetadata) }
                        Button(localizer.string(.fetchMetadata), systemImage: "arrow.down.doc") { perform(.fetchMetadata) }
                            .disabled(!maintenance.canFetchMetadataCommand(for: book))
                        Button(localizer.string(.rescanCover), systemImage: "photo.badge.arrow.down") { perform(.rescanCover) }
                            .disabled(!maintenance.canRescanCoverCommand)
                    }
                }
                .padding(.top, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                // The collapsed disclosure's bottom edge is too early to locate its actions.
                .onGeometryChange(for: Bool.self) { $0.size.height > 0 } action: { visible in
                    if visible { onExpandedLayout() }
                }
            } label: {
                Label(localizer.string(.detailFiles), systemImage: "doc.text").font(.headline)
            }
            .accessibilityIdentifier("detail.files.open")

            if catalog.metadataFetchBookID == book.id, let message = catalog.metadataFetchMessage {
                feedback(message, busy: catalog.isFetchingMetadata, success: .metadataFetchSucceeded)
            }
            if catalog.coverRescanBookID == book.id, let message = catalog.coverRescanMessage {
                feedback(message, busy: catalog.isRescanningCover, success: .coverRescanSucceeded)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
    }

    private var details: some View {
        let path = book.filepath as NSString
        let folder = path.deletingLastPathComponent
        let status: BookStatus = book.exist ? book.status : .missing
        return Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
            row(.filesName, path.lastPathComponent)
            row(.fileSize, format(bytes: book.bundleSize))
            row(.detailFormat, path.pathExtension.uppercased())
            row(.managementLocalPages, book.fileCount.map(String.init))
            row(.managementGalleryPages, book.pages.map(String.init))
            if let size = book.filesize { row(.detailGallerySize, format(bytes: size)) }
            GridRow {
                caption(.fileLocation)
                Button(folder) { copy(folder) }
                    .buttonStyle(.link)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(folder)
            }
            row(.detailFileStatus, localizer.string(status.titleKey))
            if let url {
                row(.gallery, url.host)
                row(.url, url.absoluteString)
            }
            if !book.hash.isEmpty { row(.hash, book.hash) }
        }
        .font(.callout)
    }

    private func feedback(_ message: String, busy: Bool, success: L10nKey) -> some View {
        HStack {
            if busy { ProgressView().controlSize(.small) }
            Text(message)
                .font(.caption)
                .foregroundStyle(busy || message == localizer.string(success) ? Color.secondary : .red)
        }
    }

    private func caption(_ key: L10nKey) -> some View {
        Text(localizer.string(key)).foregroundStyle(.secondary).fixedSize()
    }

    private func row(_ key: L10nKey, _ value: String?) -> some View {
        GridRow {
            caption(key)
            Text(value?.isEmpty == false ? value ?? "" : localizer.string(.unknown))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func format(bytes: Int64?) -> String? {
        bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }
}
