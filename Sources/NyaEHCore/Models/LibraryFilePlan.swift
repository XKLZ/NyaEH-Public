import Foundation

enum LibraryFileIssue: Error, Equatable, Sendable {
    case unsafe, changed, conflict, busy, protectedFolder, noSpace, access, recovery, failed(String)

    var key: L10nKey {
        switch self {
        case .unsafe: .filesUnsafe
        case .changed: .filesChanged
        case .conflict: .filesConflict
        case .busy: .filesBusy
        case .protectedFolder: .filesProtected
        case .noSpace: .filesNoSpace
        case .access: .filesAccess
        case .recovery: .filesRecovery
        case .failed: .failed
        }
    }

    static func message(_ error: Error, _ localizer: AppLocalizer) -> String {
        if let connection = error as? LibraryConnectionError { return localizer.string(connection.key) }
        guard let issue = error as? Self else { return error.localizedDescription }
        if case .failed(let message) = issue { return message }
        return localizer.string(issue.key)
    }
}

enum LibraryFileKind: String, Codable, Sendable {
    case folder, archive, other, restricted
    var key: L10nKey {
        switch self {
        case .folder: .filesFolder
        case .archive: .filesArchive
        case .other: .filesOther
        case .restricted: .filesRestricted
        }
    }
}

struct LibraryFileIdentity: Codable, Hashable, Sendable {
    let volume: UInt64
    let inode: UInt64
    let bytes: Int64
    let modified: Double
    let kind: LibraryFileKind

    func sameObject(as other: Self) -> Bool {
        volume == other.volume && inode == other.inode && kind == other.kind
    }
}

struct LibraryFileEntry: Identifiable, Hashable, Codable, Sendable {
    let source: String
    let identity: LibraryFileIdentity
    var path: String
    var hidden: Bool
    var stagedID: UUID?
    var change: LibraryFileAction?
    var conflict = false
    var id: String { stagedID?.uuidString ?? source }
    var name: String { FilePath.name(path) }
    var kind: LibraryFileKind { identity.kind }
    var isFolder: Bool { kind == .folder }
    var mutable: Bool { !hidden && (isFolder || kind == .archive) && change != .trash }
}

enum FilePath {
    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
    static func child(_ directory: String, _ name: String) -> String {
        (directory as NSString).appendingPathComponent(name)
    }
    static func inside(_ path: String, _ directory: String) -> Bool {
        directory != "/" && path.hasPrefix(directory + "/")
    }
    static func replacing(_ path: String, _ prefix: String, _ target: String) -> String {
        path == prefix || inside(path, prefix) ? target + path.dropFirst(prefix.count) : path
    }
    static func checkName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !name.hasPrefix("."),
              !name.contains("/"), !name.contains(":"), !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw LibraryFileIssue.unsafe }
    }
    static func isArchive(_ path: String) -> Bool {
        ["zip", "cbz"].contains((path as NSString).pathExtension.lowercased())
    }
}

enum LibraryFileAction: String, Hashable, Codable, Sendable {
    case create, move, copy, trash
    var key: L10nKey {
        switch self {
        case .create: .filesPendingNew
        case .move: .filesPendingMove
        case .copy: .filesPendingCopy
        case .trash: .filesPendingTrash
        }
    }
}

struct LibraryFileOperation: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    let action: LibraryFileAction
    let input: LibraryFileEntry?
    var target: String
    // Give colliding staged folders distinct subtrees, but require an explicit keep/skip.
    var proposedFor: String?
    // Retain the exact inventory the user reviewed, including non-comic descendants.
    var contents: [LibraryFileEntry] = []
    var folder: Bool { action == .create || input?.isFolder == true }
    var affected: [LibraryFileEntry] { input.map { [$0] + contents } ?? [] }
    var bytes: Int64 { affected.reduce(0) { $0 + ($1.isFolder ? 0 : $1.identity.bytes) } }
    var extras: [LibraryFileEntry] { contents.filter { $0.kind == .other || $0.hidden } }
    var key: L10nKey {
        if action == .move, let input, FilePath.parent(input.source) == FilePath.parent(target) {
            return .filesRename
        }
        return action.key
    }

    var preview: LibraryFileEntry {
        var node = input ?? LibraryFileEntry(
            source: "", identity: .init(volume: 0, inode: 0, bytes: 0, modified: 0, kind: .folder),
            path: target, hidden: false
        )
        node.path = target
        node.stagedID = id
        node.change = action
        node.conflict = proposedFor != nil
        return node
    }
}

/// Each operation references an original disk identity and one final path. No writes occur here.
struct LibraryFileOperationPlan: Equatable, Sendable {
    let root: String
    let rootIdentity: LibraryFileIdentity
    var operations: [LibraryFileOperation] = []
    var skipped: [String] = []

    var empty: Bool { operations.isEmpty }
    var hasTrash: Bool { operations.contains { $0.action == .trash } }
    var copyBytes: Int64 { operations.filter { $0.action == .copy }.reduce(0) { $0 + $1.bytes } }

