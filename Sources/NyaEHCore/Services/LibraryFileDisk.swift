import Foundation
import Darwin
import CryptoKit

/// Synchronous operations run on a worker. Paths in the draft are never authorization.
enum LibraryFileDisk {
    static func scoped<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    static func error() -> Error {
        switch errno {
        case EEXIST, ENOTEMPTY: LibraryFileIssue.conflict
        case EACCES, EPERM, EROFS: LibraryFileIssue.access
        case ENOSPC: LibraryFileIssue.noSpace
        case ENOENT, ENOTDIR, ELOOP: LibraryFileIssue.changed
        default: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func entry(_ path: String) throws -> LibraryFileEntry {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw error() }
        let type = info.st_mode & S_IFMT
        let name = FilePath.name(path)
        var hidden = name.hasPrefix(".") || (info.st_flags & UInt32(UF_HIDDEN)) != 0
        var kind: LibraryFileKind = .restricted
        if type == S_IFDIR {
            let values = try URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey, .isHiddenKey])
            hidden = hidden || values.isHidden == true
            if values.isPackage != true { kind = .folder }
        } else if type == S_IFREG {
            kind = FilePath.isArchive(path) ? .archive : .other
        }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        let stamp = LibraryFileIdentity(volume: UInt64(UInt32(bitPattern: info.st_dev)), inode: info.st_ino,
                                        bytes: info.st_size, modified: modified, kind: kind)
        return .init(source: path, identity: stamp, path: path, hidden: hidden)
    }

    static func existing(_ path: String) throws -> LibraryFileEntry? {
        var info = stat()
        if lstat(path, &info) == 0 { return try entry(path) }
        if errno == ENOENT { return nil }
        throw error()
    }

    static func openRoot(_ url: URL) throws -> LibraryFileOperationPlan {
        try TestRuntime.validateSourceRoot(url)
        let root = url.path
        guard root.hasPrefix("/"), root != "/", url.standardizedFileURL.path == root,
              url.resolvingSymlinksInPath().path == root else { throw LibraryFileIssue.unsafe }
        let stamp = try entry(root).identity
        guard stamp.kind == .folder else { throw LibraryFileIssue.unsafe }
        return .init(root: root, rootIdentity: stamp)
    }

    static func validate(_ path: String, in plan: LibraryFileOperationPlan, allowHidden: Bool = false) throws {
        guard path == plan.root || FilePath.inside(path, plan.root),
              !path.utf8.contains(0), URL(fileURLWithPath: path).standardizedFileURL.path == path
        else { throw LibraryFileIssue.unsafe }
        let root = try openRoot(URL(fileURLWithPath: plan.root, isDirectory: true))
        guard plan.rootIdentity.sameObject(as: root.rootIdentity) else { throw LibraryFileIssue.changed }
        var cursor = plan.root
        for component in path.dropFirst(cursor.count).split(separator: "/") {
            cursor = FilePath.child(cursor, String(component))
            let node = try entry(cursor)
            guard node.kind != .restricted, node.identity.volume == root.rootIdentity.volume,
                  allowHidden || !node.hidden, cursor == path || node.isFolder else { throw LibraryFileIssue.unsafe }
        }
    }

    static func children(_ folder: String, volume: UInt64, includeHidden: Bool) throws -> [LibraryFileEntry] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder)
        return try names.compactMap { name in
            try Task.checkCancellation()
            if !includeHidden && name.hasPrefix(".") { return nil }
            let path = FilePath.child(folder, name)
            let child = try entry(path)
            if !includeHidden && child.hidden { return nil }
            if child.identity.volume != volume {
                let stamp = child.identity
                return LibraryFileEntry(source: path, identity: .init(volume: stamp.volume, inode: stamp.inode,
                    bytes: stamp.bytes, modified: stamp.modified, kind: .restricted), path: path, hidden: child.hidden)
            }
            return child
        }.sorted { $0.source < $1.source }
    }

    static func inventory(_ node: LibraryFileEntry, skippingHidden: Bool = false) throws -> [LibraryFileEntry] {
        guard node.isFolder else { return [] }
        var queue = [node], output: [LibraryFileEntry] = []
        while let current = queue.popLast() {
            try Task.checkCancellation()
            guard try entry(current.source).identity == current.identity else { throw LibraryFileIssue.changed }
            let items = try children(current.source, volume: node.identity.volume, includeHidden: true)
            output += items
            queue += items.filter { $0.isFolder && (!skippingHidden || !$0.hidden) }
        }
        return output
    }

    static func list(_ plan: LibraryFileOperationPlan, directory: String, hidden: Bool) throws -> [LibraryFileEntry] {
        var entries: [LibraryFileEntry] = []
        if let physical = plan.physical(directory) {
            try validate(physical, in: plan, allowHidden: hidden)
            entries = try children(physical, volume: plan.rootIdentity.volume, includeHidden: hidden)
        }
        return plan.projected(entries, in: directory)
    }

    static func addExternal(_ urls: [URL], to directory: String, plan: inout LibraryFileOperationPlan) throws {
        for url in urls {
            try scoped(url) {
                guard url.isFileURL, url.path != "/", url.path == url.resolvingSymlinksInPath().path,
                      url.path != plan.root, !FilePath.inside(url.path, plan.root),
                      !FilePath.inside(plan.root, url.path) else { throw LibraryFileIssue.unsafe }
                // QA has no external drop fixtures. Do not enumerate unregistered directories.
                if try TestRuntime.current.get()?.profile == "qa" { try TestRuntime.validateSourceFile(url) }
                let item = try entry(url.path)
                guard item.mutable else { plan.skipped.append(item.source); return }
                let nodes = [item] + (try inventory(item, skippingHidden: true))
                var needed = Set<String>()
                for node in nodes where node.kind == .archive && !node.hidden {
                    var parent = FilePath.parent(node.source)
                    while parent == item.source || FilePath.inside(parent, item.source) {
                        needed.insert(parent)
                        parent = FilePath.parent(parent)
                    }
                }
                var targets = [FilePath.parent(item.source): directory]
                for node in nodes {
                    let parent = targets[FilePath.parent(node.source)]
                    if node.isFolder && needed.contains(node.source) {
                        guard let parent else { throw LibraryFileIssue.unsafe }
                        targets[node.source] = try plan.create(node.name, in: parent)
                    } else if node.kind == .archive && !node.hidden {
                        guard let parent else { throw LibraryFileIssue.unsafe }
                        plan.operations.append(.init(action: .copy, input: node, target: FilePath.child(parent, node.name)))
                    } else { plan.skipped.append(node.source) }
                }
            }
        }
    }

    // Descriptor-relative changes never follow a substituted parent or overwrite a name.
    static func withParent<T>(_ path: String, plan: LibraryFileOperationPlan, expected: LibraryFileIdentity? = nil,
                              body: (Int32, String) throws -> T) throws -> T {
        guard FilePath.inside(path, plan.root) else { throw LibraryFileIssue.unsafe }
        let name = FilePath.name(path)
        try FilePath.checkName(name)
        let parent = FilePath.parent(path)
        try validate(parent, in: plan)
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var directory = open(plan.root, flags)
        guard directory >= 0 else { throw error() }
        defer { close(directory) }
        var attrs = stat()
        guard fstat(directory, &attrs) == 0, attrs.st_ino == plan.rootIdentity.inode,
              UInt64(UInt32(bitPattern: attrs.st_dev)) == plan.rootIdentity.volume else { throw LibraryFileIssue.changed }
        for component in parent.dropFirst(plan.root.count).split(separator: "/") {
            let next = openat(directory, String(component), flags)
            guard next >= 0 else { throw error() }
            close(directory)
            directory = next
            guard fstat(next, &attrs) == 0, UInt64(UInt32(bitPattern: attrs.st_dev)) == plan.rootIdentity.volume
            else { throw LibraryFileIssue.unsafe }
        }
        if let expected, attrs.st_ino != expected.inode { throw LibraryFileIssue.changed }
        return try body(directory, name)
    }

    static func publish(_ op: LibraryFileOperation, in plan: LibraryFileOperationPlan,
                        expectedParent: LibraryFileIdentity? = nil,
                        checkpoint: (LibraryCopyProof) throws -> Void = { _ in }) throws {
        try withParent(op.target, plan: plan, expected: expectedParent) { targetFD, name in
            switch op.action {
            case .create:
                guard mkdirat(targetFD, name, 0o755) == 0 else { throw error() }
            case .move:
                guard let input = op.input else { throw LibraryFileIssue.unsafe }
                try withParent(input.source, plan: plan) { sourceFD, source in
                    var st = stat()
                    guard fstatat(sourceFD, source, &st, AT_SYMLINK_NOFOLLOW) == 0,
                          st.st_ino == input.identity.inode, try entry(input.source).identity == input.identity
                    else { throw LibraryFileIssue.changed }
                    guard renameatx_np(sourceFD, source, targetFD, name, UInt32(RENAME_EXCL)) == 0 else { throw error() }
                }
            case .copy:
                guard let input = op.input, input.kind == .archive else { throw LibraryFileIssue.unsafe }
                let temp = op.partialName
                let reader = open(input.source, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard reader >= 0 else { throw error() }
                let src = FileHandle(fileDescriptor: reader, closeOnDealloc: true)
                defer { try? src.close() }
                var st = stat()
                guard fstat(reader, &st) == 0, st.st_ino == input.identity.inode, st.st_mode & S_IFMT == S_IFREG,
                      UInt64(UInt32(bitPattern: st.st_dev)) == input.identity.volume else { throw LibraryFileIssue.changed }
                let writer = openat(targetFD, temp, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard writer >= 0 else { throw error() }
                let dst = FileHandle(fileDescriptor: writer, closeOnDealloc: true)
                defer { try? dst.close() }
                func owned() -> Bool {
                    var opened = stat(), live = stat()
                    return fstat(writer, &opened) == 0 && fstatat(targetFD, temp, &live, AT_SYMLINK_NOFOLLOW) == 0
                        && opened.st_ino == live.st_ino && opened.st_dev == live.st_dev
                }
                defer { if owned() { _ = unlinkat(targetFD, temp, 0) } }
                var parent = stat()
                guard fstat(targetFD, &parent) == 0 else { throw error() }
                var proof = try LibraryCopyProof(descriptor: writer, parent: parent.st_ino)
                try checkpoint(proof)
                var sourceHash = SHA256(), copyHash = SHA256(), count: Int64 = 0
                while let data = try src.read(upToCount: 1 << 20), !data.isEmpty {
                    try Task.checkCancellation()
                    try dst.write(contentsOf: data)
                    sourceHash.update(data: data)
                    count += Int64(data.count)
                }
                try dst.synchronize()
                try dst.seek(toOffset: 0)
                while let data = try dst.read(upToCount: 1 << 20), !data.isEmpty {
                    try Task.checkCancellation()
                    copyHash.update(data: data)
                }
                let digest = sourceHash.finalize()
                guard owned(), count == input.identity.bytes, digest == copyHash.finalize(),
                      try entry(input.source).identity == input.identity else { throw LibraryFileIssue.changed }
                proof.digest = Data(digest)
                try checkpoint(proof)
                try Task.checkCancellation()
                try proof.unmark(writer)
                guard owned() else { throw LibraryFileIssue.changed }
                guard renameatx_np(targetFD, temp, targetFD, name, UInt32(RENAME_EXCL)) == 0 else { throw error() }
            case .trash: throw LibraryFileIssue.unsafe
            }
        }
    }
}
