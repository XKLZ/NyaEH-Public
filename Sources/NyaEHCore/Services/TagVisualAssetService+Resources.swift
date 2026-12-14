import AppKit
import Darwin
import Foundation

enum ResourceSaveError: Error, Equatable {
    case conflict
}

extension TagVisualAssetService {
    /// Paths can come from a restored database. A missing component is valid for
    /// a new image, but an existing link (including a dangling one) never is.
    func checkedURL(relativePath: String) throws -> URL {
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 2, components[0] == Self.assetRootDirectoryName,
              !relativePath.utf8.contains(0),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw NyaEHError.tagVisualAssetInvalid }
        var url = appDataRoot
        for (index, component) in components.enumerated() {
            let isFile = index == components.count - 1
            url.appendPathComponent(String(component), isDirectory: !isFile)
            var info = stat()
            if lstat(url.path, &info) != 0 {
                if errno == ENOENT { return resolvedURL(relativePath: relativePath) }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if isFile {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw NyaEHError.tagVisualAssetInvalid }
            } else {
                guard info.st_mode & S_IFMT == S_IFDIR else { throw NyaEHError.tagVisualAssetInvalid }
            }
        }
        return url
    }

    /// The DB transaction publishes new immutable image paths. Until it commits
    /// the old profile and every file it references remain usable by readers.
    func save(_ draft: ResourceDraft, repository: TagVisualProfileRepository) throws -> TagVisualProfile {
        let tag = draft.tag
        guard tag.id == draft.profile.tagID, tag.namespace == "parody" || tag.namespace == "character",
              tag.namespace == "parody" || draft.background == .unchanged
        else { throw ResourceSaveError.conflict }
        let target = relativeDirectoryPath(namespace: tag.namespace, name: tag.name, tagID: tag.id)
        let revision = target + "/" + UUID().uuidString
        try fileManager.createDirectory(at: appDataRoot, withIntermediateDirectories: true)
        return try BackupInventory.withExclusiveAccess(root: appDataRoot) {
            try Task.checkCancellation()
            let previous = try repository.profile(tagID: tag.id)
            guard previous?.updatedAt == tag.visualProfile?.updatedAt else { throw ResourceSaveError.conflict }
            var profile = draft.profile
            let intro = profile.customIntro?.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.customIntro = intro?.isEmpty == false ? intro : nil
            var storedColors = [String: String]()
            var createdRevision = false
            var committed = false
            defer {
                if createdRevision && !committed { discardRevision(revision) }
            }

            func store(_ change: ResourceImageChange, kind: TagVisualDropImportKind, existing: String?) throws -> String? {
                switch change {
                case .unchanged: return existing
                case .remove: return nil
                case .replace(let data):
                    let encoded = try Self.prepareResourceImage(data, kind: kind)
                    let background = kind == .background
                    let filename = background ? Self.backgroundFilename(for: encoded) : Self.foregroundFilename
                    if !createdRevision {
                        let folder = try checkedURL(relativePath: revision + "/" + filename).deletingLastPathComponent()
                        try fileManager.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
                        createdRevision = true
                    }
                    let stored = try storeEncodedImage(data: encoded, directoryRelativePath: revision, filename: filename,
                        refreshHeroBlurCache: background, foregroundSource: tag.namespace == "parody" ? .logo : .portrait,
                        removesBackgroundSiblings: false)
                    storedColors[stored.relativePath] = stored.themeColorHex
                    return stored.relativePath
                }
            }
            profile.foregroundAssetPath = try store(draft.foreground, kind: .foreground, existing: previous?.foregroundAssetPath)
            profile.backgroundAssetPath = try store(draft.background, kind: .background, existing: previous?.backgroundAssetPath)
            if draft.foreground == .remove {
                profile.foregroundScale = 1
                profile.foregroundOffsetX = 0
                profile.foregroundOffsetY = 0
            }
            if draft.background == .remove {
                profile.backgroundScale = 1
                profile.backgroundOffsetX = 0
                profile.backgroundOffsetY = 0
            }
            if profile.backgroundColorSource != .manual {
                let candidates = [tag.namespace == "parody" ? profile.backgroundAssetPath : nil, profile.foregroundAssetPath]
                let imageColor = candidates.lazy.compactMap { path -> String? in
                    guard let path else { return nil }
                    if let hex = storedColors[path] { return hex }
                    if path == profile.backgroundAssetPath,
                       let palette = try? backgroundPalette(relativeBackgroundPath: path) { return palette.primary }
                    guard let url = try? checkedURL(relativePath: path), let image = try? Data(contentsOf: url) else { return nil }
                    let source: ArtworkSource = path == profile.backgroundAssetPath ? .background : (tag.namespace == "parody" ? .logo : .portrait)
                    return ArtworkColorEngine.analyzeAsset(image, source: source)?.primary
                }.first
                profile.backgroundColorHex = imageColor ?? Self.generatedBackgroundHex(tagID: tag.id, rawValue: tag.rawValue)
                profile.backgroundColorSource = imageColor == nil ? .generated : .image
            }
            try Task.checkCancellation()
            let result = try repository.commitResource(profile, replacing: tag)
            committed = true
            if previous?.foregroundAssetPath != result.foregroundAssetPath {
                retire(previous?.foregroundAssetPath, from: target, repository: repository)
            }
            if previous?.backgroundAssetPath != result.backgroundAssetPath {
                retire(previous?.backgroundAssetPath, from: target, repository: repository)
            }
            return result
        }
    }

    // Do not recursively delete a folder from the DB. Only remove known filenames
    // from this tag's old layout or one of its own generated revision directories.
    private func retire(_ path: String?, from target: String, repository: TagVisualProfileRepository) {
        guard let path, path.hasPrefix(target + "/") else { return }
        let suffix = path.dropFirst(target.count + 1).split(separator: "/", omittingEmptySubsequences: false)
        guard suffix.count == 1 || (suffix.count == 2 && UUID(uuidString: String(suffix[0])) != nil),
              let filename = suffix.last.map(String.init), Self.imageNames.contains(filename),
              (try? repository.isReferenced(relativePath: path)) == false,
              let url = try? checkedURL(relativePath: path) else { return }
        unlink(url.path)
        let folder = (path as NSString).deletingLastPathComponent
        if filename != Self.foregroundFilename {
            for name in Self.derivedNames {
                let cache = folder + "/" + name
                if (try? repository.isReferenced(relativePath: cache)) == false,
                   let cacheURL = try? checkedURL(relativePath: cache) { unlink(cacheURL.path) }
            }
        }
        if suffix.count == 2 { rmdir(url.deletingLastPathComponent().path) }
    }

    private static let imageNames = [foregroundFilename, backgroundFilename, legacyBackgroundFilename]
    static let derivedNames = [heroBlurBackgroundFilename, backgroundPaletteFilename]

    static func isManagedImageOrCache(_ relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 4 || (parts.count == 5 && UUID(uuidString: String(parts[3])) != nil),
              parts[0] == assetRootDirectoryName, parts[1] == "parody" || parts[1] == "character",
              let separator = parts[2].lastIndex(of: "-"),
              Int64(parts[2][parts[2].index(after: separator)...]) != nil,
              let file = parts.last.map(String.init) else { return false }
        return imageNames.contains(file) || derivedNames.contains(file)
    }

    private func discardRevision(_ revision: String) {
        for name in Self.imageNames + Self.derivedNames {
            if let url = try? checkedURL(relativePath: revision + "/" + name) { unlink(url.path) }
        }
        rmdir(appDataRoot.appendingPathComponent(revision).path)
    }
}
