import SwiftUI

enum UnifiedTopicHeroEndpoint {
    case expanded, compact

    static func nearby(y: CGFloat, travel: CGFloat, origin: CGFloat, expansion: CGFloat) -> Self? {
        // Restoring a half-open header over a deep shelf establishes a relative origin.
        // Its virtual endpoints are not targets in the physical scroll view.
        guard travel > 0, abs(origin) < 0.5 else { return nil }
        let opens = abs(y) < abs(y - travel)
        let distance = abs(y - (opens ? 0 : travel))
        guard distance <= 32, distance > 0.5 || expansion != (opens ? 1 : 0) else { return nil }
        return opens ? .expanded : .compact
    }
}

/// Both the scroll position and the Hero consume one eased fraction. A deep list may travel
/// much farther than the height of the header, so deriving one from the other would delay its growth.
struct UnifiedTopicHeroClick: Equatable {
    let id = UUID()
    let startY: CGFloat
    let startExpansion: CGFloat
    let opens: Bool
    let compactY: CGFloat
    let duration: Duration
    let isSnap: Bool

    init(y: CGFloat, expansion: CGFloat, travel: CGFloat, reversing previous: Self?, reduced: Bool) {
        isSnap = false
        startExpansion = expansion
        opens = previous.map { !$0.opens } ?? (expansion < 0.999)
        if reduced {
            // Skip flying past distant books. Only animate the remaining header-sized distance.
            startY = travel * (1 - expansion)
            compactY = travel
            duration = .milliseconds(120)
        } else {
            startY = y
            compactY = previous?.compactY ?? max(travel, y + travel * expansion)
            duration = .milliseconds(400)
        }
    }

    init(snapping endpoint: UnifiedTopicHeroEndpoint, y: CGFloat, expansion: CGFloat, travel: CGFloat, reduced: Bool) {
        isSnap = true
        opens = endpoint == .expanded
        startExpansion = expansion
        startY = y
        compactY = travel
        duration = .milliseconds(reduced ? 80 : 160)
    }

    func frame(at fraction: Double) -> (y: CGFloat, expansion: CGFloat) {
        let t = CGFloat(min(1, max(0, fraction)))
        let eased = t * t * (3 - 2 * t)
        let endY: CGFloat = opens ? 0 : compactY
        let endExpansion: CGFloat = opens ? 1 : 0
        return (startY + (endY - startY) * eased, startExpansion + (endExpansion - startExpansion) * eased)
    }
}

/// Reading positions belong to this visit. Scroll events need not invalidate the Hero or other pages.
@MainActor final class UnifiedTopicReadingMemory {
    struct Position {
        var depth: CGFloat = 0
        var anchor: WorkTopicBookSlot.ID?
        var layout: UnifiedTopicResultLayout
        var pageSize: Int
        var page: Int
        var width: CGFloat
    }
    var positions: [UnifiedTopicLocation: Position] = [:]
}

/// Phased gestures finish at native idle; legacy wheels finish after a quiet interval.
/// Only a wheel near an endpoint needs a timer, and all its ticks share that one task.
@MainActor final class UnifiedTopicScrollEnd {
    private enum Source { case phased, wheel, unconfirmed }
    enum Finish { case now, afterQuietInterval, none }
    private var source: Source?
    private var deadline: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?

    func reset() {
        source = nil
        deadline = nil
        timer?.cancel()
        timer = nil
    }

    func notePhasedMovement() {
        if timer != nil { reset() }
        source = .phased
    }

    func noteUnconfirmedMovement() {
        if source == nil {
            if timer != nil { reset() }
            source = .unconfirmed
        }
    }

    func finishNativeTracking() -> Finish {
        defer { source = nil }
        switch source {
        case .phased: return .now
        case .unconfirmed: return .afterQuietInterval
        case .wheel, nil: return .none
        }
    }

    func noteWheel(nearEndpoint: Bool, stopped: @escaping @MainActor () -> Void) {
        guard nearEndpoint else {
            if timer != nil { reset() }
            source = .wheel
            return
        }
        source = .wheel
        let clock = ContinuousClock()
        deadline = clock.now.advanced(by: .milliseconds(120))
        guard timer == nil else { return }
        timer = Task {
            while let end = deadline {
                do { try await clock.sleep(until: end) } catch { return }
                guard !Task.isCancelled else { return }
                if deadline != end { continue }
                deadline = nil
                timer = nil
                stopped()
                return
            }
        }
    }
}

