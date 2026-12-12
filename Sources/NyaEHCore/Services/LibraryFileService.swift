import Foundation

struct LibraryFileReview: Equatable, Sendable {
    var plan: LibraryFileOperationPlan
    var conflicts = Set<UUID>()
    var occupied = Set<String>()
    var links: [UUID: [LibraryFileLink]] = [:]
    var parents: [String: LibraryFileIdentity] = [:]

    var sourceParents: [String: LibraryFileIdentity] = [:]

    var requiresConfirmation: Bool {
        if !conflicts.isEmpty || plan.hasTrash { return true }
        let moves = plan.operations.filter { $0.action == .move }
        return moves.count > 1 || moves.contains { op in
            guard op.folder, let input = op.input else { return false }
            return FilePath.parent(input.source) != FilePath.parent(op.target)
        }
    }

    func checkReaders(_ paths: [String]) throws {
        for op in plan.operations where op.action == .move || op.action == .trash {
            if let path = op.input?.source, paths.contains(where: { $0 == path || FilePath.inside($0, path) }) {
                throw LibraryFileIssue.busy
            }
        }
    }
}

struct LibraryFileReceipt: Codable, Sendable {
    let root: String
    let identity: LibraryFileIdentity
    let operation: LibraryFileOperation
    let links: [LibraryFileLink]
    let removeRecords: Bool
    var device: LibraryDeviceIdentity?
    var proof: LibraryCopyProof?
    var applied = false
    var result: LibraryFileIdentity?
}

struct LibraryFileService: Sendable {
    let library: BookLibraryService
    var journalDirectory: URL?

    var journal: URL {
        get throws {
            let directory = try journalDirectory ?? AppDataDirectory.rootURL()
            return directory.appendingPathComponent("LibraryFileOperation.json")
        }
    }

    func pending() throws -> LibraryFileReceipt? {
        let url = try journal
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(LibraryFileReceipt.self, from: Data(contentsOf: url))
    }

    // Keep the evidence for a manual check without leaving an ambiguous operation in the active slot.
    func acknowledge(_ id: UUID) throws {
        guard let current = try pending(), current.operation.id == id else { throw LibraryFileIssue.changed }
        let file = try journal
        let destination = file.deletingLastPathComponent()
            .appendingPathComponent("LibraryFileOperation-" + id.uuidString + ".json")
        try FileManager.default.moveItem(at: file, to: destination)
    }

