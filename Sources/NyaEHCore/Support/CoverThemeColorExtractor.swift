import AppKit
import Synchronization

/// Keys use immutable cover paths (content hashes) or revision-specific TagAssets paths.
/// A style change only re-renders the raw colors.
final class ArtworkColorCache: Sendable {
    enum Key: Hashable, Sendable {
        case cover(String)
        case wall([String])
        case asset(String, Int64, ArtworkSource)
    }
    private struct Flight {
        let id = UUID()
        let task: Task<ArtworkPalette?, Never>
        var waiters: Set<UUID> = []
    }
    private struct State {
        var values: [Key: ArtworkPalette] = [:]
        var order: [Key] = []
        var flights: [Key: Flight] = [:]
    }
    static let shared = ArtworkColorCache()
    private static let workers = CoverDecodeScheduler(maxConcurrentDecodes: 2)
    private let state = Mutex(State())
    private let capacity: Int

    init(capacity: Int = 256) { self.capacity = max(1, capacity) }

    func cached(_ key: Key) -> ArtworkPalette? {
        state.withLock { $0.values[key] }
    }

    func load(_ key: Key, prepare: @escaping @Sendable () async -> (@Sendable () -> ArtworkPalette?)) async -> ArtworkPalette? {
        guard !Task.isCancelled else { return nil }
        let waiter = UUID()
        let selection: (ArtworkPalette?, Flight?) = state.withLock { state in
            if let value = state.values[key] { return (value, nil) }
            if state.flights[key] == nil {
                state.flights[key] = Flight(task: Task.detached(priority: .utility) {
                    let operation = await prepare()
                    guard !Task.isCancelled else { return nil }
                    return await Self.workers.run(operation) ?? nil
                })
            }
            state.flights[key]?.waiters.insert(waiter)
            return (nil, state.flights[key])
        }
        guard let flight = selection.1 else { return selection.0 }
        return await withTaskCancellationHandler {
            let result = await flight.task.value
            guard !Task.isCancelled, !flight.task.isCancelled else { return nil }
            state.withLock { state in
                guard state.flights[key]?.id == flight.id else { return }
                state.flights[key] = nil
                if let result {
                    if state.order.count >= capacity { state.values[state.order.removeFirst()] = nil }
                    state.values[key] = result
                    state.order.append(key)
                }
            }
            return result
        } onCancel: {
            let orphan = self.state.withLock { state in
                guard state.flights[key]?.id == flight.id else { return false }
                state.flights[key]?.waiters.remove(waiter)
                guard state.flights[key]?.waiters.isEmpty == true else { return false }
                state.flights[key] = nil
                return true
            }
            if orphan { flight.task.cancel() }
        }
    }

    func waiterCount(_ key: Key) -> Int {
        state.withLock { $0.flights[key]?.waiters.count ?? 0 }
    }

    func removeAll() {
        let tasks = state.withLock { state in
            let tasks = state.flights.values.map(\.task)
            state = State()
            return tasks
        }
        for task in tasks { task.cancel() }
    }
}

enum CoverThemeColorExtractor {
    static let fallbackColor = NSColor.controlAccentColor

    static func themeColor(for book: LibraryBook) -> NSColor {
        book.coverPath.flatMap(themeColor(coverPath:)) ?? fallbackColor
    }

    static func themeColor(coverPath: String) -> NSColor? {
        CoverImageLoader.decode(path: coverPath, maximumPixelSize: 128).flatMap { themeColor(from: $0.image) }
    }

    static func themeColor(from image: NSImage) -> NSColor? {
        ArtworkColorEngine.analyze(image, source: .cover)?.primary.flatMap(NSColor.nyaehColor(hex:))
    }
}

struct CoverThemeColorResolution: Equatable {
    let palette: ArtworkPalette?
    let cacheHit: Bool
    let costMilliseconds: Double
    var color: NSColor {
        palette?.primary.flatMap(NSColor.nyaehColor(hex:)) ?? CoverThemeColorExtractor.fallbackColor
    }
}

final class CoverThemeColorCache: Sendable {
    static let shared = CoverThemeColorCache(cache: .shared)
    typealias Resolver = @Sendable (String) -> String?
    private let resolver: Resolver?
    private let cache: ArtworkColorCache

    init(cache: ArtworkColorCache = ArtworkColorCache(), resolver: Resolver? = nil) {
        self.cache = cache
        self.resolver = resolver
    }

    func cachedPalette(coverPath: String?) -> ArtworkPalette? {
        coverPath.flatMap { cache.cached(.cover($0)) }
    }

    func cachedColor(coverPath: String?) -> NSColor? {
        cachedPalette(coverPath: coverPath)?.primary.flatMap(NSColor.nyaehColor(hex:))
    }

    func fallbackColor(coverPath: String?) -> NSColor {
        cachedColor(coverPath: coverPath) ?? CoverThemeColorExtractor.fallbackColor
    }

    func resolveColor(coverPath: String?) async -> CoverThemeColorResolution {
        let cached = cachedPalette(coverPath: coverPath)
        guard let coverPath, cached == nil else {
            return .init(palette: cached, cacheHit: true, costMilliseconds: 0)
        }
        let start = ContinuousClock.now
        let palette = await cache.load(.cover(coverPath)) { [resolver] in
            if let resolver { return { resolver(coverPath).map(ArtworkPalette.solid) } }
            let cover = await CoverImageLoader.shared.loadedImage(for: coverPath, targetPixelSize: 128)
            return { cover.flatMap { ArtworkColorEngine.analyze($0.image, source: .cover) } }
        }
        let elapsed = start.duration(to: .now).components
        let cost = Double(elapsed.seconds)*1_000 + Double(elapsed.attoseconds)/1e15
        return .init(palette: palette, cacheHit: false, costMilliseconds: cost)
    }

    func removeAll() { cache.removeAll() }
}
