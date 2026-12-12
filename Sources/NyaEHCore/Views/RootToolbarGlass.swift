import AppKit
import QuartzCore
import SwiftUI

private extension CGRect {
    func toward(_ other: CGRect, by t: CGFloat) -> CGRect {
        CGRect(x: minX + (other.minX - minX) * t, y: midY + (other.midY - midY) * t - (height + (other.height - height) * t) / 2,
               width: width + (other.width - width) * t, height: height + (other.height - height) * t)
    }
}

private func eased(_ progress: CGFloat) -> CGFloat {
    let t = min(1, max(0, progress))
    return t * t * (3 - 2 * t)
}

/// Work from measured, visible surfaces. Retained groups interpolate directly.
/// Each new or departing group follows its adjacent neighbour towards the nearest retained surface.
struct RootToolbarMorph {
    typealias Frames = [RootToolbarCapsule: CGRect]
    let source: Frames
    let target: Frames

    func shapes(at t: CGFloat) -> Frames {
        if t <= 0 { return source }
        if t >= 1 { return target }
        let retained = Set(source.keys).intersection(target.keys)
        var result: Frames = [:]
        for id in retained {
            guard let from = source[id], let to = target[id] else { continue }
            var rect = from.toward(to, by: eased(t))
            if id == .task {
                // The task button sits at the trailing edge. Move that edge with
                // its glyph, independently of the help/settings width growing on the left.
                let trailing = rect.maxX
                let span: CGFloat = 5.0 / 6
                let timing = to.width >= from.width ? eased(t / span) : eased((t - (1 - span)) / span)
                rect.size.width = from.width + (to.width - from.width) * timing
                rect.origin.x = trailing - rect.width
            }
            result[id] = rect
        }
        func branches(_ full: Frames, progress: CGFloat) {
            for (id, frame) in full where (id.region == .center || id.region == .leading) && !retained.contains(id) {
                let seed = CGRect(x: frame.midX, y: frame.midY, width: 0, height: 0)
                result[id] = seed.toward(frame, by: eased(progress))
            }
            let ordered = full.keys.filter { $0.region == .trailing }.sorted { full[$0]!.midX < full[$1]!.midX }
            guard !ordered.isEmpty else { return }
            var anchors = ordered.indices.filter { retained.contains(ordered[$0]) }
            if anchors.isEmpty {
                let index = ordered.firstIndex(of: .task) ?? ordered.endIndex - 1
                let rect = full[ordered[index]]!
                let seed = CGRect(x: rect.midX, y: rect.midY, width: 0, height: 0)
                result[ordered[index]] = seed.toward(rect, by: eased(progress / 0.38))
                anchors = [index]
            }
            func nearest(_ i: Int) -> Int {
                anchors.min { abs(full[ordered[$0]]!.midX - full[ordered[i]]!.midX) < abs(full[ordered[$1]]!.midX - full[ordered[i]]!.midX) }!
            }
            let members = ordered.indices.filter { !anchors.contains($0) }
            let depths = members.map { abs($0 - nearest($0)) }
            let maxDepth = depths.max() ?? 0
            for i in members.sorted(by: { abs($0 - nearest($0)) < abs($1 - nearest($1)) }) {
                let anchor = nearest(i), left = i < anchor, depth = abs(i - anchor)
                let neighbour = ordered[left ? i + 1 : i - 1]
                guard let next = result[neighbour] else { continue }
                let rank = CGFloat(depth - 1) / CGFloat(max(1, maxDepth - 1))
                let start = rank / 6
                let end = start + 5.0 / 6
                let id = ordered[i], rect = full[id]!
                var p = eased((progress - start) / (end - start))
                var joint = left ? next.minX + 4 : next.maxX - 4
                if id == .shuffle {
                    if neighbour == .task {
                        // Fold into the fixed task button. Its group's leading
                        // edge also moves left as help arrives from the right.
                        joint = next.maxX - next.height + 4
                        p = eased((progress - 1.0 / 6) / (5.0 / 6))
                    }
                    let size = rect.height * p
                    result[id] = CGRect(x: joint + (rect.midX - joint) * p - size / 2, y: rect.midY - size / 2,
                                        width: size, height: size)
                } else {
                    let edge = joint + ((left ? rect.maxX : rect.minX) - joint) * p
                    let height = rect.height * min(1, p * 2)
                    result[id] = CGRect(x: edge - (left ? rect.width * p : 0), y: rect.midY - height / 2,
                                        width: rect.width * p, height: height)
                }
            }
        }
        branches(source, progress: 1 - t)
        branches(target, progress: t)
        return result.filter { $0.value.width > 0.01 && $0.value.height > 0.01 }
    }
}

