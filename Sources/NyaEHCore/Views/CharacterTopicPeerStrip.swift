import SwiftUI

enum CharacterPortraitFraming {
    /// After transparent margins have been removed, keep the top third of tall art and fit wide art.
    static func headAndShouldersImageSize(in viewport: CGSize, aspect: CGFloat) -> CGSize {
        let aspect = max(0.01, aspect)
        let height = min(viewport.height * 3, viewport.width / aspect)
        return CGSize(width: height * aspect, height: height)
    }
}

/// The same slots are drawn at overlapped or fully spaced positions inside the native scroller.
struct CharacterPeerRailLayout {
    static let previewLimit = 5
    static let labelHeight: CGFloat = 19
    let diameter: CGFloat
    var tileInset: CGFloat { 5 }
    var tileWidth: CGFloat { diameter + 2 * tileInset }
    var stride: CGFloat { tileWidth + 6 }

    func rowWidth(count: Int) -> CGFloat {
        max(0, CGFloat(count) * stride - 6)
    }

    func stackOffset(_ slot: Int) -> CGFloat {
        // Reveal progressively narrower slices of the four rear portraits.
        let n = CGFloat(min(max(0, slot), Self.previewLimit - 1))
        return diameter * (0.41 * n - 0.035 * n * (n - 1))
    }

    func stackWidth(count: Int) -> CGFloat {
        count > 0 ? stackOffset(count - 1) + diameter : 0
    }
    /// Slots visible in a rail, measured from its first peer (leading or trailing).
    /// Keep the folded stack and a single offscreen neighbour mounted while moving.
    func mountedSlots(count: Int, offset: CGFloat, viewport: CGFloat) -> (preview: Int, range: Range<Int>) {
        guard count > 0 else { return (0, 0..<0) }
        let first = min(count - 1, max(0, Int(offset / stride)))
        let preview = min(first, max(0, count - Self.previewLimit))
        let lower = min(preview, max(0, first - 1))
        let upper = min(count, max(preview + Self.previewLimit, first + Int(ceil(viewport / stride)) + 2))
        return (preview, lower..<upper)
    }

}

