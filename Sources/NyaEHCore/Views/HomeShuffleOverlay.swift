import SwiftUI

struct HomeShuffleButton: View {
    let button: RootToolbarButton
    let title: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle = 0.0

    var body: some View {
        Button(action: roll) { Label(title, systemImage: "dice") }
            .buttonStyle(NativeRootToolbarButtonStyle(button: button, item: "home-shuffle", title: title,
                                                     symbol: "dice", geometry: .standalone,
                                                     symbolRotation: .degrees(reduceMotion ? 0 : angle), trigger: roll))
            .onHover { inside in
                guard !reduceMotion else { return }
                withAnimation(.spring(duration: 0.35, bounce: 0.5)) {
                    angle = (angle / 360).rounded() * 360 + (inside ? -12 : 0)
                }
            }
            .help(title)
            .accessibilityLabel(title)
            .accessibilityIdentifier("home-shuffle")
    }

    private func roll() {
        if !reduceMotion { withAnimation(.easeOut(duration: 0.36)) { angle += 360 } }
        action()
    }
}

struct HomeShuffleOverlay: View {
    let session: HomeShuffleSession
    let store: HomeStore
    let pageIsActive: Bool
    let translates: Bool
    let titleMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void

    @Environment(\.bookCardActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.nyaehAccentColor) private var accent
    @Environment(\.coverPrivacyRule) private var privacy
    @Environment(\.artworkStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appearsActive) private var windowActive
    @FocusState private var focused: Bool
    @State private var palette: HomeShowcaseResult<String, ArtworkPalette>?

    private var active: Bool { pageIsActive && windowActive }
    private var winner: LibraryBook? {
        session.round.flatMap { session.liveBook($0.winner, in: store.catalog) }
    }
    private var running: Bool { session.preparing || session.started != nil }

    var body: some View {
        let book = winner
        let path = ArtworkColorEngine.homeSource(book?.coverPath, privacy: privacy.mode)
        let raw = path.flatMap { palette?.value(for: $0) ?? CoverThemeColorCache.shared.cachedPalette(coverPath: $0) }
        let theme = raw.map { ArtworkThemeResolver.theme($0, style: style, scheme: scheme, usage: .home) }
        let tint = theme.map { Color(nsColor: $0.primary) } ?? accent
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { session.dismiss() }
                .accessibilityHidden(true)

            if let round = session.round, let book {
                stage(round, book: book, tint: tint, secondary: theme.map { Color(nsColor: $0.secondary) } ?? accent)
            } else if session.preparing {
                ProgressView().accessibilityLabel(localizer.string(.homeShufflePicking))
            } else {
                ContentUnavailableView(localizer.string(.homeShuffleEmpty), systemImage: "books.vertical")
                    .allowsHitTesting(false)
            }

            if running {
                Button(action: skip) {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 360, maxHeight: 460)
                .accessibilityHidden(true)
                .focusable(false)
                VStack {
                    Spacer()
                    Button(action: skip) {
                        Label(localizer.string(.homeShuffleSkip), systemImage: "forward.end.fill")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("home.shuffle.skip")
                }
                .padding(.bottom, 22)
            }
        }
        .clipped()
        .background {
            // Extend only the scrim past the stage clip. The native toolbar keeps its hit targets.
            Color(nsColor: .windowBackgroundColor)
                .opacity(reduceTransparency ? 1 : (scheme == .dark ? 0.76 : 0.84))
                .overlay(Color.black.opacity(scheme == .dark ? 0.30 : 0.055))
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: session.dismiss) {
                Label(localizer.string(.homeShuffleClose), systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .frame(width: 24, height: 24)
            }
            .buttonBorderShape(.circle)
            .buttonStyle(.bordered)
            .help(localizer.string(.homeShuffleClose))
            .accessibilityIdentifier("home.shuffle.close")
            .padding(18)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onChange(of: active, initial: true) { _, value in focused = value }
        .onChange(of: running) { _, _ in focused = active }
        .onKeyPress(keys: [.space, .return, .escape], phases: .down) { key in
            guard active, key.modifiers.isEmpty else { return .ignored }
            switch key.key {
            case .escape: session.dismiss()
            case .space: if running { skip() } else { session.begin() }
            case .return: if session.revealed && !running { read() }
            default: return .ignored
            }
            return .handled
        }
        .task(id: running ? session.request : nil) { [id = session.request] in
            guard let id, session.preparing else { return }
            await session.run(id, catalog: store.catalog, reduceMotion: reduceMotion)
        }
        .task(id: path) {
            guard let path else { palette = nil; return }
            let cache = CoverThemeColorCache.shared
            if cache.cachedPalette(coverPath: path) == nil { _ = await cache.resolveColor(coverPath: path) }
            guard !Task.isCancelled, let result = cache.cachedPalette(coverPath: path) else { return }
            palette = .init(key: path, value: result)
        }
        .onChange(of: reduceMotion) { _, reduce in if reduce { skip() } }
        .onChange(of: session.round != nil && book == nil) { _, invalid in
            if invalid { session.invalidate() }
        }
        .onChange(of: store.derivedDataRevision) { _, _ in
            if session.round == nil && !session.preparing { session.invalidate() }
        }
    }

    private func skip() { session.finish(in: store.catalog) }

    private func read() {
        if let book = winner { actions?.read(book) }
    }

    private func details() {
        if let book = winner { onSelect(book) }
    }

    private func stage(_ round: HomeShuffleRound, book: LibraryBook, tint: Color, secondary: Color) -> some View {
        let start = session.started
        let shown = session.revealed
        let departing = shown && session.preparing
        let title = BookTitleFormatter.displayTitle(for: book, mode: titleMode)
        let covers = shown ? [book] : round.covers.compactMap { session.liveBook($0, in: store.catalog) }
        let state = store.catalog.readingState(for: book)
        return GeometryReader { box in
            let layout = HomeShuffleLayout(box.size)
            TimelineView(.animation(paused: start == nil || !active)) { _ in
                let progress = start.map { instant in
                    let elapsed = instant.duration(to: .now).components
                    return min(1, (Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18) / round.duration)
                } ?? 1
                let motion = HomeShuffleMotion(round: round, progress: progress)
                HomeShuffleStage(layout: layout, round: round, books: covers, motion: motion,
                                 tint: tint, secondary: secondary, revealed: shown, title: title, open: details) {
                    ShuffleInformation(book: book, title: title, state: state, catalog: store.catalog,
                                       localizer: localizer, translates: translates, layout: layout,
                                       progress: progress, canDraw: round.covers.count > 1,
                                       open: details, read: read, again: session.begin)
                        .id(book.id)
                        .opacity(departing ? 0 : 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: departing)
                }
            }
        }
        .animation(reduceMotion || privacy.mode == .conceal ? nil : .easeInOut(duration: 0.2), value: tint)
        .allowsHitTesting(!running)
    }
}

private struct ShuffleInformation: View {
    let book: LibraryBook
    let title: String
    let state: BookReadingState?
    let catalog: CatalogStore
    let localizer: AppLocalizer
    let translates: Bool
    let layout: HomeShuffleLayout
    let progress: Double
    let canDraw: Bool
    let open: () -> Void
    let read: () -> Void
    let again: () -> Void
    @State private var tagPreview: LibraryBook.ID?
    @State private var textHeight: CGFloat?

