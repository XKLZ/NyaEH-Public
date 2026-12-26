import SwiftUI

struct BookDetailHeroInformation: View {
    let book: LibraryBook
    let localizer: AppLocalizer
    let themeColor: Color
    private var metadata: BookCardMetadata { BookCardMetadata(book: book) }

    var body: some View {
        FlowLayout(spacing: 12, lineSpacing: 8) {
            category
            facts
            attributes
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.body.weight(.medium))
    }

    @ViewBuilder private var category: some View {
        if let category = book.category, !category.isEmpty {
            Text(category)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 10).frame(minHeight: 26)
                .background(themeColor.opacity(0.16), in: .rect(cornerRadius: 8))
        }
    }

    @ViewBuilder private var facts: some View {
        let language = metadata.language.map { BookCardLanguageLabel($0, interfaceLanguage: localizer.language).fullName }
        fact(language ?? localizer.string(.unknown), symbol: "globe")
        if let local = book.fileCount, local > 0, let gallery = book.pages, gallery > 0, local != gallery {
            fact(localizer.string(.managementLocalPages) + " \(local)", symbol: "doc")
            fact(localizer.string(.managementGalleryPages) + " \(gallery)", symbol: "safari")
        } else if let pages = metadata.pages {
            fact(localizer.bookPageCount(pages), symbol: "doc.text")
        }
    }

    private func fact(_ text: String, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text)
        }
        .frame(minHeight: 26)
        .fixedSize()
    }

    @ViewBuilder private var attributes: some View {
        if book.isTranslated { badge(localizer.string(.statusTranslatedShort)) }
        if book.isFullColor { badge(localizer.string(.fullColor)) }
        if let censorship = metadata.censorship {
            badge(localizer.versionCensorshipDescription(censorship))
        }
        if book.hasExtraneousAds { badge(localizer.string(.statusAdsShort)) }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 8).frame(minHeight: 26)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 7))
            .fixedSize()
    }
}

struct BookDetailHeroRating: View {
    let rating: Double?
    let localizer: AppLocalizer

    var body: some View {
        HStack(spacing: 4) {
            if let value = rating {
                HStack(spacing: 2) {
                    ForEach(0..<5, id: \.self) { index in
                        let fraction = min(1, max(0, value - Double(index)))
                        Image(systemName: "star.fill").foregroundStyle(.quaternary)
                            .overlay(alignment: .leading) {
                                Image(systemName: "star.fill").foregroundStyle(.orange)
                                    .mask(alignment: .leading) {
                                        GeometryReader { proxy in
                                            Rectangle().frame(width: proxy.size.width * fraction)
                                        }
                                    }
                            }
                    }
                }
                .accessibilityHidden(true)
                Text(value.formatted(.number.precision(.fractionLength(2)))).monospacedDigit()
            } else {
                Label(localizer.string(.unrate), systemImage: "star").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 17, weight: .semibold))
        .fixedSize()
    }
}

struct BookDetailHeroProgress: View {
    let reading: BookDetailReadingStatus
    let localizer: AppLocalizer
    let color: Color
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let labels = reading.progressLabels(localizer)
        HStack(spacing: 8) {
            Text(labels.position)
            Spacer(minLength: 0)
            if let state = labels.state { Text(state) }
        }
        .font(.callout.weight(.semibold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.78)
        .padding(.horizontal, 11)
        .frame(maxWidth: 240, minHeight: BookCardBadgeSize.showcase.height)
        .background {
            let opacity = contrast == .increased ? 0.24 : 0.4
            switch reading.phase {
            case .reading(let current, let total?):
                CardPageProgress(current: current, total: total, showsNumber: false, size: .showcase, fillOpacity: opacity)
                    .environment(\.nyaehAccentColor, color)
                    .accessibilityHidden(true)
            case .completed:
                Capsule().fill(color.opacity(opacity))
            default:
                Capsule().fill(.secondary.opacity(0.12))
            }
        }
        .clipShape(Capsule())
        .accessibilityElement(children: .combine)
    }
}

extension BookDetailReadingStatus {
    func progressLabels(_ localizer: AppLocalizer) -> (position: String, state: String?) {
        switch phase {
        case .reading(let page, let total?):
            return (localizer.pageIndicator(current: page, total: total),
                    (Double(page) / Double(total)).formatted(.percent.precision(.fractionLength(0))))
        case .completed:
            // A manually completed edition can have a bookmark before the last page.
            guard let state, state.totalPages > 0, state.currentPageIndex > 0 else {
                return (localizer.string(.readerCompleted), nil)
            }
            return (localizer.pageIndicator(current: min(state.currentPageIndex + 1, state.totalPages),
                                             total: state.totalPages), localizer.string(.readerCompleted))
        default:
            return (description(localizer), nil)
        }
    }
}
