import SwiftUI

/// Share the card/search definition of an unread first page. An explicit
/// completion takes priority, even without a recorded page count.
struct BookDetailReadingStatus {
    let state: BookReadingState?
    let phase: BookCardReadingStatus
    let fileIssue: BookStatus?

    init(book: LibraryBook, state: BookReadingState?) {
        self.state = state
        phase = BookCardReadingStatus(state: state, openCount: book.readCount)
        fileIssue = !book.exist || book.status == .missing ? .missing : book.status == .broken ? .broken : nil
    }

    var primaryTitle: L10nKey {
        if fileIssue != nil { return .detailShowFileInfo }
        switch phase {
        case .completed: return .detailReadAgain
        case .reading: return .readerContinue
        case .unread: return .readerStart
        }
    }

    var progress: Double? {
        switch phase {
        case .completed: 1
        case .reading(let current, let total): total.map { Double(current) / Double($0) }
        case .unread: nil
        }
    }

    func description(_ localizer: AppLocalizer, compact: Bool = false) -> String {
        switch phase {
        case .unread: return localizer.string(.cardUnread)
        case .completed: return localizer.string(.readerCompleted)
        case let .reading(current, total):
            guard let total, let progress else {
                return String(format: localizer.string(.detailReadTo), current)
            }
            if compact { return "\(current) / \(total)" }
            return localizer.pageIndicator(current: current, total: total) + " · " + progress.formatted(.percent.precision(.fractionLength(0)))
        }
    }
}

struct BookDetailHeroActions {
    let localizer: AppLocalizer
    let editions: BookDetailEditions?
    let series: BookDetailSeriesNavigation?
    let isLaunchingReader: Bool
    let onCycleTitle: () -> Void
    let onOpenReader: (Int?) -> Void
    let onMarkCompleted: () -> Void
    let onRequestUnread: () -> Void
    let onToggleFavorite: () -> Void
    let onMenu: (BookDetailAction) -> Void
    let onShowFileInfo: () -> Void
    let onReadNext: (() -> Void)?
}

struct BookDetailHero: View {
    let book: LibraryBook
    let title: String
    let titleMode: BookTitleDisplayMode
    let themeColor: Color
    let layout: BookDetailHeroMotionMetrics.Layout
    let reading: BookDetailReadingStatus
    let actions: BookDetailHeroActions
    let onMeasure: (CGFloat) -> Void
    @Environment(\.self) private var environment
    private var localizer: AppLocalizer { actions.localizer }
    private var expandedFontSize: CGFloat { layout.expandedTitleWidth < 400 ? 23 : 30 }

    private var subtitle: String? {
        guard let japanese = book.titleJpn?.trimmingCharacters(in: .whitespacesAndNewlines),
              !japanese.isEmpty, japanese != book.title else { return nil }
        let alternate = titleMode == .japaneseTitle || titleMode == .compactJapaneseTitle ? book.title : japanese
        return alternate.isEmpty || alternate == title ? nil : alternate
    }

