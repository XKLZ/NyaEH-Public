import AppKit
import ScreenCaptureKit
import CoreImage
import ImageIO

/// All lookups start at the tested NSWindow and use its in-process AppKit accessibility objects.
@MainActor
struct WindowInput {
    let window: NSWindow
    private static let probeMotion = 7513

    /// A window-local test pointer is independent of the desktop pointer. AppKit can
    /// enqueue movements of the latter on redraw even without a physical mouse move.
    func isolatePointerPath(_ skipped: @escaping () -> Void) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited]) { event in
            guard event.window === window, event.eventNumber != Self.probeMotion else { return event }
            skipped()
            return nil
        }
    }

    private func value(_ node: NSObject, _ selector: String) -> AnyObject? {
        let selector = NSSelectorFromString(selector)
        guard node.responds(to: selector) else { return nil }
        return node.perform(selector)?.takeUnretainedValue()
    }

    func elements(_ node: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 32 else { return [] }
        let children = value(node, "accessibilityChildren") as? [NSObject] ?? []
        return [node] + children.flatMap { elements($0, depth: depth + 1) }
    }

    func strings(_ node: NSObject) -> [String] {
        ["accessibilityIdentifier", "accessibilityLabel", "accessibilityTitle", "accessibilityHelp", "accessibilityValue"]
            .compactMap { value(node, $0) as? String }.filter { !$0.isEmpty }
    }

    func help(_ node: NSObject) -> String? { value(node, "accessibilityHelp") as? String }

    func isButton(_ node: NSObject) -> Bool { value(node, "accessibilityRole") as? String == "AXButton" }

    func isEnabled(_ node: NSObject) -> Bool? {
        let selector = NSSelectorFromString("isAccessibilityEnabled")
        guard node.responds(to: selector) else { return nil }
        typealias ReadEnabled = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(node.method(for: selector), to: ReadEnabled.self)(node, selector)
    }

    func find(_ target: String, prefix: Bool = false, role: String? = nil) -> NSObject? {
        elements(window).last { node in
            (role == nil || value(node, "accessibilityRole") as? String == role)
                && strings(node).contains { prefix ? $0.hasPrefix(target) : $0 == target }
        }
    }

    func frame(_ node: NSObject) -> CGRect {
        let selector = NSSelectorFromString("accessibilityFrame")
        guard node.responds(to: selector) else { return .zero }
        typealias Frame = @convention(c) (NSObject, Selector) -> CGRect
        return unsafeBitCast(node.method(for: selector), to: Frame.self)(node, selector)
    }

    func press(_ node: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard node.responds(to: selector) else { return false }
        typealias Press = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(node.method(for: selector), to: Press.self)(node, selector)
    }

    func click(at local: CGPoint, queued: Bool = false) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0)!
        }
        if queued {
            // SwiftUI gesture tracking reads NSWindow.currentEvent. Let AppKit install
            // both events in order on this window, even after a navigation transition.
            NSApp.postEvent(event(.leftMouseDown), atStart: false)
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
        } else {
            // Synchronous native menu tracking needs an already queued mouse-up.
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            NSApp.sendEvent(event(.leftMouseDown))
        }
    }

    func key(_ code: UInt16, characters: String, flags: NSEvent.ModifierFlags = [], ignoringModifiers: String? = nil, throughApplication: Bool = false) {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: ignoringModifiers ?? characters, isARepeat: false, keyCode: code)!
            if throughApplication { NSApp.sendEvent(event) }
            else { window.sendEvent(event) }
        }
    }

    func movePointer(to screenPoint: CGPoint) {
        let event = NSEvent.mouseEvent(with: .mouseMoved, location: window.convertPoint(fromScreen: screenPoint),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: Self.probeMotion, clickCount: 0, pressure: 0)!
        NSApp.sendEvent(event)
        // AppKit normally generates tracking callbacks from the WindowServer's pointer.
        // Deliver that part of the event to the actual registered owners in this window.
        guard let root = window.contentView else { return }
        let location = root.convert(event.locationInWindow, from: nil)
        for area in root.trackingAreas where area.options.contains(.mouseMoved) {
            let rect = area.options.contains(.inVisibleRect) ? root.bounds : area.rect
            guard rect.contains(location), let owner = area.owner as? NSView, owner.window === window else { continue }
            owner.mouseMoved(with: event)
        }
    }

    func scroll(_ view: NSScrollView, vertical: Int32, horizontal: Int32 = 0) {
        precondition(view.window === window)
        // Constructing a wheel payload is local. Deliver it to this scroll view's responder directly.
        let payload = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: vertical, wheel2: horizontal, wheel3: 0)!
        payload.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        view.scrollWheel(with: NSEvent(cgEvent: payload)!)
    }

    /// Use a window-addressed event envelope so AppKit chooses the scroll responder
    /// underneath this point, including local monitors and SwiftUI's pinned header.
    func wheel(at screen: CGPoint, vertical: Int32 = 0, horizontal: Int32 = 0, lines: Bool = false) throws {
        let local = window.convertPoint(fromScreen: screen)
        guard let root = window.contentView,
              root.hitTest(root.superview?.convert(local, from: nil) ?? local)?.window === window,
              let envelope = NSEvent.mouseEvent(with: .mouseMoved, location: local, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: Self.probeMotion, clickCount: 0, pressure: 0)?.cgEvent?.copy(),
              let wheel = CGEvent(scrollWheelEvent2Source: nil, units: lines ? .line : .pixel, wheelCount: 2,
                wheel1: vertical, wheel2: horizontal, wheel3: 0) else {
            throw NSError(domain: "WindowInput", code: 1, userInfo: [NSLocalizedDescriptionKey: "No window hit at \(screen)"])
        }
        envelope.type = .scrollWheel
        for field: CGEventField in [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
                                     .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
                                     .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
            envelope.setIntegerValueField(field, value: wheel.getIntegerValueField(field))
        }
        envelope.setIntegerValueField(.scrollWheelEventIsContinuous, value: lines ? 0 : 1)
        guard let event = NSEvent(cgEvent: envelope), event.window === window,
              hypot(event.locationInWindow.x - local.x, event.locationInWindow.y - local.y) < 2 else {
            throw NSError(domain: "WindowInput", code: 2, userInfo: [NSLocalizedDescriptionKey: "Wheel lost window or location at \(local)"])
        }
        NSApp.sendEvent(event)
    }

    func hitScrollViews(at screen: CGPoint) -> [NSScrollView] {
        guard let content = window.contentView, let parent = content.superview else { return [] }
        var view = content.hitTest(parent.convert(window.convertPoint(fromScreen: screen), from: nil))
        var result: [NSScrollView] = []
        while let current = view {
            if let scroll = current as? NSScrollView { result.append(scroll) }
            view = current.superview
        }
        return result
    }

    func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
    var mainScroll: NSScrollView? {
        guard let root = window.contentView else { return nil }
        func verticallyScrollable(_ v: NSScrollView) -> Bool {
            v.bounds.width > 420 && (v.documentView?.bounds.height ?? 0) > v.bounds.height + 20
        }
        // The underlying work/category route can remain mounted with the same width.
        let point = CGPoint(x: root.bounds.width * 0.75, y: root.bounds.midY)
        var hit = root.hitTest(root.convert(point, to: root.superview))
        while let view = hit {
            if let scroll = view as? NSScrollView, verticallyScrollable(scroll) { return scroll }
            hit = view.superview
        }
        return views(root).compactMap { $0 as? NSScrollView }.last(where: verticallyScrollable)
    }
}

