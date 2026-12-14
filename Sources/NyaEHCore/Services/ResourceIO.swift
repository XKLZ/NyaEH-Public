import AppKit
import ImageIO

/// Keep synchronous SQLite and image decoding work off the main actor. Checking
/// one row at a time lets the editor's saves and selections preempt an audit.
actor ResourceIO {
    static let shared = ResourceIO()

    func load(service: BookLibraryService, section: ResourceSection, translates: Bool) throws -> [ResourceRow] {
        try Task.checkCancellation()
        return try service.resourceTags(namespace: section.namespace, translatesTags: translates).map(ResourceRow.init)
    }

    func details(service: BookLibraryService, tag: TagDisplaySummary, source: Tag.DatabaseID?,
                 translates: Bool) throws -> (WorkDetail?, CharacterDetail?) {
        try Task.checkCancellation()
        if tag.namespace == "parody" {
            let work = try service.workDetail(parodyTagID: tag.id, isTagTranslationEnabled: translates)
            return (work ?? WorkDetail(work: tag, sections: []), nil)
        }
        let character = try service.characterDetail(characterTagID: tag.id, isTagTranslationEnabled: translates)
        let workID = source ?? character?.sections.compactMap(\.work?.id).first
        try Task.checkCancellation()
        let work = try workID.flatMap { try service.workDetail(parodyTagID: $0, isTagTranslationEnabled: translates) }
        return (work, character ?? CharacterDetail(character: tag, sections: []))
    }

    func inspect(_ row: ResourceRow, service: BookLibraryService) -> ResourceRow {
        func state(_ path: String?) -> ResourceImageState {
            guard let path else { return .missing }
            guard !Task.isCancelled, let url = try? service.tagVisualAssetURL(relativePath: path),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetCount(source) > 0,
                  CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 16,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) != nil, CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
            else { return .broken }
            return .ready
        }
        var item = row
        item.foreground = state(row.tag.visualProfile?.foregroundAssetPath)
        item.background = state(row.tag.visualProfile?.backgroundAssetPath)
        return item
    }

    func drop(service: BookLibraryService, target: TagVisualAssetTarget, kind: TagVisualDropImportKind,
              data: Data) throws -> ResourceDraft {
        let tag = TagDisplaySummary(id: target.tagID, namespace: target.namespace, name: target.name,
                                    rawValue: target.rawValue, displayName: target.name, count: 0,
                                    visualProfile: try service.tagVisualProfile(tagID: target.tagID))
        var draft = ResourceDraft(tag: tag)
        if kind == .foreground {
            draft.setImage(.replace(data), kind: kind)
        } else {
            // Quick background replacement historically keeps the crop.
            draft.background = .replace(data)
        }
        return draft
    }

    func prepare(_ data: Data?, kind: TagVisualDropImportKind?, draft: ResourceDraft,
                 service: BookLibraryService) throws -> ResourceDraft {
        try Task.checkCancellation()
        var result = draft
        if let kind {
            let image = try data.map { try TagVisualAssetService.prepareResourceImage($0, kind: kind) }
            result.setImage(image.map(ResourceImageChange.replace) ?? .remove, kind: kind)
        } else {
            result.profile.backgroundColorSource = .generated
        }
        if result.profile.backgroundColorSource != .manual {
            func color(_ change: ResourceImageChange, _ path: String?, _ source: ArtworkSource) -> String? {
                let image: Data?
                switch change {
                case .unchanged:
                    guard let path, let url = try? service.tagVisualAssetURL(relativePath: path) else { return nil }
                    image = try? Data(contentsOf: url)
                case .remove: return nil
                case let .replace(data): image = data
                }
                return image.flatMap { ArtworkColorEngine.analyzeAsset($0, source: source)?.primary }
            }
            let bg = result.tag.namespace == "parody" ? color(result.background, result.profile.backgroundAssetPath, .background) : nil
            let hex = bg ?? color(result.foreground, result.profile.foregroundAssetPath, result.tag.namespace == "parody" ? .logo : .portrait)
            result.profile.backgroundColorHex = hex ?? TagVisualAssetService.generatedBackgroundHex(
                tagID: result.tag.id, rawValue: result.tag.rawValue)
            result.profile.backgroundColorSource = hex == nil ? .generated : .image
        }
        return result
    }

    func commit(service: BookLibraryService, draft: ResourceDraft) throws -> TagVisualProfile {
        try service.saveResource(draft)
    }
}
