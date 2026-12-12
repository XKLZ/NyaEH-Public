import SwiftUI
import ImageIO

struct LibraryFileInspector: View {
    let store: LibraryFileStore
    let items: [LibraryFileEntry]
    let l: AppLocalizer
    let onSelect: (LibraryBook) -> Void
    let onRead: (LibraryBook) -> Void
    @Environment(\.coverPrivacyRule) private var privacy
    @State private var preview: CGImage?
    @State private var counts: [LibraryFileKind: Int] = [:]
    @State private var text: String?
    @State private var failure: String?

    private struct Request: Hashable {
        let item: LibraryFileEntry?
        let cover: String?
        let revision: UUID?
    }
    private var single: LibraryFileEntry? {
        if items.isEmpty { return store.tree.first(where: { $0.node.path == store.directory })?.node }
        return items.count == 1 ? items[0] : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let item = single {
                    let book = store.index[item.source]
                    Group {
                        if let book, book.coverPath != nil {
                            BookCoverThumbnail(book: book, width: 154, height: 202, cornerRadius: 8, fitsEntireImage: true)
                        } else if let preview {
                            CoverPrivacySurface(context: .init(bookID: item.id, path: item.source, rule: privacy),
                                                width: 154, height: 202, cornerRadius: 8) {
                                Image(decorative: preview, scale: 1).resizable().scaledToFit()
                            }
                        } else {
                            Image(systemName: item.isFolder ? "folder.fill" : "doc")
                                .font(.system(size: 58)).foregroundStyle(.secondary).padding(.vertical, 24)
                        }
                    }.frame(maxWidth: .infinity)
                    Text(item.name).font(.headline).textSelection(.enabled)
                    if let text { Text(text).font(.caption.monospaced()).textSelection(.enabled).lineLimit(16) }
                    if let book {
                        Text(book.title).font(.subheadline)
                        if let count = book.fileCount { Text(l.bookPageCount(count)) }
                        ViewThatFits(in: .horizontal) {
                            HStack { actions(book) }.fixedSize()
                            VStack(alignment: .leading) { actions(book) }
                        }
                    } else if item.kind == .archive { Text(l.string(.filesUnindexed)) }
                    Divider()
                    info(.type, l.string(item.kind.key))
                    if !item.isFolder { info(.fileSize, item.sizeText) }
                    if item.identity.modified != 0 { info(.filesModified, item.dateText) }
                    if !item.mutable { Label(l.string(.filesReadonly), systemImage: "lock").foregroundStyle(.secondary) }
                    if let failure { Text(failure).font(.caption).foregroundStyle(.secondary) }
                    forCounts
                    Divider()
                    if !item.source.isEmpty && item.source != item.path {
                        Text(item.source + " →").foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text(item.path).textSelection(.enabled)
                    if item.kind != .restricted && item.change != .copy && !item.source.isEmpty {
                        Button(l.string(.managementShowInFinder)) { store.reveal([item]) }
                    }
                } else if !items.isEmpty {
                    Text("\(l.string(.filesSelected)) \(items.count)").font(.headline)
                    forCounts
                    info(.fileSize, ByteCountFormatter.string(fromByteCount:
                        items.filter { !$0.isFolder }.reduce(0) { $0 + $1.identity.bytes }, countStyle: .file))
                    Button(l.string(.managementShowInFinder)) { store.reveal(items) }
                        .disabled(items.contains { $0.source.isEmpty || $0.change == .copy || $0.kind == .restricted })
                }
            }
            .font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
        .task(id: Request(item: single, cover: single.flatMap { store.index[$0.source]?.coverPath },
                          revision: store.previewRevision)) {
            await inspect(single)
        }
    }

    @ViewBuilder private func actions(_ book: LibraryBook) -> some View {
        Button(l.string(.details)) { onSelect(book) }
        Button(l.string(.cardDirectRead)) { onRead(book) }
    }

    private var forCounts: some View {
        let values = items.count > 1 ? Dictionary(grouping: items, by: \.kind).mapValues(\.count) : counts
        return ForEach([LibraryFileKind.folder, .archive, .other, .restricted], id: \.self) { kind in
            if let value = values[kind] { info(kind.key, String(value)) }
        }
    }

    private func info(_ key: L10nKey, _ value: String) -> some View {
        LabeledContent(l.string(key)) { Text(value).multilineTextAlignment(.trailing) }.font(.caption)
    }

    private func inspect(_ item: LibraryFileEntry?) async {
        preview = nil
        counts = [:]
        text = nil
        failure = nil
        guard let item, item.kind != .restricted, let url = store.rootURL, let plan = store.plan,
              store.index[item.source]?.coverPath == nil && item.change != .trash else { return }
        let library = store.catalog.fileService.library
        let cache = store.cache
        do {
            try await Task.sleep(for: .milliseconds(120))
            if item.isFolder {
                let children = try await cache.list(item.path, url: url, plan: plan)
                try Task.checkCancellation()
                counts = Dictionary(grouping: children, by: \.kind).mapValues(\.count)
                return
            }
            let result = try await Task.detached(priority: .utility) { () throws -> (CGImage?, [LibraryFileKind: Int], String?) in
                try LibraryFileDisk.scoped(url) {
                    try LibraryFileDisk.validate(item.source, in: plan, allowHidden: true)
                    guard try LibraryFileDisk.entry(item.source).identity == item.identity else { throw LibraryFileIssue.changed }
                    let source = URL(fileURLWithPath: item.source)
                    let image: CGImageSource?
                    if item.kind == .archive {
                        image = try library.libraryFileCover(source).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                    } else if ["txt", "md", "nfo", "json"].contains(source.pathExtension.lowercased()) {
                        let file = try FileHandle(forReadingFrom: source)
                        defer { try? file.close() }
                        let data = try file.read(upToCount: 4096) ?? Data()
                        return (nil, [:], String(decoding: data, as: UTF8.self))
                    } else {
                        image = CGImageSourceCreateWithURL(source as CFURL, nil)
                    }
                    try Task.checkCancellation()
                    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 512]
                    return (image.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }, [:], nil)
                }
            }.cancellableValue
            guard !Task.isCancelled else { return }
            (preview, counts, text) = result
        } catch { if !Task.isCancelled { failure = LibraryFileIssue.message(error, l) } }
    }
}