struct CharacterTopicPeerStrip: View {
    let catalog: CatalogStore
    let work: TagDisplaySummary
    let current: TagDisplaySummary
    let browsing: CharacterTopicBrowsingState
    let translatesTags: Bool
    let localizer: AppLocalizer
    let selection: CharacterTopicSwitchSelection
    let members: [TagDisplaySummary]?
    let prefix: String
    let layout: CharacterPeerRailLayout
    let contentInset: CGFloat
    let openViewport: CGFloat
    @Binding var open: Bool
    let select: (Tag.DatabaseID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var keyboardOpen = false
    @State private var hoverDismissed = false
    @State private var pendingClose: Task<Void, Never>?
    @State private var highlightedSlot = 0
    @FocusState private var focused: Bool
    @State private var scroll = ScrollPosition(edge: .leading)
    @State private var scrollOffset: CGFloat = 0
    @State private var needsRestore = true

    private var animation: Animation? { reduceMotion ? nil : .spring(duration: 0.30, bounce: 0.10) }

    @ViewBuilder var body: some View {
        if let members {
            let peers = browsing.peers(in: members, workID: work.id, current: current.id)
            if !peers.isEmpty {
                rail(peers)
                    .background {
                        CharacterPeerHoverArea { inside in
                            hovered = inside
                            if inside {
                                cancelClose()
                                if !hoverDismissed { setOpen(true) }
                            } else {
                                hoverDismissed = false
                                scheduleClose()
                            }
                        } onOutsideClick: {
                            keyboardOpen = false
                            scheduleClose()
                        } onResignKey: {
                            cancelClose()
                            hovered = false
                            keyboardOpen = false
                            hoverDismissed = false
                            open = false
                        }
                    }
                    .onChange(of: open) { _, next in
                        if next && keyboardOpen { focused = true }
                    }
                    .onAppear { scheduleClose() }
                    .onDisappear { cancelClose() }
            }
        } else {
            Group {
                if let error = catalog.workDetailError(tagID: work.id) {
                    Button { reload(force: true) } label: { Image(systemName: "arrow.clockwise") }
                        .help(error).accessibilityLabel(localizer.string(.characterTopicRetry))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .task(id: catalog.workDetailRevision) {
                if catalog.workDetailError(tagID: work.id) == nil { reload(force: false) }
            }
        }
    }

    private func reload(force: Bool) {
        catalog.reloadWorkDetail(tagID: work.id, isTagTranslationEnabled: translatesTags, forceReload: force)
    }

    private func showByKey() {
        cancelClose()
        keyboardOpen = true
        focused = true
        setOpen(true)
    }

    private func setOpen(_ value: Bool) {
        guard open != value else { return }
        withAnimation(animation) { open = value }
    }

    private func cancelClose() {
        pendingClose?.cancel()
        pendingClose = nil
    }

    private func scheduleClose() {
        guard open, !hovered, !keyboardOpen, pendingClose == nil else { return }
        pendingClose = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard !Task.isCancelled else { return }
            pendingClose = nil
            if !hovered && !keyboardOpen { setOpen(false) }
        }
    }

    private func rail(_ peers: [TagDisplaySummary]) -> some View {
        ZStack(alignment: .topLeading) {
            ScrollView(.horizontal) {
                tiles(peers)
                    .background { if open { WorkTopicWheelBridge(onWheel: {}) } }
            }
            .scrollPosition($scroll)
            .scrollIndicators(.hidden)
            .scrollDisabled(!open)
            .allowsHitTesting(open)
            .accessibilityHidden(!open)
            .onScrollGeometryChange(for: ShelfScrollGeometry?.self) { geometry in
                guard geometry.containerSize.width > 0, geometry.contentSize.width > 0 else { return nil }
                return ShelfScrollGeometry(geometry: geometry)
            } action: { _, value in
                guard let value else { return }
                if needsRestore {
                    needsRestore = false
                    let target = min(browsing.peerRailOffsets[work.id] ?? 0, value.maxOffsetX)
                    if abs(target - value.offsetX) > 1 {
                        scrollOffset = target
                        scroll.scrollTo(x: target)
                        return
                    }
                }
                scrollOffset = value.offsetX
                browsing.peerRailOffsets[work.id] = value.offsetX
            }

            if !open {
                Button(action: showByKey) {
                    Color.clear
                        .frame(width: layout.stackWidth(count: peers.count), height: layout.diameter)
                        .contentShape(FoldedPeerShape(layout: layout, count: peers.count))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel("\(localizer.string(.characterTopicPeers))：\(work.displayText)")
                .accessibilityIdentifier(prefix + ".peers")
                .help(localizer.string(.characterTopicPeers))
            }
        }
        .padding(.leading, contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(open ? AnyShape(Rectangle()) : AnyShape(FoldedPeerShape(layout: layout, count: peers.count, leading: contentInset)))
        .focusable()
        .focused($focused)
        .focusEffectDisabled(open)
        .accessibilityLabel(localizer.string(.characterTopicPeers))
        .accessibilityAction { showByKey() }
        .onKeyPress(.tab) {
            keyboardOpen = false
            scheduleClose()
            return .ignored
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .return, .space, .escape]) { press in
            if press.key == .escape {
                guard open else { return .ignored }
                keyboardOpen = false
                cancelClose()
                hoverDismissed = hovered
                setOpen(false)
            } else if !open {
                showByKey()
            } else if press.key == .leftArrow || press.key == .rightArrow {
                keyboardOpen = true
                highlightedSlot = min(peers.count - 1, max(0, highlightedSlot + (press.key == .leftArrow ? -1 : 1)))
                let x = CGFloat(highlightedSlot) * layout.stride
                if x < scrollOffset { scroll.scrollTo(x: x) }
                else if x + layout.tileWidth > scrollOffset + openViewport {
                    scroll.scrollTo(x: max(0, x + layout.tileWidth - openViewport))
                }
            } else {
                select(peers[min(highlightedSlot, peers.count - 1)].id)
            }
            return .handled
        }
    }

    private func tiles(_ peers: [TagDisplaySummary]) -> some View {
        // Reserve the native content width, but mount only the open viewport, one neighbour
        // on each side and the folded preview. A long work does not issue offscreen decodes.
        let slots = layout.mountedSlots(count: peers.count, offset: scrollOffset, viewport: openViewport)
        let preview = slots.preview, lower = slots.range.lowerBound, upper = slots.range.upperBound
        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: layout.rowWidth(count: peers.count),
                       height: layout.diameter + (open ? CharacterPeerRailLayout.labelHeight : 0))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ForEach(Array(peers[lower..<upper].enumerated()), id: \.element.id) { offset, peer in
                let index = lower + offset
                let slot = index - preview
                let inStack = (0..<CharacterPeerRailLayout.previewLimit).contains(slot)
                let failed = selection.failed?.characterID == peer.id && selection.failed?.workID == work.id
                let focused = open && self.focused && highlightedSlot == index
                Button {
                    highlightedSlot = index
                    select(peer.id)
                } label: {
                    PeerTile(character: peer, width: layout.tileWidth, diameter: layout.diameter, open: open, focused: focused) {
                        PeerPortrait(character: peer, diameter: layout.diameter, selected: selection.pending?.characterID == peer.id,
                                     loadImage: open || inStack, assetURL: catalog.tagVisualAssetURL(relativePath:))
                            .overlay {
                                if focused { Circle().strokeBorder(.primary, style: StrokeStyle(lineWidth: 2, dash: [3, 3])) }
                            }
                            .overlay(alignment: .bottomTrailing) {
                                if failed { Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.orange) }
                            }
                    }
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(failed ? "\(peer.displayText) · \(localizer.string(.characterTopicRetry))" : peer.displayText)
                .accessibilityLabel(peer.displayText)
                .accessibilityIdentifier(prefix + ".peer.\(peer.id)")
                .opacity(open || inStack ? 1 : 0)
                .animation(reduceMotion ? .easeOut(duration: 0.12) : nil, value: reduceMotion && open)
                .offset(x: open ? CGFloat(index) * layout.stride : scrollOffset + layout.stackOffset(slot) - layout.tileInset)
                .zIndex(Double(-index))
            }
        }
    }
}

private struct FoldedPeerShape: Shape {
    let layout: CharacterPeerRailLayout
    let count: Int
    var leading: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        Path { path in
            for slot in 0..<min(count, CharacterPeerRailLayout.previewLimit) {
                path.addEllipse(in: CGRect(x: leading + layout.stackOffset(slot), y: 0, width: layout.diameter, height: layout.diameter))
            }
        }
    }
}

