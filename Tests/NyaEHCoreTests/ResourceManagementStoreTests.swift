import AppKit
import GRDB
import Testing
@testable import NyaEHCore

@MainActor
struct ResourceManagementStoreTests {
    private struct Fixture {
        let service: BookLibraryService
        let profiles: SQLiteTagVisualProfileRepository
        let tags: [TagDisplaySummary]

        init() throws {
            let db = try DatabaseQueue()
            try DatabaseMigrator.nyaeh.migrate(db)
            let root = TestRunResources.directory.appendingPathComponent(UUID().uuidString)
            let books = SQLiteLibraryBookRepository(dbQueue: db)
            let tags = SQLiteTagRepository(dbQueue: db)
            for i in 1...4 {
                let text = "[\"parody:work-\(i)\",\"character:hero\"]"
                let book = try books.insert(LibraryBook(title: "Item \(i)", hash: "hash-\(i)",
                    filepath: "/unmounted-fixture/\(i).cbz", tags: text))
                try tags.rebuildTags(forBookID: #require(book.databaseID), tagsJSON: text)
            }
            try db.write { db in
                try db.execute(sql: """
                    INSERT INTO tag_translations(tag_id,language_code,translated_name,intro)
                    SELECT id, 'zh-Hans', '译名 A', '译文简介' FROM tags WHERE name = 'work-1'
                    """)
            }
            _ = try SQLiteWorkCharacterRepository(dbQueue: db).rebuildIndex()
            profiles = SQLiteTagVisualProfileRepository(dbQueue: db)
            service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                tagRepository: tags, workDetailRepository: SQLiteWorkDetailRepository(dbQueue: db),
                tagVisualProfileRepository: profiles, tagVisualAssetService: TagVisualAssetService(appDataRoot: root))
            self.tags = try service.resourceTags(namespace: "parody", translatesTags: false)
        }

        @MainActor func open(translated: Bool = false) async throws -> ResourceManagementStore {
            let store = ResourceManagementStore(catalog: CatalogStore(service: service))
            store.activate(translatesTags: translated)
            try await ResourceManagementStoreTests.wait { !store.isLoading && !store.isChecking && store.work != nil }
            return store
        }
    }