/// Logical symbol positions travel with their own glass. Keeping the actual
/// presented position and visibility lets a second click reverse midway.
struct ToolbarGlyphPose: Identifiable, Equatable {
    let id: String
    let group: RootToolbarCapsule
    var center: CGPoint
    var visibility: CGFloat

    func opacity(among glyphs: [String: Self]) -> CGFloat {
        guard id == "home-shuffle" else {
            guard group.region == .trailing, group != .task, let task = glyphs["root-task-center"] else { return visibility }
            // A newly positioned task may travel through the departing row.
            // Give its persistent symbol clear space at the crossing.
            let clearance = eased((abs(center.x - task.center.x) - 7) / 12)
            return visibility * (1 - task.visibility * (1 - clearance))
        }
        // Help and shuffle exchange the same slot. At their crossing the
        // search glyph takes precedence in both directions, without a second
        // timer. Its current size and distance also work for rapid reversals.
        var overlap: CGFloat = 0
        for neighbour in glyphs.values where neighbour.id != id {
            let separation = abs(center.x - neighbour.center.x)
            let intersection = 1 - eased((separation - 7) / 12)
            overlap = max(overlap, intersection * eased(neighbour.visibility / 0.55))
        }
        return eased((visibility - 0.22) / 0.78) * (1 - overlap)
    }

    static func endpoints(_ layout: RootToolbarLayout?, frames: [String: CGRect], offset: CGFloat = 0) -> [String: Self] {
        var poses: [String: Self] = [:]
        for (id, frame) in frames {
            guard let group = layout?.group(for: id) else { continue }
            poses[id] = Self(id: id, group: group, center: CGPoint(x: frame.midX + (group.region == .trailing ? offset : 0), y: frame.midY), visibility: 1)
        }
        return poses
    }

    static func interpolate(from source: [String: Self], to target: [String: Self], morph: RootToolbarMorph,
                            shapes: RootToolbarMorph.Frames, progress: CGFloat) -> [String: Self] {
        var result: [String: Self] = [:]
        for id in Set(source.keys).union(target.keys) {
            let old = source[id], next = target[id]
            guard var pose = next ?? old, let current = shapes[pose.group] else { continue }
            let a = morph.source[pose.group], b = morph.target[pose.group]
            let delta = (b?.width ?? 0) - (a?.width ?? 0)
            let t = abs(delta) > 0.01 ? min(1, max(0, (current.width - (a?.width ?? 0)) / delta)) : eased(progress)
            // An item keeps its relative position in an expanding/contracting
            // capsule. This also works for help, whose group retains the task.
            let x0 = old.flatMap { item in a.map { (item.center.x - $0.minX) / $0.width } }
            let x1 = next.flatMap { item in b.map { (item.center.x - $0.minX) / $0.width } }
            let left = x0 ?? x1 ?? 0.5, right = x1 ?? left
            pose.center = CGPoint(x: current.minX + current.width * (left + (right - left) * t), y: current.midY)
            let initial = old?.visibility ?? 0
            pose.visibility = initial + ((next?.visibility ?? 0) - initial) * t
            result[id] = pose
        }
        return result
    }
}

@MainActor @Observable
final class RootToolbarGlass {
    @ObservationIgnored lazy var taskButton = RootTaskButton()
    @ObservationIgnored lazy var shuffleButton = RootToolbarButton(responderID: "home-shuffle-responder", accessibilityID: "home-shuffle")
    private(set) var layout: RootToolbarLayout?
    private(set) var frames: [String: CGRect] = [:]
    private(set) var shapes: RootToolbarMorph.Frames = [:]
    private(set) var moving = false
    private(set) var holdsUntilLayout = false
    var artwork: [String: RootToolbarArtwork] = [:]
    private(set) var glyphs: [String: ToolbarGlyphPose] = [:]
    var pressedItem: String?
    var usesNativeGlass: Bool { !moving }
    @ObservationIgnored var isLiveResizing = false
    private(set) var taskFrame: CGRect?
    @ObservationIgnored var measureVisibleItems: (() -> [String: CGRect])?
    private var source: RootToolbarMorph.Frames = [:]
    private var sourceGlyphs: [String: ToolbarGlyphPose] = [:]
    private var startTask: CGRect?
    private var keepsTrailingTaskPosition = false
    @ObservationIgnored private var nativeTrailingCenter: CGFloat?

