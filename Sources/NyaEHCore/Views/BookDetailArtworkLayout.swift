import SwiftUI

/// Decide once for the entire cast. The rail always uses the original order,
/// including characters whose image is absent or failed to load.
struct DetailArtworkLayout {
    enum Format { case portraits, names, workOnly }

    let portraitIDs: Set<Tag.DatabaseID>
    let hasLogo: Bool
    let format: Format

    init(work: TagDisplaySummary?, characters: [BookDetailArtworkSnapshot.Character], failures: Set<String>) {
        func canShow(_ tag: TagDisplaySummary) -> Bool {
            guard let path = tag.visualProfile?.foregroundAssetPath, !path.isEmpty else { return false }
            return !failures.contains(tag.foregroundIdentity)
        }
        portraitIDs = Set(characters.compactMap { canShow($0.tag) ? $0.id : nil })
        hasLogo = work.map(canShow) ?? false
        format = characters.isEmpty ? .workOnly : portraitIDs.isEmpty ? .names : .portraits
    }
}

/// Hover never changes the space proposed to either column. Only a wrapping
/// list of pills may grow the card beyond its minimum height.
struct DetailArtworkMetrics {
    let brandWidth: CGFloat
    let castWidth: CGFloat
    let height: CGFloat

    init(width: CGFloat, format: DetailArtworkLayout.Format, hasLogo: Bool, hasIntro: Bool) {
        let width = max(1, width)
        brandWidth = floor(width * 0.34)
        castWidth = width - brandWidth
        switch format {
        case .portraits:
            height = min(296, max(226, round(width * 0.29)))
        case .names:
            height = hasLogo ? 148 : 124
        case .workOnly:
            height = hasIntro ? 154 : hasLogo ? 116 : 86
        }
    }
}
