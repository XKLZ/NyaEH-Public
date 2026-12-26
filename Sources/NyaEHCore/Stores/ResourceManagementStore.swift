import Foundation
import Observation

/// One editor per main window. A change of object is committed only after its
/// predecessor has saved. Query and layout changes never discard a selection.
@MainActor @Observable
final class ResourceManagementStore {
    let catalog: CatalogStore
    var localizer = AppLocalizer(language: .system)
    private(set) var section: ResourceSection = .works
    private var browse = ResourceBrowseState()
    private var states: [ResourceSection: ResourceBrowseState] = [:]
    private var returnToWork: Tag.DatabaseID?
    private var detailTarget: Tag.DatabaseID?
    private var source: [ResourceRow] = []
    private(set) var rows: [ResourceRow] = []
    private(set) var draft: ResourceDraft?
    private(set) var work: WorkDetail?
    private(set) var character: CharacterDetail?
    private(set) var isLoading = false
    private(set) var isSaving = false
    private(set) var isProcessingImage = false
    private(set) var isChecking = false
    var errorMessage: String?
    private(set) var hasConflict = false
    private var history: [ResourceDraft] = []
    private var lastTyping: ContinuousClock.Instant?
    private var translatesTags = false
    private var loadedRelationshipRevision: Int?
    private var loadedRevision: Int?
    private var loadID = 0
    private var sceneID = 0
    // Preserve the order that the user saw before edits moved rows under a
    // "modified" or "completeness" sort. A new query or manual pick starts over.
    private var sequence: ArraySlice<Tag.DatabaseID>?
    private var nextID: Tag.DatabaseID?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var detailLoad: Task<Void, Never>?
    @ObservationIgnored private var imageLoad: Task<Void, Never>?
    @ObservationIgnored private var commitTask: Task<Void, Never>?
    @ObservationIgnored private var pendingNavigation: (@MainActor () -> Void)?

    private static let editors = NSHashTable<ResourceManagementStore>.weakObjects()

    init(catalog: CatalogStore) {
        self.catalog = catalog
        Self.editors.add(self)
    }

    static func finishForQuit(_ terminate: @escaping @MainActor () -> Void) {
        let active = editors.allObjects
        guard !active.contains(where: { $0.isSaving || $0.isProcessingImage }) else { return }
        if let editor = active.first(where: { $0.isDirty }) {
            editor.leave { finishForQuit(terminate) }
        } else {
            terminate()
        }
    }

    deinit {
        loading?.cancel()
        checking?.cancel()
        detailLoad?.cancel()
        imageLoad?.cancel()
    }

    var query: String {
        get { browse.query }
        set { if browse.query != newValue { browse.query = newValue; project() } }
    }
    var filter: ResourceFilter {
        get { browse.filter }
        set { if browse.filter != newValue { browse.filter = newValue; project() } }
    }
    var sort: ResourceSort {
        get { browse.sort }
        set { if browse.sort != newValue { browse.sort = newValue; project() } }
    }
    var ascending: Bool {
        get { browse.ascending }
        set { if browse.ascending != newValue { browse.ascending = newValue; project() } }
    }

    var selectedID: Tag.DatabaseID? { draft?.tag.id }
    var canGoBack: Bool { returnToWork != nil }
    var isDirty: Bool { draft?.isDirty == true }
    var canUndo: Bool { !history.isEmpty && !isSaving && !isProcessingImage }
    var isOutsideFilter: Bool { selectedID.map { id in !rows.contains { $0.id == id } } ?? false }
    var hasNext: Bool { nextID != nil }

    func assetURL(_ path: String) -> URL? { catalog.tagVisualAssetURL(relativePath: path) }

    /// A new detail visit starts without inheriting filters from the root editor.
    func locateFromDetail(_ tag: TagDisplaySummary) {
        section = tag.namespace == "character" ? .characters : .works
        detailTarget = tag.id
        show(tag)
    }

    func activate(translatesTags: Bool) {
        guard loadedRevision != catalog.tagSummaryRevision || self.translatesTags != translatesTags else {
            if loadedRelationshipRevision != catalog.relationshipRevision { reloadRelationships() }
            return
        }
        self.translatesTags = translatesTags
        load()
    }

    private(set) var imageReviewRevision = 0

    func recheckImages() {
        guard !isSaving, !isProcessingImage, !isLoading else { return }
        imageReviewRevision += 1
        // Re-read the active list even when the catalog revision is unchanged,
        // preserving the current unsaved draft.
        load()
    }

