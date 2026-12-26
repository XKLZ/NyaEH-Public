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
    let onToggleFavorite: () -> Bool?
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
    @Environment(\.self) private var environment
    private var localizer: AppLocalizer { actions.localizer }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var readHover = false

    private var subtitle: String? {
        guard let japanese = book.titleJpn?.trimmingCharacters(in: .whitespacesAndNewlines),
              !japanese.isEmpty, japanese != book.title else { return nil }
        let alternate = titleMode == .japaneseTitle || titleMode == .compactJapaneseTitle ? book.title : japanese
        return alternate.isEmpty || alternate == title ? nil : alternate
    }

    var body: some View {
        let frame = layout.titleFrame
        ZStack(alignment: .topLeading) {
            expanded
                .frame(width: layout.expandedTitleWidth, height: layout.expandedCoverSize.height, alignment: .leading)
                .scaleEffect(layout.expandedScale)
                .opacity(layout.expandedControlsOpacity)
                .position(x: frame.minX + layout.expandedTitleWidth * layout.expandedScale / 2, y: frame.midY)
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
            BookDetailHeroTitle(title: title, subtitle: subtitle, mode: titleMode, themeColor: themeColor,
                                layout: layout, actions: actions, reading: reading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var expanded: some View {
        let metadata = BookCardMetadata(book: book)
        return VStack(alignment: .leading, spacing: 0) {
            BookDetailHeroInformation(book: book, metadata: metadata, localizer: localizer,
                                      themeColor: themeColor, stacked: layout.stacksInformation) { compact in
                shortcuts(compact: compact, hasGallery: metadata.url != nil)
            }
            .frame(height: layout.headerHeight, alignment: .topLeading)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: layout.isShort ? 2 : 6) {
                HStack(spacing: 6) {
                    BookDetailHeroProgress(reading: reading, localizer: localizer, color: themeColor)
                    if let issue = reading.fileIssue {
                        let reason = localizer.string(.detailFileUnavailable) + " · " + localizer.string(issue.titleKey)
                        ViewThatFits(in: .horizontal) {
                            Label(reason, systemImage: "exclamationmark.triangle").fixedSize()
                            Image(systemName: "exclamationmark.triangle").accessibilityLabel(reason)
                        }
                        .foregroundStyle(.orange).help(reason)
                    }
                }
                HStack(spacing: 9) {
                    readButton(compact: false)
                        .layoutPriority(1)
                    if book.readCount > 0 {
                        BookDetailReadCount(count: book.readCount, lastReadAt: book.lastReadAt,
                                            color: themeColor, localizer: localizer)
                            .fixedSize()
                    }
                    nextButton
                }
                .controlSize(layout.isShort ? .regular : .large)
            }
            .frame(height: layout.footerHeight, alignment: .bottomLeading)
        }
    }

    private func shortcuts(compact: Bool, hasGallery: Bool) -> some View {
        HStack(spacing: compact ? 1 : 4) {
            shortcut(.copyTitle, .copyTitle, "doc.on.doc", id: "copyTitle")
            favoriteButton(compact: false)
            if compact {
                Menu {
                    Button(localizer.string(.managementShowInFinder), systemImage: "folder") { actions.onMenu(.revealFile) }
                    if hasGallery {
                        Button(localizer.string(.detailOpenGallery), systemImage: "safari") { actions.onMenu(.openGallery) }
                        Button(localizer.string(.copyLink), systemImage: "link") { actions.onMenu(.copyURL) }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 28, height: 26).modifier(HeroActionHover())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 30)
                .help(localizer.string(.managementMoreActions))
                .accessibilityLabel(localizer.string(.managementMoreActions))
                .accessibilityIdentifier("detail.hero.more")
            } else {
                shortcut(.revealFile, .managementShowInFinder, "folder", id: "finder")
                if hasGallery {
                    shortcut(.openGallery, .detailOpenGallery, "safari", id: "gallery")
                    shortcut(.copyURL, .copyLink, "link", id: "copyLink")
                }
            }
        }
        .fixedSize()
    }

    private func shortcut(_ action: BookDetailAction, _ key: L10nKey, _ symbol: String, id: String) -> some View {
        Button { actions.onMenu(action) } label: {
            Label(localizer.string(key), systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: action == .copyTitle ? 14 : 16, weight: .medium))
                .frame(width: 29, height: 26)
                .modifier(HeroActionHover())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(localizer.string(key))
        .accessibilityIdentifier("detail.hero." + id)
    }

    private func readButton(compact: Bool) -> some View {
        let label = localizer.string(reading.primaryTitle)
        let hovered = !compact && readHover && !actions.isLaunchingReader
        let tight = !compact && layout.isShort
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
                            .offset(x: hovered && !reduceMotion && reading.fileIssue == nil ? 2 : 0)
                    }
                    if !compact { Text(label).lineLimit(1).minimumScaleFactor(0.76) }
                }
                .font(.system(size: tight ? 13 : 15, weight: .semibold))
                .padding(.horizontal, compact ? 0 : (tight ? 9 : 16))
                .frame(minWidth: 36, minHeight: tight ? 32 : 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .help(label)
            .onHover { if !compact { readHover = $0 } }
            .accessibilityIdentifier(compact ? "detail.compact.read" : "detail.hero.read")
            if !compact {
                Rectangle().fill(ink.opacity(0.35)).frame(width: 1, height: 16)
                Menu { readingOptions } label: {
                    Image(systemName: "chevron.down").font(.body.bold()).frame(width: 30, height: 32)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: tight ? 29 : 34, height: tight ? 32 : 36)
                .tint(ink)
                .accessibilityLabel(localizer.string(.managementMoreActions))
                .accessibilityIdentifier("detail.hero.read.options")
            }
        }
        .foregroundStyle(ink)
        .background(themeColor, in: Capsule())
        .brightness(hovered ? 0.045 : 0)
        .offset(y: hovered && !reduceMotion ? -1 : 0)
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: hovered)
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
            let label = localizer.string(.detailReadNext)
            Button(action: next) {
                if layout.expandedTitleWidth < 330 {
                    Image(systemName: "forward.end.fill")
                } else {
                    Label(label, systemImage: "forward.end.fill")
                }
            }
            .controlSize(.regular)
            .fixedSize()
            .accessibilityIdentifier("detail.hero.next")
            .accessibilityLabel(label)
            .help(label)
            .disabled(actions.isLaunchingReader)
        }
    }

    private func favoriteButton(compact: Bool) -> some View {
        BookDetailFavoriteButton(marked: book.mark, compact: compact, localizer: localizer,
                                 toggle: actions.onToggleFavorite)
            .id(layout.isCompact)
            .zIndex(1)
    }
}