    // AppKit uses a different trailing inset while shared material is hidden.
    // Anchor the target's outermost slot, even when that slot changes owners.
    var targetOffsetX: CGFloat {
        guard moving, let layout, layout.items.isSubset(of: frames.keys) else { return 0 }
        if let edge = nativeTrailingCenter, let outer = layout.groups.last, outer.id.region == .trailing,
           let last = outer.items.last, let slot = frames[last] {
            return edge - slot.midX
        }
        guard keepsTrailingTaskPosition, let startTask, let task = frames["root-task-center"] else { return 0 }
        return startTask.midX - task.midX
    }

    func recordNativeTrailingCenter(_ center: CGFloat) {
        if !moving { nativeTrailingCenter = center }
    }

    private var previousFrame: CFTimeInterval?
    private var elapsed: CFTimeInterval = 0

    func navigate(to next: RootToolbarLayout, reduceMotion: Bool) {
        guard layout != next else { return }
        select(next, animated: true)
        // A native item can briefly occupy its neighbour's slot during insertion.
        // With reduced motion, hold the last complete frame and swap once.
        holdsUntilLayout = reduceMotion && moving
    }

    func select(_ next: RootToolbarLayout?, animated: Bool) {
        guard !animated || layout != next else { return }
        pressedItem = nil
        holdsUntilLayout = false
        let old = layout
        guard animated, !isLiveResizing, let old, let next else {
            layout = next
            finish()
            return
        }
        if !moving, let measured = measureVisibleItems?() { updateFrames(measured) }
        source = shapes
        sourceGlyphs = moving ? glyphs : ToolbarGlyphPose.endpoints(old, frames: frames)
        glyphs = sourceGlyphs
        keepsTrailingTaskPosition = (!moving || keepsTrailingTaskPosition) && old.endsWithTask && next.endsWithTask
            && old.items.isSubset(of: frames.keys)
        startTask = taskFrame
        previousFrame = nil
        elapsed = 0
        layout = next
        moving = true
    }

    private func targets() -> RootToolbarMorph.Frames {
        var result: RootToolbarMorph.Frames = [:]
        let offset = targetOffsetX
        for group in layout?.groups ?? [] {
            for id in group.items {
                guard let frame = frames[id] else { continue }
                let width = group.items.count == 1 ? max(frame.width, 36) : frame.width
                let height = group.id.region == .center ? frame.height : 36
                let x = frame.midX + (group.id.region == .trailing ? offset : 0)
                let rect = CGRect(x: x - width / 2, y: frame.midY - height / 2, width: width, height: height)
                result[group.id] = result[group.id]?.union(rect) ?? rect
            }
        }
        return result
    }

    private func finish() {
        holdsUntilLayout = false
        moving = false
        glyphs = [:]
        sourceGlyphs = [:]
        source = [:]
        shapes = targets()
        taskFrame = frames["root-task-center"]
    }

    func endTransition() {
        if moving { finish() }
    }

    func windowResized() {
        nativeTrailingCenter = nil
        endTransition()
    }

    func updateFrames(_ value: [String: CGRect]) {
        guard frames != value else { return }
        frames = value
        if !moving { finish() }
    }

