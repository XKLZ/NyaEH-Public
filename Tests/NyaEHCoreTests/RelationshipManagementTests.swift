import SwiftUI
import Synchronization
import Foundation
import GRDB
import Testing
@testable import NyaEHCore

struct RelationshipManagementTests {
    private struct Fixture {
        let db: DatabaseQueue
        let repo: SQLiteRelationshipRepository
        let topics: SQLiteWorkDetailRepository
        let books: SQLiteLibraryBookRepository
        let tags: SQLiteTagRepository
        init() throws {
            let queue = try DatabaseQueue()
            try DatabaseMigrator.nyaeh.migrate(queue)
            db = queue
            repo = .init(dbQueue: queue)
            topics = .init(dbQueue: queue)
            books = .init(dbQueue: queue)
            tags = .init(dbQueue: queue)
        }
        @discardableResult func add(_ title: String, _ raw: String...) throws -> Int64 {
            let json = String(decoding: try JSONEncoder().encode(raw), as: UTF8.self)
            let book = try books.insert(.init(title: title, hash: title, filepath: "/offline/\(title).cbz", tags: json))
            let id = try #require(book.databaseID)
            try tags.rebuildTags(forBookID: id, tagsJSON: json)
            return id
        }
        func id(_ raw: String) throws -> Int64 {
            try #require(try tags.fetchAllTags().first { $0.rawValue == raw }?.id)
        }
        func index() throws { _ = try SQLiteWorkCharacterRepository(dbQueue: db).rebuildIndex() }
        func read(_ space: RelationSpace = .works) throws -> RelationSnapshot { try repo.snapshot(space, language: nil) }
    }

    @Test func artworkUsesOnlyEditionTagsAndNeverClaimsAConflict() throws {
        let f = try Fixture()
        try f.add("anchorA", "parody:a", "character:x", "character:z")
        try f.add("anchorB", "parody:b", "character:x")
        let book = try f.add("edition", "parody:a", "parody:b", "character:x", "artist:one")
        let solo = try f.add("solo", "character:x")
        try f.index()
        let a = try f.id("parody:a")
        let x = try f.id("character:x")
        let repo = SQLiteTagVisualProfileRepository(dbQueue: f.db)
        _ = try repo.upsert(.init(tagID: a, customIntro: "Intro", foregroundAssetPath: "TagAssets/example.png"))
        func read() throws -> BookDetailArtworkSnapshot {
            try f.topics.fetchBookArtwork(bookID: book, languageCode: nil)
        }
        let initial = try read()
        #expect(initial.tags.count == 4)
        #expect(initial.works.count == 2)
        #expect(initial.works.allSatisfy { $0.characters.isEmpty })
        #expect(initial.works.first?.tag.effectiveIntro == "Intro")
        #expect(initial.works.first?.hasArtwork == true)
        #expect(initial.unmatched.map(\.id) == [x])
        try f.repo.apply(f.read().local(.assignment(book: book, character: x), target: a))
        let chosen = try read()
        #expect(chosen.unmatched.isEmpty)
        #expect(chosen.works.first?.characters.first?.claim?.source == .edition)
        #expect(chosen.works.last?.characters.isEmpty == true)
        let only = try f.topics.fetchBookArtwork(bookID: solo, languageCode: nil)
        #expect(only.works.isEmpty)
        #expect(only.unmatched.map(\.id) == [x])
    }

    @Test func creatorAnchorsStayOneRoundAndNeverRewriteCredits() throws {
        let f = try Fixture()
        try f.add("A", "artist:a")
        try f.add("G", "group:g")
        let source = try f.add("joint", "artist:a", "group:g", "artist:b", "group:h")
        try f.add("chain", "artist:b", "group:h", "artist:c", "group:i")
        let p = try RelationPair(f.id("artist:a"), f.id("group:g"))
        let q = try RelationPair(f.id("artist:b"), f.id("group:h"))
        let r = try RelationPair(f.id("artist:c"), f.id("group:i"))
        let data = try f.read(.creators)
        #expect(data.links.isEmpty)
        try f.repo.apply(data.decisions([p], .confirmed))
        let after = try f.read(.creators)
        #expect(after.links[q]?.anchors[source] == [p])
        #expect(after.links[r] == nil)
        #expect(after.linksByTag[q.right] == [q])
        #expect(after.queue == [.link(q)])
        let artist = try #require(try f.topics.fetchCreatorTopic(tagID: p.left, languageCode: nil))
        #expect(artist.overview.count == 2)
        #expect(artist.counterparts.first?.evidence.manual == true)
        try f.repo.apply(after.decisions([q], .excluded))
        #expect(try f.topics.fetchCreatorTopic(tagID: q.right, languageCode: nil)?.counterparts.isEmpty == true)
        try f.repo.apply(f.read(.creators).decisions([q], nil))
        #expect(try f.read(.creators).links[q]?.source == .inferred)
    }