private struct HeroActionHover: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .offset(y: hovering && !reduceMotion ? -1.5 : 0)
            .background(.primary.opacity(hovering ? 0.09 : 0), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: hovering)
            .onHover { hovering = $0 }
    }
}

enum BookDetailHeroMotionMetrics {
    static let maxContentWidth: CGFloat = 1240
    static let detailHorizontalPadding: CGFloat = 28
    static let detailTopPadding: CGFloat = 24
    static let collapsedCardHeight: CGFloat = 96
    static let heroInnerPadding: CGFloat = 24
    static let coverAspectRatio: CGFloat = 280 / 395
    // Preserve the previous multi-edition card height at every width.
    private static let originalCoverWidth: CGFloat = 280
    static let controlBand: CGFloat = 60
    static let expandedCoverSize = coverSize(width: originalCoverWidth - coverReduction * coverAspectRatio)
    static let collapsedCoverSize = coverSize(width: 54)

    private static let originalPickerSpace: CGFloat = 48
    private static let coverReduction = 2 * (controlBand - heroInnerPadding) - originalPickerSpace

    struct Layout {
        let cardFrame: CGRect
        let coverFrame: CGRect
        let titleFrame: CGRect
        let coverColumnWidth: CGFloat
        let showsSeriesEntry: Bool
        let showsVersionPicker: Bool
        let expandedTitleWidth: CGFloat
        let expandedCoverSize: CGSize
        let coverColumnHeight: CGFloat
        let secondaryOpacity: CGFloat
        let compactOpacity: CGFloat
        let cornerRadius: CGFloat
        // Layout depends on the expanded cover box, never a decoded image,
        // bookmark, hover state or a measurement from the previous layout pass.
        var stacksInformation: Bool { expandedTitleWidth < 410 }
        var isShort: Bool { expandedCoverSize.height < 196 }
        var headerHeight: CGFloat { stacksInformation ? 52 : 26 }
        var footerHeight: CGFloat { isShort ? 58 : 66 }
        var titleSlotHeight: CGFloat {
            max(0, expandedCoverSize.height - headerHeight - footerHeight)
        }
        var titleCenterY: CGFloat { (coverColumnHeight + headerHeight - footerHeight) / 2 }
        var titleFontSize: CGFloat {
            min(expandedTitleWidth < 400 ? 23 : 30, max(14, (titleSlotHeight - 3) / 2.5))
        }
        var isCompact: Bool { compactOpacity >= secondaryOpacity }
        var expandedScale: CGFloat { min(1, titleFrame.height / coverColumnHeight) }
        var expandedControlsOpacity: CGFloat { max(0, secondaryOpacity * 2 - 1) }
        var compactControlsOpacity: CGFloat { max(0, compactOpacity * 2 - 1) }
    }