/// Only the calling application's window is a capture source. Frames are written on the serial sample queue.
final class WindowFrames: NSObject, SCStreamOutput {
    private let queue = DispatchQueue(label: "dev.gazelee.NyaEH.qa.character-frames")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let folder: URL
    private var index = 0
    private var stream: SCStream?

    private let topStripHeight: CGFloat?

    init(folder: URL, topStripHeight: CGFloat? = nil) throws {
        self.topStripHeight = topStripHeight
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    @MainActor
    static func source(for window: NSWindow) async throws -> (SCContentFilter, SCStreamConfiguration) {
        try await source(for: CGWindowID(window.windowNumber), size: window.frame.size)
    }

    private static func source(for id: CGWindowID, size: CGSize) async throws -> (SCContentFilter, SCStreamConfiguration) {
        let own = try await SCShareableContent.currentProcess
        guard let match = own.windows.first(where: { $0.windowID == id })
        else { throw CocoaError(.fileReadNoSuchFile) }
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        return (SCContentFilter(desktopIndependentWindow: match), config)
    }

    @MainActor
    static func image(_ window: NSWindow) async throws -> CGImage {
        let (filter, config) = try await source(for: window)
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    @MainActor
    static func photograph(_ window: NSWindow, to url: URL) async throws {
        let image = try await image(window)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
    }

    /// The menu runs a nested AppKit event loop. Capture its host with its child windows on an independent task.
    static func photographTrackingMenu(hostID: CGWindowID, size: CGSize, to url: URL) async throws {
        let (filter, config) = try await source(for: hostID, size: size)
        config.includeChildWindows = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }

    /// The synthetic current portrait wears a turquoise coat. Waiting for its
    /// pixels distinguishes the finished first frame from the initial text fallback.
    @MainActor
    static func showsFixturePortrait(_ window: NSWindow, portrait: CGRect) async throws -> Bool {
        let avatar = CGRect(x: portrait.minX - window.frame.minX, y: window.frame.maxY - portrait.maxY,
                            width: portrait.width, height: portrait.height)
        guard let crop = try await image(window).cropping(to: avatar) else { return false }
        let bitmap = NSBitmapImageRep(cgImage: crop)
        for y in stride(from: 3, to: bitmap.pixelsHigh - 3, by: 3) {
            for x in stride(from: 3, to: bitmap.pixelsWide - 3, by: 3) {
                if let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   pixel.greenComponent - pixel.redComponent > 0.22,
                   pixel.blueComponent - pixel.redComponent > 0.18 { return true }
            }
        }
        return false
    }

    @MainActor
    func start(_ window: NSWindow, framesPerSecond: Int32 = 30) async throws {
        let (filter, config) = try await Self.source(for: window)
        config.minimumFrameInterval = CMTime(value: 1, timescale: framesPerSecond)
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async throws {
        try await stream?.stopCapture()
        let folder = folder
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                do { try Self.writeRecording(in: folder); done.resume() }
                catch { done.resume(throwing: error) }
            }
        }
    }

    private static func writeRecording(in folder: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let times = files.compactMap { Double($0.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? "") }
        let url = folder.appending(path: "recording.gif")
        guard files.count >= 2, times.count == files.count,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, files.count, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (i, file) in files.enumerated() {
            guard let frame = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw CocoaError(.fileReadCorruptFile) }
            let delay = i + 1 < times.count ? max(0.02, times[i+1] - times[i]) : 0.7
            CGImageDestinationAddImageFromSource(dest, frame, 0,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, index < (topStripHeight == nil ? 150 : 600), let pixels = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        let input = CIImage(cvPixelBuffer: pixels)
        let crop = topStripHeight.map { input.extent.divided(atDistance: $0, from: .maxYEdge).slice } ?? input.extent
        guard let image = context.createCGImage(input, from: crop) else { return }
        index += 1
        let file = folder.appending(path: String(format: "%03d-%.3f.jpg", index, sample.presentationTimeStamp.seconds))
        if let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            CGImageDestinationFinalize(dest)
        }
    }
}
