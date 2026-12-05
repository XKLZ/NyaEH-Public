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
                let timing = to.width >= from.width ? eased(t / 0.38) : eased((t - 0.62) / 0.38)
                rect.size.width = from.width + (to.width - from.width) * timing
                rect.origin.x = trailing - rect.width
            }
            result[id] = rect
        }
        func branches(_ full: Frames, progress: CGFloat) {
            for (id, frame) in full where id.region == .center && !retained.contains(id) {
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
                let start = maxDepth == 1 ? 0 : 0.12 + 0.43 * CGFloat(depth - 1) / CGFloat(maxDepth - 1)
                let end = maxDepth == 1 ? 1 : 0.57 + 0.43 * CGFloat(depth - 1) / CGFloat(maxDepth - 1)
                let p = eased((progress - start) / (end - start))
                let id = ordered[i], rect = full[id]!
                let joint = left ? next.minX + 4 : next.maxX - 4
                if id == .shuffle {
                    let size = rect.height * min(1, p * 1.3)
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

@MainActor @Observable
final class RootToolbarGlass {
    @ObservationIgnored lazy var taskButton = RootTaskButton()
    private(set) var layout: RootToolbarLayout?
    private(set) var frames: [String: CGRect] = [:]
    private(set) var shapes: RootToolbarMorph.Frames = [:]
    private(set) var moving = false
    private(set) var taskFrame: CGRect?
    struct Departure: Identifiable {
        let id: String
        let group: RootToolbarCapsule
        let frame: CGRect
        let image: NSImage
        let taskAnchorX: CGFloat?
    }
    private(set) var departures: [Departure] = []
    @ObservationIgnored var capture: ((Set<String>) -> [String: NSImage])?
    private var source: RootToolbarMorph.Frames = [:]
    private var startTask: CGRect?
    private var previousFrame: CFTimeInterval?
    private var elapsed: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0

    func select(_ next: RootToolbarLayout?, animated: Bool) {
        let old = layout
        guard !animated || old != next else { return }
        source = shapes
        startTask = taskFrame
        previousFrame = nil
        elapsed = 0
        if let next {
            let removed = (old?.items ?? []).subtracting(next.items)
            departures.removeAll { next.items.contains($0.id) || shapes[$0.group] == nil }
            // The toolbar can now install target responders immediately. Retain only pixels for outgoing labels.
            for (id, img) in capture?(removed.subtracting(["home-shuffle", "root-task-center"])) ?? [:] {
                if let group = old?.group(for: id), let rect = frames[id] {
                    departures.removeAll { $0.id == id }
                    departures.append(.init(id: id, group: group, frame: rect, image: img,
                                            taskAnchorX: group == .task ? frames["root-task-center"]?.midX : nil))
                }
            }
            let count = Set(old?.groups.map(\.id) ?? []).symmetricDifference(next.groups.map(\.id)).count
            let multipleGroups = count > 1 || next.groups.count > 3 || (old?.groups.count ?? 0) > 3
            duration = animated ? (multipleGroups ? 0.32 : 0.22) : 0
        }
        layout = next
        moving = next != nil
        if !moving { finish() }
    }

    private func targets() -> RootToolbarMorph.Frames {
        var result: RootToolbarMorph.Frames = [:]
        for group in layout?.groups ?? [] {
            for id in group.items {
                guard let frame = frames[id] else { continue }
                let rect: CGRect
                if id == "root-task-center" || id == "home-shuffle" {
                    rect = CGRect(x: frame.midX - (id == "root-task-center" ? 19 : 18), y: frame.midY - 18, width: 36, height: 36)
                } else {
                    let h = group.id.region == .center ? frame.height : 36
                    rect = CGRect(x: frame.minX, y: frame.midY - h / 2, width: frame.width, height: h)
                }
                result[group.id] = result[group.id]?.union(rect) ?? rect
            }
        }
        return result
    }

    private func finish() {
        moving = false
        departures = []
        source = [:]
        shapes = targets()
        taskFrame = frames["root-task-center"]
    }

    func updateFrames(_ value: [String: CGRect]) {
        guard frames != value else { return }
        frames = value
        if !moving { finish() }
    }

    func sample(at time: CFTimeInterval, ready: Bool) {
        guard moving else { return }
        guard ready else { previousFrame = nil; return }
        guard duration > 0 else { finish(); return }
        let last = previousFrame
        previousFrame = time
        guard let last else { return }
        elapsed += min(1.0 / 30, max(0, time - last))
        let t = min(1, elapsed / duration)
        if t == 1 { finish(); return }
        let target = targets()
        shapes = RootToolbarMorph(source: source, target: target).shapes(at: t)
        if let dest = frames["root-task-center"] {
            taskFrame = startTask?.toward(dest, by: eased(t)) ?? dest
        } else { taskFrame = nil }
    }
}

extension EnvironmentValues {
    @Entry var rootToolbarGlass: RootToolbarGlass? = nil
}

struct RootToolbarLabelMask: ViewModifier {
    @Environment(\.rootToolbarGlass) private var glass
    let item: String

    func body(content: Content) -> some View {
        if let glass {
            content.mask {
                GeometryReader { proxy in
                    if !glass.moving { Rectangle() }
                    else if item != "home-shuffle", item != "root-task-center",
                            let group = glass.layout?.group(for: item), group != .task, let rect = glass.shapes[group], let frame = glass.frames[item] {
                        Capsule().frame(width: rect.width, height: rect.height)
                            .position(x: proxy.size.width / 2 + rect.midX - frame.midX, y: proxy.size.height / 2 + rect.midY - frame.midY)
                    }
                }
            }
        } else { content }
    }
}

struct RootToolbarGlassSurface: View {
    let glass: RootToolbarGlass
    let revision: Int
    let runningTask: Bool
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
                        if let rect = glass.shapes[group] {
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
                ForEach(glass.departures) { label in
                    if let rect = glass.shapes[label.group] {
                        let shift = label.taskAnchorX.flatMap { anchor in glass.taskFrame.map { $0.midX - anchor } } ?? 0
                        let frame = label.frame.offsetBy(dx: shift, dy: 0)
                        Image(nsImage: label.image).resizable()
                            .modifier(GlassLabelPosition(frame: frame, glass: rect))
                    }
                }
                if let rect = glass.shapes[.shuffle] {
                    Image(systemName: "shuffle").font(.system(size: 17))
                        .frame(width: rect.width, height: rect.height).clipShape(Capsule())
                        .position(x: rect.midX, y: rect.midY)
                }
                if let rect = glass.taskFrame {
                    if let group = glass.shapes[.task], let target = glass.frames["root-task-center"] {
                        ForEach(["search-help", "root-settings"], id: \.self) { item in
                            if let frame = glass.frames[item], glass.layout?.group(for: item) == .task {
                                Image(systemName: item == "search-help" ? "questionmark.circle" : "gearshape")
                                    .font(.system(size: 17))
                                    .modifier(GlassLabelPosition(frame: frame.offsetBy(dx: rect.midX - target.midX, dy: 0), glass: group))
                            }
                        }
                    }
                    Image(systemName: runningTask ? "progress.indicator" : "checkmark.circle").font(.system(size: 17))
                        .position(x: rect.midX - 1, y: rect.midY)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct GlassLabelPosition: ViewModifier {
    let frame: CGRect
    let glass: CGRect

    func body(content: Content) -> some View {
        content.frame(width: frame.width, height: frame.height)
            .mask {
                Capsule().frame(width: glass.width, height: glass.height)
                    .position(x: frame.width / 2 + glass.midX - frame.midX,
                              y: frame.height / 2 + glass.midY - frame.midY)
            }
            .position(x: frame.midX, y: frame.midY)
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
        glass.capture = { [weak view] ids in view?.snapshots(ids) ?? [:] }
        view.refresh()
    }
    static func dismantleNSView(_ view: Reader, coordinator: ()) { view.stop() }

    final class Reader: NSView {
        weak var glass: RootToolbarGlass?
        var taskTitle = ""
        var openTasks: (() -> Void)?
        var overflow: SearchToolbarOverflowMenus?
        private var link: CADisplayLink?
        private var settling = 0
        private var previousInstalledIDs: Set<String> = []
        private var previousVisibleIDs: Set<String> = []
        private var stableFrames = 0
        private var toolbarViews: Set<ObjectIdentifier> = []
        private var obscured: [NSView: CGFloat] = [:]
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
            center.addObserver(self, selector: #selector(refresh), name: NSWindow.didResizeNotification, object: window)
            if let toolbar = window.toolbar {
                center.addObserver(self, selector: #selector(refresh), name: NSToolbar.willAddItemNotification, object: toolbar)
                center.addObserver(self, selector: #selector(refresh), name: NSToolbar.didRemoveItemNotification, object: toolbar)
            }
            center.addObserver(self, selector: #selector(toolbarViewMoved(_:)), name: NSView.frameDidChangeNotification, object: nil)
            center.addObserver(self, selector: #selector(splitResized(_:)), name: NSSplitView.didResizeSubviewsNotification, object: nil)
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
            restoreNativeControls(except: [])
            NotificationCenter.default.removeObserver(self)
            link?.invalidate()
            link = nil
        }

        @objc func refresh() {
            settling = 5
            link?.isPaused = false
        }

        func snapshots(_ ids: Set<String>) -> [String: NSImage] {
            var images: [String: NSImage] = [:]
            for item in window?.toolbar?.visibleItems ?? [] where ids.contains(item.itemIdentifier.rawValue) {
                guard let view = item.view, view.window === window, !view.bounds.isEmpty,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let image = NSImage(size: view.bounds.size)
                image.addRepresentation(rep)
                images[item.itemIdentifier.rawValue] = image
            }
            return images
        }

        // Native search and the environment label occupy their final slots at once.
        // Bring them into view as the outgoing glass clears those slots. AppKit
        // retains their frames, responders and search interaction throughout.
        private func revealNativeControls(_ items: [NSToolbarItem], beside glass: RootToolbarGlass) {
            var covered: Set<NSView> = []
            if glass.moving {
                for item in items where item is NSSearchToolbarItem || item.itemIdentifier.rawValue == "environment-title" {
                    // NSSearchToolbarItem exposes its live field separately and can have a nil view.
                    guard let view = item.view ?? (item as? NSSearchToolbarItem)?.searchField,
                          view.window === window else { continue }
                    let frame = convert(view.convert(view.bounds, to: nil), from: nil)
                    let overlap = glass.shapes.values.filter { $0.maxY > frame.minY && $0.minY < frame.maxY }
                        .map { min($0.maxX, frame.maxX) - max($0.minX, frame.minX) }.max() ?? -12
                    guard overlap > -4 else { continue }
                    let original = obscured[view] ?? view.alphaValue
                    obscured[view] = original
                    view.alphaValue = original * max(0.02, min(1, (8 - overlap) / 12))
                    covered.insert(view)
                }
            }
            restoreNativeControls(except: covered)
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

        @objc private func frameTick() {
            guard let glass, let toolbar = window?.toolbar, toolbar.isVisible else {
                glass?.updateFrames([:])
                if let glass, glass.moving { glass.sample(at: CACurrentMediaTime(), ready: false) }
                link?.isPaused = true
                return
            }
            var frames: [String: CGRect] = [:]
            let visible = toolbar.visibleItems ?? []
            let installed = Set(toolbar.items.map { $0.itemIdentifier.rawValue })
            for item in toolbar.items where !visible.contains(item) {
                if item.itemIdentifier.rawValue == "root-task-center" {
                    installTaskMenu(on: item)
                } else { overflow?.install(on: item) }
            }
            var visibleIDs: Set<String> = []
            for item in visible {
                let id = item.itemIdentifier.rawValue
                guard glass.layout?.group(for: id) != nil else { continue }
                visibleIDs.insert(id)
                guard let view = item.view, view.window === window, !view.isHiddenOrHasHiddenAncestor else { continue }
                let rect = view.convert(view.bounds, to: nil)
                if !rect.isEmpty, let window, rect.intersects(CGRect(origin: .zero, size: window.frame.size)) {
                    frames[id] = convert(rect, from: nil)
                }
            }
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
            previousInstalledIDs = installed
            previousVisibleIDs = visibleIDs
            glass.updateFrames(frames)
            if glass.moving {
                let wanted = glass.layout?.items ?? []
                let measured = frames.count == visibleIDs.count || stableFrames >= 2
                glass.sample(at: CACurrentMediaTime(), ready: wanted.isSubset(of: installed) && measured)
            }
            revealNativeControls(visible, beside: glass)
            settling -= 1
            if !glass.moving && settling <= 0 { link?.isPaused = true }
        }
    }
}