    func sample(at time: CFTimeInterval, ready: Bool) {
        guard moving else { return }
        guard ready else { previousFrame = nil; return }
        if holdsUntilLayout { finish(); return }
        let last = previousFrame
        previousFrame = time
        guard let last else { return }
        let delta = max(0, time - last)
        elapsed += delta
        let t = min(1, elapsed / 0.24)
        if t == 1 { finish(); return }
        let target = targets()
        let morph = RootToolbarMorph(source: source, target: target)
        shapes = morph.shapes(at: t)
        if let dest = frames["root-task-center"]?.offsetBy(dx: targetOffsetX, dy: 0) {
            taskFrame = startTask?.toward(dest, by: eased(t)) ?? dest
        } else { taskFrame = nil }
        let destination = ToolbarGlyphPose.endpoints(layout, frames: frames, offset: targetOffsetX)
        glyphs = ToolbarGlyphPose.interpolate(from: sourceGlyphs, to: destination, morph: morph, shapes: shapes, progress: t)
        if let taskFrame, sourceGlyphs["root-task-center"] != nil, destination["root-task-center"] != nil {
            glyphs["root-task-center"]?.center = CGPoint(x: taskFrame.midX, y: taskFrame.midY)
        }
    }
}

extension EnvironmentValues {
    @Entry var rootToolbarGlass: RootToolbarGlass? = nil
}

struct RootToolbarLabelMask: ViewModifier {
    @Environment(\.rootToolbarGlass) private var glass

    func body(content: Content) -> some View {
        // Mask only the pixels; the native target remains in the responder and accessibility trees.
        content.mask { Rectangle().fill(.white.opacity(glass?.moving == true ? 0 : 1)) }
    }
}

struct RootToolbarGlassSurface: View {
    let glass: RootToolbarGlass
    let revision: Int
    let taskTitle: String
    let openTasks: () -> Void
    let overflow: SearchToolbarOverflowMenus?
    @Namespace private var namespace

