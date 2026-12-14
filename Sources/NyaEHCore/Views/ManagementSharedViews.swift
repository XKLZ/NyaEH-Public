import AppKit
import SwiftUI

struct ManagementPaneTabs<Selection: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nyaehAccentColor) private var accentColor

    @Binding var selection: Selection
    let title: String
    let first: (Selection, String, Int)
    let second: (Selection, String, Int)

    var body: some View {
        HStack(spacing: 3) {
            tab(first.0, title: first.1, count: first.2)
            tab(second.0, title: second.1, count: second.2)
        }
        .padding(3)
        .background(Color.primary.opacity(0.055), in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func tab(_ tab: Selection, title: String, count: Int) -> some View {
        let isSelected = selection == tab
        return Button {
            if reduceMotion {
                selection = tab
            } else {
                withAnimation(.easeInOut(duration: 0.18)) { selection = tab }
            }
        } label: {
            Text("\(title) \(count)")
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 7)
                .padding(.vertical, 7)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(accentColor.opacity(0.12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(accentColor.opacity(0.18), lineWidth: 0.5)
                            }
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    func managementGlassSearchField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.055), in: .rect(cornerRadius: 10))
    }
}

struct ManagementColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ManagementGroupListRow: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    let title: String
    let memberCountText: String?
    let recommendationCount: Int
    let isSelected: Bool
    let isSaving: Bool
    let localizer: AppLocalizer

    @State private var isHovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if recommendationCount > 0 {
                Label("\(recommendationCount)", systemImage: "sparkles")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.tint)
                    .fixedSize()
                    .accessibilityLabel("\(localizer.string(.managementAddRecommendationsTab)) \(recommendationCount)")
            }

            if let memberCountText {
                Text(memberCountText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            if isSaving {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .background {
            RoundedRectangle(cornerRadius: 9)
                .fill(isSelected ? accentColor.opacity(0.19) : Color.primary.opacity(isHovered ? 0.06 : 0))
        }
        .overlay {
            if isSelected && contrast == .increased {
                RoundedRectangle(cornerRadius: 9).strokeBorder(.primary, lineWidth: 1)
            }
        }
        .help(title)
    }
}

struct ManagementUnavailableView: View {
    let title: String
    let systemImage: String
    let description: String

    var body: some View {
        Group {
            if description.isEmpty {
                ContentUnavailableView(title, systemImage: systemImage)
            } else {
                ContentUnavailableView(title, systemImage: systemImage, description: Text(description))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ManagementCandidateRowItem: Identifiable {
    let book: LibraryBook
    let displayTitle: String
    let previewTags: [TagDisplaySummary]

    var id: LibraryBook.ID {
        book.id
    }
}

struct CandidateBookRow: View {
    let item: ManagementCandidateRowItem
    let expansion: ManagementCardExpansionState
    let onToggleExpansion: () -> Void
    let localizer: AppLocalizer
    let actionTitle: String
    let systemImage: String
    let action: () -> Void

    var canAdd = true
    var onSelect: ((LibraryBook) -> Void)?

    @State private var isTitleCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                ManagementCoverButton(book: item.book, width: 42, height: 58, cornerRadius: 6, onSelect: onSelect)

                VStack(alignment: .leading, spacing: 5) {
                    Button {
                        copyTitle()
                    } label: {
                        Text(item.displayTitle)
                            .font(.headline)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(localizer.string(.copyTitle))

                    if !item.previewTags.isEmpty {
                        CandidateTagPreview(tags: item.previewTags)
                    }
                }

                ManagementDisclosureButton(isExpanded: expansion.isExpanded, isPinned: expansion.isPinned,
                                           localizer: localizer) {
                    onToggleExpansion()
                }

                Button(action: action) {
                    Image(systemName: systemImage)
                        .accessibilityLabel(actionTitle)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(width: 30, height: 28)
                .help(actionTitle)
                .disabled(!canAdd)
            }

            ManagementCardExpandedContent(isExpanded: expansion.isExpanded) {
                ManagementBookExpandedInfo(book: item.book, localizer: localizer)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 74)
        .frame(maxWidth: .infinity, alignment: .leading)
        .managementListRow()
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            if isTitleCopied {
                Label(localizer.string(.titleCopied), systemImage: "checkmark")
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5)
                    }
                    .padding(8)
                    .transition(.opacity)
            }
        }
    }

    private func copyTitle() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.displayTitle, forType: .string)
        withAnimation(.easeOut(duration: 0.12)) {
            isTitleCopied = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.easeOut(duration: 0.12)) {
                isTitleCopied = false
            }
        }
    }
}

