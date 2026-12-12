import Foundation

/// One cache per connected library and hidden-file policy. Synchronous directory
/// enumeration is serialized off the main actor, including inspector requests.
actor LibraryDirectoryCache {
    typealias Reader = @Sendable (LibraryFileOperationPlan, String, Bool) throws -> [LibraryFileEntry]
    struct Snapshot: Sendable {
        let folder: String
        let items: [LibraryFileEntry]
        let tree: [LibraryFileStore.TreeItem]
    }
    struct Changes: Sendable {
        var parents = Set<String>()
        var subtrees = Set<String>()
        mutating func include(_ op: LibraryFileOperation) {
            parents.insert(FilePath.parent(op.target))
            if op.folder { subtrees.insert(op.target) }
            if op.action != .copy, let path = op.input?.source {
                parents.insert(FilePath.parent(path))
                if op.folder { subtrees.insert(path) }
            }
        }
    }

    private let reader: Reader
    private let hidden: Bool
    private var folders = [String: [LibraryFileEntry]]()
    private var folderInfo = [String: LibraryFileEntry]()
    private var recent = [String]()
    private var pinned = Set<String>()
    private var cost = 0
    // Keep the current projection source even for a single directory larger
    // than the LRU. Changing sort, filters or text never asks the disk again.
    private var last: (expanded: Set<String>, recursive: Bool, snapshot: Snapshot)?
    private var search: (path: String, entries: [LibraryFileEntry])?

    init(hidden: Bool, reader: @escaping Reader) {
        self.reader = reader
        self.hidden = hidden
    }

    private func evict(_ path: String) {
        cost -= folders.removeValue(forKey: path)?.count ?? 0
        folderInfo[path] = nil
        recent.removeAll { $0 == path }
    }

    private func invalidate(_ changes: Changes) {
        guard !changes.parents.isEmpty else { return }
        search = nil
        last = nil
        for path in recent where changes.parents.contains(path) ||
            changes.subtrees.contains(where: { path == $0 || FilePath.inside(path, $0) }) {
            evict(path)
        }
    }

    func list(_ folder: String, url: URL, plan: LibraryFileOperationPlan) throws -> [LibraryFileEntry] {
        try Task.checkCancellation()
        if let last, !last.recursive && last.snapshot.folder == folder { return last.snapshot.items }
        if let entries = folders[folder] {
            recent.removeAll { $0 == folder }
            recent.append(folder)
            return entries
        }
        let (values, info) = try LibraryFileDisk.scoped(url) {
            (try reader(plan, folder, hidden), try LibraryFileDisk.entry(folder))
        }
        try Task.checkCancellation()
        folderInfo[folder] = info
        folders[folder] = values
        cost += values.count
        recent.append(folder)
        while recent.count > 128 || cost > 80_000 {
            guard let victim = recent.first(where: { !pinned.contains($0) }) ?? recent.first else { break }
            evict(victim)
        }
        return values
    }

    func snapshot(url: URL, plan: LibraryFileOperationPlan, directory: String, expanded: Set<String>,
                  recursive: Bool, changes: Changes, reconnecting: Bool) throws -> Snapshot {
        try Task.checkCancellation()
        invalidate(changes)
        if let last, last.snapshot.folder == directory, last.expanded == expanded, last.recursive == recursive {
            return last.snapshot
        }
        var folder = directory
        pinned = expanded.union([directory])
        var contents: [LibraryFileEntry]
        while true {
            do {
                contents = try list(folder, url: url, plan: plan)
                break
            } catch let issue as LibraryFileIssue where reconnecting && folder != plan.root &&
                (issue == .changed || issue == .unsafe) {
                // Missing or replaced components must not be followed. Try
                // only the parent, which is independently validated by list.
                guard FilePath.inside(folder, plan.root) else { throw LibraryFileIssue.unsafe }
                folder = FilePath.parent(folder)
            }
        }
        let root = LibraryFileEntry(source: plan.root, identity: plan.rootIdentity, path: plan.root, hidden: false)
        var tree = [LibraryFileStore.TreeItem]()
        func add(_ node: LibraryFileEntry, depth: Int) throws {
            try Task.checkCancellation()
            let children: [LibraryFileEntry]
            if expanded.contains(node.path) {
                children = try node.path == folder ? contents : list(node.path, url: url, plan: plan)
            } else {
                children = []
            }
            tree.append(.init(node: folderInfo[node.path] ?? node, depth: depth))
            for child in children where child.isFolder { try add(child, depth: depth + 1) }
        }
        try add(root, depth: 0)
        if recursive {
            if let search, search.path == folder {
                contents = search.entries
            } else {
                var queue = contents.filter(\.isFolder).map(\.path)
                while let subfolder = queue.popLast() {
                    try Task.checkCancellation()
                    let children = try list(subfolder, url: url, plan: plan)
                    contents.append(contentsOf: children)
                    queue += children.filter(\.isFolder).map(\.path)
                }
                try Task.checkCancellation()
                search = contents.count <= 100_000 ? (folder, contents) : nil
            }
        }
        let output = Snapshot(folder: folder, items: contents, tree: tree)
        last = (expanded, recursive, output)
        return output
    }
}