    func review(_ draft: LibraryFileOperationPlan, root: URL) throws -> LibraryFileReview {
        try LibraryFileDisk.scoped(root) {
            guard try pending() == nil else { throw LibraryFileIssue.recovery }
            guard draft.root == root.path else { throw LibraryFileIssue.changed }
            try LibraryFileDisk.validate(draft.root, in: draft)
            let links = try library.fileRepository.fileLinks()
            var review = LibraryFileReview(plan: draft)
            let sources = draft.operations.compactMap { op in
                op.action == .move || op.action == .trash ? op.input?.source : nil
            }
            let sensitive = try root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames == true
            func normalized(_ path: String) -> String { sensitive ? path : path.lowercased() }
            let reserved = Set(links.keys.map(normalized))
            var destinations = Set<String>()
            var plannedParents = Set<String>()
            for op in draft.ordered where op.folder && op.action != .trash { plannedParents.insert(op.target) }
            review.occupied = Set(links.keys)
            let manager = FileManager.default
            for index in draft.operations.indices {
                try Task.checkCancellation()
                var op = draft.operations[index]
                guard FilePath.inside(op.target, draft.root), URL(fileURLWithPath: op.target).standardizedFileURL.path == op.target
                else { throw LibraryFileIssue.unsafe }
                try FilePath.checkName(FilePath.name(op.target))
                if let input = op.input {
                    guard input.mutable, op.action != .create else { throw LibraryFileIssue.unsafe }
                    if op.action == .copy {
                        guard input.kind == .archive, !FilePath.inside(input.source, draft.root),
                              URL(fileURLWithPath: input.source).resolvingSymlinksInPath().path == input.source
                        else { throw LibraryFileIssue.unsafe }
                    } else {
                        try LibraryFileDisk.validate(input.source, in: draft)
                        let parent = FilePath.parent(input.source)
                        review.sourceParents[parent] = try LibraryFileDisk.entry(parent).identity
                        guard manager.isWritableFile(atPath: parent) else { throw LibraryFileIssue.access }
                        guard sources.filter({ $0 == input.source }).count == 1,
                              !sources.contains(where: { FilePath.inside(input.source, $0) }),
                              op.action != .trash || op.target == input.source else { throw LibraryFileIssue.unsafe }
                    }
                    guard try LibraryFileDisk.entry(input.source).identity == input.identity else { throw LibraryFileIssue.changed }
                    op.contents = try LibraryFileDisk.inventory(input)
                    if op.action == .trash && !op.extras.isEmpty { throw LibraryFileIssue.protectedFolder }
                    guard !op.contents.contains(where: { $0.kind == .restricted }) else { throw LibraryFileIssue.unsafe }
                    if let runtime = try TestRuntime.current.get(), runtime.profile == "qa" {
                        for item in op.affected where !item.isFolder {
                            let file = URL(fileURLWithPath: item.source)
                            if op.action == .move { try runtime.validateFixtureMove(file) }
                            else { try TestRuntime.validateSourceFile(file) }
                        }
                        if input.isFolder && op.action == .trash { throw LibraryFileIssue.unsafe }
                    }
                    if op.action != .copy {
                        review.links[op.id] = try op.affected.compactMap { item in
                            guard let link = links[item.source] else { return nil }
                            guard !link.busy else { throw LibraryFileIssue.busy }
                            guard item.kind == .archive, link.size == nil || link.size == item.identity.bytes,
                                  link.modified == nil || link.modified == Int64((item.identity.modified * 1000).rounded())
                            else { throw LibraryFileIssue.changed }
                            return link
                        }
                    }
                    review.plan.operations[index] = op
                } else if op.action != .create { throw LibraryFileIssue.unsafe }
                guard op.action != .trash else { continue }
                guard op.folder || FilePath.isArchive(op.target),
                      !sources.contains(where: { FilePath.inside(op.target, $0) }) else { throw LibraryFileIssue.unsafe }
                let parent = FilePath.parent(op.target)
                let physicalParent = draft.physical(parent)
                if !plannedParents.contains(parent), review.parents[parent] == nil {
                    guard let physicalParent else { throw LibraryFileIssue.unsafe }
                    try LibraryFileDisk.validate(physicalParent, in: draft)
                    guard manager.isWritableFile(atPath: physicalParent) else { throw LibraryFileIssue.access }
                    let node = try LibraryFileDisk.entry(physicalParent)
                    guard node.isFolder else { throw LibraryFileIssue.unsafe }
                    review.parents[parent] = node.identity
                }
                let diskTarget = physicalParent.map { FilePath.child($0, FilePath.name(op.target)) }
                let occupiedOnDisk = try diskTarget.map { try LibraryFileDisk.existing($0) != nil } ?? false
                let key = normalized(op.target)
                let duplicate = !destinations.insert(key).inserted
                let occupiedInDB = reserved.contains(key) || (op.folder && reserved.contains(where: { FilePath.inside($0, key) }))
                if op.proposedFor != nil || duplicate || occupiedOnDisk || occupiedInDB {
                    review.conflicts.insert(op.id)
                    if let physicalParent {
                        for name in try manager.contentsOfDirectory(atPath: physicalParent) {
                            review.occupied.insert(FilePath.child(FilePath.parent(op.target), name))
                        }
                    }
                }
            }
            if draft.copyBytes > 0,
               let free = try manager.attributesOfFileSystem(forPath: draft.root)[.systemFreeSize] as? NSNumber,
               free.int64Value < draft.copyBytes { throw LibraryFileIssue.noSpace }
            return review
        }
    }

    /// Cancellation is observed between commits and while copying private temporary data.
    /// After publication, finish the matching database commit even if the user has stopped the batch.
    func execute(_ reviewed: LibraryFileReview, root: URL, removeRecords: Bool, trashConfirmed: Bool,
                 progress: @Sendable (UUID) -> Void) throws {
        guard reviewed.conflicts.isEmpty else { throw LibraryFileIssue.conflict }
        guard !reviewed.plan.hasTrash || trashConfirmed else { throw LibraryFileIssue.unsafe }
        try LibraryFileDisk.scoped(root) {
            let plan = reviewed.plan
            guard try review(plan, root: root) == reviewed else { throw LibraryFileIssue.changed }
            let device = try LibraryDeviceIdentity.read(root)
            var parents = reviewed.parents
            for op in plan.ordered {
                try Task.checkCancellation()
                if let input = op.input {
                    if op.action != .copy { try LibraryFileDisk.validate(input.source, in: plan) }
                    guard try LibraryFileDisk.entry(input.source).identity == input.identity,
                          try LibraryFileDisk.inventory(input) == op.contents else { throw LibraryFileIssue.changed }
                }
                if op.action != .trash {
                    let parent = FilePath.parent(op.target)
                    try LibraryFileDisk.validate(parent, in: plan)
                    guard let expected = parents[parent], try expected.sameObject(as: LibraryFileDisk.entry(parent).identity),
                          try LibraryFileDisk.existing(op.target) == nil else { throw LibraryFileIssue.changed }
                }
                var record = LibraryFileReceipt(root: plan.root, identity: plan.rootIdentity, operation: op,
                    links: reviewed.links[op.id] ?? [], removeRecords: removeRecords)
                record.device = device
                let url = try journal
                try JSONEncoder().encode(record).write(to: url, options: .withoutOverwriting)
                do {
                    try Task.checkCancellation()
                    if op.action == .trash {
                        guard let source = op.input else { throw LibraryFileIssue.unsafe }
                        try LibraryFileDisk.validate(source.source, in: plan)
                        guard try LibraryFileDisk.entry(source.source).identity == source.identity,
                              try LibraryFileDisk.inventory(source) == op.contents else { throw LibraryFileIssue.changed }
                        try library.trashLibraryItem(URL(fileURLWithPath: op.target, isDirectory: op.folder))
                    } else {
                        try LibraryFileDisk.publish(op, in: plan, expectedParent: parents[FilePath.parent(op.target)]) { proof in
                            record.proof = proof
                            try JSONEncoder().encode(record).write(to: url, options: .atomic)
                        }
                    }
                } catch {
                    // Never retry a possibly completed network operation based on a failed return alone.
                    let unchanged = op.input.map { (try? LibraryFileDisk.entry($0.source).identity) == $0.identity } ?? true
                    let intact = (try? device.verify(root)) != nil
                    let noPartial = op.action != .copy || (try? LibraryFileDisk.existing(op.partialPath) == nil) == true
                    if intact && noPartial && unchanged && (op.action == .trash || (try? LibraryFileDisk.existing(op.target) == nil) == true) {
                        try FileManager.default.removeItem(at: url)
                        throw error
                    }
                    throw LibraryFileIssue.recovery
                }
                record.applied = true
                if op.action != .trash {
                    record.result = try LibraryFileDisk.entry(op.target).identity
                    if op.folder { parents[op.target] = record.result }
                }
                try JSONEncoder().encode(record).write(to: url, options: .atomic)
                try finish(record, plan: plan)
                progress(op.id)
            }
        }
    }

