import Foundation

/// st_dev is scoped to a mount. Keep the persistent volume and root folder
/// identity separate from the per-operation, descriptor-based checks.
struct LibraryDeviceIdentity: Codable, Equatable, Sendable {
    let path: String
    let mount: String
    let uuid: String?
    let inode: UInt64

    static func read(_ url: URL) throws -> Self {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        let values = try fresh.resourceValues(forKeys: [.volumeURLKey, .volumeUUIDStringKey, .isDirectoryKey])
        guard values.isDirectory == true, let volume = values.volume else { throw LibraryConnectionError.folder }
        let attributes = try FileManager.default.attributesOfItem(atPath: fresh.path)
        guard let inode = attributes[.systemFileNumber] as? NSNumber else { throw LibraryConnectionError.folder }
        return Self(path: fresh.path, mount: volume.path, uuid: values.volumeUUIDString, inode: inode.uint64Value)
    }

    func verify(_ root: URL) throws {
        guard try Self.read(root) == self else { throw LibraryConnectionError.identity }
    }
}

enum LibraryConnectionError: Error, Sendable, Equatable {
    case offline, permission, folder, identity

    var key: L10nKey {
        switch self {
        case .offline: .filesOffline
        case .permission: .filesPermission
        case .folder: .filesFolderMissing
        case .identity: .filesWrongDevice
        }
    }

    static func classify(_ error: Error, path: String?, mount: String?) -> Self {
        if let error = error as? Self { return error }
        if let mount, mount != "/", !FileManager.default.fileExists(atPath: mount) { return .offline }
        if mount == nil, let path, path.hasPrefix("/Volumes/"),
           let name = path.split(separator: "/").dropFirst().first,
           !FileManager.default.fileExists(atPath: "/Volumes/" + name) { return .offline }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(ns.code)
            || ns.domain == NSPOSIXErrorDomain && ns.code == ENOENT { return .folder }
        if storageFailure(error) && !(ns.domain == NSPOSIXErrorDomain && [EACCES, EPERM].contains(Int32(ns.code))) &&
            ns.code != NSFileReadNoPermissionError { return .offline }
        return .permission
    }

    static func storageFailure(_ error: Error) -> Bool {
        if error is Self || error is CancellationError { return true }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain {
            return [ENXIO, ENODEV, EIO, ESTALE, ETIMEDOUT, ENETDOWN, ENETUNREACH, EHOSTDOWN, EHOSTUNREACH,
                    ENOTCONN, ECONNRESET, ECONNABORTED, EACCES, EPERM, ENOENT, ENOTDIR].contains(Int32(ns.code))
        }
        if ns.domain == NSCocoaErrorDomain && [NSFileReadNoPermissionError, NSFileReadNoSuchFileError,
            NSFileNoSuchFileError, NSFileReadUnknownError].contains(ns.code) { return true }
        if let cause = ns.userInfo[NSUnderlyingErrorKey] as? Error { return storageFailure(cause) }
        return false
    }
}

/// Immutable snapshot for workers. Merely capturing preferences never resolves
/// a bookmark, opens a volume or prompts the user to mount a network share.
struct LibraryRootAccess: Sendable, Equatable {
    let path: String?
    let bookmark: Data?
    let mode: LibraryBookmarkService
    let device: LibraryDeviceIdentity?

    struct Connection: Sendable {
        let url: URL
        let device: LibraryDeviceIdentity
        let renewed: Data?
    }

    func resolve() throws -> Connection {
        let root: URL
        let stale: Bool
        if let bookmark {
            (root, stale) = try mode.resolveBookmark(bookmark)
        } else if let path {
            root = URL(fileURLWithPath: path, isDirectory: true)
            try TestRuntime.validateSourceRoot(root)
            stale = false
        } else { throw LibraryConnectionError.folder }
        return try LibraryFileDisk.scoped(root) {
            let current = try LibraryDeviceIdentity.read(root)
            guard device == nil || current == device else { throw LibraryConnectionError.identity }
            guard path == nil || path == root.path else { throw LibraryConnectionError.identity }
            return Connection(url: root, device: current, renewed: try stale ? mode.bookmarkData(for: root) : nil)
        }
    }
}