/// Both the pinned controls and the books live in the same native scroll view.
struct UnifiedTopicScrollPane<Content: View, Hero: View>: View {
    let location: UnifiedTopicLocation
    let compact: CGFloat
    let expanded: CGFloat
    let margin: CGFloat
    @Binding var expansion: CGFloat
    let toggleID: Int
    let layout: UnifiedTopicResultLayout
    let page: Int
    let pageSize: Int
    let reading: UnifiedTopicReadingMemory
    let isActive: Bool
    var canSettle = true
    @ViewBuilder let content: () -> Content
    @ViewBuilder let hero: () -> Hero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scroll = ScrollPosition()
    @State private var lastOffset: CGFloat?
    @State private var restoringOffset: CGFloat?
    @State private var firstVisible: WorkTopicBookSlot.ID?
    @State private var origin: CGFloat = 0
    @State private var followingGesture = false
    @State private var scrollEnd = UnifiedTopicScrollEnd()
    @State private var click: UnifiedTopicHeroClick?
    @State private var activeContext: Context?
    @State private var latest: Geometry?

    private struct Context: Equatable {
        let location: UnifiedTopicLocation
        let layout: UnifiedTopicResultLayout
        let page: Int
        let pageSize: Int
    }

    private var context: Context { Context(location: location, layout: layout, page: page, pageSize: pageSize) }