    /// Recovery can reconcile a proven result. It never replays a source operation.
    func recover(root: URL) throws {
        guard var record = try pending() else { return }
        try LibraryFileDisk.scoped(root) {
            let plan = try LibraryFileDisk.openRoot(root)
            try record.verifyRoot(root, plan: plan)
            let op = record.operation
            try LibraryFileDisk.validate(FilePath.parent(op.target), in: plan)
            if op.action == .copy {
                guard try LibraryFileDisk.existing(op.partialPath) == nil else { throw LibraryFileIssue.recovery }
                if let target = try LibraryFileDisk.existing(op.target) {
                    guard let proof = record.proof, let input = op.input,
                          try LibraryFileDisk.entry(FilePath.parent(op.target)).identity.inode == proof.parent
                    else { throw LibraryFileIssue.recovery }
                    try proof.verifyPublished(target, bytes: input.identity.bytes)
                    if !record.applied { record.result = target.identity; record.applied = true }
                }
            }
            if !record.applied {
                let target = try LibraryFileDisk.existing(op.target)
                let original = try op.input.flatMap { input -> LibraryFileEntry? in
                    guard op.action != .copy else { return nil }
                    try LibraryFileDisk.validate(FilePath.parent(input.source), in: plan)
                    return try LibraryFileDisk.existing(input.source)
                }
                if (op.action == .trash && record.matches(original?.identity, op.input?.identity, plan: plan))
                    || (target == nil && (op.action == .copy || record.matches(original?.identity, op.input?.identity, plan: plan))) {
                    try FileManager.default.removeItem(at: journal)
                    return
                }
                guard op.action == .move, original == nil, let target, record.matches(target.identity, op.input?.identity, plan: plan)
                else { throw LibraryFileIssue.recovery }
                record.result = target.identity
            }
            try finish(record, plan: plan)
        }
    }

    private func finish(_ record: LibraryFileReceipt, plan: LibraryFileOperationPlan) throws {
        let op = record.operation
        if op.action != .trash {
            try LibraryFileDisk.validate(op.target, in: plan)
            guard try record.matches(LibraryFileDisk.entry(op.target).identity, record.result, plan: plan) else {
                throw LibraryFileIssue.changed
            }
        }
        let repo = try library.fileRepository
        switch op.action {
        case .create: break
        case .copy:
            if let book = try repo.fetchByFilepath(op.target) {
                guard let result = record.result, book.bundleSize == result.bytes,
                      book.mtime == Int64((result.modified * 1000).rounded()) else { throw LibraryFileIssue.recovery }
            } else {
                let book = try library.inspectCopiedArchive(URL(fileURLWithPath: op.target))
                guard try record.matches(LibraryFileDisk.entry(op.target).identity, record.result, plan: plan) else { throw LibraryFileIssue.changed }
                _ = try repo.insert(book)
            }
        case .move, .trash:
            guard let source = op.input?.source else { throw LibraryFileIssue.unsafe }
            try LibraryFileDisk.validate(FilePath.parent(source), in: plan)
            guard try LibraryFileDisk.existing(source) == nil else { throw LibraryFileIssue.changed }
            if op.action == .move {
                guard try record.matches(LibraryFileDisk.entry(op.target).identity, op.input?.identity, plan: plan) else { throw LibraryFileIssue.changed }
                for item in op.contents {
                    let target = FilePath.replacing(item.source, source, op.target)
                    guard try record.matches(LibraryFileDisk.entry(target).identity, item.identity, plan: plan) else { throw LibraryFileIssue.changed }
                }
            }
            try repo.syncFiles(op, links: record.links, removeRecords: record.removeRecords)
            if op.action == .trash && record.removeRecords { try library.recoverLibraryDeletions() }
        }
        try? library.backupService?.reconcile()
        try FileManager.default.removeItem(at: journal)
    }
}