    var body: some View {
        let titleProgress = HomeShuffleMotion.ease((progress - 0.87) / 0.09)
        let detailsProgress = HomeShuffleMotion.ease((progress - 0.90) / 0.09)
        let buttonsProgress = HomeShuffleMotion.ease((progress - 0.93) / 0.07)
        let gap: CGFloat = layout.stacked ? 10 : 18
        VStack(alignment: .leading, spacing: gap) {
            Label(localizer.string(.homeShuffleReveal), systemImage: "sparkles")
                .font(.headline)
                .foregroundStyle(.secondary)
                .opacity(titleProgress)
            ScrollView {
                VStack(alignment: .leading, spacing: gap) {
                    Button(action: open) {
                        Text(title)
                            .font(.system(size: layout.stacked ? 23 : min(34, layout.info.width / 12), weight: .bold))
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .help(title)
                    .accessibilityIdentifier("home.shuffle.title")
                    .opacity(titleProgress)
                    .offset(y: 12 * (1 - titleProgress))

                    HomeShowcaseDetails(book: book, catalog: catalog, translates: translates,
                                        localizer: localizer, tagPreview: $tagPreview)
                        .opacity(detailsProgress)
                        .offset(y: 10 * (1 - detailsProgress))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { textHeight = $0 }
            }
            .frame(maxHeight: textHeight)
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.top, for: .alignment)
            VStack(alignment: .leading, spacing: 10) {
                switch BookCardReadingStatus(state: state, openCount: book.readCount) {
                case .unread: Text(localizer.string(.cardUnread)).foregroundStyle(.secondary)
                case .completed: Text(localizer.string(.readerCompleted)).foregroundStyle(.secondary)
                case let .reading(page, total):
                    CardPageProgress(current: page, total: total, showsNumber: true, size: .showcase, fillOpacity: 0.4)
                        .frame(maxWidth: 260)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { controls }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) { controls }
                }
                .controlSize(layout.stacked ? .regular : .large)
            }
            .opacity(buttonsProgress)
            .offset(y: 10 * (1 - buttonsProgress))
        }
    }

    @ViewBuilder private var controls: some View {
        Button(action: read) {
            Label(localizer.string(BookDetailReadingActionPolicy.titleKey(for: state)), systemImage: "book.fill")
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("home.shuffle.read")
        Button(action: again) {
            Label(localizer.string(.homeShuffleAgain), systemImage: "dice")
        }
        .buttonStyle(.bordered)
        .disabled(!canDraw)
        .accessibilityIdentifier("home.shuffle.again")
    }
}