/// The tracking region spans the space between avatars as they fan out.
struct CharacterPeerHoverArea: NSViewRepresentable {
    let onMove: (Bool) -> Void
    let onOutsideClick: () -> Void
    let onResignKey: () -> Void
    var onPoint: ((CGPoint) -> Void)? = nil
    var onInsideMouseDown: (() -> Void)? = nil
    var onFocusedKeyDown: ((NSEvent) -> Bool)? = nil
    var isEnabled = true

    func makeNSView(context: Context) -> Region { Region() }

    func updateNSView(_ region: Region, context: Context) {
        region.onMove = onMove
        region.onOutsideClick = onOutsideClick
        region.onResignKey = onResignKey
        region.onPoint = onPoint
        region.onInsideMouseDown = onInsideMouseDown
        region.onFocusedKeyDown = onFocusedKeyDown
        region.isEnabled = isEnabled && context.environment.isEnabled && context.environment.characterTopicRouteIsActive
        region.refreshAfterLayout()
    }

    static func dismantleNSView(_ region: Region, coordinator: ()) { region.stop() }

    final class Region: NSView {
        private static let windowPoints = NSMapTable<NSWindow, NSValue>.weakToStrongObjects()
        var onMove: ((Bool) -> Void)?
        var onOutsideClick: (() -> Void)?
        var onResignKey: (() -> Void)?
        var onPoint: ((CGPoint) -> Void)?
        var onInsideMouseDown: (() -> Void)?
        var onFocusedKeyDown: ((NSEvent) -> Bool)?
        var isEnabled = true
        private var monitor: Any?
        private var boundary: NSTrackingArea?
        private weak var boundaryView: NSView?
        private var inside: Bool?
        private var lastWindowPoint: NSPoint?
        private var refreshScheduled = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override var acceptsFirstResponder: Bool { isEnabled && onFocusedKeyDown != nil }