    @Test func competingCreatorProposalsAreGroupedByEdition() throws {
        let f = try Fixture()
        try f.add("direct", "artist:a", "group:g")
        let one = try f.add("one", "artist:a", "group:g", "artist:b", "group:h")
        let two = try f.add("two", "artist:a", "group:g", "artist:b", "group:i")
        let data = try f.read(.creators)
        #expect(Set(data.conflicts.keys) == [one, two])
        #expect(data.queue.count == 2)
        #expect(data.links.count == 1)
    }

    @Test func editionExceptionsExclusionUndoAndStalePreview() throws {
        let f = try Fixture()
        try f.add("first", "parody:a", "character:x")
        try f.add("second", "parody:b", "character:x")
        let one = try f.add("one", "parody:a", "parody:b", "character:x")
        let two = try f.add("two", "parody:a", "parody:b", "character:x")
        try f.index()
        let p = try RelationPair(f.id("parody:a"), f.id("character:x"))
        let before = try f.read()
        #expect(Set(before.conflicts.keys) == [one, two])
        let key = RelationKey.assignment(book: one, character: p.right)
        try f.repo.apply(before.local(key, target: p.left))
        let assigned = try f.read()
        #expect(assigned.conflicts[one] == nil)
        #expect(assigned.conflicts[two] != nil)
        let first = try f.topics.fetchBookArtwork(bookID: one, languageCode: nil)
        let other = try f.topics.fetchBookArtwork(bookID: two, languageCode: nil)
        #expect(first.works.flatMap(\.characters).map(\.id) == [p.right])
        #expect(first.unmatched.isEmpty)
        #expect(other.works.flatMap(\.characters).isEmpty)
        #expect(other.unmatched.map(\.id) == [p.right])
        let section = try f.topics.fetchWorkDetail(parodyTagID: p.left, languageCode: nil)?.section(for: p.right)
        #expect(section?.claimsByBookID[one]?.source == .edition)
        #expect(section?.claimsByBookID[two] == nil)
        #expect(throws: RelationshipError.self) { try f.repo.apply(before.decisions([p], .excluded)) }
        let removal = assigned.decisions([p], .excluded)
        #expect(removal.clearedAssignments == 1)
        try f.repo.apply(removal)
        try f.index()
        let excluded = try f.read()
        #expect(excluded.records[key] == nil)
        #expect(excluded.links[p]?.source == .excluded)
        let updated = try f.topics.fetchBookArtwork(bookID: one, languageCode: nil)
        #expect(updated.works.first { $0.id == p.left }?.characters.isEmpty == true)
        #expect((updated.works.flatMap(\.characters) + updated.unmatched).map(\.id) == [p.right])
        try f.repo.apply(removal.reversed)
        #expect(try f.read().records == assigned.records)
        try f.repo.apply(removal)
        try f.repo.apply(f.read().decisions([p], nil))
        #expect(try f.read().records[key] == nil)
        #expect(try f.read().conflicts[one] != nil)
    }

