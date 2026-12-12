import Foundation
import Darwin
import CryptoKit

/// A filename is never proof of ownership. Volumes without extended attributes
/// can still receive verified copies, but their leftovers require manual review.
struct LibraryCopyProof: Codable, Sendable {
    private static let attribute = "com.gazelee.NyaEH.copy"
    let parent: UInt64
    let inode: UInt64
    let marker: Data?
    var digest: Data?

    init(descriptor: Int32, parent: UInt64) throws {
        var st = stat()
        guard fstat(descriptor, &st) == 0 else { throw LibraryFileDisk.error() }
        self.inode = st.st_ino
        self.parent = parent
        let token = Data(UUID().uuidString.utf8)
        let marked = token.withUnsafeBytes { bytes in
            fsetxattr(descriptor, Self.attribute, bytes.baseAddress, bytes.count, 0, XATTR_CREATE) == 0
        }
        marker = marked ? token : nil
    }

    func unmark(_ fd: Int32) throws {
        if marker != nil, fremovexattr(fd, Self.attribute, 0) != 0 { throw LibraryFileDisk.error() }
    }

    func owns(_ fd: Int32) -> Bool {
        var st = stat()
        guard let marker, !marker.isEmpty, fstat(fd, &st) == 0, st.st_ino == inode,
              st.st_nlink == 1, st.st_mode & S_IFMT == S_IFREG else { return false }
        var bytes = [UInt8](repeating: 0, count: marker.count)
        let size = fgetxattr(fd, Self.attribute, &bytes, bytes.count, 0, 0)
        return size == marker.count && Data(bytes) == marker
    }

    func verifyPublished(_ target: LibraryFileEntry, bytes: Int64) throws {
        guard let digest, target.kind == .archive, target.identity.inode == inode,
              target.identity.bytes == bytes else { throw LibraryFileIssue.recovery }
        let fd = open(target.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw LibraryFileDisk.error() }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        guard digest == Data(hash.finalize()), try LibraryFileDisk.entry(target.path).identity == target.identity
        else { throw LibraryFileIssue.recovery }
    }
}

struct LibraryPartialCopy: Identifiable, Equatable, Sendable {
    let id: UUID
    let path: String
    let identity: LibraryFileIdentity
    let verified: Bool
}

extension LibraryFileOperation {
    var partialName: String { ".nyaeh-" + id.uuidString + ".partial" }
    var partialPath: String { FilePath.child(FilePath.parent(target), partialName) }
}

extension LibraryFileService {
    func partial(root: URL) throws -> LibraryPartialCopy? {
        guard let record = try pending(), record.operation.action == .copy else { return nil }
        return try LibraryFileDisk.scoped(root) {
            let plan = try LibraryFileDisk.openRoot(root)
            try record.verifyRoot(root, plan: plan)
            let op = record.operation
            let parent = FilePath.parent(op.target)
            try LibraryFileDisk.validate(parent, in: plan)
            guard let node = try LibraryFileDisk.existing(op.partialPath) else { return nil }
            var verified = false
            if let proof = record.proof, !record.applied, node.kind == .other,
               try LibraryFileDisk.entry(parent).identity.inode == proof.parent,
               node.identity.inode == proof.inode, node.identity.volume == plan.rootIdentity.volume,
               node.identity.bytes <= (op.input?.identity.bytes ?? -1),
               try LibraryFileDisk.existing(op.target) == nil {
                verified = try LibraryFileDisk.withParent(op.target, plan: plan) { directory, _ in
                    let fd = openat(directory, op.partialName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                    guard fd >= 0 else { return false }
                    defer { close(fd) }
                    return proof.owns(fd)
                }
            }
            return LibraryPartialCopy(id: op.id, path: node.path, identity: node.identity, verified: verified)
        }
    }

    func trashPartial(_ copy: LibraryPartialCopy, root: URL) throws {
        try LibraryFileDisk.scoped(root) {
            guard copy.verified, try partial(root: root) == copy else { throw LibraryFileIssue.changed }
            try Task.checkCancellation()
            try library.trashLibraryItem(URL(fileURLWithPath: copy.path))
            guard let record = try pending(), record.operation.id == copy.id else { throw LibraryFileIssue.changed }
            try recover(root: root)
        }
    }
}

extension LibraryFileReceipt {
    func verifyRoot(_ url: URL, plan: LibraryFileOperationPlan) throws {
        guard root == plan.root, identity.inode == plan.rootIdentity.inode,
              identity.kind == plan.rootIdentity.kind else { throw LibraryFileIssue.changed }
        if let device { try device.verify(url) }
        if identity.volume != plan.rootIdentity.volume && device?.uuid == nil { throw LibraryFileIssue.changed }
    }

    // The operation stays immutable. Translate only identities captured on the
    // verified root volume, never those belonging to an external copy source.
    func matches(_ actual: LibraryFileIdentity?, _ saved: LibraryFileIdentity?, plan: LibraryFileOperationPlan) -> Bool {
        guard let saved, let actual, saved.volume == identity.volume || saved.volume == plan.rootIdentity.volume else { return false }
        return actual == LibraryFileIdentity(volume: plan.rootIdentity.volume, inode: saved.inode,
            bytes: saved.bytes, modified: saved.modified, kind: saved.kind)
    }
}
