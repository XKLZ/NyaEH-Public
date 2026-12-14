import SwiftUI

/// The visit keeps the ordered candidates independent of the shelf's current page and layout.
struct TopicHeroCoverRequest: Equatable, Sendable {
    private struct Candidate: Equatable, Sendable {
        let path: String
        let hash: String?
    }

    static let limit = 9
    private let candidates: [Candidate]

    init(overview: [WorkTopicBookSlot]) {
        var paths = Set<String>()
        candidates = overview.compactMap { slot in
            guard let path = slot.book.coverPath, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  paths.insert(path).inserted else { return nil }
            let hash = slot.book.coverHash
            return Candidate(path: path, hash: hash?.isEmpty == false ? hash : nil)
        }
    }

    /// Publish the composition and its palette together. A broken file doesn't reserve a tile or its hash.
    func load(using loader: CoverImageLoader = .shared) async -> TopicHeroCoverArtwork? {
        var hashes = Set<String>()
        var covers: [LoadedCoverState] = []
        for candidate in candidates {
            guard !Task.isCancelled else { return nil }
            if let hash = candidate.hash, hashes.contains(hash) { continue }
            // A single remaining cover can occupy the full height, even after other decodes fail.
            guard let cover = await loader.loadedImage(for: candidate.path, targetPixelSize: 512) else { continue }
            if let hash = candidate.hash { hashes.insert(hash) }
            covers.append(cover)
            if covers.count == Self.limit { break }
        }
        guard !covers.isEmpty, !Task.isCancelled else { return nil }
        let ready = covers
        let palette = await ArtworkColorCache.shared.load(.wall(ready.map(\.path))) {
            return { TagVisualAssetService.coverPalette(from: ready) }
        }
        guard !Task.isCancelled else { return nil }
        return TopicHeroCoverArtwork(request: self, covers: covers, palette: palette)
    }
}

struct TopicHeroCoverArtwork: Sendable {
    let request: TopicHeroCoverRequest
    let covers: [LoadedCoverState]
    let palette: TagVisualBackgroundPalette?
}

extension UnifiedTopicVisit {
    /// The subject's overview, never the current filter, supplies the whole visit's color.
    func coverRequest(for location: UnifiedTopicLocation, work: WorkDetail?,
                      privacy: CoverPrivacyMode) -> TopicHeroCoverRequest? {
        guard privacy != .conceal else { return nil }
        if case let .profile(id, _) = location, let creatorDetail, creatorDetail.subject.id == id {
            return TopicHeroCoverRequest(overview: creatorDetail.overview)
        }
        guard let work, location.scope.workID == work.work.id else { return nil }
        if let key = work.work.backgroundIdentity, key != failedWorkBackground { return nil }
        return TopicHeroCoverRequest(overview: work.overviewSlots)
    }

    func coverArtwork(for request: TopicHeroCoverRequest?) -> TopicHeroCoverArtwork? {
        guard let request, coverArtwork?.request == request else { return nil }
        return coverArtwork
    }
}

/// The live page and frozen navigation layer must resolve the same background.
struct TopicBackground: View {
    let palette: TagVisualBackgroundPalette?
    let fallback: String?
    let manual: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.coverPrivacyRule) private var privacy

    init(page: UnifiedTopicSubpage, profile: TagVisualProfile?, portrait: TagVisualBackgroundPalette?,
         covers: TagVisualBackgroundPalette?, characterProfile: TagVisualProfile? = nil,
         workPalette: ArtworkPalette? = nil) {
        if page == .character, characterProfile?.backgroundColorSource == .manual,
           let color = characterProfile?.backgroundColorHex, NSColor.nyaehColor(hex: color) != nil {
            manual = true
            fallback = color
            palette = nil
            return
        }
        fallback = profile?.backgroundColorHex
        if page == .character, let portrait, portrait.isValid {
            manual = false
            palette = portrait
        } else if profile?.backgroundColorSource == .manual, let fallback, NSColor.nyaehColor(hex: fallback) != nil {
            manual = true
            palette = nil
        } else {
            manual = false
            palette = ArtworkColorEngine.workPalette(asset: workPalette, covers: covers)
        }
    }

    var body: some View {
        let colors = palette?.sourceHexColors ?? [fallback ?? ""]
        ZStack {
            WorkDetailMeshBackground(palette: TagVisualAssetService.backgroundMeshPalette(
                palette: palette, fallbackHex: fallback, manual: manual))
                .id(colors)
                .transition(.opacity)
        }
        .animation(privacy.mode == .conceal ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.28), value: colors)
        .ignoresSafeArea()
    }
}

