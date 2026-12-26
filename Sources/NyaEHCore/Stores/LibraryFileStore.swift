import AppKit
import Observation

@MainActor @Observable
final class LibraryFileStore {
    enum Sort: String, CaseIterable { case name, size, modified, kind }
    enum Filter: String, CaseIterable { case all, archive, folder, other, indexed, unindexed }
    struct TreeItem: Identifiable, Sendable {
        let node: LibraryFileEntry
        let depth: Int
        var id: String { node.id }
    }
    let catalog: CatalogStore
    private(set) var rootURL: URL?
    // The browser always reflects disk. A request owns its own temporary plan.
    private(set) var plan: LibraryFileOperationPlan?
    private(set) var directory = ""
    private(set) var entries = [LibraryFileEntry]()
    private(set) var tree = [TreeItem]()
    private(set) var expanded = Set<String>()
    private(set) var back = [String]()
    private(set) var forward = [String]()
    private var previous = [LibraryFileReversal]()
    private var next = [LibraryFileReversal]()
    private var historyAction = LibraryFileHistoryAction.user
    private(set) var outcome: LibraryFileResult?
    var canUndo: Bool { canEdit && !previous.isEmpty }
    var canRedo: Bool { canEdit && !next.isEmpty }
    var isReversing: Bool { historyAction != .user }
    var editRequest = UUID()
    var copyRequest = UUID()
    var inspectorRequest = UUID()
    var compactInspectorOpen = false
    var editingName = false
    var searchExpanded = false
    private(set) var working = false {
        didSet { catalog.filePreparationBusy = working }
    }
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var loading = false
    private(set) var listingError: String?
    var pending: LibraryFileReceipt?
    private(set) var review: LibraryFileReview? {
        didSet { catalog.isReviewingFiles = review != nil }
    }
    var error: String?
    var selection = Set<String>()
    private var pendingReveal: LibraryFileEntry?
    private(set) var detailRevealID: String?
    private(set) var searchingSubfolders = false
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            searchingSubfolders = false
            invalidate()
        }
    }
    var recursive = true { didSet { searchingSubfolders = false; invalidate() } }
    var hidden = false { didSet { if hidden != oldValue { resetCache(); invalidate() } } }
    var sort = Sort.name { didSet { invalidate() } }
    var ascending = true { didSet { invalidate() } }
    var filter = Filter.all { didSet { invalidate() } }
    var revision = UUID()
    @ObservationIgnored weak var mainWindow: NSWindow?
    var requestOpen = UUID()
    var focusSearch: UUID?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var held = [URL]()
    private(set) var connectionIssue: LibraryConnectionError?
    private(set) var savedPath: String?
    private(set) var previewRevision = UUID()
    @ObservationIgnored private var access: LibraryRootAccess?
    @ObservationIgnored private weak var preferences: AppPreferences?
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var remounted = false
    @ObservationIgnored private var mountHandled = false
    @ObservationIgnored private var loadingID: UUID?
    @ObservationIgnored private var displayedRevision: UUID?
    @ObservationIgnored private var changes = LibraryDirectoryCache.Changes()
    @ObservationIgnored private(set) var cache: LibraryDirectoryCache
    private let directoryReader: LibraryDirectoryCache.Reader
    private(set) var index = [String: LibraryBook]()
    @ObservationIgnored private var localizer = AppLocalizer(language: .en)

    private let fileService: LibraryFileService

    init(catalog: CatalogStore, journalDirectory: URL? = nil,
         reader: @escaping LibraryDirectoryCache.Reader = LibraryFileDisk.list) {
        directoryReader = reader
        cache = LibraryDirectoryCache(hidden: false, reader: reader)
        self.catalog = catalog
        var service = catalog.fileService
        service.journalDirectory = journalDirectory
        self.fileService = service
    }

    var canEdit: Bool {
        connectionIssue == nil && !working && !editingName && review == nil && !catalog.needsFileRecovery && plan != nil && listingError == nil
    }
    var selected: [LibraryFileEntry] { entries.filter { selection.contains($0.id) } }
    var root: String { plan?.root ?? "" }
    var paths: [String] {
        guard !root.isEmpty else { return [] }
        var result = [directory]
        while let first = result.first, FilePath.inside(first, root) {
            result.insert(FilePath.parent(first), at: 0)
        }
        return result
    }

    func updateIndex() {
        let old = index
        index = Dictionary(catalog.books.map { ($0.filepath, $0) }, uniquingKeysWith: { a, _ in a })
        if (filter == .indexed || filter == .unindexed) && old.keys != index.keys { invalidate() }
    }

    func configure(_ preferences: AppPreferences) {
        localizer = preferences.localizer
        self.preferences = preferences
        let next = preferences.libraryAccess
        guard !working, review == nil, next != access else { return }
        if next.path != access?.path || next.device != access?.device {
            previous = []
            self.next = []
            outcome = nil
            directory = next.path ?? ""
            expanded = [directory]
            back = []
            forward = []
            query = ""
            filter = .all
        }
        access = next
        savedPath = next.path
        mountHandled = false
        resetConnection()
        updateIndex()
    }

    func setVisible(_ value: Bool) {
        visible = value
        if value && remounted && !working { resetConnection() }
    }

    func authorizeOriginal(_ url: URL, preferences: AppPreferences) throws {
        let actual = try LibraryFileDisk.scoped(url) { try LibraryDeviceIdentity.read(url) }
        guard savedPath == url.path, access?.device == nil || access?.device == actual else {
            throw LibraryConnectionError.identity
        }
        try preferences.setLibraryRoot(url: url)
        configure(preferences)
        resetConnection()
    }

    private func resetCache() {
        cache = LibraryDirectoryCache(hidden: hidden, reader: directoryReader)
        changes = .init()
        previewRevision = UUID()
    }

    private func resetConnection(_ issue: LibraryConnectionError? = nil) {
        pendingReveal = nil
        detailRevealID = nil
        remounted = false
        connectionIssue = issue
        rootURL = nil
        plan = nil
        entries = []
        tree = []
        selection = []
        listingError = nil
        compactInspectorOpen = false
        resetCache()
        invalidate()
    }

    func disconnected(_ mount: String) {
        guard matchesMount(mount) else { return }
        previous = []
        next = []
        mountHandled = false
        if working { stop() }
        else if review != nil { cancelReview() }
        resetConnection(.offline)
    }

    private func matchesMount(_ mount: String) -> Bool {
        if let device = access?.device { return device.mount == mount }
        guard let savedPath, mount != "/" else { return false }
        return savedPath == mount || FilePath.inside(savedPath, mount)
    }

    func mounted(_ mount: String) {
        guard matchesMount(mount), !mountHandled, connectionIssue != nil || plan == nil else { return }
        mountHandled = true
        // The notification is only a hint. Re-resolve the bookmark and verify
        // both the device and root before allowing any directory enumeration.
        if visible && !working { resetConnection() }
        else { remounted = true }
    }

    func cancelConnection() { resetConnection(.offline) }

    func submitSearch() {
        guard recursive, !query.isEmpty, !searchingSubfolders else { return }
        searchingSubfolders = true
        invalidate()
    }

    func requestSearch() {
        searchExpanded = true
        focusSearch = UUID()
    }

    private(set) var refreshCount = 0
    var canRefresh: Bool { (savedPath != nil || access?.bookmark != nil) && !loading && !working && !editingName && review == nil }

    func refresh(_ preferences: AppPreferences) {
        guard canRefresh else { return }
        refreshCount &+= 1
        configure(preferences)
        if connectionIssue != nil || plan == nil || listingError != nil {
            resetConnection()
        } else {
            resetCache()
            invalidate()
        }
    }

    func invalidate() { revision = UUID() }

    func load() async {
        guard let access, access.path != nil || access.bookmark != nil,
              !working, connectionIssue == nil, displayedRevision != revision else { return }
        let key = revision
        let request = UUID()
        loadingID = request
        loading = true
        defer {
            if loadingID == request { loadingID = nil; loading = false }
        }
        let folder = directory
        let branches = expanded
        let (term, descend, order, up, scope) = (query, searchingSubfolders, sort, ascending, filter)
        let indexed = index
        let cache = cache
        let connecting = plan == nil
        do {
            if connecting {
                let (connection, draft) = try await Task.detached(priority: .userInitiated) {
                    do {
                        let connection = try access.resolve()
                        let draft = try LibraryFileDisk.scoped(connection.url) { try LibraryFileDisk.openRoot(connection.url) }
                        return (connection, draft)
                    } catch {
                        throw LibraryConnectionError.classify(error, path: access.path, mount: access.device?.mount)
                    }
                }.cancellableValue
                guard revision == key, loadingID == request, !Task.isCancelled else { return }
                preferences?.remember(connection, from: access)
                self.access = preferences?.libraryAccess ?? access
                savedPath = connection.url.path
                rootURL = connection.url
                plan = draft
                if directory.isEmpty { directory = draft.root; expanded = [draft.root] }
            }
            guard let url = rootURL, let draft = plan else { return }
            let pendingChanges = changes
            let snapshot = try await cache.snapshot(url: url, plan: draft,
                directory: folder.isEmpty ? draft.root : folder, expanded: folder.isEmpty ? [draft.root] : branches,
                recursive: descend, changes: pendingChanges, reconnecting: connecting)
            let rows = try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return snapshot.items.filter { item in
                    if !term.isEmpty && !item.name.localizedStandardContains(term) { return false }
                    return switch scope {
                    case .all: true
                    case .archive: item.kind == .archive
                    case .folder: item.isFolder
                    case .other: item.kind == .other || item.kind == .restricted
                    case .indexed: indexed[item.source] != nil
                    case .unindexed: item.kind == .archive && indexed[item.source] == nil
                    }
                }.sorted { a, b in
                    if a.isFolder != b.isFolder { return a.isFolder }
                    switch order {
                    case .size where a.identity.bytes != b.identity.bytes:
                        return up ? a.identity.bytes < b.identity.bytes : a.identity.bytes > b.identity.bytes
                    case .modified where a.identity.modified != b.identity.modified:
                        return up ? a.identity.modified < b.identity.modified : a.identity.modified > b.identity.modified
                    case .kind where a.kind != b.kind:
                        return up ? a.kind.rawValue < b.kind.rawValue : a.kind.rawValue > b.kind.rawValue
                    default:
                        return a.name.localizedStandardCompare(b.name) == (up ? .orderedAscending : .orderedDescending)
                    }
                }
            }.cancellableValue
            guard revision == key, loadingID == request, !working, !Task.isCancelled else { return }
            listingError = nil
            directory = snapshot.folder
            entries = rows
            tree = snapshot.tree
            selection.formIntersection(rows.map(\.id))
            if let target = pendingReveal {
                pendingReveal = nil
                if rows.contains(where: { $0.id == target.id && $0.identity == target.identity }) {
                    selection = [target.id]
                    detailRevealID = target.id
                } else {
                    error = localizer.string(.filesChanged)
                }
            }
            displayedRevision = key
            if !changes.parents.isEmpty { previewRevision = UUID() }
            changes = .init()
        } catch {
            guard revision == key, loadingID == request, !Task.isCancelled else { return }
            if let issue = error as? LibraryConnectionError { resetConnection(issue); return }
            if error as? LibraryFileIssue == .access && (connecting || folder == root) {
                resetConnection(.permission)
                return
            }
            if let url = rootURL, let device = self.access?.device {
                let reason = await Task.detached { () -> LibraryConnectionError? in
                    do { try LibraryFileDisk.scoped(url) { try device.verify(url) }; return nil }
                    catch { return .classify(error, path: device.path, mount: device.mount) }
                }.value
                guard revision == key, loadingID == request, !Task.isCancelled else { return }
                if let reason { resetConnection(reason); return }
            }
            entries = []
            selection = []
            listingError = LibraryFileIssue.message(error, localizer)
        }
    }

    func toggle(_ path: String) {
        if !expanded.insert(path).inserted { expanded.remove(path) }
        invalidate()
    }

    func go(_ path: String, record: Bool = true) {
        guard !editingName, !root.isEmpty, path == root || FilePath.inside(path, root) else { return }
        if record && directory != path {
            back.append(directory)
            forward = []
        }
        directory = path
        expanded.formUnion(paths.dropLast())
        selection = []
        query = ""
        filter = .all
        entries = []
        invalidate()
    }

    func travel(backwards: Bool) {
        guard plan != nil, !editingName else { return }
        if backwards, let path = back.popLast() {
            forward.append(directory)
            go(path, record: false)
        } else if !backwards, let path = forward.popLast() {
            back.append(directory)
            go(path, record: false)
        }
    }

    func reveal(_ nodes: [LibraryFileEntry]) {
        guard let url = rootURL, let plan else { return }
        perform {
            let urls = try await Task.detached {
                try LibraryFileDisk.scoped(url) {
                    try nodes.map { item in
                        try LibraryFileDisk.validate(item.source, in: plan, allowHidden: true)
                        return URL(fileURLWithPath: item.source, isDirectory: item.isFolder)
                    }
                }
            }.cancellableValue
            LibraryFileDisk.scoped(url) { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        }
    }

    func create(_ name: String) {
        request { try $0.create(name, in: directory) }
    }

    func rename(_ item: LibraryFileEntry, to name: String) {
        let ext = item.isFolder ? "" : "." + (item.name as NSString).pathExtension
        request { draft in
            try FilePath.checkName(name)
            try draft.move(item, to: FilePath.child(FilePath.parent(item.path), name + ext))
        }
    }

    func move(_ items: [LibraryFileEntry], to directory: String) {
        request { draft in
            for item in items { try draft.move(item, to: FilePath.child(directory, item.name)) }
        }
    }

    func trash(_ items: [LibraryFileEntry]) {
        request { draft in for item in items { try draft.trash(item) } }
    }

    private func request(_ change: (inout LibraryFileOperationPlan) throws -> Void) {
        guard canEdit, var draft = plan else { return }
        do {
            try change(&draft)
            guard !draft.empty else { return }
            let request = draft
            perform { try await self.prepare(request) }
        } catch { report(error) }
    }

    func undo(redo: Bool = false) {
        guard canEdit, var draft = plan, let reversal = redo ? next.last : previous.last else { return }
        draft.operations = reversal.moves
        let request = draft
        perform { try await self.prepare(request, history: redo ? .redo : .undo, reversal: reversal) }
    }

    func add(_ urls: [URL], to folder: String) {
        guard canEdit, let original = plan else { report(LibraryFileIssue.busy); return }
        held = urls.filter { $0.startAccessingSecurityScopedResource() }
        perform {
            let draft = try await Task.detached {
                var draft = original
                try LibraryFileDisk.addExternal(urls, to: folder, plan: &draft)
                return draft
            }.cancellableValue
            try await self.prepare(draft)
        }
    }

    private func prepare(_ draft: LibraryFileOperationPlan, resolving: Bool = false,
                         history: LibraryFileHistoryAction = .user, reversal: LibraryFileReversal? = nil) async throws {
        guard let url = rootURL else { throw LibraryFileIssue.changed }
        let service = fileService
        outcome = nil
        historyAction = history
        if draft.empty {
            review = nil
            if !draft.skipped.isEmpty {
                outcome = .init(completed: [], remaining: [], skipped: draft.skipped, copied: false, failure: nil)
            }
            return
        }
        let result = try await Task.detached { try service.review(draft, root: url) }.cancellableValue
        try Task.checkCancellation()
        try result.checkReaders(Array(catalog.openReaderPaths.values))
        try reversal?.validate(result)
        if resolving || result.requiresConfirmation {
            review = result
        } else {
            try await execute(result, removeRecords: false, confirmed: false)
        }
    }

    func resolve(_ op: LibraryFileOperation, keeping: Bool) {
        guard !working, let review, review.conflicts.contains(op.id), !isReversing else { return }
        var draft = review.plan
        do {
            if keeping {
                try draft.keepBoth(op.id, occupied: review.occupied)
            } else {
                draft.discard(op.id)
                let retained = Set(draft.operations.map(\.id))
                draft.skipped += review.plan.operations.filter { !retained.contains($0.id) }.map { $0.input?.source ?? $0.target }
            }
            let request = draft
            perform { try await self.prepare(request, resolving: true) }
        } catch { report(error) }
    }

    func cancelReview() {
        guard !working else { return }
        review = nil
        releaseAccess()
        invalidate()
    }

    private func releaseAccess() {
        held.forEach { $0.stopAccessingSecurityScopedResource() }
        held = []
        historyAction = .user
    }

    func confirm(_ summary: LibraryFileReview, removeRecords: Bool) {
        guard !working, summary == review, summary.conflicts.isEmpty else { return }
        review = nil
        perform { try await self.execute(summary, removeRecords: removeRecords && summary.plan.hasTrash, confirmed: true) }
    }

    private func execute(_ summary: LibraryFileReview, removeRecords: Bool, confirmed: Bool) async throws {
        guard let url = rootURL, summary.conflicts.isEmpty, confirmed || !summary.requiresConfirmation else {
            throw LibraryFileIssue.unsafe
        }
        try Task.checkCancellation()
        try await catalog.beginFileChanges()
        defer { catalog.endFileChanges(); updateIndex() }
        try summary.checkReaders(Array(catalog.openReaderPaths.values))
        total = summary.plan.operations.count
        completed = 0
        defer { total = 0 }
        let service = fileService
        let stream = AsyncStream<UUID>.makeStream()
        let progress = Task { @MainActor in
            var done = Set<UUID>()
            for await id in stream.stream {
                done.insert(id)
                self.completed = done.count
            }
            return done
        }
        var failure: Error?
        do {
            try await Task.detached {
                try service.execute(summary, root: url, removeRecords: removeRecords,
                                    trashConfirmed: confirmed) { stream.continuation.yield($0) }
            }.cancellableValue
        } catch { failure = error }
        stream.continuation.finish()
        let done = await progress.value
        let successful = summary.plan.ordered.filter { done.contains($0.id) }
        if !successful.isEmpty {
            for op in successful { changes.include(op) }
            recordHistory(summary, done: done)
            reconcileNavigation(successful)
        }
        await checkRecovery()
        let remaining = summary.plan.ordered.filter { !done.contains($0.id) && $0.id != pending?.operation.id }
        let uncertain = pending.map { [$0.operation.target] } ?? []
        if let pending { changes.include(pending.operation) }
        let copied = successful.contains { $0.action == .copy }
        if copied || !remaining.isEmpty || !uncertain.isEmpty || !summary.plan.skipped.isEmpty || successful.count > 1 {
            outcome = .init(completed: successful.map(\.target), remaining: remaining.map(\.target),
                            skipped: summary.plan.skipped, copied: copied,
                            failure: failure.map { $0 is CancellationError ? localizer.string(.filesStopped) : LibraryFileIssue.message($0, localizer) },
                            uncertain: uncertain)
        }
        if let failure, done.isEmpty { throw failure }
    }

    private func recordHistory(_ review: LibraryFileReview, done: Set<UUID>) {
        let reverse = LibraryFileReversal(review, completed: done)
        switch historyAction {
        case .user:
            next = []
        case .undo:
            if let rest = previous.removeLast().excluding(done) { previous.append(rest) }
        case .redo:
            if let rest = next.removeLast().excluding(done) { next.append(rest) }
        }
        guard !reverse.moves.isEmpty else { return }
        if historyAction == .undo { next.append(reverse) } else { previous.append(reverse) }
    }

    private func reconcileNavigation(_ operations: [LibraryFileOperation]) {
        func redirect(_ path: String) -> String? {
            for op in operations where op.action == .move || op.action == .trash {
                guard let source = op.input?.source, path == source || FilePath.inside(path, source) else { continue }
                return op.action == .trash ? nil : FilePath.replacing(path, source, op.target)
            }
            return path
        }
        if let new = redirect(directory) {
            directory = new
        } else if let removed = operations.first(where: { $0.action == .trash &&
            (directory == $0.target || FilePath.inside(directory, $0.target)) }) {
            directory = FilePath.parent(removed.target)
        }
        expanded = Set(expanded.compactMap(redirect)).union(paths.dropLast())
        back = back.compactMap(redirect)
        forward = forward.compactMap(redirect)
        selection = Set(selection.compactMap(redirect))
        let created = operations.filter { $0.action == .create || $0.action == .copy }
        if !created.isEmpty {
            selection = Set(created.filter { FilePath.parent($0.target) == directory }.map(\.target))
        }
    }

    func checkRecovery() async {
        let service = fileService
        do {
            pending = try await Task.detached { try service.pending() }.value
            catalog.needsFileRecovery = pending != nil
            if pending == nil && outcome?.uncertain.isEmpty == false { outcome = nil }
        } catch { catalog.needsFileRecovery = true; report(error) }
    }

    func partialCopy() async throws -> LibraryPartialCopy? {
        guard let url = rootURL, pending?.operation.action == .copy else { return nil }
        let service = fileService
        return try await Task.detached(priority: .utility) { try service.partial(root: url) }.cancellableValue
    }

    func discardPartial(_ copy: LibraryPartialCopy) {
        guard let url = rootURL, copy.id == pending?.operation.id, copy.verified else { return }
        let service = fileService
        perform {
            try await self.catalog.beginFileChanges(recovering: true)
            defer { self.catalog.endFileChanges(); self.updateIndex() }
            try await Task.detached { try service.trashPartial(copy, root: url) }.cancellableValue
            await self.checkRecovery()
            self.resetCache()
        }
    }

    func acknowledge(_ id: UUID) {
        let service = fileService
        perform {
            try await self.catalog.beginFileChanges(recovering: true)
            defer { self.catalog.endFileChanges(); self.updateIndex() }
            try await Task.detached { try service.acknowledge(id) }.cancellableValue
            await self.checkRecovery()
        }
    }

    func recover() {
        guard let url = rootURL else { return }
        let service = fileService
        perform {
            try await self.catalog.beginFileChanges(recovering: true)
            defer { self.catalog.endFileChanges(); self.updateIndex() }
            try await Task.detached { try service.recover(root: url) }.cancellableValue
            await self.checkRecovery()
            self.resetCache()
        }
    }

    func clearOutcome() { outcome = nil }
    func stop() { worker?.cancel() }
    func report(_ failure: Error) {
        if !(failure is CancellationError) { error = LibraryFileIssue.message(failure, localizer) }
    }

    // One app-owned operation at a time. Page navigation cancels only the listing and inspector.
    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        loading = false
        invalidate()
        worker = Task {
            defer {
                if review == nil { releaseAccess() }
                working = false
                worker = nil
                if remounted && visible { resetConnection() }
                else { invalidate() }
            }
            do { try await action() } catch {
                review = nil
                report(error)
            }
        }
    }
}

