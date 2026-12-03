import SwiftUI

struct ImportBatchTimeline: View {
    let timeline: ImportHistoryTimeline
    let selection: Int64
    let localizer: AppLocalizer
    let onSelect: (Int64) -> Void
    @FocusState private var focused: Int64?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(timeline.batches.enumerated()), id: \.element.id) { index, batch in
                        node(batch, at: index)
                            .id(batch.id)
                    }
                }.padding(.horizontal, 12).padding(.vertical, 6)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(localizer.string(.reviewHistory))
            .accessibilityIdentifier("import-history-timeline")
            .onChange(of: selection, initial: true) { _, id in
                reader.scrollTo(id, anchor: .center)
                focused = id
            }
        }
    }

    private func node(_ batch: ImportPipelineBatch, at index: Int) -> some View {
        let selected = batch.id == selection
        let number = String(format: localizer.string(.importBatchNumberFormat), batch.id)
        let date = Date(timeIntervalSince1970: Double(batch.createdAt) / 1_000)
        let time = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened)
            .locale(localizer.language.localizationIdentifier.map(Locale.init(identifier:)) ?? .current))
        let count = localizer.importHistoryBatchSize(batch.totalCount)
        let status = localizer.string(batch.historyStatusKey)
        return Button {
            focused = batch.id
            onSelect(batch.id)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 0) {
                    Rectangle().fill(index == 0 ? Color.clear : Color.secondary.opacity(0.36)).frame(height: 1)
                    Circle().strokeBorder(selected ? Color.accentColor : .secondary, lineWidth: 1.5)
                        .background(Circle().fill(selected ? Color.accentColor : .clear))
                        .frame(width: 10, height: 10)
                    Rectangle().fill(index + 1 == timeline.batches.count ? Color.clear : Color.secondary.opacity(0.36)).frame(height: 1)
                }
                VStack(spacing: 3) {
                    Text(number).font(.callout.weight(.semibold))
                    Text(time).font(.caption).foregroundStyle(.secondary)
                    Text(count).font(.caption)
                    Text(status).font(.caption.weight(.medium)).foregroundStyle(selected ? Color.accentColor : .secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(selected ? Color.accentColor.opacity(0.10) : .clear, in: .rect(cornerRadius: 6))
                .padding(.horizontal, 3)
            }
            .frame(minWidth: 146)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(true, interactions: .edit)
        .focused($focused, equals: batch.id)
        .accessibilityLabel(Text(verbatim: [number, time, count, status].joined(separator: ", ")))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("import-history-batch-\(batch.id)")
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            let next = index + (key.key == .leftArrow ? -1 : 1)
            guard timeline.batches.indices.contains(next) else { return .handled }
            let id = timeline.batches[next].id
            focused = id
            onSelect(id)
            return .handled
        }
        .onKeyPress(keys: [.return, .space]) { _ in
            onSelect(batch.id)
            return .handled
        }
    }
}
