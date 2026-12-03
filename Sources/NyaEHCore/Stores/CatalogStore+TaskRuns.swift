import Foundation
import Observation

/// Live handles only belong to this Store. SQLite holds lifecycle transitions; progress
/// callbacks update the operation's existing in-memory progress values.
@MainActor @Observable
final class LibraryTaskHistory {
    private let service: BookLibraryService
    private(set) var runs: [LibraryTaskRun] = []
    private(set) var owners: [LibraryTaskKind: String] = [:]
    private(set) var error: String?
    private var didRecover = false
    private var missingStarts = Set<String>()
    private var unwritten: [String: LibraryTaskRun] = [:]
    private var retries: [LibraryTaskKind: (id: String, action: @MainActor (AppLocalizer) -> Void)] = [:]

    init(service: BookLibraryService) { self.service = service }

    func recover() {
        guard !didRecover else { return }
        didRecover = true
        do { try service.recoverTaskRuns() } catch { self.error = error.localizedDescription }
        reload()
    }

    func reload() {
        do {
            let stored = try service.taskRuns()
            guard !unwritten.isEmpty else { runs = stored; return }
            let merged = stored.filter { unwritten[$0.id] == nil } + Array(unwritten.values)
            let pending = merged.filter { !$0.state.isTerminal }.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
            let history = merged.filter { $0.state.isTerminal }.sorted {
                ($0.endedAt ?? $0.updatedAt, $0.id) > ($1.endedAt ?? $1.updatedAt, $1.id)
            }.prefix(50)
            runs = pending + history
            let visible = Set(runs.map(\.id))
            unwritten = unwritten.filter { visible.contains($0.key) }
            missingStarts.formIntersection(visible)
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult
    func begin(_ kind: LibraryTaskKind, detail: String? = nil,
               retry: (@MainActor (AppLocalizer) -> Void)? = nil) -> String {
        recover()
        var run: LibraryTaskRun
        do {
            run = try service.beginTaskRun(kind: kind, detail: detail)
        } catch {
            self.error = error.localizedDescription
            let now = Timestamp.nowMilliseconds()
            run = LibraryTaskRun(id: UUID().uuidString, kind: kind, state: .running, startedAt: now, updatedAt: now, detail: detail)
            unwritten[run.id] = run
            missingStarts.insert(run.id)
        }
        owners[kind] = run.id
        retries[kind] = retry.map { (run.id, $0) }
        runs.insert(run, at: 0)
        reload()
        return run.id
    }

    func transition(_ kind: LibraryTaskKind, id: String?, to state: TaskRunState,
                    detail: String? = nil, fraction: Double? = nil) {
        guard let id, owners[kind] == id, let index = runs.firstIndex(where: { $0.id == id }) else { return }
        var run = runs[index]
        run.state = state
        run.detail = detail
        run.fractionCompleted = fraction
        run.updatedAt = Timestamp.nowMilliseconds()
        run.endedAt = state.isTerminal ? run.updatedAt : nil
        do {
            if !missingStarts.contains(id) {
                try service.updateTaskRun(id: id, state: state, detail: detail, fractionCompleted: fraction)
                unwritten.removeValue(forKey: id)
            } else {
                unwritten[id] = run
            }
        } catch {
            self.error = error.localizedDescription
            unwritten[id] = run
        }
        if state.isTerminal { owners.removeValue(forKey: kind) }
        if state.isTerminal && state != .failed { retries.removeValue(forKey: kind) }
        runs[index] = run
        reload()
    }

    func canRetry(_ run: LibraryTaskRun) -> Bool {
        run.state == .failed && owners[run.kind] == nil && retries[run.kind]?.id == run.id
    }

    func retry(id: String, localizer: AppLocalizer) {
        guard let run = runs.first(where: { $0.id == id }), canRetry(run) else { return }
        retries[run.kind]?.action(localizer)
    }
}

extension CatalogStore {
    var hasRunningTasks: Bool {
        isScanning || isProcessingImportPipeline || isImporting || isUpdatingWorkCharacterIndex
            || isRefreshingCollectionRecommendations || isRefreshingVersionRecommendations
            || isUpdatingCoverVectors || isUpdatingSemanticTitleVectors || isUpdatingTagTranslations
            || metadataBatchProgress.state == .running
    }

    func taskCenterSnapshots(localizer: AppLocalizer) -> [LibraryTaskSnapshot] {
        taskHistory.runs.map { run in
            let batch = run.batchID.flatMap { id in importPipelineSnapshot.activeBatch.flatMap { $0.id == id ? $0 : nil } }
            let live = taskHistory.owners[run.kind] == run.id
            let activeBatch = batch != nil && isProcessingImportPipeline
            let state: TaskRunState = activeBatch ? .running : run.state
            var detail = run.detail
            var fraction = run.fractionCompleted
            if let stage = batch?.stage ?? run.batchStage {
                let stageText = localizer.string(stage.taskStageKey)
                let count = stage == .metadata ? batch?.readyCount ?? run.completedCount : run.completedCount
                let total = batch.map { max(0, $0.totalCount - $0.deletedCount) } ?? run.totalCount
                var parts = state == .completed && stage == .completed ? [] : [stageText]
                if let total, let count, total > 0 {
                    parts.append("\(count)/\(total)")
                    if stage == .metadata { fraction = Double(count) / Double(total) }
                }
                if stage == .versionReview || stage == .collectionReview,
                   let pending = batch?.reviewCount ?? run.pendingReviewCount {
                    parts.append("\(pending)")
                }
                if let reason = batch?.pauseReason ?? run.detail, !reason.isEmpty { parts.append(reason) }
                detail = parts.joined(separator: " · ")
            } else if live, state == .running {
                switch run.kind {
                case .scan: (detail, fraction) = (scanProgress.phase, scanProgress.fractionCompleted)
                case .metadata: (detail, fraction) = (metadataBatchProgress.currentTitle, metadataTaskFraction)
                case .externalImport: (detail, fraction) = (importProgress.phase, importProgress.fractionCompleted)
                case .workCharacterIndex: detail = workCharacterIndexMessage
                case .collectionRecommendations: (detail, fraction) = (collectionRecommendationRefreshProgress.phase, collectionRecommendationRefreshProgress.fractionCompleted)
                case .versionRecommendations: (detail, fraction) = (versionRecommendationRefreshProgress.phase, versionRecommendationRefreshProgress.fractionCompleted)
                case .coverVectors: (detail, fraction) = (coverVectorProgress.phase, coverVectorProgress.fractionCompleted)
                case .semanticTitleVectors: (detail, fraction) = (semanticTitleVectorProgress.phase, semanticTitleVectorProgress.fractionCompleted)
                case .tagTranslations: detail = tagTranslationMessage
                case .importPipeline, .lastFailure: break
                }
            }
            return LibraryTaskSnapshot(id: run.id, kind: run.kind, title: localizer.string(run.kind.taskTitleKey),
                detail: detail, state: state, fractionCompleted: fraction,
                canPause: activeBatch || live && run.kind == .metadata && state == .running,
                canResume: live && run.kind == .metadata && state == .paused,
                canCancel: live && run.kind != .tagTranslations && (state == .running || state == .paused),
                canRetry: taskHistory.canRetry(run), startedAt: run.startedAt, updatedAt: run.updatedAt,
                endedAt: run.endedAt, batchID: run.batchID)
        }
    }

    var metadataTaskFraction: Double? {
        metadataBatchProgress.total > 0 ? Double(metadataBatchProgress.processed) / Double(metadataBatchProgress.total) : nil
    }

    func pauseTaskRun(id: String) {
        if let active = importPipelineSnapshot.activeBatch, id == "import-\(active.id)", isProcessingImportPipeline {
            pauseImportPipeline()
        } else if taskHistory.owners[.metadata] == id { pauseMetadataBatch() }
    }

    func resumeTaskRun(id: String, localizer: AppLocalizer) {
        guard taskHistory.owners[.metadata] == id else { return }
        resumeMetadataBatch(localizer: localizer)
    }

    func retryTaskRun(id: String, localizer: AppLocalizer) {
        guard !isDeletingBook else { return }
        taskHistory.retry(id: id, localizer: localizer)
    }

    func cancelTaskRun(id: String) {
        guard let kind = taskHistory.owners.first(where: { $0.value == id })?.key else { return }
        switch kind {
        case .scan: cancelLibraryScan()
        case .metadata: cancelMetadataBatch()
        case .externalImport: cancelImport()
        case .workCharacterIndex: cancelWorkCharacterIndexTask()
        case .collectionRecommendations, .versionRecommendations: cancelRecommendationTask(kind)
        case .coverVectors: cancelCoverVectorTask()
        case .semanticTitleVectors: cancelSemanticTitleVectorTask()
        case .importPipeline, .tagTranslations, .lastFailure: break
        }
    }
}

private extension LibraryTaskKind {
    var taskTitleKey: L10nKey {
        switch self {
        case .scan: .scanLibrary
        case .metadata: .metadataBatch
        case .importPipeline: .importLibrary
        case .externalImport: .importExternalLibrary
        case .workCharacterIndex: .workCharacterIndex
        case .collectionRecommendations: .collectionRecommendationsRebuild
        case .versionRecommendations: .versionRecommendationsRebuild
        case .coverVectors: .coverVectors
        case .semanticTitleVectors: .semanticSeriesRecommendations
        case .tagTranslations: .tagTranslations
        case .lastFailure: .unknown
        }
    }
}

private extension ImportPipelineBatchStage {
    var taskStageKey: L10nKey {
        switch self {
        case .metadata: .importWorkflowMetadata
        case .versionAnalysis: .importWorkflowVersion
        case .versionReview: .importReviewVersionRecommendations
        case .collectionAnalysis: .importWorkflowCollection
        case .collectionReview: .importReviewSeriesRecommendations
        case .completed: .importWorkflowCompleted
        }
    }
}