    var body: some View {
        ZStack(alignment: .topLeading) {
            RootToolbarFrameReader(glass: glass, revision: revision, taskTitle: taskTitle, openTasks: openTasks, overflow: overflow)
            GlassEffectContainer(spacing: 8) {
                ZStack(alignment: .topLeading) {
                    ForEach(RootToolbarCapsule.allCases, id: \.self) { group in
                        if !glass.usesNativeGlass, let rect = glass.shapes[group] {
                            Capsule().fill(.clear)
                                .frame(width: rect.width, height: rect.height)
                                .glassEffect(.regular, in: Capsule())
                                .glassEffectID(group, in: namespace)
                                .glassEffectTransition(.identity)
                                .position(x: rect.midX, y: rect.midY)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if glass.moving {
                ForEach(glass.glyphs.keys.sorted(), id: \.self) { item in
                    if let pose = glass.glyphs[item], let rect = glass.shapes[pose.group], let artwork = glass.artwork[item] {
                        artwork
                            .scaleEffect(0.35 + 0.65 * pose.visibility)
                            .opacity(pose.opacity(among: glass.glyphs))
                            .position(pose.center)
                            .mask {
                                Capsule().frame(width: rect.width, height: rect.height)
                                    .position(x: rect.midX, y: rect.midY)
                            }
                            .zIndex(item == "root-task-center" ? 1 : 0)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Read the frames in the same coordinate system used to draw the glass. The
/// display link samples only this window, while moving or settling after layout.
private struct RootToolbarFrameReader: NSViewRepresentable {
    let glass: RootToolbarGlass
    let revision: Int
    let taskTitle: String
    let openTasks: () -> Void
    let overflow: SearchToolbarOverflowMenus?

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) {
        view.glass = glass
        view.taskTitle = taskTitle
        view.openTasks = openTasks
        view.overflow = overflow
        glass.measureVisibleItems = { [weak view] in view?.visibleFrames() ?? [:] }
        view.refresh()
    }
    static func dismantleNSView(_ view: Reader, coordinator: ()) { view.stop() }

    final class Reader: NSView {
        weak var glass: RootToolbarGlass?
        var taskTitle = ""
        var openTasks: (() -> Void)?
        var overflow: SearchToolbarOverflowMenus?
        private var link: CADisplayLink?
        private var pressMonitor: Any?
        private var pressOrigin: String?
        private var hardwarePress = false
        private var windowSize: CGSize?
        private var settling = 0
        private var previousInstalledIDs: Set<String> = []
        private var previousVisibleIDs: Set<String> = []
        private var stableFrames = 0
        private var toolbarViews: Set<ObjectIdentifier> = []
        private var obscured: [NSView: CGFloat] = [:]
        private weak var insertingSearchField: NSSearchField?
        private var hiddenSearchMaterial: NSGlassEffectView?
        private var searchSlot = CGRect.null
        private var updatingNativeVisibility = false
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            let link = window.displayLink(target: self, selector: #selector(frameTick))
            self.link = link
            link.add(to: .main, forMode: .common)
            let center = NotificationCenter.default
            windowSize = window.frame.size
            pressMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
                self?.trackPress(event)
                return event
            }
            center.addObserver(self, selector: #selector(clearPress), name: NSWindow.didResignKeyNotification, object: window)
            center.addObserver(self, selector: #selector(clearPress), name: NSMenu.didEndTrackingNotification, object: nil)
            center.addObserver(self, selector: #selector(startLiveResize), name: NSWindow.willStartLiveResizeNotification, object: window)
            center.addObserver(self, selector: #selector(endLiveResize), name: NSWindow.didEndLiveResizeNotification, object: window)
            center.addObserver(self, selector: #selector(windowResized), name: NSWindow.didResizeNotification, object: window)
            center.addObserver(self, selector: #selector(windowUpdated), name: NSWindow.didUpdateNotification, object: window)
            if let toolbar = window.toolbar {
                center.addObserver(self, selector: #selector(willAddItem(_:)), name: NSToolbar.willAddItemNotification, object: toolbar)
                center.addObserver(self, selector: #selector(refresh), name: NSToolbar.didRemoveItemNotification, object: toolbar)
            }
            center.addObserver(self, selector: #selector(toolbarViewMoved(_:)), name: NSView.frameDidChangeNotification, object: nil)
            center.addObserver(self, selector: #selector(splitResized(_:)), name: NSSplitView.didResizeSubviewsNotification, object: nil)
            refresh()
        }

        // A native item can hold the event in AppKit's tracking loop. Observe
        // its original slot while leaving delivery and the action to AppKit.
        private func trackPress(_ event: NSEvent) {
            if let window, event.window === window, hiddenSearchMaterial != nil,
               event.type == .keyDown || (event.type == .leftMouseDown && searchSlot.contains(event.locationInWindow)) {
                glass?.endTransition()
                showSearchMaterial()
            }
            if event.type == .keyDown { return }
            if event.type == .leftMouseUp { clearPress(); return }
            guard let window, event.window === window, let glass, glass.usesNativeGlass else { clearPress(); return }
            let point = convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown {
                pressOrigin = glass.frames.first { $0.value.contains(point) }?.key
                hardwarePress = NSEvent.pressedMouseButtons & 1 != 0
                if pressOrigin != nil { refresh() }
            }
            guard let id = pressOrigin, let frame = glass.frames[id] else { clearPress(); return }
            glass.pressedItem = frame.contains(point) ? id : nil
        }

        @objc private func clearPress() {
            guard pressOrigin != nil || glass?.pressedItem != nil else { return }
            pressOrigin = nil
            hardwarePress = false
            glass?.pressedItem = nil
        }

        @objc private func startLiveResize() {
            glass?.isLiveResizing = true
            glass?.windowResized()
            refresh()
        }

        @objc private func endLiveResize() {
            glass?.isLiveResizing = false
            refresh()
        }

        @objc private func windowResized() {
            if let size = window?.frame.size, size != windowSize {
                windowSize = size
                glass?.windowResized()
            }
            refresh()
        }

        @objc private func toolbarViewMoved(_ note: Notification) {
            guard let view = note.object as? NSView, toolbarViews.contains(ObjectIdentifier(view)) else { return }
            refresh()
        }

        @objc private func splitResized(_ note: Notification) {
            if (note.object as? NSSplitView)?.window === window { refresh() }
        }

        override func layout() {
            super.layout()
            refresh()
        }

        func stop() {
            clearPress()
            if let pressMonitor { NSEvent.removeMonitor(pressMonitor); self.pressMonitor = nil }
            glass?.isLiveResizing = false
            glass?.taskButton.removeTemporaryPlacement()
            restoreNativeControls(except: [])
            showSearchMaterial()
            releaseInsertingField()
            NotificationCenter.default.removeObserver(self)
            link?.invalidate()
            link = nil
        }

        @objc func refresh() {
            windowUpdated()
            settling = 5
            link?.isPaused = false
        }

        // A newly installed searchable item can acquire its glass after the
        // toolbar notification but before the first display-link sample.
        @objc private func windowUpdated() {
            if let glass, glass.moving { revealNativeControls(window?.toolbar?.items ?? [], beside: glass) }
        }

        @objc private func willAddItem(_ note: Notification) {
            if glass?.moving == true,
               let item = note.userInfo?[NSToolbarUserInfoKey.itemKey] as? NSSearchToolbarItem,
               !item.searchField.isHidden, item.searchField.currentEditor() == nil {
                releaseInsertingField()
                insertingSearchField = item.searchField
                item.searchField.isHidden = true
            }
            refresh()
        }

        private func releaseInsertingField() {
            insertingSearchField?.isHidden = false
            insertingSearchField = nil
        }

        // Native search and the environment label occupy their final slots at once.
        // Bring them into view as the outgoing glass clears those slots. AppKit
        // retains their frames, responders and search interaction throughout.
        private func revealNativeControls(_ items: [NSToolbarItem], beside glass: RootToolbarGlass) {
            guard !updatingNativeVisibility else { return }
            updatingNativeVisibility = true
            defer { updatingNativeVisibility = false }
            var covered: Set<NSView> = []
            var searchMaterial: NSGlassEffectView?
            if glass.moving {
                for item in items where item is NSSearchToolbarItem || item.itemIdentifier.rawValue == "environment-title" {
                    // NSSearchToolbarItem exposes its live field separately and can have a nil view.
                    guard let control = item.view ?? (item as? NSSearchToolbarItem)?.searchField,
                          control.window === window else { continue }
                    let frame = convert(control.convert(control.bounds, to: nil), from: nil)
                    let overlap = glass.shapes.values.filter { $0.maxY > frame.minY && $0.minY < frame.maxY }
                        .map { min($0.maxX, frame.maxX) - max($0.minX, frame.minX) }.max() ?? -12
                    guard overlap > -4 else { continue }
                    if let search = item as? NSSearchToolbarItem, search.searchField.currentEditor() != nil { continue }
                    if item is NSSearchToolbarItem, let surface = nativeGlass(containing: control),
                       !surface.isHidden || hiddenSearchMaterial === surface {
                        // The system glass is composited separately from view opacity.
                        // Its item keeps its measured slot and the same search field.
                        searchMaterial = surface
                        searchSlot = control.convert(control.bounds, to: nil)
                    } else {
                        let original = obscured[control] ?? control.alphaValue
                        obscured[control] = original
                        control.alphaValue = original * max(0.02, min(1, (8 - overlap) / 12))
                        covered.insert(control)
                    }
                }
            }
            if hiddenSearchMaterial !== searchMaterial {
                showSearchMaterial()
                hiddenSearchMaterial = searchMaterial
                searchMaterial?.isHidden = true
            }
            // The field is initially detached when willAddItem fires. Once its
            // own platter is attached, that platter alone owns the handoff.
            if searchMaterial != nil || !glass.moving || insertingSearchField?.window === window {
                releaseInsertingField()
            }
            restoreNativeControls(except: covered)
        }

        private func showSearchMaterial() {
            hiddenSearchMaterial?.isHidden = false
            hiddenSearchMaterial = nil
        }

        private func restoreNativeControls(except covered: Set<NSView>) {
            for (view, alpha) in obscured where !covered.contains(view) {
                view.alphaValue = alpha
                obscured.removeValue(forKey: view)
            }
        }

        @objc private func showTasksFromMenu() {
            // Dismissing the tracking menu can also dismiss a popover opened in
            // that event. Present once AppKit returns to its normal run-loop mode.
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                MainActor.assumeIsolated { self?.openTasks?() }
            }
        }

        private func installTaskMenu(on item: NSToolbarItem) {
            let id = NSUserInterfaceItemIdentifier("root-task-overflow")
            // AppKit may synthesize a simple overflow row that forwards to the
            // toolbar item itself instead of invoking its menu representation.
            let action = #selector(showTasksFromMenu)
            if item.target !== self || item.action != action {
                item.target = self
                item.action = action
            }
            if let existing = item.menuFormRepresentation, existing.identifier == id {
                existing.target = self
                return
            }
            let menuItem = NSMenuItem(title: taskTitle, action: #selector(showTasksFromMenu), keyEquivalent: "")
            menuItem.identifier = id
            menuItem.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
            menuItem.target = self
            item.menuFormRepresentation = menuItem
        }

        private func nativeGlass(containing control: NSView) -> NSGlassEffectView? {
            var ancestor = control.superview
            while let view = ancestor {
                if let glass = view as? NSGlassEffectView { return glass }
                ancestor = view.superview
            }
            return nil
        }

        func visibleFrames() -> [String: CGRect] {
            guard let window, let layout = glass?.layout else { return [:] }
            let bounds = CGRect(origin: .zero, size: window.frame.size)
            var frames: [String: CGRect] = [:]
            for item in window.toolbar?.visibleItems ?? [] {
                let id = item.itemIdentifier.rawValue
                guard layout.group(for: id) != nil, let view = item.view,
                      view.window === window, !view.isHiddenOrHasHiddenAncestor else { continue }
                let rect = view.convert(view.bounds, to: nil)
                if !rect.isEmpty && rect.intersects(bounds) { frames[id] = convert(rect, from: nil) }
            }
            return frames
        }

        @objc private func frameTick() {
            guard let glass, let toolbar = window?.toolbar, toolbar.isVisible else {
                glass?.taskButton.removeTemporaryPlacement()
                glass?.updateFrames([:])
                if let glass, glass.moving { glass.sample(at: CACurrentMediaTime(), ready: false) }
                link?.isPaused = true
                return
            }
            let frames = visibleFrames()
            if let id = pressOrigin {
                if !glass.usesNativeGlass || frames[id] == nil {
                    clearPress()
                } else if hardwarePress, let window {
                    if NSEvent.pressedMouseButtons & 1 == 0 { clearPress() }
                    else {
                        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                        glass.pressedItem = frames[id]?.contains(point) == true ? id : nil
                    }
                }
            }
            let visible = toolbar.visibleItems ?? []
            if let view = visible.first(where: { $0.itemIdentifier.rawValue == "root-task-center" })?.view {
                glass.taskButton.attachToCurrentItem(view)
            } else if !glass.moving {
                glass.taskButton.removeTemporaryPlacement()
            }
            let installed = Set(toolbar.items.map { $0.itemIdentifier.rawValue })
            for item in toolbar.items where !visible.contains(item) {
                if item.itemIdentifier.rawValue == "root-task-center" {
                    installTaskMenu(on: item)
                } else { overflow?.install(on: item) }
            }
            let visibleIDs = Set(visible.map(\.itemIdentifier.rawValue)).intersection(glass.layout?.items ?? [])
            let unchanged = installed == previousInstalledIDs && visibleIDs == previousVisibleIDs && frames == glass.frames
            stableFrames = unchanged ? min(2, stableFrames + 1) : 0
            if !unchanged || toolbarViews.isEmpty {
                // A native search field or category selector can resize its neighbours
                // without changing the window or the installed toolbar items.
                var observed: Set<ObjectIdentifier> = []
                for item in visible {
                    var ancestor = item.view
                    while let view = ancestor, observed.insert(ObjectIdentifier(view)).inserted {
                        view.postsFrameChangedNotifications = true
                        ancestor = view.superview
                    }
                }
                toolbarViews = observed
            }
            if !glass.moving, stableFrames >= 2, let layout = glass.layout, layout.items.isSubset(of: frames.keys),
               let outer = layout.groups.last, outer.id.region == .trailing, let id = outer.items.last,
               let item = visible.first(where: { $0.itemIdentifier.rawValue == id }), let slot = frames[id] {
                if let view = item.view, nativeGlass(containing: view) != nil {
                    glass.recordNativeTrailingCenter(slot.midX)
                }
            }
            previousInstalledIDs = installed
            previousVisibleIDs = visibleIDs
            glass.updateFrames(frames)
            if glass.moving {
                let wanted = glass.layout?.items ?? []
                let measured = frames.count == visibleIDs.count || stableFrames >= 2
                glass.sample(at: CACurrentMediaTime(), ready: wanted.isSubset(of: installed) && measured
                             && (!glass.holdsUntilLayout || stableFrames >= 2))
            }
            revealNativeControls(toolbar.items, beside: glass)
            settling -= 1
            if !glass.moving && !(hardwarePress && pressOrigin != nil) && settling <= 0 { link?.isPaused = true }
        }
    }
}
