// 本文件提供详情路由冻结占位层，避免隐藏的重视图在导航动画后继续参与布局和绘制。

import Foundation
import SwiftUI

struct FrozenCollectionRouteView: View {
    let collection: BookCollection?
    let bookCount: Int
    let localizer: AppLocalizer

    var body: some View {
        FrozenRoutePlaceholder(
            systemImage: "rectangle.stack.fill",
            title: collection?.name ?? localizer.string(.selectCollection),
            metrics: [localizer.collectionBookCount(bookCount)]
        )
    }
}

struct FrozenBookRouteView: View {
    let book: LibraryBook?
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer

    var body: some View {
        FrozenRoutePlaceholder(
            systemImage: "book.closed",
            title: book.map { BookTitleFormatter.displayTitle(for: $0, mode: titleDisplayMode) }
                ?? localizer.string(.details),
            metrics: bookMetrics
        )
    }

    private var bookMetrics: [String] {
        guard let book else {
            return []
        }
        if let pages = book.pages ?? book.fileCount {
            return ["\(localizer.string(.pages)): \(pages)"]
        }
        return []
    }
}

struct WorkDetailTransitionShell: View {
    let detail: WorkDetail?
    let browsing: WorkTopicBrowsingState
    let fallbackTitle: String
    let localizer: AppLocalizer

    var body: some View {
        WorkTopicLayout(browsing: browsing, isPlaceholder: true) { presentation, _ in
            WorkTopicHeroControls(presentation: presentation) {
                TopicHeroTitle(title: detail?.work.displayText ?? fallbackTitle, presentation: presentation)
                WorkTopicHeroCounts(characterCount: detail?.characterCount ?? 0,
                                    bookCount: detail?.totalBookCount ?? 0, localizer: localizer)
                Text(detail?.work.translationIntro ?? localizer.string(.workDetailNoIntro))
                    .font(.title3.weight(.medium)).lineSpacing(3).lineLimit(4)
                    .opacity(presentation.introductionOpacity)
                Capsule().fill(.secondary.opacity(0.14))
            }
        } selector: {
            HStack(spacing: 10) {
                selectorSlots
                if detail?.unclassifiedBooks.isEmpty == false {
                    actionSlot
                }
                actionSlot
            }
            .modifier(TopicSelectorTrailingInset())
            .frame(height: WorkTopicSelector.height)
        } content: {
            if let detail {
                switch browsing.resolvedSelection(in: detail) {
                case let .character(id):
                    if let section = detail.section(for: id) {
                        WorkCharacterShelfPlaceholder(slots: section.slots, position: browsing.shelf(for: id))
                    }
                case .unclassified:
                    LazyVStack(alignment: .leading, spacing: 8) {
                        Text(localizer.string(.workTopicUnclassified)).font(.title2.bold())
                        ForEach(detail.unclassifiedBooks) { _ in
                            RoundedRectangle(cornerRadius: 8).fill(.secondary.opacity(0.12)).frame(height: 56)
                            Divider()
                        }
                    }
                    .padding(20)
                    .modifier(WorkTopicReadableContent())
                case nil:
                    Color.clear.frame(height: 260).modifier(WorkTopicReadableContent())
                }
            } else {
                WorkCharacterShelfPlaceholder(slots: nil, position: nil)
            }
        }
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var actionSlot: some View {
        RoundedRectangle(cornerRadius: 15).fill(.secondary.opacity(0.12))
            .frame(width: WorkTopicSelector.cardSize.width, height: WorkTopicSelector.cardSize.height)
    }

    private var selectorSlots: some View {
        let characters = detail?.characters
        let count = characters?.count ?? 4
        let selection = browsing.selection
        let offset = browsing.selector.offset
        return Canvas { context, viewport in
            let card = WorkTopicSelector.cardSize
            let step = card.width + 10
            let occupied = max(0, CGFloat(count) * step - 10)
            let scroll = min(offset, max(0, occupied + 24 - viewport.width))
            let leading = max(12, (viewport.width - occupied) / 2) - scroll
            let first = max(0, Int(floor(-leading / step)))
            let end = min(count, Int(ceil((viewport.width - leading) / step)))
            guard first < end else { return }
            for index in first..<end {
                if let characters, selection == .character(characters[index].id) { continue }
                let origin = CGPoint(x: leading + CGFloat(index) * step, y: (viewport.height - card.height) / 2)
                let path = Path(roundedRect: CGRect(origin: origin, size: card), cornerRadius: 15)
                context.fill(path, with: .style(.secondary.opacity(0.12)))
            }
        }
    }
}

struct BookDetailTransitionShell: View {
    let book: LibraryBook?
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle()
                .fill(Color(nsColor: .windowBackgroundColor))
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroShell

                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(0..<3, id: \.self) { index in
                            BookDetailTransitionSectionSkeleton(columnCount: index == 0 ? 4 : 6)
                        }
                    }
                    .padding(.horizontal, 34)
                }
                .padding(.bottom, 34)
                .frame(maxWidth: BookDetailHeroMotionMetrics.maxContentWidth, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .redacted(reason: .placeholder)
    }

    private var heroShell: some View {
        HStack(alignment: .bottom, spacing: 26) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.secondary.opacity(0.16))
                .frame(width: 230, height: 322)

            VStack(alignment: .leading, spacing: 18) {
                Text(title)
                    .font(.system(size: 42, weight: .bold))
                    .lineLimit(3)

                HStack(spacing: 10) {
                    ForEach(metrics, id: \.self) { metric in
                        Text(metric)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.regularMaterial, in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.secondary.opacity(0.16))
                        .frame(maxWidth: 560, minHeight: 22, maxHeight: 22)
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.secondary.opacity(0.13))
                        .frame(maxWidth: 460, minHeight: 22, maxHeight: 22)
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.secondary.opacity(0.11))
                        .frame(maxWidth: 360, minHeight: 22, maxHeight: 22)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
        }
        .padding(.horizontal, 46)
        .padding(.top, 48)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity, minHeight: 440, alignment: .bottomLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1)
        }
        .padding(.horizontal, 34)
        .padding(.top, 34)
    }

    private var title: String {
        book.map { BookTitleFormatter.displayTitle(for: $0, mode: titleDisplayMode) }
            ?? localizer.string(.details)
    }

    private var metrics: [String] {
        guard let book else {
            return [
                "\(localizer.string(.pages)): 120",
                localizer.string(.unrate)
            ]
        }

        var values: [String] = []
        if let category = book.category, !category.isEmpty {
            values.append(category)
        }
        if let pages = book.pages ?? book.fileCount {
            values.append("\(localizer.string(.pages)): \(pages)")
        }
        if let rating = book.rating {
            values.append(String(format: "%.2f", rating))
        }
        return values.isEmpty ? [localizer.string(.details)] : values
    }
}

private struct BookDetailTransitionSectionSkeleton: View {
    let columnCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 8)
                .fill(.secondary.opacity(0.18))
                .frame(width: 220, height: 26)

            HStack(spacing: 12) {
                ForEach(0..<columnCount, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(.secondary.opacity(0.14))
                            .frame(height: index == 0 ? 62 : 44)
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.secondary.opacity(0.12))
                            .frame(height: 16)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        }
    }
}

private struct FrozenRoutePlaceholder: View {
    let systemImage: String
    let title: String
    let metrics: [String]

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .windowBackgroundColor))
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(title)
                    .font(.system(size: 42, weight: .bold))
                    .lineLimit(2)

                if !metrics.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(metrics, id: \.self) { metric in
                            Text(metric)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.regularMaterial, in: Capsule())
                        }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(48)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(.background)
    }
}