        override func keyDown(with event: NSEvent) {
            if onFocusedKeyDown?(event) != true { super.keyDown(with: event) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window, let content = window.contentView else { return }
            lastWindowPoint = Self.windowPoints.object(forKey: window)?.pointValue
            refreshAfterLayout()
            // Previewing the stack also works when the pointer enters this visible window
            // before the first activation click. Selection still goes through its buttons.
            let boundary = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                          owner: self, userInfo: nil)
            content.addTrackingArea(boundary)
            self.boundary = boundary
            boundaryView = content
            NotificationCenter.default.addObserver(self, selector: #selector(resignedKey), name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged]) { [weak self] event in
                self?.track(event)
                return event
            }
        }

        override func mouseMoved(with event: NSEvent) { track(event) }

        override func mouseEntered(with event: NSEvent) {
            if event.trackingArea === boundary { track(event) }
        }

        private func track(_ event: NSEvent) {
            guard let window, event.window === window else { return }
            lastWindowPoint = event.locationInWindow
            Self.windowPoints.setObject(NSValue(point: event.locationInWindow), forKey: window)
            refresh(mouseDown: event.type == .leftMouseDown)
            if event.type == .leftMouseDown && inside == false { onOutsideClick?() }
        }

        func refreshAfterLayout() {
            guard lastWindowPoint != nil, !refreshScheduled else { return }
            refreshScheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.refreshScheduled = false
                self?.refresh()
            }
        }

        private func refresh(mouseDown: Bool = false) {
            guard let window, let lastWindowPoint else { return }
            let point = convert(lastWindowPoint, from: nil)
            // An unclipped AppKit hosting view can have a visibleRect larger than its bounds.
            let localHit = bounds.contains(point) && visibleRect.contains(point)
            let inViewport = enclosingScrollView.map { scroll in
                scroll.contentView.bounds.contains(scroll.contentView.convert(lastWindowPoint, from: nil))
            } ?? true
            let hit = isEnabled && localHit && inViewport && window.isVisible && window.attachedSheet == nil && !isHiddenOrHasHiddenAncestor
            if hit && mouseDown, let onInsideMouseDown {
                // Handle a cold click before entry expands/replaces the button under
                // the pointer. The control's native key responder survives that swap.
                onInsideMouseDown()
                if acceptsFirstResponder { window.makeFirstResponder(self) }
            }
            updateInside(hit)
            if hit { onPoint?(point) }
        }

        override func mouseExited(with event: NSEvent) {
            if event.trackingArea === boundary {
                lastWindowPoint = nil
                if let window { Self.windowPoints.removeObject(forKey: window) }
                updateInside(false)
            }
        }

        @objc private func resignedKey() {
            inside = false
            lastWindowPoint = nil
            if let window { Self.windowPoints.removeObject(forKey: window) }
            onResignKey?()
        }

