// 本文件持久化标签视觉配置，数据库只保存相对资产路径和裁剪参数。

import Foundation
import GRDB

struct SQLiteTagVisualProfileRepository: TagVisualProfileRepository {
    let dbQueue: any DatabaseWriter

    func profiles(tagIDs: [Tag.DatabaseID]) throws -> [Tag.DatabaseID: TagVisualProfile] {
        guard !tagIDs.isEmpty else {
            return [:]
        }

        return try dbQueue.read { db in
            let placeholders = Array(repeating: "?", count: tagIDs.count).joined(separator: ", ")
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT tag_id, custom_intro, foreground_asset_path, foreground_scale,
                           foreground_offset_x, foreground_offset_y,
                           background_asset_path, background_scale,
                           background_offset_x, background_offset_y,
                           background_color_hex, background_color_source,
                           created_at, updated_at
                    FROM tag_visual_profiles
                    WHERE tag_id IN (\(placeholders))
                    """,
                arguments: StatementArguments(tagIDs)
            )

            return Dictionary(
                uniqueKeysWithValues: rows.map { row in
                    let profile = Self.profile(row: row)
                    return (profile.tagID, profile)
                }
            )
        }
    }

    func profile(tagID: Tag.DatabaseID) throws -> TagVisualProfile? {
        try profiles(tagIDs: [tagID])[tagID]
    }

    func upsert(_ profile: TagVisualProfile) throws -> TagVisualProfile {
        try save(profile, replacing: nil)
    }

    func resourceTags(namespace: String, languageCode: String?) throws -> [TagDisplaySummary] {
        guard namespace == "parody" || namespace == "character" else { return [] }
        let query = SQLiteWorkDetailRepository.tagSummarySQL(
            includesTranslations: languageCode != nil,
            predicate: """
                tags.namespace = ? AND (
                    EXISTS (SELECT 1 FROM book_tags WHERE tag_id = tags.id)
                    OR tag_visual_profiles.foreground_asset_path IS NOT NULL
                    OR tag_visual_profiles.background_asset_path IS NOT NULL
                    OR tag_visual_profiles.custom_intro IS NOT NULL
                    OR tag_visual_profiles.background_color_source = 'manual'
                )
                ORDER BY tag_count DESC, tags.name COLLATE NOCASE, tags.id
                """
        )
        let arguments = StatementArguments([languageCode, namespace].compactMap { $0 })
        return try dbQueue.read { db in
            try Row.fetchAll(db, sql: query, arguments: arguments).map {
                SQLiteWorkDetailRepository.displaySummary(row: $0, prefix: "")
            }
        }
    }

    func commitResource(_ profile: TagVisualProfile, replacing tag: TagDisplaySummary) throws -> TagVisualProfile {
        try save(profile, replacing: tag)
    }

    func isReferenced(relativePath: String) throws -> Bool {
        try dbQueue.read { db in
            try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM tag_visual_profiles
                    WHERE foreground_asset_path = ? COLLATE NOCASE OR background_asset_path = ? COLLATE NOCASE)
                """, arguments: [relativePath, relativePath]) == true
        }
    }

    private func save(_ profile: TagVisualProfile, replacing tag: TagDisplaySummary?) throws -> TagVisualProfile {
        try dbQueue.write { db in
            if let tag {
                guard profile.tagID == tag.id,
                      try Bool.fetchOne(db, sql: """
                        SELECT EXISTS(SELECT 1 FROM tags WHERE id = ? AND namespace = ? AND name = ? AND raw_value = ?)
                        """, arguments: [tag.id, tag.namespace, tag.name, tag.rawValue]) == true,
                      try fetchProfile(db: db, tagID: tag.id)?.updatedAt == tag.visualProfile?.updatedAt
                else { throw ResourceSaveError.conflict }
            }
            let now = Timestamp.nowMilliseconds()
            try db.execute(
                sql: """
                    INSERT INTO tag_visual_profiles (
                        tag_id, custom_intro, foreground_asset_path, foreground_scale,
                        foreground_offset_x, foreground_offset_y,
                        background_asset_path, background_scale,
                        background_offset_x, background_offset_y,
                        background_color_hex, background_color_source,
                        created_at, updated_at
                    )
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(tag_id) DO UPDATE SET
                        custom_intro = excluded.custom_intro,
                        foreground_asset_path = excluded.foreground_asset_path,
                        foreground_scale = excluded.foreground_scale,
                        foreground_offset_x = excluded.foreground_offset_x,
                        foreground_offset_y = excluded.foreground_offset_y,
                        background_asset_path = excluded.background_asset_path,
                        background_scale = excluded.background_scale,
                        background_offset_x = excluded.background_offset_x,
                        background_offset_y = excluded.background_offset_y,
                        background_color_hex = excluded.background_color_hex,
                        background_color_source = excluded.background_color_source,
                        updated_at = MAX(tag_visual_profiles.updated_at + 1, excluded.updated_at)
                    """,
                arguments: [
                    profile.tagID,
                    profile.customIntro,
                    profile.foregroundAssetPath,
                    normalizedScale(profile.foregroundScale),
                    normalizedOffset(profile.foregroundOffsetX),
                    normalizedOffset(profile.foregroundOffsetY),
                    profile.backgroundAssetPath,
                    normalizedScale(profile.backgroundScale),
                    normalizedOffset(profile.backgroundOffsetX),
                    normalizedOffset(profile.backgroundOffsetY),
                    profile.backgroundColorHex,
                    profile.backgroundColorSource.rawValue,
                    profile.createdAt,
                    now
                ]
            )

            guard let saved = try fetchProfile(db: db, tagID: profile.tagID) else { throw ResourceSaveError.conflict }
            return saved
        }
    }

    func clearForegroundAsset(tagID: Tag.DatabaseID) throws -> TagVisualProfile? {
        try dbQueue.write { db in
            let now = Timestamp.nowMilliseconds()
            try db.execute(
                sql: """
                    UPDATE tag_visual_profiles
                    SET foreground_asset_path = NULL,
                        foreground_scale = 1,
                        foreground_offset_x = 0,
                        foreground_offset_y = 0,
                        updated_at = MAX(updated_at + 1, ?)
                    WHERE tag_id = ?
                    """,
                arguments: [now, tagID]
            )

            return try fetchProfile(db: db, tagID: tagID)
        }
    }

    func clearBackgroundAsset(tagID: Tag.DatabaseID) throws -> TagVisualProfile? {
        try dbQueue.write { db in
            let now = Timestamp.nowMilliseconds()
            try db.execute(
                sql: """
                    UPDATE tag_visual_profiles
                    SET background_asset_path = NULL,
                        background_scale = 1,
                        background_offset_x = 0,
                        background_offset_y = 0,
                        updated_at = MAX(updated_at + 1, ?)
                    WHERE tag_id = ?
                    """,
                arguments: [now, tagID]
            )

            return try fetchProfile(db: db, tagID: tagID)
        }
    }

    private static func profile(row: Row) -> TagVisualProfile {
        TagVisualProfile(
            tagID: row["tag_id"],
            customIntro: row["custom_intro"],
            foregroundAssetPath: row["foreground_asset_path"],
            foregroundScale: row["foreground_scale"],
            foregroundOffsetX: row["foreground_offset_x"],
            foregroundOffsetY: row["foreground_offset_y"],
            backgroundAssetPath: row["background_asset_path"],
            backgroundScale: row["background_scale"],
            backgroundOffsetX: row["background_offset_x"],
            backgroundOffsetY: row["background_offset_y"],
            backgroundColorHex: row["background_color_hex"],
            backgroundColorSource: TagVisualBackgroundColorSource(rawValue: row["background_color_source"]) ?? .generated,
            createdAt: row["created_at"],
            updatedAt: row["updated_at"]
        )
    }

    private func fetchProfile(db: Database, tagID: Tag.DatabaseID) throws -> TagVisualProfile? {
        let row = try Row.fetchOne(
            db,
            sql: """
                SELECT tag_id, custom_intro, foreground_asset_path, foreground_scale,
                       foreground_offset_x, foreground_offset_y,
                       background_asset_path, background_scale,
                       background_offset_x, background_offset_y,
                       background_color_hex, background_color_source,
                       created_at, updated_at
                FROM tag_visual_profiles
                WHERE tag_id = ?
                """,
            arguments: [tagID]
        )
        return row.map(Self.profile(row:))
    }

    private func normalizedScale(_ scale: Double) -> Double {
        min(max(scale, 0.4), 4)
    }

    private func normalizedOffset(_ offset: Double) -> Double {
        min(max(offset, -1.5), 1.5)
    }
}
