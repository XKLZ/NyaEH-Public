import AppKit
import ScreenCaptureKit
@testable import NyaEHCore

@MainActor
extension SearchToolbarProbe {
    /// Samples the complete glass group so the outer margin and the untouched
    /// neighbors stay visible. Every sample uses the same window backing scale.
    func captureToolbarFeedback(home: Bool) async throws {
        let states = folder.appending(path: "feedback")
        try FileManager.default.createDirectory(at: states, withIntermediateDirectories: true)
        try await input.activateSearchTestWindow()
        try await Task.sleep(for: .milliseconds(600))
        let layouts: [SearchResultLayout] = [.card, .row, .expandedRow]
        let ids = home ? ["home-shuffle", "root-task-center"] : layouts.map { "search-layout-" + $0.rawValue }
        for (index, id) in ids.enumerated() {
            if !home { catalog.advancedSearchResultLayout = layouts[(index + 1) % layouts.count] }
            try await Task.sleep(for: .milliseconds(240))
            guard let target = window.toolbar?.visibleItems?.first(where: { $0.itemIdentifier.rawValue == id })?.view else {
                throw TestRuntime.failure("Missing feedback sample " + id)
            }
            // On Home include both singletons in each sample for direct comparison.
            func captureBounds() throws -> CGRect {
                var bounds = CGRect.null
                for member in home ? ids : [id] {
                    var view = window.toolbar?.visibleItems?.first(where: { $0.itemIdentifier.rawValue == member })?.view
                    while let current = view, !(current is NSGlassEffectView) { view = current.superview }
                    guard let glass = view else { throw TestRuntime.failure("Missing settled glass for " + member) }
                    bounds = bounds.union(glass.convert(glass.bounds, to: nil))
                }
                return CGRect(x: bounds.minX, y: window.frame.height - bounds.maxY,
                              width: bounds.width, height: bounds.height).insetBy(dx: -3, dy: -3).integral
            }
            // Read the neutral face near the symbol, clear of the glyph and
            // capsule border. This catches a down event that only lights the
            // whole native group while the pressed segment loses its feedback.
            func faceBrightness(_ image: CGImage) throws -> CGFloat {
                let scale = CGFloat(image.width) / window.frame.width
                let center = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
                let sample = CGRect(x: center.x - 13, y: window.frame.height - center.y - 1,
                                    width: 2, height: 2).applying(.init(scaleX: scale, y: scale)).integral
                guard let pixels = image.cropping(to: sample) else { throw TestRuntime.failure("Missing feedback pixels") }
                let bitmap = NSBitmapImageRep(cgImage: pixels)
                var sum: CGFloat = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let value = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { throw TestRuntime.failure("Unreadable feedback pixel") }
                        sum += value.greenComponent
                    }
                }
                return sum / CGFloat(bitmap.pixelsWide * bitmap.pixelsHigh)
            }
            func save(_ image: CGImage, _ state: String) throws {
                let scale = CGFloat(image.width) / window.frame.width
                let crop = try captureBounds().applying(.init(scaleX: scale, y: scale)).integral
                guard let group = image.cropping(to: crop),
                      let data = NSBitmapImageRep(cgImage: group).representation(using: .png, properties: [:]),
                      let strip = image.cropping(to: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: 52 * scale)) else {
                    throw TestRuntime.failure("Empty " + id + " capture")
                }
                let name = id + "-" + state
                try data.write(to: states.appending(path: name + ".png"))
                let full = states.appending(path: "toolbar")
                try FileManager.default.createDirectory(at: full, withIntermediateDirectories: true)
                try NSBitmapImageRep(cgImage: strip).representation(using: .png, properties: [:])?.write(to: full.appending(path: name + ".png"))
            }
            let normal = try await feedbackImage()
            try save(normal, "normal")
            hover(true, on: target)
            try await Task.sleep(for: .milliseconds(180))
            let hovered = try await feedbackImage()
            try save(hovered, "hover")
            let center = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
            let held = try await heldButtonImage(at: center)
            try save(held, "press")
            let rest = try faceBrightness(normal), hoverLevel = try faceBrightness(hovered), down = try faceBrightness(held)
            try require(rest - hoverLevel > 0.018, "Missing local rollover for \(id): \(rest) → \(hoverLevel)")
            if !home {
                try require(hoverLevel - down > 0.01, "Pressed segment failed to darken for \(id): \(hoverLevel) → \(down)")
            }
            hover(false, on: target)
            if home {
                if id == "root-task-center" {
                    try require(try await presentedPanel("task-center-panel") != nil, "Home task button failed to open its panel")
                    input.click(at: .init(x: 96, y: window.frame.height - 24))
                }
            } else {
                try require(catalog.advancedSearchResultLayout == layouts[index], "Mouse release failed to select " + id)
                try await Task.sleep(for: .milliseconds(220))
                try await save(feedbackImage(), "selected")
            }
        }
        if !home { catalog.advancedSearchResultLayout = .card }
    }

    private func feedbackSource() async throws -> (SCContentFilter, SCStreamConfiguration) {
        let (filter, config) = try await WindowFrames.source(for: window)
        // The pointer can create a tooltip beyond the window edge. Keep the
        // same scale and origin whether a child window is present or not.
        config.width = Int((window.frame.width * window.backingScaleFactor).rounded())
        config.height = Int((window.frame.height * window.backingScaleFactor).rounded())
        config.includeChildWindows = false
        config.ignoreGlobalClipSingleWindow = true
        return (filter, config)
    }

    private func feedbackImage() async throws -> CGImage {
        let (filter, config) = try await feedbackSource()
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch let error as NSError where error.domain == SCStreamErrorDomain && error.code == SCStreamError.Code.internalError.rawValue {
            // The service can briefly reject a new still after releasing the previous one.
            try await Task.sleep(for: .milliseconds(240))
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
    }

    /// A real mouse-down can run a nested AppKit tracking loop. Schedule the
    /// screenshot and release in both modes, scoped to this QA window.
    private func heldButtonImage(at center: NSPoint) async throws -> CGImage {
        let (filter, configuration) = try await feedbackSource()
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: center, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
        }
        let down = event(.leftMouseDown)
        var finished = false
        let image: CGImage = try await withCheckedThrowingContinuation { continuation in
            let photograph: @MainActor () -> Void = {
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
                    if let image { continuation.resume(returning: image) }
                    else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                }
            }
            let lift: @MainActor () -> Void = {
                NSApp.postEvent(event(.leftMouseUp), atStart: false)
                finished = true
            }
            let shot = Timer(timeInterval: 0.16, repeats: false) { _ in MainActor.assumeIsolated(photograph) }
            let release = Timer(timeInterval: 0.45, repeats: false) { _ in MainActor.assumeIsolated(lift) }
            for mode in [RunLoop.Mode.default, .eventTracking] {
                RunLoop.main.add(shot, forMode: mode)
                RunLoop.main.add(release, forMode: mode)
            }
            NSApp.postEvent(down, atStart: false)
        }
        while !finished { try await Task.sleep(for: .milliseconds(16)) }
        try await Task.sleep(for: .milliseconds(120))
        return image
    }
}