    func physical(_ display: String) -> String? {
        let ancestor = operations.filter {
            $0.folder && $0.action != .trash && (display == $0.target || FilePath.inside(display, $0.target))
        }.max { $0.target.count < $1.target.count }
        guard let ancestor else { return display }
        guard let original = ancestor.input?.source else { return nil }
        return FilePath.replacing(display, ancestor.target, original)
    }

    func projected(_ entries: [LibraryFileEntry], in directory: String) -> [LibraryFileEntry] {
        let departed = Set(operations.compactMap { $0.action == .move || $0.action == .trash ? $0.input?.source : nil })
        var children = entries.filter { !departed.contains($0.source) }.map { original in
            var item = original
            item.path = FilePath.child(directory, item.name)
            return item
        }
        var occupied = Set(entries.map(\.path))
        for op in operations where FilePath.parent(op.target) == directory {
            var child = op.preview
            if op.action != .trash && !occupied.insert(op.target).inserted { child.conflict = true }
            children.append(child)
        }
        return children
    }

    @discardableResult
    mutating func create(_ name: String, in parent: String) throws -> String {
        try FilePath.checkName(name)
        let path = FilePath.child(parent, name)
        guard FilePath.inside(path, root), !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
            throw LibraryFileIssue.unsafe
        }
        let unique = uniqueFolder(path)
        operations.append(.init(action: .create, input: nil, target: unique, proposedFor: unique == path ? nil : path))
        return unique
    }

    private func uniqueFolder(_ path: String) -> String {
        var target = path
        var suffix = 2
        while operations.contains(where: { $0.target == target }) {
            target = "\(path) (\(suffix))"
            suffix += 1
        }
        return target
    }

    mutating func move(_ item: LibraryFileEntry, to destination: String) throws {
        guard item.mutable, FilePath.inside(item.path, root), FilePath.inside(destination, root),
              !FilePath.inside(destination, item.path) else { throw LibraryFileIssue.unsafe }
        try FilePath.checkName(FilePath.name(destination))
        guard item.isFolder || (item.name as NSString).pathExtension == (destination as NSString).pathExtension
        else { throw LibraryFileIssue.unsafe }
        if destination == item.path { return }
        let target = item.isFolder ? uniqueFolder(destination) : destination
        let proposed = target == destination ? nil : destination
        if let id = item.stagedID, let i = operations.firstIndex(where: { $0.id == id }) {
            if operations[i].action == .move && target == item.source { operations.remove(at: i) }
            else {
                operations[i].target = target
                operations[i].proposedFor = proposed
            }
        } else {
            guard FilePath.inside(item.source, root), !FilePath.inside(destination, item.source) else {
                throw LibraryFileIssue.unsafe
            }
            operations.append(.init(action: .move, input: item, target: target, proposedFor: proposed))
        }
        if item.isFolder { redirectChildren(of: item.path, to: target) }
    }

    mutating func trash(_ item: LibraryFileEntry) throws {
        guard item.mutable, FilePath.inside(item.path, root) else { throw LibraryFileIssue.unsafe }
        if let id = item.stagedID {
            let staged = operations.first { $0.id == id }
            discard(id)
            if staged?.action != .move { return }
        }
        guard FilePath.inside(item.source, root) else { throw LibraryFileIssue.unsafe }
        operations.append(.init(action: .trash, input: item, target: item.source))
    }

    mutating func discard(_ id: UUID) {
        guard let operation = operations.first(where: { $0.id == id }) else { return }
        operations.removeAll { $0.id == id }
        if operation.folder {
            // Removing a planned parent also unschedules dependent placements, never their actual files.
            operations.removeAll { FilePath.inside($0.target, operation.target) }
        }
    }

    private mutating func redirectChildren(of parent: String, to path: String) {
        for i in operations.indices where FilePath.inside(operations[i].target, parent) {
            operations[i].target = FilePath.replacing(operations[i].target, parent, path)
        }
    }

    mutating func keepBoth(_ id: UUID, occupied: Set<String>) throws {
        guard let op = operations.first(where: { $0.id == id }), op.action != .trash else { throw LibraryFileIssue.unsafe }
        if op.proposedFor != nil, !occupied.contains(op.target), let index = operations.firstIndex(where: { $0.id == id }) {
            operations[index].proposedFor = nil
            return
        }
        let original = op.target as NSString
        let base = op.folder ? op.target : original.deletingPathExtension
        let suffix = op.folder ? "" : "." + original.pathExtension
        var number = 2
        let reserved = Set(occupied.union(operations.map(\.target)).map { $0.lowercased() })
        while reserved.contains("\(base) (\(number))\(suffix)".lowercased()) { number += 1 }
        try move(op.preview, to: "\(base) (\(number))\(suffix)")
    }

    var ordered: [LibraryFileOperation] {
        operations.enumerated().sorted { lhs, rhs in
            func rank(_ op: LibraryFileOperation) -> Int {
                op.action == .trash ? 2 : (op.folder ? 0 : 1)
            }
            let a = rank(lhs.element), b = rank(rhs.element)
            if a != b { return a < b }
            let da = lhs.element.target.split(separator: "/").count
            let db = rhs.element.target.split(separator: "/").count
            return da == db ? lhs.offset < rhs.offset : da < db
        }.map(\.element)
    }
}