    private var travel: CGFloat { expanded - compact }
    private var collapsedDistance: CGFloat { travel * (1 - expansion) }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        VStack(alignment: .leading, spacing: 12) { content() }
                            .padding(.horizontal, margin).padding(.vertical, 16)
                            .frame(maxWidth: .infinity,
                                   minHeight: max(0, viewport.size.height - compact), alignment: .topLeading)
                    } header: {
                        // Reserve a constant scroll distance. Only the visible glass and
                        // its controls receive clicks; books scroll behind the pinned header.
                        Color.clear
                            .frame(width: viewport.size.width, height: expanded)
                            .allowsHitTesting(false)
                            .overlay(alignment: .top) { hero() }
                    }
                }
                .frame(width: viewport.size.width, alignment: .leading)
                .background {
                    UnifiedTopicLiveScroll { event in
                        guard isActive, activeContext == context else { return }
                        switch event {
                        case .began:
                            scrollEnd.reset()
                            handOffToGesture()
                        case .changed(let y, let discrete):
                            handOffToGesture()
                            follow(y)
                            guard canSettle else { return }
                            if discrete {
                                settleAfterWheel(at: y)
                            } else {
                                scrollEnd.notePhasedMovement()
                            }
                        case .ended(let y):
                            if !followingGesture { finishTracking(at: y) }
                        }
                    }
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: Geometry.self) { metrics in
                Geometry(y: max(0, metrics.contentOffset.y + metrics.contentInsets.top),
                         maxY: max(0, metrics.contentSize.height + metrics.contentInsets.top +
                                   metrics.contentInsets.bottom - metrics.containerSize.height),
                         width: metrics.containerSize.width)
            } action: { _, metrics in
                guard metrics.width > 0, metrics.maxY >= travel - 1 else { return }
                latest = metrics
                guard isActive else { return }
                if activeContext != context {
                    restore(metrics)
                } else {
                    track(metrics)
                }
            }
            .onScrollTargetVisibilityChange(idType: WorkTopicBookSlot.ID.self, threshold: 0.7) { ids in
                guard isActive else { return }
                firstVisible = ids.first
            }
            .onScrollPhaseChange { _, phase, phaseContext in
                guard isActive else { return }
                if phase == .tracking { cancelSettlement() }
                followingGesture = phase == .interacting || phase == .decelerating
                if followingGesture {
                    handOffToGesture()
                }
                if phase == .interacting, canSettle { scrollEnd.noteUnconfirmedMovement() }
                if phase == .decelerating, canSettle { scrollEnd.notePhasedMovement() }
                if phase == .idle {
                    let metrics = phaseContext.geometry
                    finishTracking(at: max(0, metrics.contentOffset.y + metrics.contentInsets.top))
                }
                if phase == .idle, activeContext == context, restoringOffset == nil, click == nil, let y = lastOffset {
                    remember(y, width: viewport.size.width)
                }
            }
            .onChange(of: toggleID) { _, _ in
                guard isActive, activeContext == context, let y = lastOffset else { return }
                scrollEnd.reset()
                restoringOffset = nil
                followingGesture = false
                let reversing = click.flatMap { $0.isSnap ? nil : $0 }
                click = UnifiedTopicHeroClick(y: y, expansion: expansion, travel: travel,
                                              reversing: reversing, reduced: reduceMotion)
            }
            .task(id: click?.id) {
                if let click { await animate(click) }
            }
            .onChange(of: isActive) { _, active in
                scrollEnd.reset()
                if active, let latest {
                    restore(latest)
                } else {
                    click = nil
                }
            }
            .onChange(of: canSettle) { _, allowed in
                if !allowed { cancelSettlement() }
            }
            .onDisappear {
                scrollEnd.reset()
                click = nil
            }
            .onChange(of: context) { _, next in
                guard isActive, activeContext != next, let latest else { return }
                restore(latest)
            }
            .onChange(of: travel) { old, new in
                guard isActive else { return }
                scrollEnd.reset()
                click = nil
                let depth = max(0, (lastOffset ?? old) - old * (1 - expansion))
                origin = expansion > 0 ? depth : 0
                move(to: new * (1 - expansion) + depth)
            }
        }
    }

    private struct Geometry: Equatable {
        let y: CGFloat
        let maxY: CGFloat
        let width: CGFloat
    }

    private func restore(_ metrics: Geometry) {
        scrollEnd.reset()
        let previous = activeContext
        activeContext = context
        click = nil
        followingGesture = false
        let saved = reading.positions[location]
        let samePage = saved?.page == page && saved?.pageSize == pageSize
        let depth = samePage ? saved?.depth ?? 0 : 0
        // A restored book can be far down its page while the other subpage supplied
        // a partially open header. Measure subsequent user movement from that new origin.
        let target = collapsedDistance + depth
        origin = expansion > 0 ? max(0, target - collapsedDistance) : 0
        lastOffset = metrics.y
        firstVisible = nil
        move(to: target)
        if samePage, let saved, let anchor = saved.anchor, saved.depth > 1,
           saved.layout != layout || abs(saved.width - metrics.width) > 2,
           previous?.location != location || previous?.layout != layout {
            restoringOffset = nil
            scroll.scrollTo(id: anchor, anchor: .center)
        }
    }

    private func move(to y: CGFloat) {
        restoringOffset = y
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { scroll.scrollTo(y: y) }
    }

    private func track(_ metrics: Geometry) {
        let previous = lastOffset
        lastOffset = metrics.y
        // Geometry may arrive a frame later than the command. During a click it observes
        // the clip view only; letting it also set expansion would compete with the animation.
        if click != nil { return }
        if let target = restoringOffset {
            // Lazy rows can change the native content offset again after the initial
            // restoration. Keep the requested position until an actual wheel or drag.
            let bounded = min(target, metrics.maxY)
            if abs(bounded - metrics.y) > 1 { move(to: target) }
            return
        }
        guard previous != metrics.y else { return }
        if followingGesture {
            follow(metrics.y)
        } else if metrics.y + 1 < collapsedDistance {
            // Native focus and shorter result pages may reposition the clip view.
            // Keep the first result below the still-pinned Hero.
            move(to: collapsedDistance)
        }
        remember(metrics.y, width: metrics.width)
    }

    @MainActor private func animate(_ motion: UnifiedTopicHeroClick) async {
        let clock = ContinuousClock()
        let start = clock.now
        while !Task.isCancelled, isActive, click?.id == motion.id, activeContext == context {
            let fraction = start.duration(to: clock.now) / motion.duration
            let frame = motion.frame(at: fraction)
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if expansion != frame.expansion { expansion = frame.expansion }
                scroll.scrollTo(y: frame.y)
            }
            if let latest { remember(frame.y, width: latest.width) }
            if fraction >= 1 {
                origin = 0
                restoringOffset = frame.y
                click = nil
                return
            }
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
        }
    }

    private func handOffToGesture() {
        if click != nil {
            // Resume at the visible degree of expansion, even halfway back from a distant row.
            origin = (lastOffset ?? collapsedDistance) - collapsedDistance
            click = nil
        }
        if restoringOffset != nil { restoringOffset = nil }
    }

    private func follow(_ y: CGFloat) {
        let distance = min(travel, max(0, y - origin))
        let next = 1 - distance / travel
        if expansion != next { expansion = next }
        if origin != 0 && (distance >= travel || y < 0.5) { origin = 0 }
    }

    private func endpoint(at y: CGFloat) -> UnifiedTopicHeroEndpoint? {
        .nearby(y: y, travel: travel, origin: origin, expansion: expansion)
    }

    private func snap(at y: CGFloat) {
        guard isActive, canSettle, activeContext == context, restoringOffset == nil, click == nil,
              let endpoint = endpoint(at: y) else { return }
        click = .init(snapping: endpoint, y: y, expansion: expansion, travel: travel, reduced: reduceMotion)
    }

    private func finishTracking(at y: CGFloat) {
        switch scrollEnd.finishNativeTracking() {
        case .now: snap(at: y)
        case .afterQuietInterval: settleAfterWheel(at: y)
        case .none: break
        }
    }

    private func settleAfterWheel(at y: CGFloat) {
        scrollEnd.noteWheel(nearEndpoint: canSettle && endpoint(at: y) != nil) {
            if let latestY = lastOffset { snap(at: latestY) }
        }
    }

    private func cancelSettlement() {
        scrollEnd.reset()
        if click?.isSnap == true { handOffToGesture() }
    }

    private func remember(_ y: CGFloat, width: CGFloat) {
        reading.positions[location] = .init(depth: max(0, y - collapsedDistance), anchor: firstVisible,
                                            layout: layout, pageSize: pageSize, page: page, width: width)
    }
}

