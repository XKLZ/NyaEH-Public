import SwiftUI

/// Both managers own their review for the lifetime of their navigation visit.
/// Creation uses the left tab; additions start only when a row is explicitly chosen.
struct ManagementReviewNavigation<Preview>: ViewModifier {
    let state: ManagementReviewState<Preview>
    let source: ManagementReviewSource<Preview>
    let browser: ManagementBrowserState
    let left: ManagementPanelState
    let right: ManagementPanelState
    let groupID: String?

    func body(content: Content) -> some View {
        let ids = state.side.map(source.ids) ?? []
        content
            .onChange(of: left.showingSuggestions) { _, creating in
                if creating {
                    state.choose(.left, nil, in: source)
                } else if state.side == .left {
                    state.close()
                }
            }
            .onChange(of: right.showingSuggestions) { _, adding in
                if !adding && state.side == .right { state.close() }
            }
            .onChange(of: groupID) { _, _ in state.close() }
            .onChange(of: state.side, initial: true) { _, side in
                browser.hideCandidatesForReview = side == .left
                browser.reviewing = side != nil
            }
            .onChange(of: ids) { _, _ in state.reconcile(source) }
            .onChange(of: state.selectedID) { _, id in
                guard let id, let side = state.side else { return }
                let results = side == .left ? left.suggestions : right.suggestions
                results.anchor = id
                results.cursor = nil
            }
    }
}

struct ManagementSuggestionRow: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    let id: String
    let book: LibraryBook
    let title: String
    let subtitle: String
    let selected: Bool
    let cursor: Bool
    let localizer: AppLocalizer
    var expansion: ManagementCardExpansionState?
    var toggleExpansion: (() -> Void)?
    let choose: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: choose) {
                    HStack(spacing: 9) {
                        BookCoverThumbnail(book: book, width: 38, height: 54, cornerRadius: 5)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("management-suggestion-\(expansion == nil ? "create" : "add")-\(id)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                if let expansion, let toggleExpansion {
                    ManagementDisclosureButton(isExpanded: expansion.isExpanded, isPinned: expansion.isPinned,
                                               localizer: localizer, action: toggleExpansion)
                }
            }
            if let expansion {
                ManagementCardExpandedContent(isExpanded: expansion.isExpanded) {
                    ManagementBookExpandedInfo(book: book, localizer: localizer)
                }
            }
        }
        .padding(8)
        .background(selected ? accentColor.opacity(0.18) : Color.primary.opacity(hovering ? 0.065 : 0),
                    in: .rect(cornerRadius: 9))
        .onHover { hovering = $0 }
        .overlay { ManagementCursorMark(active: cursor) }
    }
}

struct ManagementReviewPanel<Preview, Content: View>: View {
    let browser: ManagementBrowserState
    let state: ManagementReviewState<Preview>
    let source: ManagementReviewSource<Preview>
    let localizer: AppLocalizer
    let title: (Preview) -> String
    let reasons: (Preview) -> String
    let onCancel: () -> Void
    let onOpen: (String) -> Void
    var canAccept: Bool = true
    @ViewBuilder let content: (Preview) -> Content

    var body: some View {
        let ids = state.side.map(source.ids) ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(action: onCancel) {
                    Label(localizer.string(.managementReviewCancel), systemImage: "chevron.backward")
                }
                .accessibilityIdentifier("management-review-cancel")
                Spacer()
                if let id = state.createdID {
                    Button(localizer.string(.managementReviewOpen)) { onOpen(id) }
                        .accessibilityIdentifier("management-review-open")
                }
            }
            .buttonStyle(.borderless)
            .disabled(state.saving)
            if state.changed {
                Label(localizer.string(.managementReviewChanged), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if let error = state.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).lineLimit(3).help(error)
            }
            if let preview = state.preview {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title(preview)).font(.title2.weight(.semibold)).lineLimit(2)
                    let evidence = reasons(preview)
                    if !evidence.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Label(localizer.string(.managementReviewReasons), systemImage: "sparkles")
                                .foregroundStyle(.tint).fixedSize()
                            Text(evidence).foregroundStyle(.secondary).lineLimit(3).help(evidence)
                        }.font(.callout)
                    }
                }
                content(preview)
                    .id(state.selectedID)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        navigation(ids).fixedSize()
                        Spacer(minLength: 6)
                        decisions.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        navigation(ids)
                        HStack { Spacer(); decisions }
                    }
                }
                .disabled(state.saving)
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                ContentUnavailableView(
                    localizer.string(state.completed > 0 ? .managementReviewDone : .managementNoRecommendations),
                    systemImage: state.completed > 0 ? "checkmark.circle" : "sparkles"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(8)
        .onExitCommand { if !browser.dismissOverlay() && !state.saving { onCancel() } }
    }

    private func navigation(_ ids: [String]) -> some View {
        let index = state.selectedID.flatMap { ids.firstIndex(of: $0) }
        return HStack(spacing: 6) {
            navigationButton(ids: ids, index: index, previous: true)
            if let index {
                Text("\(state.completed + index + 1) / \(state.completed + ids.count)").monospacedDigit()
            }
            navigationButton(ids: ids, index: index, previous: false)
            Text(String(format: localizer.string(.managementReviewRemaining), Int64(ids.count)))
                .foregroundStyle(.secondary)
        }.font(.callout)
    }

    private func navigationButton(ids: [String], index: Int?, previous: Bool) -> some View {
        let target = previous ? (index ?? 0) - 1 : (index ?? -1) + 1
        let title = localizer.string(previous ? .managementReviewPrevious : .managementReviewNext)
        return Button(title, systemImage: previous ? "chevron.left" : "chevron.right") {
            guard let side = state.side, ids.indices.contains(target) else { return }
            state.choose(side, ids[target], in: source)
        }
        .accessibilityIdentifier(previous ? "management-review-previous" : "management-review-next")
        .labelStyle(.iconOnly).help(title).disabled(!ids.indices.contains(target))
    }

    private var decisions: some View {
        HStack {
            if state.saving { ProgressView().controlSize(.small).accessibilityLabel(localizer.string(.saving)) }
            Button(localizer.string(.dismissRecommendation)) { state.submit(accept: false, in: source) }
                .accessibilityIdentifier("management-review-dismiss")
            Button(localizer.string(state.side == .left ? .managementReviewCreate : .managementReviewAdd)) {
                state.submit(accept: true, in: source)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canAccept)
            .accessibilityIdentifier("management-review-accept")
        }
    }
}