        private func updateInside(_ value: Bool) {
            guard value != inside else { return }
            inside = value
            onMove?(value)
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let boundary { boundaryView?.removeTrackingArea(boundary) }
            boundary = nil
            boundaryView = nil
            NotificationCenter.default.removeObserver(self)
            inside = nil
            lastWindowPoint = nil
        }
    }
}

private struct PeerTile<Portrait: View>: View {
    let character: TagDisplaySummary
    let width: CGFloat
    let diameter: CGFloat
    let open: Bool
    let focused: Bool
    @ViewBuilder let portrait: () -> Portrait
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 3) {
            portrait()
            PeerName(text: character.displayText, active: open && (hovered || focused))
                .opacity(open ? 1 : 0)
        }
        .frame(width: width, height: diameter + (open ? CharacterPeerRailLayout.labelHeight : 0), alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

struct PeerPortrait: View {
    let character: TagDisplaySummary
    let diameter: CGFloat
    let selected: Bool
    let loadImage: Bool
    let assetURL: (String) -> URL?
    var usesGlass = true
    var onImageAvailability: ((Bool) -> Void)?
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?
    @State private var loaded: WorkTopicAvatarRequest?

    private var request: WorkTopicAvatarRequest? {
        guard let profile = character.visualProfile, let path = profile.foregroundAssetPath,
              let url = assetURL(path) else { return nil }
        // The crop can magnify the upper third. Bucket requests to avoid redecoding during a resize.
        let pixels = Int(ceil(diameter * 3 * scale / 64)) * 64
        return WorkTopicAvatarRequest(url: url, revision: profile.updatedAt, pixels: pixels)
    }

    var body: some View {
        let request = request
        let portrait = ZStack(alignment: .top) {
            if let image = loaded == request ? image : nil {
                let size = CharacterPortraitFraming.headAndShouldersImageSize(
                    in: CGSize(width: diameter, height: diameter), aspect: CGFloat(image.width) / CGFloat(image.height))
                Image(decorative: image, scale: scale)
                    .resizable().frame(width: size.width, height: size.height)
            } else {
                Text(String(character.displayText.prefix(1))).font(.system(size: diameter * 0.42, weight: .medium))
                    .frame(width: diameter, height: diameter)
            }
        }
        .frame(width: diameter, height: diameter, alignment: .top)
        .clipShape(.circle)

        Group {
            if usesGlass {
                portrait.glassEffect(.regular, in: .circle)
            } else {
                portrait
                    .background(Color(nsColor: .controlBackgroundColor), in: .circle)
                    .overlay { Circle().strokeBorder(.separator, lineWidth: 1) }
            }
        }
        .overlay { if selected { Circle().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
        .accessibilityHidden(true)
        .task(id: loadImage ? request : nil) {
            guard loadImage else { return }
            guard let request else { loaded = nil; image = nil; onImageAvailability?(false); return }
            let result = await WorkTopicAvatarCache.shared.image(for: request)
            guard !Task.isCancelled else { return }
            image = result
            loaded = request
            onImageAvailability?(result != nil)
        }
    }
}

struct PeerName: View {
    let text: String
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).fixedSize()
            if active && !reduceMotion {
                ScrollingPeerName(text: text)
            } else {
                Text(text).lineLimit(1)
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
        .frame(height: 16)
        .clipped()
        .help(text)
    }
}

private struct ScrollingPeerName: View {
    let text: String
    @State private var start = Date.now
    @State private var textWidth: CGFloat = 0

    var body: some View {
        GeometryReader { bounds in
            TimelineView(.animation(minimumInterval: 1 / 30)) { tick in
                let travel = max(0, textWidth - bounds.size.width)
                let duration = travel / 24
                let elapsed = max(0, tick.date.timeIntervalSince(start))
                let phase = elapsed.truncatingRemainder(dividingBy: 2 * (duration + 0.8))
                let offset = min(travel, max(0, min(phase - 0.8, 2 * duration + 1.6 - phase) * 24))
                Text(text).fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
                    .offset(x: -offset)
            }
        }
        .clipped()
    }
}