/// Covers wheel mice which change bounds without starting a gesture phase. AppKit emits
/// this notification only for user scrolls, never for page layout or accessibility focus.
private struct UnifiedTopicLiveScroll: NSViewRepresentable {
    enum Event {
        case began, changed(y: CGFloat, discrete: Bool), ended(y: CGFloat)
    }

    let onScroll: (Event) -> Void

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.onScroll = onScroll }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.stop() }

    final class Marker: NSView {
        var onScroll: ((Event) -> Void)?
        private var tracksGesture = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(began(_:)),
                                                   name: NSScrollView.willStartLiveScrollNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(didScroll(_:)),
                                                   name: NSScrollView.didLiveScrollNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(ended(_:)),
                                                   name: NSScrollView.didEndLiveScrollNotification, object: nil)
        }
        func stop() {
            tracksGesture = false
            NotificationCenter.default.removeObserver(self)
        }
        @objc private func began(_ notification: Notification) {
            guard let view = notification.object as? NSScrollView, view === enclosingScrollView else { return }
            tracksGesture = true
            onScroll?(.began)
        }
        @objc private func didScroll(_ notification: Notification) {
            guard let y = offset(notification) else { return }
            let discrete: Bool
            if let event = NSApp.currentEvent, event.type == .scrollWheel, event.window === window {
                discrete = event.phase.isEmpty && event.momentumPhase.isEmpty
            } else {
                discrete = !tracksGesture
            }
            onScroll?(.changed(y: y, discrete: discrete))
        }
        @objc private func ended(_ notification: Notification) {
            guard let y = offset(notification) else { return }
            tracksGesture = false
            onScroll?(.ended(y: y))
        }
        private func offset(_ notification: Notification) -> CGFloat? {
            guard let view = notification.object as? NSScrollView, view === enclosingScrollView,
                  let document = view.documentView else { return nil }
            let visible = document.visibleRect
            let y = document.isFlipped ? visible.minY - document.bounds.minY : document.bounds.maxY - visible.maxY
            return max(0, y + view.contentInsets.top)
        }
    }
}
