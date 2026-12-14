import GRDB
import SwiftUI
import Testing
@testable import NyaEHCore

@Suite(.serialized)
struct HomeShuffleTests {
    private func sample(_ number: Int) -> LibraryBook {
        LibraryBook(databaseID: Int64(number), title: "Sample \(number)", hash: "sample-\(number)",
                    filepath: "/synthetic/\(number).cbz", status: .correct)
    }

    @Test func eligibleVolumesAndAllCoversRespectVisibility() async throws {
        var books = (1...9).map(sample)
        for i in 0...2 {
            books[i].collectionID = 9
            books[i].hiddenBook = true
        }
        books[0].versionGroupID = 7
        books[1].versionGroupID = 7
        books[1].isPrimaryVersion = false
        books[2].readCount = 12
        books[3].isUserHidden = true
        books[4].status = .broken
        books[5].status = .missing
        books[6].exist = false
        books[8].status = .unscanned
        let picker = HomeShufflePicker()
        let result = try await picker.draw(books: books, deleting: [8], seen: [], previous: nil)
        let draw = try #require(result)
        #expect(Set(draw.covers) == ["1", "3", "9"])
        #expect(draw.covers.first == draw.winner)
        let next = try await picker.draw(books: books, deleting: [8], seen: [.version(7), .standalone("9")], previous: "1")
        #expect(next?.winner == "3")
        books[0].isUserHidden = true
        let hidden = try await picker.draw(books: books, deleting: [8], seen: [], previous: nil)
        #expect(Set(hidden?.covers ?? []) == ["3", "9"])
    }

    @Test func emptyAndSingleBookDraws() async throws {
        let picker = HomeShufflePicker()
        let empty = try await picker.draw(books: [sample(1)], deleting: [1], seen: [], previous: nil)
        #expect(empty == nil)
        let single = try await picker.draw(books: [sample(1)], deleting: [], seen: [], previous: nil)
        #expect(single?.covers == ["1"])
        #expect(single?.steps == 0)
    }