struct TopicHeroCoverLayout {
    static let gap: CGFloat = 8
    static let start: CGFloat = 0.40
    static let fadeEnd: CGFloat = 0.75
    let wall: CGRect
    let rotation: Angle
    let tiles: [CGRect]

    init(size: CGSize, count: Int) {
        let width = size.width * (1 - Self.start)
        let height = size.height
        wall = CGRect(x: size.width - width, y: 0, width: width, height: height)
        let count = min(count, TopicHeroCoverRequest.limit)
        rotation = .degrees(count > 1 ? 12 : 0)
        guard count > 1 else {
            tiles = count == 1 ? [CGRect(origin: .zero, size: wall.size)] : []
            return
        }

        // Size the unrotated mosaic to the inverse-rotated viewport so no bare wedges
        // appear at the corners. An extra row naturally staggers the adjacent seams.
        let cosine = CGFloat(cos(rotation.radians)), sine = CGFloat(sin(rotation.radians))
        let span = width * cosine + height * sine
        let rise = height * cosine + width * sine
        let rows: [Int] = switch count {
        case 2: [1, 1]
        case 3: [1, 2]
        case 4: [2, 2]
        case 5: [2, 3]
        case 6: [2, 2, 2]
        case 7: [2, 3, 2]
        case 8: [3, 2, 3]
        default: [3, 3, 3]
        }
        let gap = Self.gap
        let stepX = (span + gap) / CGFloat(rows.count)
        let shortestColumn = rows.min() ?? 1
        let stagger: CGFloat = count == 2 ? 0.12 : (rows[0] == rows[1] ? 0.25 : 0)
        var frames: [CGRect] = []
        for (column, rowCount) in rows.enumerated() {
            let visibleRows = count == 3 ? rowCount : shortestColumn
            let stepY = (rise + gap) / (CGFloat(visibleRows) - 2 * stagger)
            let offset = (column.isMultiple(of: 2) ? stagger : -stagger) * stepY
            let top = (height - CGFloat(rowCount) * stepY + gap) / 2 + offset
            let left = (width - span) / 2 + CGFloat(column) * stepX
            for row in 0..<rowCount {
                frames.append(CGRect(x: left, y: top + CGFloat(row) * stepY,
                                     width: max(1, stepX - gap), height: max(1, stepY - gap)))
            }
        }
        tiles = frames
    }
}

struct TopicHeroCoverWall: View {
    let covers: [LoadedCoverState]
    let expandedSize: CGSize
    let expansion: CGFloat
    let isOverview: Bool

    @Environment(\.coverPrivacyRule) private var privacy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if privacy.mode != .conceal {
            let layout = TopicHeroCoverLayout(size: expandedSize, count: covers.count)
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(Array(zip(covers, layout.tiles)), id: \.0.path) { cover, tile in
                    artwork(cover.image, in: tile)
                        .position(x: tile.midX, y: tile.midY)
                }
            }
            .frame(width: layout.wall.width, height: layout.wall.height)
            .rotationEffect(layout.rotation)
            .offset(y: reduceMotion ? 0 : -16 * (1 - expansion))
            .frame(width: expandedSize.width, height: expandedSize.height, alignment: .trailing)
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: TopicHeroCoverLayout.start),
                    .init(color: .white.opacity(0.18), location: 0.55),
                    .init(color: .white, location: TopicHeroCoverLayout.fadeEnd)
                ], startPoint: .leading, endPoint: .trailing)
            }
            .saturation(0.85)
            .opacity((scheme == .dark ? 0.72 : 0.78) * expansion)
            // Crossfade the first complete batch and subsequent tab changes, independently
            // of scroll-driven geometry and immediate changes to the privacy rule.
            .animation(.easeInOut(duration: reduceMotion ? 0.12 : 0.24)) { wall in
                wall.opacity(isOverview && !covers.isEmpty ? 1 : 0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func artwork(_ image: NSImage, in tile: CGRect) -> some View {
        let scale = max(tile.width / image.size.width, tile.height / image.size.height)
        let height = image.size.height * scale
        let cover = Image(nsImage: image)
            .resizable()
            .frame(width: image.size.width * scale, height: height)
            .offset(y: (height - tile.height) * 0.18)
        return Group {
            if privacy.mode == .blur {
                // Flatten the protected pixels before glass and window snapshots composite the wall.
                cover.blur(radius: privacy.blurRadius(shortEdge: min(tile.width, tile.height)), opaque: true)
                    .frame(width: tile.width, height: tile.height)
                    .drawingGroup()
            } else {
                cover.frame(width: tile.width, height: tile.height)
            }
        }
        .clipShape(.rect(cornerRadius: covers.count == 1 ? 0 : 6))
    }
}