    static var expandedCardHeight: CGFloat {
        expandedCardHeight(containerWidth: maxContentWidth)
    }

    static func coverSize(width: CGFloat) -> CGSize {
        CGSize(width: width, height: width / coverAspectRatio)
    }

    private static func coverWidth(forCardWidth width: CGFloat) -> CGFloat {
        min(originalCoverWidth, max(width * 0.29, collapsedCoverSize.width))
    }

    // The card and the scroll reservation share the same rounded height.
    // Keep the cover itself at its original aspect ratio.
    private static func coverColumnHeight(_ originalWidth: CGFloat) -> CGFloat {
        ceil(originalWidth / coverAspectRatio + originalPickerSpace)
    }

    static func expandedCardHeight(containerWidth: CGFloat) -> CGFloat {
        let width = contentWidth(containerWidth: containerWidth) - detailHorizontalPadding * 2
        return 2 * heroInnerPadding + coverColumnHeight(coverWidth(forCardWidth: width))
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
                       hasEditions: Bool = false, hasSeries: Bool = false) -> Layout {
        let p = min(max(progress, 0), 1)
        let eased = p * p * (3 - 2 * p)
        func interpolate(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
            from + (to - from) * eased
        }
        let width = max(contentWidth(containerWidth: containerWidth) - detailHorizontalPadding * 2, 0)
        let expandedHeight = expandedCardHeight(containerWidth: containerWidth)
        let card = CGRect(
            x: contentLeft(containerWidth: containerWidth) + detailHorizontalPadding, y: interpolate(detailTopPadding, 10),
            width: width, height: interpolate(expandedHeight, collapsedCardHeight)
        )
        let inset = interpolate(heroInnerPadding, 16)
        let gap = interpolate(width < 600 ? 16 : 28, 14)
        let expandedWidth = coverWidth(forCardWidth: width)
        // Only the expanded width drives title measurement. Neither selector gets a separate column.
        let available = max(0, width - 2 * heroInnerPadding - expandedWidth - (width < 600 ? 16 : 28))
        let expandedCover = coverSize(width: max(collapsedCoverSize.width, expandedWidth - coverReduction * coverAspectRatio))
        let size = coverSize(width: interpolate(expandedCover.width, collapsedCoverSize.width))
        let columnWidth = interpolate(expandedWidth, collapsedCoverSize.width)
        let centerX = card.minX + inset + columnWidth / 2
        let cover = CGRect(x: centerX - size.width / 2, y: card.midY - size.height / 2, width: size.width, height: size.height)
        let columnX = card.minX + inset + columnWidth + gap
        let column = CGRect(x: columnX, y: card.minY + inset,
                            width: max(card.maxX - inset - columnX, 0),
                            height: max(card.height - 2 * inset, 0))
        let fade = min(1, max(0, (p - 0.22) / 0.34))
        let compact = fade * fade * (3 - 2 * fade)
        return Layout(cardFrame: card, coverFrame: cover, titleFrame: column, coverColumnWidth: expandedWidth,
                      showsSeriesEntry: hasSeries && compact < 0.5,
                      showsVersionPicker: hasEditions && compact < 0.5,
                      expandedTitleWidth: available,
                      expandedCoverSize: expandedCover, coverColumnHeight: coverColumnHeight(expandedWidth),
                      secondaryOpacity: 1 - compact, compactOpacity: compact,
                      cornerRadius: interpolate(22, 18))
    }
}