    @Test(arguments: [2, 3, 7, 30])
    func cyclesAndLanding(count: Int) async throws {
        let picker = HomeShufflePicker()
        let books = (1...count).map(sample)
        var seen: Set<HomeShuffleSlot> = []
        var previous: String?
        for i in 0...count {
            let result = try await picker.draw(books: books, deleting: [], seen: seen, previous: previous)
            let draw = try #require(result)
            #expect(draw.covers.count == min(12, count))
            #expect(Set(draw.covers).count == draw.covers.count)
            #expect(draw.winner != previous)
            #expect(draw.resetsHistory == (i == count))
            if i < count { #expect(seen.insert(draw.slot).inserted) }
            for size in [CGSize(width: 520, height: 510), CGSize(width: 1100, height: 740)] {
                let layout = HomeShuffleLayout(size)
                let opening = HomeShuffleMotion(round: draw, progress: 0)
                if let previous {
                    let old = try #require(draw.covers.firstIndex(of: previous))
                    #expect(opening.pose(old, in: layout).center == layout.landing)
                    #expect(opening.pose(old, in: layout).opacity == 1)
                }
                let end = HomeShuffleMotion(round: draw, progress: 1)
                #expect(end.pose(0, in: layout).center == layout.landing)
                #expect(end.pose(0, in: layout).opacity == 1)
                #expect(end.pose(0, in: layout).tilt == 0)
                #expect(end.pose(1, in: layout).opacity == 0)
                #expect(CGRect(origin: .zero, size: size).contains(layout.info))
                let cover = CGRect(x: layout.landing.x - layout.cover.width/2, y: layout.landing.y - layout.cover.height/2,
                                   width: layout.cover.width, height: layout.cover.height)
                #expect(!cover.intersects(layout.info))
                #expect(CGRect(origin: .zero, size: size).contains(cover))
                for frame in 0...30 {
                    let motion = HomeShuffleMotion(round: draw, progress: Double(frame) / 30)
                    let visible = draw.covers.indices.filter { motion.pose($0, in: layout).opacity > 0 }
                    #expect(visible.count <= 7)
                    if frame > 0 { #expect(!visible.isEmpty) }
                }
            }
            previous = draw.winner
        }
    }

    @MainActor private func catalog(_ count: Int) throws -> CatalogStore {
        let db = try DatabaseQueue()
        try DatabaseMigrator.nyaeh.migrate(db)
        let books = SQLiteLibraryBookRepository(dbQueue: db)
        for i in 0..<count {
            var book = sample(i + 1)
            book.databaseID = nil
            _ = try books.insert(book)
        }
        let service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                                         tagVisualAssetService: nil, tagTranslationUpdateService: nil, coverCache: nil)
        let store = CatalogStore(service: service)
        store.refresh()
        return store
    }

    @MainActor @Test func sessionSkipsRestartsAndRejectsStaleBooks() async throws {
        let store = try catalog(3)
        let session = HomeShuffleSession()
        session.begin()
        let abandoned = try #require(session.request)
        session.dismiss()
        session.begin()
        let current = try #require(session.request)
        await session.run(abandoned, catalog: store, reduceMotion: false)
        #expect(session.request == current && session.preparing)
        session.finish(in: store)
        await session.run(current, catalog: store, reduceMotion: false)
        let first = try #require(session.round)
        #expect(session.revealed && session.started == nil)
        session.begin()
        let next = try #require(session.request)
        let spin = Task { await session.run(next, catalog: store, reduceMotion: false) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while session.preparing && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!session.preparing)
        let second = try #require(session.round)
        #expect(second.winner != first.winner)
        #expect(!session.revealed && session.started != nil)
        session.finish(in: store)
        #expect(session.revealed && session.round?.winner == second.winner)
        spin.cancel()
        session.begin()
        let third = try #require(session.request)
        await session.run(third, catalog: store, reduceMotion: true)
        await spin.value
        #expect(session.revealed && session.request == third)
        let last = try #require(session.round)
        #expect(Set([first.winner, second.winner, last.winner]).count == 3)
        let book = try #require(session.liveBook(last.winner, in: store))
        store.setUserHidden(true, for: book)
        #expect(session.liveBook(last.winner, in: store) == nil)
        session.invalidate()
        let replacement = try #require(session.request)
        await session.run(replacement, catalog: store, reduceMotion: true)
        #expect(session.round?.covers.contains(last.winner) == false)
        session.dismiss()
        #expect(!session.isPresented && session.round == nil)
        #expect(store.books.allSatisfy { $0.readCount == 0 })
    }

    @MainActor @Test func nativeDiceDrivesAWindowLocalHomeSession() async throws {
        _ = NSApplication.shared
        let store = try catalog(4)
        let home = HomeStore(catalog: store)
        let session = HomeShuffleSession()
        let button = RootToolbarGlass().shuffleButton
        let localizer = AppLocalizer(language: .zhHans)
        func page(active: Bool) -> some View {
            VStack {
                HomeShuffleButton(button: button, title: localizer.string(.homeShuffle), action: session.toggle)
                LibraryHomeView(store: home, shuffle: session, pageIsActive: active, isTagTranslationEnabled: false,
                                titleDisplayMode: .originalTitle, localizer: localizer, onSelect: { _ in },
                                onOpenFavorites: {}, onOpenRecentSearch: { _ in }, onImport: {})
            }
            .environment(\.bookCardCatalog, store)
        }
        let host = NSHostingController(rootView: page(active: true))
        host.sizingOptions = []
        let window = NSWindow(contentRect: .init(x: -10000, y: -10000, width: 940, height: 640),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(.init(width: 940, height: 640))
        defer { window.contentViewController = nil; window.close() }
        func settle(until ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            repeat {
                host.view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(15))
            } while !ready() && ContinuousClock.now < deadline
            try #require(ready())
        }
        try await settle { button.trigger != nil }
        #expect(button.toolTip == "随便看看")
        #expect(NSImage(systemSymbolName: "dice", accessibilityDescription: nil) != nil)
        button.performClick(nil)
        try await settle { session.round != nil }
        session.finish(in: store)
        let picked = try #require(session.round?.winner)
        host.rootView = page(active: false)
        window.setContentSize(.init(width: 520, height: 530))
        try await settle { host.view.frame.width == 520 }
        host.rootView = page(active: true)
        #expect(session.revealed && session.round?.winner == picked)
        button.performClick(nil)
        try await settle { !session.isPresented }
        #expect(!session.isPresented && !window.isVisible)
    }
}
