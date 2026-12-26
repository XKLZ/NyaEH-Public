import Foundation

/// Only called by an explicit reader, preview or Finder request. The caller resolves
/// the saved bookmark. No validation or archive enumeration occurs while rendering.
enum BookDetailArchive {
    static func validatedFile(_ path: String, root: URL) throws -> URL {
        let plan = try LibraryFileDisk.openRoot(root)
        try LibraryFileDisk.validate(path, in: plan, allowHidden: true)
        guard try LibraryFileDisk.entry(path).kind == .archive else { throw LibraryFileIssue.unsafe }
        guard FileManager.default.isReadableFile(atPath: path) else { throw LibraryFileIssue.access }
        return URL(fileURLWithPath: path)
    }

    static func open(_ path: String, root: URL) throws -> ReaderArchiveSession {
        try LibraryFileDisk.scoped(root) {
            try Task.checkCancellation()
            let file = try validatedFile(path, root: root)
            return try ReaderArchiveSession(archiveURL: file, securityScopedRootURL: root)
        }
    }

    static func message(for error: Error, localizer: AppLocalizer) -> String {
        if let issue = error as? NyaEHError {
            switch issue {
            case .libraryFolderPermissionRequired: return localizer.string(.filesPermission)
            case .archiveContainsNoImages: return localizer.string(.detailArchiveEmpty)
            default: break
            }
        }
        if error is LibraryConnectionError || error is LibraryFileIssue {
            return LibraryFileIssue.message(error, localizer)
        }
        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileReadNoPermission: return localizer.string(.filesPermission)
            case .fileReadNoSuchFile, .fileNoSuchFile: return localizer.string(.filesFolderMissing)
            default: break
            }
        }
        return localizer.string(.detailArchiveDamaged)
    }
}