    private func load(preferred: TagDisplaySummary? = nil) {
        loadID += 1
        let request = loadID
        let section = section
        let translates = translatesTags
        let revision = catalog.tagSummaryRevision
        let service = catalog.resourceService
        loading?.cancel()
        checking?.cancel()
        isChecking = false
        isLoading = true
        loadedRevision = nil
        loading = Task { [weak self] in
            do {
                let items = try await ResourceIO.shared.load(service: service, section: section, translates: translates)
                guard let self, request == loadID, !Task.isCancelled else { return }
                loading = nil
                isLoading = false
                // A save may have completed as the query returned to this window.
                guard revision == catalog.tagSummaryRevision else { load(preferred: preferred); return }
                loadedRevision = revision
                source = items
                if let preferred, !items.contains(where: { $0.id == preferred.id }) {
                    source.append(ResourceRow(tag: preferred))
                }
                project()
                let requested = preferred?.id ?? browse.selection
                let matching = source.first { $0.id == requested }
                // An invalid deep link must not silently put a different tag in the editor.
                let lostTarget = detailTarget != nil && requested == detailTarget && matching == nil
                let selected = matching ?? (lostTarget ? nil : rows.first)
                if isDirty || isProcessingImage || isSaving {
                    if var current = draft, let updated = source.first(where: { $0.id == current.tag.id }) {
                        current.tag.translationIntro = updated.tag.translationIntro
                        current.tag.displayText = updated.tag.displayText
                        draft = current
                        loadDetails(current.tag)
                    }
                } else {
                    show(selected?.tag)
                }
                if lostTarget { errorMessage = localizer.string(.detailTargetUnavailable) }
                checkImages(source, request: request)
            } catch {
                guard let self, request == loadID, !Task.isCancelled else { return }
                isLoading = false
                loading = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    private func checkImages(_ items: [ResourceRow], request: Int) {
        let service = catalog.resourceService
        isChecking = true
        checking = Task(priority: .utility) { [weak self] in
            var failures: [ResourceRow] = []
            for item in items {
                guard !Task.isCancelled else { return }
                if item.foreground == .missing && item.background == .missing { continue }
                let checked = await ResourceIO.shared.inspect(item, service: service)
                if checked != item { failures.append(checked) }
            }
            guard let self, !Task.isCancelled, request == loadID else { return }
            checking = nil
            isChecking = false
            if !failures.isEmpty {
                let broken = Dictionary(uniqueKeysWithValues: failures.map { ($0.id, $0) })
                source = source.map { row in
                    if let item = broken[row.id], item.tag.visualProfile == row.tag.visualProfile { return item }
                    return row
                }
                project()
            }
        }
    }

    private func project() {
        sequence = nil
        rows = browse.results(source)
        updateNext()
    }

    private func updateNext() {
        guard let i = rows.firstIndex(where: { $0.id == selectedID }) else {
            nextID = rows.first?.id
            return
        }
        nextID = rows.dropFirst(i + 1).first?.id
    }

    func selectSection(_ newSection: ResourceSection) {
        guard newSection != section else { return }
        leave { [weak self] in self?.switchTo(newSection, from: nil) }
    }

    private func switchTo(_ newSection: ResourceSection, from workID: Tag.DatabaseID?, preferred: TagDisplaySummary? = nil) {
        detailTarget = nil
        states[section] = browse
        section = newSection
        returnToWork = workID
        browse = states[newSection] ?? ResourceBrowseState()
        source = []
        rows = []
        clearEditor()
        load(preferred: preferred)
    }

    func openCharacter(_ tag: TagDisplaySummary) {
        guard section == .works, tag.namespace == "character", let id = selectedID else { return }
        leave { [weak self] in self?.switchTo(.characters, from: id, preferred: tag) }
    }

    func goBack() {
        guard canGoBack else { return }
        selectSection(.works)
    }

    func select(_ id: Tag.DatabaseID) {
        guard id != selectedID, source.contains(where: { $0.id == id }) else { return }
        leave { [weak self] in
            guard let self, let tag = source.first(where: { $0.id == id })?.tag else { return }
            if section == .characters { returnToWork = nil }
            show(tag)
        }
    }

    private func clearEditor() {
        sceneID += 1
        detailLoad?.cancel()
        imageLoad?.cancel()
        isProcessingImage = false
        draft = nil
        work = nil
        character = nil
        history = []
        lastTyping = nil
        errorMessage = nil
        hasConflict = false
        nextID = nil
        sequence = nil
    }

    private func show(_ tag: TagDisplaySummary?) {
        clearEditor()
        if let tag, tag.id != detailTarget { detailTarget = nil }
        browse.selection = tag?.id ?? detailTarget
        guard let tag else { return }
        draft = ResourceDraft(tag: tag)
        updateNext()
        loadDetails(tag)
    }

    func reloadRelationships() {
        if let tag = draft?.tag { loadDetails(tag) }
    }

    private func loadDetails(_ tag: TagDisplaySummary) {
        detailLoad?.cancel()
        let service = catalog.resourceService
        let origin = returnToWork
        let revision = catalog.relationshipRevision
        let token = sceneID
        let translated = translatesTags
        detailLoad = Task { [weak self] in
            do {
                let result = try await ResourceIO.shared.details(service: service, tag: tag,
                                                               source: origin, translates: translated)
                guard let self, !Task.isCancelled, token == sceneID else { return }
                loadedRelationshipRevision = revision
                work = result.0
                character = result.1
                detailLoad = nil
            } catch {
                guard let self, !Task.isCancelled, token == sceneID else { return }
                detailLoad = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    func edit(_ change: (inout ResourceDraft) -> Void) {
        guard !isSaving, !isProcessingImage, let previous = draft else { return }
        var new = previous
        change(&new)
        guard previous != new else { return }
        let typing = new.profile.customIntro != previous.profile.customIntro
        if !typing || lastTyping.map({ $0.duration(to: .now) > .seconds(1) }) != false {
            history.append(previous)
            if history.count > 24 { history.removeFirst() }
        }
        lastTyping = typing ? .now : nil
        if !hasConflict { errorMessage = nil }
        draft = new
    }

    func undo() {
        guard canUndo, let previous = history.popLast() else { return }
        draft = previous
        lastTyping = nil
    }

    func revert() {
        guard !isSaving, !isProcessingImage, let original = draft?.tag else { return }
        if hasConflict {
            clearEditor()
            load()
        } else {
            draft = ResourceDraft(tag: original)
            history = []
            lastTyping = nil
            errorMessage = nil
        }
    }

    func replaceImage(_ data: Data, kind: TagVisualDropImportKind) { prepare(data, kind) }
    func removeImage(_ kind: TagVisualDropImportKind) { prepare(nil, kind) }
    func resetColor() { prepare(nil, nil) }

    func importImage(kind: TagVisualDropImportKind, read: @escaping @MainActor () async throws -> Data) {
        prepare(nil, kind, read: read)
    }

    private func prepare(_ data: Data?, _ kind: TagVisualDropImportKind?,
                         read: (@MainActor () async throws -> Data)? = nil) {
        guard !isSaving, !isProcessingImage, let original = draft else { return }
        let service = catalog.resourceService
        isProcessingImage = true
        let token = sceneID
        imageLoad = Task { [weak self] in
            do {
                let input = try await read?() ?? data
                try Task.checkCancellation()
                let preview = try await ResourceIO.shared.prepare(input, kind: kind, draft: original, service: service)
                guard let self, token == sceneID, !Task.isCancelled else { return }
                imageLoad = nil
                isProcessingImage = false
                edit { $0 = preview }
                finishNavigation()
            } catch {
                guard let self, token == sceneID, !Task.isCancelled else { return }
                pendingNavigation = nil
                imageLoad = nil
                isProcessingImage = false
                errorMessage = localizer.string(.tagCardDropImageFailed) + " · " + error.localizedDescription
            }
        }
    }

    func save() { leave {} }

    func saveAndNext() {
        guard let target = nextID else { save(); return }
        let queue = sequence ?? rows.map(\.id).drop(while: { $0 != target })
        leave { [weak self] in
            guard let self, let tag = source.first(where: { $0.id == target })?.tag else { return }
            show(tag)
            sequence = queue.dropFirst()
            nextID = sequence?.first
        }
    }

    private func finishNavigation() {
        if let pending = pendingNavigation {
            pendingNavigation = nil
            leave(pending)
        }
    }

    func leave(_ action: @escaping @MainActor () -> Void) {
        // Coalesce a burst of arrow keys/clicks to the last intended destination.
        if isProcessingImage || isSaving { pendingNavigation = action; return }
        guard let toSave = draft, toSave.isDirty else { action(); return }
        pendingNavigation = action
        isSaving = true
        errorMessage = nil
        commitTask = Task { [self] in
            do {
                let result = try await catalog.commitResource(toSave)
                var tag = toSave.tag
                tag.visualProfile = result
                if let i = source.firstIndex(where: { $0.id == tag.id }) {
                    var updated = ResourceRow(tag: tag)
                    if toSave.foreground == .unchanged { updated.foreground = source[i].foreground }
                    if toSave.background == .unchanged { updated.background = source[i].background }
                    source[i] = updated
                }
                loadedRevision = catalog.tagSummaryRevision
                let successor = nextID
                let remaining = sequence
                draft = ResourceDraft(tag: tag)
                history = []
                lastTyping = nil
                hasConflict = false
                isSaving = false
                commitTask = nil
                project()
                if remaining != nil || isOutsideFilter {
                    sequence = remaining
                    nextID = successor.flatMap { id in rows.first { $0.id == id }?.id }
                }
                if section == .works { work?.work = tag } else { character?.character = tag }
                finishNavigation()
            } catch {
                pendingNavigation = nil
                commitTask = nil
                isSaving = false
                hasConflict = error as? ResourceSaveError == .conflict
                errorMessage = hasConflict ? localizer.string(.resourceConflict)
                    : localizer.string(.resourceSaveFailed) + " · " + error.localizedDescription
            }
        }
    }
}