struct ManagementDisclosureButton: View {
    let isExpanded: Bool
    let isPinned: Bool
    let localizer: AppLocalizer
    let action: () -> Void

    private var title: String {
        if isPinned { return localizer.string(.collapseSection) }
        if isExpanded { return localizer.string(.managementPinExpanded) }
        return localizer.string(.expandSection)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: isPinned ? "pin.fill" : (isExpanded ? "pin" : "chevron.right"))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .accessibilityLabel(title)
        .help(title)
    }
}

struct ManagementBookExpandedInfo: View {
    let book: LibraryBook
    let localizer: AppLocalizer
    var showsDivider = true
    var scrollsTags = true

    private var japaneseTitle: String? {
        guard let title = book.titleJpn?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, title != book.title else { return nil }
        return title
    }

    private var tags: [Tag] {
        var seen = Set<String>()
        return TagParser.parseJSON(book.tags).filter { tag in
            seen.insert(tag.rawValue.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)).inserted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsDivider { Divider() }

            expandedTitle(localizer.string(.bookTitleOriginal), value: book.title)
            if let japaneseTitle {
                expandedTitle(localizer.string(.bookTitleJapanese), value: japaneseTitle)
            }

            if !tags.isEmpty {
                Text(localizer.string(.tags))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                if scrollsTags {
                    ScrollView { tagPills }
                        .frame(maxHeight: 170)
                } else {
                    tagPills
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tagPills: some View {
        FlowLayout(spacing: 5, lineSpacing: 5) {
            ForEach(tags, id: \.rawValue) { tag in
                Text(tag.rawValue)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .quaternaryLabelColor).opacity(0.16), in: Capsule())
            }
        }
    }

    private func expandedTitle(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

struct ManagementCoverButton: View {
    let book: LibraryBook
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    let onSelect: ((LibraryBook) -> Void)?

    var body: some View {
        BookCoverThumbnail(book: book, width: width, height: height, cornerRadius: cornerRadius)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
            .onTapGesture {
                onSelect?(book)
            }
            .accessibilityAddTraits(onSelect == nil ? [] : .isButton)
            .accessibilityAction {
                onSelect?(book)
            }
    }
}

struct CandidateTagPreview: View {
    let tags: [TagDisplaySummary]

    private var uniqueTags: [TagDisplaySummary] {
        var seen = Set<String>()
        return tags.filter { tag in
            seen.insert(tag.displayText.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)).inserted
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(uniqueTags) { tag in
                Text(tag.displayText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .quaternaryLabelColor).opacity(0.16), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, proposalWidth: proposal.width)
        return CGSize(
            width: proposal.width ?? rows.map(\.width).max() ?? 0,
            height: rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(for: subviews, proposalWidth: bounds.width)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func rows(for subviews: Subviews, proposalWidth: CGFloat?) -> [FlowRow] {
        let maxWidth = proposalWidth ?? .infinity
        var rows: [FlowRow] = []
        var current = FlowRow()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let proposedWidth = current.width == 0 ? size.width : current.width + spacing + size.width
            if proposedWidth > maxWidth, !current.items.isEmpty {
                rows.append(current)
                current = FlowRow()
            }
            current.append(FlowItem(index: index, size: size), spacing: spacing)
        }

        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }

    struct FlowItem {
        let index: Int
        let size: CGSize
    }

    struct FlowRow {
        var items: [FlowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0

        mutating func append(_ item: FlowItem, spacing: CGFloat) {
            if items.isEmpty {
                width = item.size.width
            } else {
                width += spacing + item.size.width
            }
            height = max(height, item.size.height)
            items.append(item)
        }
    }
}

extension View {
    func managementListRow(padding: CGFloat = 0, isSelected: Bool = false, accentColor: Color = .accentColor) -> some View {
        self
            .padding(padding)
            .background(
                isSelected ? accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.3), lineWidth: 0.5)
            }
    }
}
