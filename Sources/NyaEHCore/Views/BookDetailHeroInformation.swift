import SwiftUI

/// An unmarked flag doesn't establish the opposite. In particular a scanned
/// book may have no gallery data at all.
struct BookDetailHeroAttribute: Identifiable {
    let id: L10nKey
    let symbol: String
    let active: Bool
    let description: String

    static func attributes(for book: LibraryBook, metadata: BookCardMetadata,
                           localizer: AppLocalizer) -> [Self] {
        func flag(_ key: L10nKey, _ symbol: String, _ active: Bool) -> Self {
            let name = localizer.string(key)
            let label = active ? name : name + " · " + localizer.string(.detailUnmarkedAttribute)
            return Self(id: key, symbol: symbol, active: active, description: label)
        }
        let censorship = metadata.censorship
        let obscured = censorship != nil && censorship != "uncensored"
        return [
            flag(.statusTranslatedShort, "character.bubble", book.isTranslated),
            flag(.fullColor, "paintpalette", metadata.isFullColor),
            Self(id: .statusCensorshipShort, symbol: obscured ? "eye.slash" : "eye",
                 active: censorship != nil,
                 description: localizer.string(.statusCensorshipShort) + " · "
                    + localizer.versionCensorshipDescription(censorship ?? "unknown")),
            flag(.statusAdsShort, "megaphone", book.hasExtraneousAds)
        ]
    }
}

struct BookDetailHeroInformation<Actions: View>: View {
    let book: LibraryBook
    let metadata: BookCardMetadata
    let localizer: AppLocalizer
    let themeColor: Color
    let stacked: Bool
    @ViewBuilder let actions: (_ compact: Bool) -> Actions
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 2) {
                badges
                HStack(spacing: 6) {
                    attributes
                    Spacer(minLength: 0)
                    actions(true)
                }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                row(compact: false)
                row(compact: true)
            }
        }
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: 10) {
            badges
            attributes
            Spacer(minLength: 0)
            actions(compact)
        }
    }

    private var badges: some View {
        let language = metadata.language.map { BookCardLanguageLabel($0, interfaceLanguage: localizer.language) }
        let name = language?.fullName ?? localizer.string(.unknown)
        return HStack(spacing: 7) {
            if let category = book.category, !category.isEmpty {
                Text(category)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(themeColor.opacity(0.17), in: .rect(cornerRadius: 7))
                    .help(category)
            }
            ViewThatFits(in: .horizontal) {
                Text(name).fixedSize()
                Text(language?.abbreviation ?? name)
            }
            .padding(.horizontal, 8).frame(height: 24)
            .background(.secondary.opacity(0.1), in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.secondary.opacity(0.24)) }
            .help(name).accessibilityLabel(name)
            if let rating = metadata.rating {
                BookCardRating(rating: rating, localizer: localizer, size: .showcase)
                    .fixedSize()
            } else {
                Label(localizer.string(.unrate), systemImage: "star").foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .font(.callout.weight(.semibold))
    }

    private var attributes: some View {
        HStack(spacing: 3) {
            ForEach(BookDetailHeroAttribute.attributes(for: book, metadata: metadata, localizer: localizer)) { item in
                Image(systemName: item.symbol)
                    .symbolVariant(item.active ? .fill : .none)
                    .font(.system(size: 14, weight: item.active ? .semibold : .regular))
                    .foregroundStyle(item.active ? Color.primary : Color.secondary.opacity(contrast == .increased ? 1 : 0.56))
                    .frame(width: 24, height: 22)
                    .background(themeColor.opacity(item.active ? 0.22 : 0), in: .rect(cornerRadius: 6))
                    .help(item.description)
                    .accessibilityLabel(item.description)
            }
        }
        .padding(2)
        .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        .fixedSize()
    }
}

struct BookDetailHeroProgress: View {
    let reading: BookDetailReadingStatus
    let localizer: AppLocalizer
    let color: Color
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        if let labels = reading.progressLabels(localizer) {
            HStack(spacing: 6) {
                Text(labels.position)
                if let percentage = labels.percentage {
                    Spacer(minLength: 0)
                    Text(percentage)
                }
            }
            .font(.callout.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .padding(.horizontal, labels.percentage == nil ? 0 : 10)
            .frame(maxWidth: 240, minHeight: BookCardBadgeSize.showcase.height, alignment: .leading)
            .background {
                if case let .reading(current, total?) = reading.phase {
                    let opacity = contrast == .increased ? 0.23 : 0.40
                    CardPageProgress(current: current, total: total, showsNumber: false, size: .showcase,
                                     fillOpacity: opacity + (hovering ? 0.12 : 0))
                        .environment(\.nyaehAccentColor, color)
                        .clipShape(Capsule())
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("detail.hero.progress")
        }
    }
}

extension BookDetailReadingStatus {
    func progressLabels(_ localizer: AppLocalizer) -> (position: String, percentage: String?)? {
        guard case let .reading(page, total) = phase else { return nil }
        guard let total, let progress else { return (description(localizer), nil) }
        return (localizer.pageIndicator(current: page, total: total),
                progress.formatted(.percent.precision(.fractionLength(0))))
    }
}

struct BookDetailReadCount: View {
    let count: Int
    let lastReadAt: Int64?
    let color: Color
    let localizer: AppLocalizer
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func hint(count: Int, lastReadAt: Int64?, localizer: AppLocalizer) -> String {
        let times = String(format: localizer.string(.cardTimesRead), count.formatted())
        guard let lastReadAt else { return times }
        let date = Date(timeIntervalSince1970: TimeInterval(lastReadAt) / 1000)
        let locale = localizer.language.localizationIdentifier.map(Locale.init(identifier:)) ?? .current
        let relative = date.formatted(.relative(presentation: .numeric).locale(locale))
        return times + " · " + String(format: localizer.string(.detailLastRead), relative)
    }

    var body: some View {
        let hint = Self.hint(count: count, lastReadAt: lastReadAt, localizer: localizer)
        Text(count.formatted(.number.grouping(.never)))
            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.55)
            .padding(3)
            .frame(width: 30, height: 30)
            .background(color.opacity(hovering ? 0.20 : 0.07), in: Circle())
            .overlay { Circle().strokeBorder(color.opacity(hovering ? 1 : 0.8), lineWidth: hovering ? 2.5 : 1.75) }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .help(hint)
            .accessibilityLabel(hint)
            .accessibilityIdentifier("detail.hero.readCount")
    }
}