    private static func wait(_ done: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !done() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(8)) }
        try #require(done())
    }

    @Test func searchAndTranslationFallback() async throws {
        let f = try Fixture()
        let s = try await f.open(translated: true)
        s.query = "译名"
        let tag = try #require(s.rows.first)
        #expect(tag.hasIntro && !tag.hasCustomIntro)
        s.filter = .missingIntro
        #expect(s.rows.isEmpty)
        s.filter = .noCustomIntro
        #expect(s.rows.count == 1)
        s.query = "parody:WORK-1"
        #expect(s.rows.map(\.id) == [tag.id])
        s.select(tag.id)
        s.edit { $0.profile.customIntro = "本地" }
        s.save()
        try await Self.wait { !s.isSaving }
        #expect(s.rows.isEmpty && s.isOutsideFilter)
        #expect(s.draft?.tag.effectiveIntro == "本地")
        s.activate(translatesTags: false)
        try await Self.wait { !s.isLoading }
        #expect(s.draft?.tag.translationIntro == nil)
        #expect(s.draft?.tag.effectiveIntro == "本地")
    }

    @Test func stableNextDespiteResortAndFilterRemoval() async throws {
        let f = try Fixture()
        let store = try await f.open()
        store.sort = .modified
        store.ascending = true
        let ids = store.rows.map(\.id)
        for (i, id) in ids.enumerated() {
            #expect(store.selectedID == id)
            #expect(store.hasNext == (i + 1 < ids.count))
            store.edit { $0.profile.customIntro = "Item \(id)" }
            store.saveAndNext()
            try await Self.wait { !store.isSaving }
            #expect(try f.profiles.profile(tagID: id)?.customIntro == "Item \(id)")
        }
        store.filter = .customized
        store.sort = .name
        store.select(ids[0])
        for (i, id) in ids.enumerated() {
            #expect(store.selectedID == id)
            store.edit { $0.profile.customIntro = nil }
            store.saveAndNext()
            try await Self.wait { !store.isSaving }
            #expect(store.rows.count == ids.count - i - 1)
        }
        #expect(!store.hasNext && store.isOutsideFilter)
    }

    @Test func conflictStopsNavigationAndPreservesEdit() async throws {
        let f = try Fixture()
        let store = try await f.open()
        let id = try #require(store.selectedID)
        store.edit { $0.profile.customIntro = "Draft" }
        _ = try f.profiles.upsert(.init(tagID: id, customIntro: "Other window"))
        store.select(f.tags[1].id)
        try await Self.wait { !store.isSaving }
        #expect(store.hasConflict && store.isDirty)
        #expect(store.selectedID == id && store.errorMessage != nil)
        #expect(store.draft?.profile.customIntro == "Draft")
        #expect(try f.profiles.profile(tagID: id)?.customIntro == "Other window")
        store.revert()
        try await Self.wait { !store.isLoading }
        #expect(store.draft?.profile.customIntro == "Other window")
        #expect(!store.isDirty)
    }

    @Test func relatedCharacterAndFastChangingSelection() async throws {
        let f = try Fixture()
        let store = try await f.open()
        let id = try #require(store.selectedID)
        store.query = "work"
        store.filter = .missingBackground
        let character = try #require(store.work?.characters.first)
        store.edit { $0.profile.customIntro = "From work" }
        store.openCharacter(character)
        try await Self.wait { store.character?.character.id == character.id }
        #expect(store.canGoBack && store.work?.work.id == id && store.query.isEmpty)
        store.edit { $0.profile.customIntro = "Hero" }
        store.goBack()
        try await Self.wait { store.work?.work.id == id && store.section == .works && !store.isLoading }
        #expect(store.draft?.tag.effectiveIntro == "From work")
        #expect(try f.profiles.profile(tagID: character.id)?.customIntro == "Hero")
        #expect(store.query == "work" && store.filter == .missingBackground)
        for tag in f.tags { store.select(tag.id) }
        try await Self.wait { store.work?.work.id == f.tags.last?.id }
        #expect(store.selectedID == f.tags.last?.id && store.character == nil)
    }

    @Test func artworkPreviewAgreesWithCommittedAssetsAndFallsBackWithoutWrites() async throws {
        let fixture = try Fixture()
        let service = fixture.service
        var tag = try #require(fixture.tags.first)
        func png(_ sample: ColorLabSample) throws -> Data {
            let image = try #require(sample.input().images.first)
            return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        }
        var draft = ResourceDraft(tag: tag)
        draft.foreground = .replace(try png(.logo))
        let logoProfile = try service.saveResource(draft)
        let logoRequest = try #require(ArtworkAssetRequest(logoProfile))
        let logo = try #require(await logoRequest.load(service: service))
        #expect(logo.source == .logo)
        #expect(logo.primary == logoProfile.backgroundColorHex)
        let logoURL = try service.tagVisualAssetURL(relativePath: #require(logoProfile.foregroundAssetPath))
        let preview = try ResourceEditorImage(bytes: Data(contentsOf: logoURL), foreground: true, logo: true)
        #expect(logo == preview.palette)
        tag.visualProfile = logoProfile
        var edit = ResourceDraft(tag: tag)
        edit.background = .replace(try png(.scenery))
        let updated = try service.saveResource(edit)
        let request = try #require(ArtworkAssetRequest(updated))
        let background = try #require(await request.load(service: service))
        #expect(background.source == .background)
        #expect(background.primary == updated.backgroundColorHex)
        let url = try service.tagVisualAssetURL(relativePath: #require(updated.backgroundAssetPath))
        let displayed = try ResourceEditorImage(bytes: Data(contentsOf: url), foreground: false)
        #expect(background == displayed.palette)
        #expect(LoadedAssetPalette(request: logoRequest, palette: logo).value(for: request) == nil)
        let failed = try #require(ArtworkAssetRequest(updated, failedBackground: true))
        #expect(await failed.load(service: service) == logo)
        var manual = updated
        manual.backgroundColorSource = .manual
        #expect(ArtworkAssetRequest(manual) == nil)
        #expect(try fixture.profiles.profile(tagID: tag.id) == updated)
    }

    @Test func imagePreparationNavigationAndUndo() async throws {
        let f = try Fixture()
        let store = try await f.open()
        let first = try #require(store.selectedID)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        for x in 0..<8 { for y in 0..<8 { bitmap.setColor(red, atX: x, y: y) } }
        let image = try #require(bitmap.representation(using: .png, properties: [:]))
        store.edit { $0.profile.customIntro = "undo this" }
        store.undo()
        #expect(!store.isDirty)
        store.replaceImage(image, kind: .foreground)
        try await Self.wait { !store.isProcessingImage }
        #expect(store.isDirty)
        store.revert()
        #expect(try f.profiles.profile(tagID: first) == nil)
        store.importImage(kind: .foreground) {
            try await Task.sleep(for: .milliseconds(15))
            return image
        }
        store.select(f.tags[1].id)
        try await Self.wait { !store.isProcessingImage && !store.isSaving }
        #expect(store.selectedID == f.tags[1].id)
        #expect(try f.profiles.profile(tagID: first)?.foregroundAssetPath != nil)
        #expect(!store.isDirty)
        store.edit { $0.profile.customIntro = "Uncommitted" }
        store.recheckImages()
        try await Self.wait { !store.isLoading && !store.isChecking }
        #expect(store.rows.first { $0.id == first }?.foreground == .ready)
        #expect(store.selectedID == f.tags[1].id && store.draft?.profile.customIntro == "Uncommitted")
        store.replaceImage(Data([0]), kind: .foreground)
        store.select(f.tags[2].id)
        try await Self.wait { !store.isProcessingImage }
        #expect(store.selectedID == f.tags[1].id && store.errorMessage != nil)
    }

    @Test func brokenImageIsNotAnEmptySlot() async throws {
        let f = try Fixture()
        _ = try f.profiles.upsert(TagVisualProfile(tagID: f.tags[0].id,
                    foregroundAssetPath: "TagAssets/test/absent.png"))
        let store = try await f.open()
        store.filter = .broken
        #expect(store.rows.map(\.id) == [f.tags[0].id])
        store.filter = .missingLogo
        #expect(store.rows.count == 3)
        store.filter = .complete
        #expect(store.rows.isEmpty)
    }
}
