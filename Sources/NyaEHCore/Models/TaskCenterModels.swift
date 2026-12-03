// 本文件定义跨扫描、导入和索引任务共享的展示快照。

import Foundation

enum LibraryTaskKind: String, Codable, Identifiable, Sendable {
    case scan
    case metadata
    case importPipeline
    case externalImport
    case workCharacterIndex
    case collectionRecommendations
    case versionRecommendations
    case coverVectors
    case semanticTitleVectors
    case tagTranslations
    case lastFailure

    var id: String { rawValue }
}

enum TaskRunState: String, Codable, Sendable {
    case running, waitingForReview, paused, completed, failed, cancelled, interrupted, unknown

    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled, .interrupted: true
        case .running, .waitingForReview, .paused, .unknown: false
        }
    }
}

struct LibraryTaskRun: Identifiable, Equatable, Sendable {
    var id: String
    var kind: LibraryTaskKind
    var state: TaskRunState
    var startedAt: Int64
    var updatedAt: Int64
    var endedAt: Int64?
    var detail: String?
    var fractionCompleted: Double?
    var batchID: Int64?
    var batchStage: ImportPipelineBatchStage?
    var completedCount: Int?
    var totalCount: Int?
    var pendingReviewCount: Int?
}

struct LibraryTaskSnapshot: Identifiable, Sendable {
    var id: String
    var kind: LibraryTaskKind
    var title: String
    var detail: String?
    var state: TaskRunState
    var fractionCompleted: Double?
    var canPause = false
    var canResume = false
    var canCancel = false

    var canRetry = false
    var startedAt: Int64
    var updatedAt: Int64
    var endedAt: Int64?
    var batchID: Int64?
}

struct LibraryTaskFailure: Sendable {
    var kind: LibraryTaskKind
    var title: String
    var detail: String
    var canRetry: Bool
}
