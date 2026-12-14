import AppKit
import GRDB
import Testing
@testable import NyaEHCore

@Suite("Resource storage and recovery")
struct ResourcePersistenceTests {
    @Test("A v25 profile keeps its images and geometry through upgrade and pre-migration restore")
    func migration() throws {
        let root = try makeRoot()
        let path = root.appendingPathComponent("NyaEH.sqlite").path
        let legacy = try DatabaseQueue(path: path)
        try DatabaseMigrator.nyaeh.migrate(legacy, upTo: "v25_task_center_runs")
        try legacy.write { db in
            try db.execute(sql: """
                INSERT INTO tags(id, namespace, name, raw_value, created_at, updated_at)
                    VALUES (7, 'parody', 'old', 'parody:old', 1, 1);
                INSERT INTO tag_visual_profiles(tag_id, foreground_asset_path, foreground_scale, created_at, updated_at)
                    VALUES (7, 'TagAssets/parody/old-7/show.png', 1.25, 1, 4);
                """)
        }
        try legacy.close()
        let database = try DatabaseManager(path: path)
        let backups = LibraryBackupService(databaseManager: database, appDataURL: root)
        let profiles = SQLiteTagVisualProfileRepository(dbQueue: database.dbQueue)
        let old = try #require(try profiles.profile(tagID: 7))
        #expect(old.customIntro == nil)
        #expect(old.foregroundAssetPath == "TagAssets/parody/old-7/show.png")
        #expect(old.foregroundScale == 1.25)
        var changed = old
        changed.customIntro = "Edited"
        _ = try profiles.upsert(changed)
        let entries = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Backups"),
                                                                  includingPropertiesForKeys: nil)
        let previous = try #require(entries.first { $0.lastPathComponent.hasPrefix("preMigration-") })
        #expect(try backups.validate(packageURL: previous).schemaVersion == 25)
        _ = try backups.restore(from: previous)
        #expect(try profiles.profile(tagID: 7) == old)
    }

    @Test("Local introductions survive translation refresh across topic, book and resource projections")
    func resourceProjection() throws {
        let f = try Fixture(root: makeRoot())
        let language = EhTagTranslationCache.languageCode
        try f.database.dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO tag_translations(tag_id, language_code, translated_name, intro)
                VALUES (?, ?, '译名', '翻译介绍')
                """, arguments: [f.work.id, language])
            try db.execute(sql: "INSERT INTO work_character_decisions VALUES (?, ?, 'confirmed', 1)",
                           arguments: [f.work.id, f.character.id])
            try db.execute(sql: """
                INSERT INTO tags(namespace, name, raw_value, created_at, updated_at)
                    VALUES ('parody', 'unused', 'parody:unused', 1, 1)
                """)
        }
        var draft = ResourceDraft(tag: f.work)
        draft.profile.customIntro = "  Local work\n"
        _ = try f.service.saveResource(draft)
        var character = ResourceDraft(tag: f.character)
        character.profile.customIntro = "Local character"
        _ = try f.service.saveResource(character)
        try f.database.dbQueue.write { db in try db.execute(sql: "UPDATE tag_translations SET intro = '新版介绍'") }
        let list = try f.service.resourceTags(namespace: "parody", translatesTags: true)
        #expect(list.count == 1)
        let work = try #require(list.first)
        #expect(work.displayText == "译名")
        #expect(work.count == 1)
        #expect(work.translationIntro == "新版介绍")
        #expect(work.effectiveIntro == "Local work")
        let tags = try f.service.displayTags(for: f.book, isTagTranslationEnabled: false)
        #expect(tags.first(where: { $0.id == work.id })?.effectiveIntro == "Local work")
        let topics = SQLiteWorkDetailRepository(dbQueue: f.database.dbQueue)
        let detail = try topics.fetchWorkDetail(parodyTagID: work.id, languageCode: language)
        #expect(detail?.work.effectiveIntro == "Local work")
        #expect(detail?.characters.first?.effectiveIntro == "Local character")
        let peer = try topics.fetchCharacterDetail(characterTagID: f.character.id, languageCode: nil)
        #expect(peer?.character.effectiveIntro == "Local character")
        #expect(peer?.sections.first?.work?.effectiveIntro == "Local work")
        let index = SQLiteWorkCharacterRepository(dbQueue: f.database.dbQueue)
        _ = try index.rebuildIndex()
        #expect(try index.fetchWorks(languageCode: language).first?.tag.effectiveIntro == "Local work")
        #expect(try index.fetchCharacters(parodyTagID: work.id, languageCode: nil).first?.tag.effectiveIntro == "Local character")
        var clear = ResourceDraft(tag: work)
        clear.profile.customIntro = "  "
        _ = try f.service.saveResource(clear)
        #expect(try f.service.resourceTags(namespace: "parody", translatesTags: true).first?.effectiveIntro == "新版介绍")
        #expect(try f.service.resourceTags(namespace: "parody", translatesTags: false).first?.effectiveIntro == nil)
        try f.database.dbQueue.write { db in try db.execute(sql: "DELETE FROM book_tags") }
        #expect(try f.service.resourceTags(namespace: "parody", translatesTags: true).isEmpty)
        #expect(try f.service.resourceTags(namespace: "character", translatesTags: false).first?.count == 0)
    }

    @Test("A failed transaction leaves the prior image, intro and revision intact and removes the new files")
    func rollback() throws {
        let f = try Fixture(root: makeRoot())
        let image = try png()
        var draft = ResourceDraft(tag: f.work)
        draft.foreground = .replace(image)
        draft.profile.customIntro = "Saved"
        let old = try f.service.saveResource(draft)
        let path = try #require(old.foregroundAssetPath)
        let original = try f.service.tagVisualAssetURL(relativePath: path)
        #expect(throws: ResourceSaveError.conflict) { try f.service.saveResource(draft) }
        draft.tag.visualProfile = old
        draft.profile.customIntro = "Pending"
        draft.background = .replace(image)
        try f.database.dbQueue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER reject_asset BEFORE UPDATE ON tag_visual_profiles
                    BEGIN SELECT RAISE(ABORT, 'fault'); END;
                """)
        }
        #expect(throws: DatabaseError.self) { try f.service.saveResource(draft) }
        #expect(try f.service.tagVisualProfile(tagID: f.work.id) == old)
        #expect(try Data(contentsOf: original) == image)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: original.deletingLastPathComponent().deletingLastPathComponent().path)
        #expect(siblings == [original.deletingLastPathComponent().lastPathComponent])
        draft.background = .replace(Data([1, 2, 3]))
        #expect(throws: NyaEHError.self) { try f.service.saveResource(draft) }
        #expect(try Data(contentsOf: original) == image)
    }

    @Test("Concurrent saves of the same revision commit exactly one result")
    func conflict() async throws {
        let f = try Fixture(root: makeRoot())
        let service = f.service
        let work = f.work
        let winners = try await withThrowingTaskGroup(of: String?.self) { group in
            for name in ["left", "right"] {
                group.addTask {
                    var draft = ResourceDraft(tag: work)
                    draft.profile.customIntro = name
                    do { return try service.saveResource(draft).customIntro }
                    catch ResourceSaveError.conflict { return nil }
                }
            }
            var committed: [String] = []
            for try await name in group {
                if let name { committed.append(name) }
            }
            return committed
        }
        #expect(winners.count == 1)
        #expect(try service.tagVisualProfile(tagID: work.id)?.customIntro == winners.first)
    }

    @Test("Replacing and removing a slot reclaims only unreferenced, managed assets")
    func replacement() throws {
        let f = try Fixture(root: makeRoot())
        let image = try png()
        var draft = ResourceDraft(tag: f.work)
        draft.foreground = .replace(image)
        draft.background = .replace(image)
        draft.profile.backgroundColorSource = .manual
        draft.profile.backgroundColorHex = "#102030FF"
        let first = try f.service.saveResource(draft)
        let logo = try f.service.tagVisualAssetURL(relativePath: #require(first.foregroundAssetPath))
        let background = try f.service.tagVisualAssetURL(relativePath: #require(first.backgroundAssetPath))
        let unrelated = logo.deletingLastPathComponent().appendingPathComponent("notes.txt")
        try Data([13]).write(to: unrelated)
        _ = try f.service.saveTagVisualProfile(.init(tagID: f.character.id, foregroundAssetPath: first.foregroundAssetPath))
        draft.tag.visualProfile = first
        draft.background = .remove
        let second = try f.service.saveResource(draft)
        #expect(first.foregroundAssetPath != second.foregroundAssetPath)
        #expect(try Data(contentsOf: logo) == image)
        #expect(!FileManager.default.fileExists(atPath: background.path))
        #expect(try Data(contentsOf: unrelated) == Data([13]))
        #expect(second.backgroundColorHex == "#102030FF")
        #expect(second.backgroundColorSource == .manual)
        let newLogo = try f.service.tagVisualAssetURL(relativePath: #require(second.foregroundAssetPath))
        draft.tag.visualProfile = second
        draft.foreground = .remove
        draft.profile.backgroundColorSource = .generated
        let removed = try f.service.saveResource(draft)
        #expect(!FileManager.default.fileExists(atPath: newLogo.path))
        #expect(removed.foregroundAssetPath == nil)
        #expect(removed.backgroundColorSource == .generated)
    }

    @Test("Repair and image exports retain both revisions, excluding derived files and failing closed on missing images")
    func repairAndExport() throws {
        let f = try Fixture(root: makeRoot())
        var draft = ResourceDraft(tag: f.work)
        let image = try png()
        draft.foreground = .replace(image)
        draft.tag.visualProfile = try f.service.saveResource(draft)
        draft.foreground = .unchanged
        draft.background = .replace(try png())
        draft.profile.customIntro = "Metadata"
        let saved = try f.service.saveResource(draft)
        let logo = try #require(saved.foregroundAssetPath)
        let background = try #require(saved.backgroundAssetPath)
        let backups = LibraryBackupService(databaseManager: f.database, appDataURL: f.root)
        let folder = f.root.appendingPathComponent(logo).deletingLastPathComponent()
        let notes = folder.appendingPathComponent("notes.txt")
        let orphan = folder.appendingPathComponent("bg.jpg")
        try Data([4]).write(to: notes)
        try image.write(to: orphan)
        #expect(try backups.healthCheck().issues.contains { $0.id == "tag-assets" })
        let report = try backups.repairDerivedData(books: [], tagRepository: nil, labelRepository: nil)
        #expect(!report.issues.contains { $0.id == "tag-assets" })
        #expect(try Data(contentsOf: f.root.appendingPathComponent(logo)) == image)
        #expect(try Data(contentsOf: notes) == Data([4]))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        let blur = try f.service.tagVisualHeroBlurAssetURL(relativeBackgroundPath: background)
        #expect(FileManager.default.fileExists(atPath: blur.path))
        let full = try backups.export(to: f.root.appendingPathComponent("full.nyaehbackup"), includeImages: true)
        #expect(full.manifest.includesTagAssets)
        let packagedImage = full.packageURL.appendingPathComponent(background)
        #expect(FileManager.default.fileExists(atPath: packagedImage.path))
        #expect(!FileManager.default.fileExists(atPath: packagedImage.deletingLastPathComponent().appendingPathComponent(blur.lastPathComponent).path))
        _ = try backups.restore(from: full.packageURL)
        #expect(try f.service.tagVisualProfile(tagID: f.work.id) == saved)
        try FileManager.default.removeItem(at: packagedImage)
        #expect(throws: LibraryBackupError.self) { try backups.restore(from: full.packageURL) }
        #expect(FileManager.default.fileExists(atPath: f.root.appendingPathComponent(background).path))
    }

    @Test("Asset paths cannot escape through absolute paths, traversal, or links")
    func invalidPaths() throws {
        let f = try Fixture(root: makeRoot())
        let directory = f.root.appendingPathComponent("TagAssets/parody")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = f.root.appendingPathComponent("Unrelated")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let original = destination.appendingPathComponent("show.png")
        try Data([9]).write(to: original)
        let link = directory.appendingPathComponent("work-\(f.work.id)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
        let relative = "TagAssets/parody/work-\(f.work.id)/show.png"
        for bad in [relative, original.path, "TagAssets/../Unrelated/show.png", "TagAssets//x"] {
            #expect(throws: NyaEHError.self) { try f.service.tagVisualAssetURL(relativePath: bad) }
        }
        var draft = ResourceDraft(tag: f.work)
        draft.foreground = .replace(try png())
        #expect(throws: NyaEHError.self) { try f.service.saveResource(draft) }
        _ = try f.service.saveTagVisualProfile(.init(tagID: f.work.id, foregroundAssetPath: relative))
        let backups = LibraryBackupService(databaseManager: f.database, appDataURL: f.root)
        #expect(throws: LibraryBackupError.self) {
            try backups.export(to: f.root.appendingPathComponent("unsafe.nyaehbackup"), includeImages: true)
        }
        #expect(try Data(contentsOf: original) == Data([9]))
    }

    private func makeRoot() throws -> URL {
        let url = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func png() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 24,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        for row in 0..<24 {
            for column in 0..<24 { bitmap.setColor(red, atX: column, y: row) }
        }
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    private struct Fixture {
        let root: URL
        let database: DatabaseManager
        let service: BookLibraryService
        let book: LibraryBook
        let work: TagDisplaySummary
        let character: TagDisplaySummary

        init(root: URL) throws {
            self.root = root
            database = try DatabaseManager(path: root.appendingPathComponent("NyaEH.sqlite").path)
            let db = database.dbQueue
            let books = SQLiteLibraryBookRepository(dbQueue: db)
            let tags = SQLiteTagRepository(dbQueue: db)
            let text = #"["parody:work","character:hero"]"#
            let book = try books.insert(LibraryBook(title: "Sample", hash: "fixture", filepath: "/sample.cbz", tags: text))
            self.book = book
            try tags.rebuildTags(forBookID: #require(book.databaseID), tagsJSON: text)
            let service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                tagRepository: tags, tagVisualProfileRepository: SQLiteTagVisualProfileRepository(dbQueue: db),
                tagVisualAssetService: TagVisualAssetService(appDataRoot: root))
            self.service = service
            work = try #require(try service.resourceTags(namespace: "parody", translatesTags: false).first)
            character = try #require(try service.resourceTags(namespace: "character", translatesTags: false).first)
        }
    }
}