extension LibraryFileStore {
    struct DetailLocation: Sendable {
        let entry: LibraryFileEntry
        let ancestors: Set<String>
        let includesHidden: Bool
        let access: LibraryRootAccess

        static func resolve(path: String, access: LibraryRootAccess) throws -> Self {
            try Task.checkCancellation()
            let connection: LibraryRootAccess.Connection
            do { connection = try access.resolve() }
            catch { throw LibraryConnectionError.classify(error, path: access.path, mount: access.device?.mount) }
            return try LibraryFileDisk.scoped(connection.url) {
                let root = connection.url.path
                _ = try BookDetailArchive.validatedFile(path, root: connection.url)
                let entry = try LibraryFileDisk.entry(path)
                var parent = FilePath.parent(path)
                var ancestors: Set<String> = [root]
                var includesHidden = entry.hidden
                while FilePath.inside(parent, root) {
                    try Task.checkCancellation()
                    ancestors.insert(parent)
                    let folder = try LibraryFileDisk.entry(parent)
                    guard folder.kind == .folder else { throw LibraryFileIssue.unsafe }
                    includesHidden = includesHidden || folder.hidden
                    parent = FilePath.parent(parent)
                }
                guard parent == root, entry.kind == .archive else { throw LibraryFileIssue.unsafe }
                return Self(entry: entry, ancestors: ancestors, includesHidden: includesHidden, access: access)
            }
        }
    }

    func locate(_ target: DetailLocation, preferences: AppPreferences) throws -> @MainActor () -> Void {
        guard !working, !editingName, review == nil else { throw LibraryFileIssue.busy }
        guard target.access == preferences.libraryAccess else { throw LibraryFileIssue.changed }
        configure(preferences)
        let saved = (directory, expanded, selection, back, forward, query, filter, hidden, searchingSubfolders, searchExpanded)
        resetConnection()
        directory = FilePath.parent(target.entry.path)
        expanded = target.ancestors
        back = []
        forward = []
        query = ""
        filter = .all
        if target.includesHidden { hidden = true }
        searchExpanded = false
        pendingReveal = target.entry
        return { [weak self] in
            guard let self, access?.path == target.access.path, !working else { return }
            resetConnection()
            (directory, expanded, selection, back, forward, query, filter, hidden, searchingSubfolders, searchExpanded) = saved
        }
    }
}
