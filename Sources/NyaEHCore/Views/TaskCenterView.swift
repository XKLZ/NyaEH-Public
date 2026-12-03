import SwiftUI

struct TaskCenterView: View {
    let store: TaskCenterStore
    let localizer: AppLocalizer
    @State private var contentHeight: CGFloat?

    var body: some View {
        let runs = store.catalog.taskCenterSnapshots(localizer: localizer)
        VStack(alignment: .leading, spacing: 10) {
            Text(localizer.string(.taskCenter))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if runs.isEmpty {
                Text(localizer.string(.taskCenterEmpty))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("task-center-empty")
            } else {
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(runs) { taskCard($0) }
                    }
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight ?? CGFloat(runs.count) * 72, 400))
            }
        }
        .padding(14)
        .frame(width: 390, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-center-panel")
    }

    private func taskCard(_ run: LibraryTaskSnapshot) -> some View {
        let label = localizer.string(run.state.titleKey)
        let title = run.batchID.map { run.title + " · " + String(format: localizer.string(.importBatchNumberFormat), $0) } ?? run.title
        let timestamp = Date(timeIntervalSince1970: Double(run.endedAt ?? run.startedAt) / 1_000)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: run.state.symbol)
                    .foregroundStyle(run.state.tint)
                    .accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(timestamp, format: .dateTime.month().day().hour().minute()
                    .locale(localizer.language.localizationIdentifier.map(Locale.init(identifier:)) ?? .current))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(label).font(.caption.weight(.medium)).fixedSize()
                if let detail = run.detail, !detail.isEmpty, detail != label {
                    Text(detail)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(run.state == .failed ? 2 : 1)
                        .help(detail)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
                taskControls(run)
            }
            if run.state == .running, let fraction = run.fractionCompleted {
                ProgressView(value: min(1, max(0, fraction)))
                    .controlSize(.small)
                    .accessibilityLabel(label)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background { TaskStatusGradient(tint: run.state.tint, processing: false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-run-" + run.id)
    }

    @ViewBuilder private func taskControls(_ run: LibraryTaskSnapshot) -> some View {
        HStack(spacing: 8) {
            if run.canPause {
                control(.metadataBatchPause, symbol: "pause", id: "pause-" + run.id) {
                    store.catalog.pauseTaskRun(id: run.id)
                }
            }
            if run.canResume {
                control(.metadataBatchResume, symbol: "play", id: "resume-" + run.id) {
                    store.catalog.resumeTaskRun(id: run.id, localizer: localizer)
                }
            }
            if run.canRetry {
                control(.importRetry, symbol: "arrow.clockwise", id: "retry-" + run.id) {
                    store.catalog.retryTaskRun(id: run.id, localizer: localizer)
                }
            }
            if run.canCancel {
                control(.cancel, symbol: "xmark", id: "cancel-" + run.id) {
                    store.catalog.cancelTaskRun(id: run.id)
                }
            }
        }
        .buttonStyle(.borderless)
    }

    private func control(_ key: L10nKey, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        let title = localizer.string(key)
        return Button(action: action) { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
            .help(title)
            .accessibilityIdentifier("task-" + id)
    }
}

private extension TaskRunState {
    var titleKey: L10nKey {
        switch self {
        case .running: .running
        case .waitingForReview: .importWorkflowWaitingReview
        case .paused: .importWorkflowPaused
        case .completed: .importWorkflowCompleted
        case .failed: .failed
        case .cancelled: .taskCancelled
        case .interrupted: .taskInterrupted
        case .unknown: .unknown
        }
    }

    var symbol: String {
        switch self {
        case .running: "arrow.triangle.2.circlepath"
        case .waitingForReview: "person.crop.circle.badge.questionmark"
        case .paused: "pause.circle"
        case .completed: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .cancelled: "xmark.circle"
        case .interrupted: "stop.circle"
        case .unknown: "questionmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .running: .blue
        case .completed: .green
        case .failed: .red
        case .waitingForReview, .paused, .cancelled, .interrupted, .unknown: .gray
        }
    }
}