    @Test func independentTagsAppearWithoutInventingBooksAndBatchIsAtomic() throws {
        let f = try Fixture()
        let id = try f.add("work", "parody:a")
        try f.add("role", "character:x", "character:y")
        let p = try RelationPair(f.id("parody:a"), f.id("character:x"))
        let q = try RelationPair(p.left, f.id("character:y"))
        let data = try f.read()
        try f.repo.apply(data.decisions([p], .confirmed))
        #expect(throws: RelationshipError.self) { try f.repo.apply(data.decisions([p, q], .excluded)) }
        try f.index()
        let snapshot = try f.read()
        #expect(snapshot.links[q] == nil)
        #expect(snapshot.links[p]?.editions.isEmpty == true)
        let work = try #require(try f.topics.fetchWorkDetail(parodyTagID: p.left, languageCode: nil))
        let character = try #require(try f.topics.fetchCharacterDetail(characterTagID: p.right, languageCode: nil))
        #expect(work.additionalCharacters.map(\.id) == [p.right])
        #expect(character.additionalWorks.map(\.id) == [p.left])
        #expect(work.totalBookCount == 1 && work.characters.isEmpty)
        #expect(try f.books.fetch(id: id)?.tags == #"["parody:a"]"#)
        #expect(throws: RelationshipError.self) {
            try f.repo.apply(snapshot.local(.assignment(book: id, character: p.right), target: p.left))
        }
    }

    @MainActor @Test func storeReviewBatchHistoryAndDirection() async throws {
        let f = try Fixture()
        try f.add("seed", "parody:a", "character:x")
        try f.add("guess", "parody:a", "parody:b", "character:x", "character:y")
        try f.add("guess2", "parody:a", "parody:b", "character:x", "character:y")
        try f.index()
        let service = BookLibraryService(bookRepository: f.books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: f.db),
                                         tagRepository: f.tags, workDetailRepository: f.topics)
        let store = RelationshipManagementStore(catalog: CatalogStore(service: service))
        store.selectDirection(.init(space: .works))
        func load() async throws {
            let end = ContinuousClock.now + .seconds(3)
            while store.saving && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(3)) }
            try #require(!store.saving && store.error == nil)
            await store.load(store.read(false))
            await store.project(store.filter)
        }
        try await load()
        store.startReview()
        #expect(store.reviewTotal == 1)
        let p = try RelationPair(f.id("parody:b"), f.id("character:y"))
        #expect(store.currentReview == .link(p))
        #expect(store.data.links[p]?.editions.count == 2)
        store.decidePairs([p], .confirmed)
        try await load()
        #expect(store.currentReview == nil)
        #expect(store.reviewIndex == 1 && store.reviewTotal == 1)
        store.advance(-1)
        #expect(store.browse.tab == .linked)
        store.advance(1)
        store.undo()
        try await load()
        #expect(store.currentReview == .link(p))
        store.finishReview()
        #expect(store.data.links[p]?.source == .inferred)
        store.redo()
        try await load()
        #expect(store.data.links[p]?.source == .manual)
        store.filterSource(.manual)
        #expect(store.browse.source == .manual)
        store.scope(.all)
        #expect(store.browse.source == nil)
        store.query = "parody:a"
        await store.project(store.filter)
        let find = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: 0, context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        #expect(store.handle(find, compact: true))
        #expect(store.browser.listOpen && store.browser.searchExpanded && store.browser.focusRequest != nil)
        store.query = "parody:b"
        store.submitSearch()
        #expect(store.browser.listFocusRequest == nil)
        await store.project(store.filter)
        #expect(store.rows.map(\.id) == [p.left])
        #expect(store.browse.subject == p.left && store.browse.listAnchor == p.left)
        #expect(store.browser.listFocusRequest != nil && !store.browser.listOpen)
        store.selectDirection(.init(space: .works, reverse: true))
        await store.project(store.filter)
        store.select(p.right)
        #expect(store.peers(.linked).map(\.id) == [p.left])
        store.selectDirection(.init(space: .works))
        #expect(store.query == "parody:b")
    }

    @Test func ignoredInferencesAndHiddenEditions() throws {
        let f = try Fixture()
        let seed = try f.add("seed", "parody:a", "character:x")
        let guess = try f.add("guess", "parody:a", "parody:b", "character:x", "character:y")
        try f.index()
        let pair = try RelationPair(f.id("parody:b"), f.id("character:y"))
        let ignore = RelationKey.ignored(book: guess, pair: pair)
        let snapshot = try f.read()
        try f.repo.apply(snapshot.local(ignore, target: pair.left))
        let next = try f.read()
        #expect(next.ignoredByTag[pair.right] == [guess])
        let ignored = try f.topics.fetchBookArtwork(bookID: guess, languageCode: nil)
        #expect(ignored.unmatched.map(\.id) == [pair.right])
        #expect(next.links[pair] == nil)
        try f.repo.apply(next.local(ignore, target: nil))
        #expect(try f.read().links[pair]?.source == .inferred)
        let restored = try f.topics.fetchBookArtwork(bookID: guess, languageCode: nil)
        let character = restored.works.first { $0.id == pair.left }?.characters.first
        #expect(character?.id == pair.right)
        #expect(character?.claim?.source == .automatic)
        try f.db.write { db in try db.execute(sql: "UPDATE library_books SET is_user_hidden = 1 WHERE id = ?", arguments: [seed]) }
        #expect(try f.read().links[pair] == nil)
        #expect(try f.repo.evidence([seed, guess]).map(\.databaseID) == [guess])
        #expect(try f.topics.fetchWorkDetail(parodyTagID: pair.left, languageCode: nil)?.characters.isEmpty == true)
    }

    @Test func rejectsConcurrentChangeDuringBatchUndo() throws {
        let f = try Fixture()
        try f.add("joint", "artist:a", "artist:b", "group:g")
        let p = try RelationPair(f.id("artist:a"), f.id("group:g"))
        let q = try RelationPair(f.id("artist:b"), p.right)
        let batch = try f.read(.creators).decisions([p, q], .confirmed)
        try f.repo.apply(batch)
        try f.repo.apply(f.read(.creators).decisions([q], .excluded))
        #expect(throws: RelationshipError.self) { try f.repo.apply(batch.reversed) }
        let after = try f.read(.creators)
        #expect(after.links[p]?.source == .manual)
        #expect(after.links[q]?.source == .excluded)
    }

    @Test func assignmentBecomesInactiveAfterTagRemoval() throws {
        let f = try Fixture()
        let id = try f.add("cross", "parody:a", "parody:b", "character:x")
        let p = try RelationPair(f.id("parody:a"), f.id("character:x"))
        let key = RelationKey.assignment(book: id, character: p.right)
        let patch = try f.read().local(key, target: p.left)
        try f.repo.apply(patch)
        #expect(try f.read().links[p]?.source == .edition)
        try f.tags.rebuildTags(forBookID: id, tagsJSON: #"["parody:b","character:x"]"#)
        #expect(try f.read().links[p] == nil)
        try f.repo.apply(patch.reversed)
        #expect(throws: RelationshipError.self) { try f.repo.apply(patch) }
    }

    private final class DelayedRead: RelationshipRepository {
        let started = Mutex(false)
        let release = DispatchSemaphore(value: 0)
        let cancelled = Mutex(false)
        func snapshot(_ space: RelationSpace, language: String?) throws -> RelationSnapshot {
            if space == .creators {
                started.withLock { $0 = true }
                _ = release.wait(timeout: .now() + 4)
                if Task.isCancelled { cancelled.withLock { $0 = true } }
            }
            return RelationSnapshot(space: space)
        }
        func evidence(_ ids: [Int64]) throws -> [LibraryBook] { [] }
        func apply(_ patch: RelationPatch) throws { throw RelationshipError.changed }
    }

    @Test @MainActor func supersededReadsAndFailedWritesStayLocal() async throws {
        let f = try Fixture()
        let service = BookLibraryService(bookRepository: f.books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: f.db))
        let delayed = DelayedRead()
        let store = RelationshipManagementStore(catalog: CatalogStore(service: service), repository: delayed)
        let first = Task { await store.load(store.read(false)) }
        defer { delayed.release.signal() }
        let startDeadline = ContinuousClock.now + .seconds(2)
        while !delayed.started.withLock({ $0 }) && ContinuousClock.now < startDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let began = delayed.started.withLock { $0 }
        try #require(began)
        first.cancel()
        store.selectDirection(.init(space: .works))
        await store.load(store.read(false))
        delayed.release.signal()
        await first.value
        let cancelled = delayed.cancelled.withLock { $0 }
        #expect(cancelled)
        #expect(store.data.space == .works && !store.loading && store.error == nil)
        store.adding = true
        store.decidePairs([RelationPair(1, 2)], .confirmed)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.saving && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!store.saving && store.adding && store.error != nil)
        #expect(!store.canUndo && !store.canRedo)
    }

    private struct Credentials: CredentialStore {
        func string(forKey key: String) -> String { "" }
        func set(_ value: String, forKey key: String) {}
        func removeValue(forKey key: String) {}
    }

    @MainActor @Test func sizingAndKeyboardWithoutForegroundWindow() async throws {
        let f = try Fixture()
        try f.add("first", "artist:a", "group:g")
        try f.add("second", "artist:a", "group:h")
        let service = BookLibraryService(bookRepository: f.books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: f.db),
                                         tagRepository: f.tags, workDetailRepository: f.topics)
        let store = RelationshipManagementStore(catalog: CatalogStore(service: service))
        await store.load(store.read(false))
        await store.project(store.filter)
        let ids = store.peers(.linked).map(\.id)
        try #require(ids.count == 2)
        store.toggle(ids[0], ids: ids, flags: [])
        #expect(store.expanded == ids.first)
        store.toggle(ids[1], ids: ids, flags: .shift)
        #expect(store.selection == Set(ids))
        store.toggle(ids[0], ids: ids, flags: .command)
        #expect(store.selection == [ids[1]])
        let selectAll = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        #expect(store.handle(selectAll))
        #expect(store.selection == Set(ids))
        #expect(store.escape())
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        for lang in AppLanguage.concreteLanguages {
            defaults.set([lang.localizationIdentifier!], forKey: "AppleLanguages")
            let prefs = AppPreferences(userDefaults: defaults, credentialStore: Credentials(),
                                       applicationLanguageDefaults: defaults, applicationLanguageDomain: domain)
            for key in L10nKey.allCases where key.rawValue.hasPrefix("rel") {
                #expect(prefs.localizer.string(key) != key.rawValue)
            }
            let host = NSHostingController(rootView: RelationshipManagementView(store: store, preferences: prefs, active: false,
                openBook: { _ in }, openTopic: { _ in }))
            for size in [CGSize(width: 490, height: 460), CGSize(width: 1120, height: 690)] {
                let measured = host.sizeThatFits(in: size)
                #expect(host.view.window == nil)
                #expect(measured == size)
            }
        }
    }

    @Test func v26UpgradeAndRestore() throws {
        let root = TestRunResources.directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent("NyaEH.sqlite").path
        let db = try DatabaseQueue(path: path)
        try DatabaseMigrator.nyaeh.migrate(db, upTo: "v26_custom_tag_intros")
        try db.write { db in
            try db.execute(sql: """
                INSERT INTO tags(id,namespace,name,raw_value,created_at,updated_at) VALUES
                    (1,'artist','a','artist:a',1,1),(2,'group','g','group:g',1,1),
                    (3,'parody','w','parody:w',1,1),(4,'character','x','character:x',1,1);
                INSERT INTO work_character_decisions VALUES (3,4,'confirmed',1);
                """)
        }
        try db.close()
        let manager = try DatabaseManager(path: path)
        let repo = SQLiteRelationshipRepository(dbQueue: manager.dbQueue)
        let backups = LibraryBackupService(databaseManager: manager, appDataURL: root)
        let previous = try #require(try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Backups"),
            includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("preMigration-") })
        #expect(try backups.validate(packageURL: previous).schemaVersion == 26)
        #expect(try repo.snapshot(.works, language: nil).links[RelationPair(3, 4)]?.source == .manual)
        let pair = RelationPair(1, 2)
        let patch = try repo.snapshot(.creators, language: nil).decisions([pair], .confirmed)
        try repo.apply(patch)
        let package = root.appendingPathComponent("Manual.nyaehbackup")
        _ = try backups.export(to: package)
        try repo.apply(patch.reversed)
        _ = try backups.restore(from: package)
        #expect(try repo.snapshot(.creators, language: nil).links[pair]?.source == .manual)
    }
}
