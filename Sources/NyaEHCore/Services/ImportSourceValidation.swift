import Foundation

enum ImportSourceValidation {
    static func validate(members: [ImportReviewMember], rootURL: URL) throws {
        let granted = rootURL.startAccessingSecurityScopedResource()
        defer { if granted { rootURL.stopAccessingSecurityScopedResource() } }
        let root = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        for member in members where !member.isDeleted {
            try Task.checkCancellation()
            let book = member.book
            let url = URL(fileURLWithPath: book.filepath).resolvingSymlinksInPath().standardizedFileURL
            guard url.path.hasPrefix(prefix) else { throw LibraryDeletionError.bookUnavailable }
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let mtime = (attributes[.modificationDate] as? Date).map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
            let size = (attributes[.size] as? NSNumber)?.int64Value
            guard (book.mtime == nil || mtime == book.mtime), (book.bundleSize == nil || size == book.bundleSize) else {
                throw NyaEHError.unreadableArchive(url.lastPathComponent + " — " + AppLocalizer(language: .system).string(.reviewSourceInvalid))
            }
        }
    }
}
