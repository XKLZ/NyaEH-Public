import Foundation

/// Shared by the active topic and the character editor when it inherits a work.
struct ArtworkAssetRequest: Equatable, Sendable {
    let background: String?
    let logo: String?
    let revision: Int64

    init?(_ profile: TagVisualProfile?, failedBackground: Bool = false) {
        guard let profile, profile.backgroundColorSource != .manual else { return nil }
        background = failedBackground ? nil : profile.backgroundAssetPath
        logo = profile.foregroundAssetPath
        revision = profile.updatedAt
        if background == nil && logo == nil { return nil }
    }

    func load(service: BookLibraryService) async -> ArtworkPalette? {
        for (path, source) in [(background, ArtworkSource.background), (logo, .logo)] {
            guard !Task.isCancelled else { return nil }
            guard let path, let url = try? service.tagVisualAssetURL(relativePath: path) else { continue }
            let palette = await ArtworkColorCache.shared.load(.asset(url.path, revision, source)) {
                return {
                    if source == .background {
                        return try? service.tagVisualBackgroundPalette(relativeBackgroundPath: path)
                    }
                    guard let image = try? Data(contentsOf: url) else { return nil }
                    return ArtworkColorEngine.analyzeAsset(image, source: .logo)
                }
            }
            if let palette { return palette }
        }
        return nil
    }
}

struct LoadedAssetPalette {
    let request: ArtworkAssetRequest
    let palette: ArtworkPalette?

    func value(for target: ArtworkAssetRequest?) -> ArtworkPalette? {
        request == target ? palette : nil
    }
}