    var body: some View {
        let frame = layout.titleFrame
        ZStack(alignment: .topLeading) {
            BookDetailHeroCover(book: book, editions: actions.editions, layout: layout, localizer: localizer)

            // Keep the measurement origin independent of the last measured height.
            // Centering here can move both edges by half a pixel on each layout pass.
            expanded
                .frame(width: layout.expandedTitleWidth, alignment: .leading)
                .frame(minHeight: layout.coverColumnHeight, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { [minimum = layout.coverColumnHeight] proxy in
                    BookDetailHeroMotionMetrics.titleHeightOverride(proxy.size.height, minimum: minimum)
                } action: { onMeasure($0) }
                .scaleEffect(layout.expandedScale, anchor: .topLeading)
                .opacity(layout.expandedControlsOpacity)
                .offset(x: frame.minX, y: frame.minY)
                .allowsHitTesting(!layout.isCompact)
                .accessibilityHidden(layout.isCompact)

            if layout.compactControlsOpacity > 0 {
                HStack(spacing: 10) {
                    readButton(compact: true)
                    favoriteButton(compact: true)
                }
                .frame(width: frame.width, height: frame.height, alignment: .trailing)
                .opacity(layout.compactControlsOpacity)
                .position(x: frame.midX, y: frame.midY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlayPreferenceValue(TitleBounds.self) { bounds in
            GeometryReader { proxy in
                if let bounds { movingTitle(from: proxy[bounds]) }
            }
        }
    }

    private struct TitleBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = nextValue() ?? value
        }
    }

    private var expanded: some View {
        VStack(alignment: .leading, spacing: 0) {
            BookDetailHeroInformation(book: book, localizer: localizer, themeColor: themeColor)
            Spacer(minLength: 20)
            // Reserve the full title's space even when the visible title is down to one line.
            Text(title)
                .font(.system(size: expandedFontSize, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 38)
                .frame(minHeight: 30)
                .hidden()
                .anchorPreference(key: TitleBounds.self, value: .bounds) { $0 }
            FlowLayout(spacing: 20, lineSpacing: 5) {
                BookDetailHeroRating(rating: BookCardMetadata(book: book).rating, localizer: localizer)
                    .frame(minHeight: 30)
                shortcuts
            }
            .padding(.top, 10)
            Spacer(minLength: 22)
            VStack(alignment: .leading, spacing: 8) {
                history
                BookDetailHeroProgress(reading: reading, localizer: localizer, color: themeColor)
                if let issue = reading.fileIssue {
                    Label(localizer.string(.detailFileUnavailable) + " · " + localizer.string(issue.titleKey),
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { readButton(compact: false); nextButton }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { readButton(compact: false); nextButton }
                }
                .controlSize(.large)
                .padding(.top, 7)
            }
            if let series = actions.series, layout.seriesWidth == nil {
                Spacer(minLength: 16)
                BookDetailSeriesBar(series: series, compact: layout.isCompact)
            }
        }
    }

    private var shortcuts: some View {
        HStack(spacing: 8) {
            favoriteButton(compact: false)
            shortcut(.revealFile, .managementShowInFinder, "folder", id: "finder")
            if BookCardMetadata(book: book).url != nil {
                shortcut(.openGallery, .detailOpenGallery, "safari", id: "gallery")
                shortcut(.copyURL, .copyLink, "link", id: "copyLink")
            }
        }
        .fixedSize()
    }

    /// Only one title can be visible or receive clicks, including when the scroll
    /// gesture stops half way. The reserved text supplies the real wrapped position.
    private func movingTitle(from bounds: CGRect) -> some View {
        let frame = layout.titleFrame
        // Keep the title exactly inside its measured slot while the surrounding
        // rows are visible. Reflow into the compact column only once they fade out.
        let travel = layout.compactControlsOpacity
        let scale = layout.expandedScale + (1 - layout.expandedScale) * travel
        let fontSize = expandedFontSize + (17 - expandedFontSize) * travel
        let width = layout.expandedTitleWidth + (frame.width - 90 - layout.expandedTitleWidth) * travel
        let y = bounds.minY + (frame.midY - 20 - bounds.minY) * travel
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                titleButton(size: fontSize, compact: layout.isCompact)
                if !layout.isCompact {
                    shortcut(.copyTitle, .copyTitle, "doc.on.doc", id: "copyTitle")
                        .opacity(layout.expandedControlsOpacity)
                }
            }
            if layout.compactControlsOpacity > 0 {
                Text(reading.description(localizer, compact: true))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    .opacity(layout.compactControlsOpacity)
            }
        }
        .frame(width: max(0, width), alignment: .leading)
        .scaleEffect(scale, anchor: .topLeading)
        .offset(x: frame.minX, y: y)
    }

    private func titleButton(size: CGFloat, compact: Bool) -> some View {
        let hint = localizer.string(BookDetailTitleModeHint.titleKey(for: titleMode))
        return Button(action: actions.onCycleTitle) {
            Text(title)
                .font(.system(size: size, weight: .semibold))
                .multilineTextAlignment(.leading)
                .lineLimit(compact ? 1 : nil)
                .fixedSize(horizontal: false, vertical: !compact)
        }
        .buttonStyle(.plain)
        .help((compact ? title : subtitle ?? title) + "\n" + hint)
        .accessibilityHint(hint)
        .accessibilityIdentifier(compact ? "detail.compact.title" : "detail.hero.title")
        .contextMenu {
            Button(localizer.string(.copyTitle), systemImage: "doc.on.doc") { actions.onMenu(.copyTitle) }
        }
    }

    private func shortcut(_ action: BookDetailAction, _ key: L10nKey, _ symbol: String, id: String) -> some View {
        Button { actions.onMenu(action) } label: {
            Label(localizer.string(key), systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: action == .copyTitle ? 14 : 17, weight: .medium))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(localizer.string(key))
        .accessibilityIdentifier("detail.hero." + id)
    }

    private var history: some View {
        FlowLayout(spacing: 17, lineSpacing: 5) {
            Text(String(format: localizer.string(.cardTimesRead), book.readCount.formatted()))
                .fontWeight(.medium)
            if let instant = book.lastReadAt {
                let date = Date(timeIntervalSince1970: TimeInterval(instant) / 1000)
                Text(String(format: localizer.string(.detailLastRead), date.formatted(.relative(presentation: .numeric))))
                    .foregroundStyle(.secondary)
                    .help(date.formatted(date: .complete, time: .standard))
            }
        }
        .font(.body)
    }

    private func readButton(compact: Bool) -> some View {
        let label = localizer.string(reading.primaryTitle)
        let symbol = reading.fileIssue == nil ? "play.fill" : "info.circle"
        let resolved = themeColor.resolve(in: environment)
        let ink: Color = BookCardMetrics.prefersDarkInk(linearRed: resolved.linearRed, green: resolved.linearGreen,
                                                       blue: resolved.linearBlue) ? .black : .white
        return HStack(spacing: 0) {
            Button {
                if reading.fileIssue != nil { actions.onShowFileInfo() }
                else { actions.onOpenReader(nil) }
            } label: {
                HStack(spacing: 7) {
                    if actions.isLaunchingReader {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: symbol)
                    }
                    if !compact { Text(label).lineLimit(1) }
                }
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, compact ? 0 : 16)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .help(label)
            .accessibilityIdentifier(compact ? "detail.compact.read" : "detail.hero.read")
            if !compact {
                Rectangle().fill(ink.opacity(0.35)).frame(width: 1, height: 16)
                Menu { readingOptions } label: {
                    Image(systemName: "chevron.down").font(.body.bold()).frame(width: 30, height: 32)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 34, height: 36)
                .tint(ink)
                .accessibilityLabel(localizer.string(.managementMoreActions))
                .accessibilityIdentifier("detail.hero.read.options")
            }
        }
        .foregroundStyle(ink)
        .background(themeColor, in: Capsule())
        .disabled(actions.isLaunchingReader)
    }

    @ViewBuilder private var readingOptions: some View {
        Button(localizer.string(.detailResume), systemImage: "bookmark") {
            actions.onOpenReader(reading.state?.currentPageIndex)
        }
        .disabled(reading.fileIssue != nil || (reading.state?.currentPageIndex ?? 0) <= 0)
        Button(localizer.string(.detailFromStart), systemImage: "backward.end") {
            actions.onOpenReader(0)
        }
        .disabled(reading.fileIssue != nil)
        Divider()
        Button(localizer.string(.cardMarkRead), systemImage: "checkmark.circle", action: actions.onMarkCompleted)
            .disabled(reading.state?.isCompleted == true)
        Button(localizer.string(.cardMarkUnread), systemImage: "arrow.counterclockwise", action: actions.onRequestUnread)
            .disabled(reading.state == nil)
    }

    @ViewBuilder private var nextButton: some View {
        if reading.state?.isCompleted == true, let next = actions.onReadNext {
            Button(localizer.string(.detailReadNext), systemImage: "forward.end.fill", action: next)
                .accessibilityIdentifier("detail.hero.next")
        }
    }

    private func favoriteButton(compact: Bool) -> some View {
        Button(action: actions.onToggleFavorite) {
            Label(localizer.string(.toggleFavorite), systemImage: book.mark ? "heart.fill" : "heart")
                .foregroundStyle(book.mark ? Color.red : Color.primary)
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(compact ? "detail.compact.favorite" : "detail.hero.favorite")
        .accessibilityValue(localizer.string(book.mark ? .markedStatus : .marked))
        .help(localizer.string(.toggleFavorite))
    }
}

enum BookDetailHeroMotionMetrics {
    static let maxContentWidth: CGFloat = 1240
    static let detailHorizontalPadding: CGFloat = 28
    static let detailTopPadding: CGFloat = 24
    static let collapsedCardHeight: CGFloat = 96
    static let heroInnerPadding: CGFloat = 24
    static let coverAspectRatio: CGFloat = 280 / 395
    static let expandedCoverSize = coverSize(width: 280)
    static let collapsedCoverSize = coverSize(width: 54)
    static let defaultExpandedTitleColumnHeight: CGFloat = 300

    static let pickerSpace: CGFloat = 48
    static let seriesGap: CGFloat = 20
    static let minimumInformationWidth: CGFloat = 332

    struct Layout {
        let cardFrame: CGRect
        let coverFrame: CGRect
        let titleFrame: CGRect
        let seriesWidth: CGFloat?
        let expandedTitleWidth: CGFloat
        let expandedTitleHeight: CGFloat
        let expandedCoverSize: CGSize
        let coverColumnHeight: CGFloat
        let secondaryOpacity: CGFloat
        let compactOpacity: CGFloat
        let cornerRadius: CGFloat
        var isCompact: Bool { compactOpacity >= secondaryOpacity }
        var expandedScale: CGFloat { min(1, titleFrame.height / expandedTitleHeight) }
        var expandedControlsOpacity: CGFloat { max(0, secondaryOpacity * 2 - 1) }
        var compactControlsOpacity: CGFloat { max(0, compactOpacity * 2 - 1) }
    }

    static var expandedCardHeight: CGFloat {
        expandedCardHeight(titleColumnHeight: defaultExpandedTitleColumnHeight)
    }

    static func coverSize(width: CGFloat) -> CGSize {
        CGSize(width: width, height: width / coverAspectRatio)
    }

    private static func coverWidth(forCardWidth width: CGFloat) -> CGFloat {
        min(expandedCoverSize.width, max(width * 0.29, collapsedCoverSize.width))
    }

    // Use the same rounded minimum for the measuring view and the scroll reservation.
    // Keep the cover itself at its original aspect ratio.
    private static func coverColumnHeight(_ cover: CGSize, hasEditions: Bool) -> CGFloat {
        ceil(cover.height + (hasEditions ? pickerSpace : 0))
    }

    static func titleHeightOverride(_ measured: CGFloat, minimum: CGFloat) -> CGFloat {
        guard measured.isFinite, measured > minimum else { return 0 }
        return ceil(measured)
    }

    static func expandedCardHeight(titleColumnHeight: CGFloat, containerWidth: CGFloat = maxContentWidth,
                                   hasEditions: Bool = false) -> CGFloat {
        let width = contentWidth(containerWidth: containerWidth) - detailHorizontalPadding * 2
        let cover = coverSize(width: coverWidth(forCardWidth: width))
        return 2 * heroInnerPadding + max(coverColumnHeight(cover, hasEditions: hasEditions),
                                          titleColumnHeight.isFinite ? titleColumnHeight : 0)
    }

    static func contentWidth(containerWidth: CGFloat) -> CGFloat {
        min(max(containerWidth, 0), maxContentWidth)
    }

    static func contentLeft(containerWidth: CGFloat) -> CGFloat {
        max((containerWidth - contentWidth(containerWidth: containerWidth)) / 2, 0)
    }

    static func contentRight(containerWidth: CGFloat) -> CGFloat {
        contentLeft(containerWidth: containerWidth) + contentWidth(containerWidth: containerWidth)
    }

    static func layout(containerWidth: CGFloat, progress: CGFloat,
                       expandedTitleColumnHeight: CGFloat = defaultExpandedTitleColumnHeight,
                       hasEditions: Bool = false, hasSeries: Bool = false) -> Layout {
        let p = min(max(progress, 0), 1)
        let eased = p * p * (3 - 2 * p)
        func interpolate(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
            from + (to - from) * eased
        }
        let width = max(contentWidth(containerWidth: containerWidth) - detailHorizontalPadding * 2, 0)
        let expandedHeight = expandedCardHeight(titleColumnHeight: expandedTitleColumnHeight,
                                                containerWidth: containerWidth, hasEditions: hasEditions)
        let card = CGRect(
            x: contentLeft(containerWidth: containerWidth) + detailHorizontalPadding, y: interpolate(detailTopPadding, 10),
            width: width, height: interpolate(expandedHeight, collapsedCardHeight)
        )
        let inset = interpolate(heroInnerPadding, 16)
        let gap = interpolate(width < 600 ? 16 : 28, 14)
        let expandedWidth = coverWidth(forCardWidth: width)
        // Select the layout at the expanded width. Neither the animated cover
        // nor a wrapped title or a longer series should change the breakpoint.
        let available = max(0, width - 2 * heroInnerPadding - expandedWidth - (width < 600 ? 16 : 28))
        let directory = min(268, max(220, floor(available * 0.32)))
        let seriesWidth = hasSeries && available >= minimumInformationWidth + seriesGap + directory ? directory : nil
        let reservationWidth = seriesWidth.map { $0 + seriesGap } ?? 0
        let expandedCover = coverSize(width: expandedWidth)
        let reservation = hasEditions ? pickerSpace : 0
        let size = coverSize(width: interpolate(expandedWidth, collapsedCoverSize.width))
        let cover = CGRect(origin: CGPoint(x: card.minX + inset, y: card.midY - (size.height + reservation * (1 - eased)) / 2), size: size)
        let columnX = cover.maxX + gap
        let column = CGRect(x: columnX, y: card.minY + inset,
                            width: max(card.maxX - inset - columnX - interpolate(reservationWidth, 0), 0),
                            height: max(card.height - 2 * inset, 0))
        let fade = min(1, max(0, (p - 0.22) / 0.34))
        let compact = fade * fade * (3 - 2 * fade)
        return Layout(cardFrame: card, coverFrame: cover, titleFrame: column, seriesWidth: seriesWidth,
                      expandedTitleWidth: available - reservationWidth,
                      expandedTitleHeight: max(1, expandedHeight - 2 * heroInnerPadding),
                      expandedCoverSize: expandedCover, coverColumnHeight: coverColumnHeight(expandedCover, hasEditions: hasEditions),
                      secondaryOpacity: 1 - compact, compactOpacity: compact,
                      cornerRadius: interpolate(22, 18))
    }
}
