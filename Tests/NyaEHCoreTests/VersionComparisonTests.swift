import Testing
@testable import NyaEHCore

struct VersionComparisonTests {
    private let localizer = AppLocalizer(language: .en)

    private func book(_ id: Int64, primary: Bool = false) -> LibraryBook {
        LibraryBook(databaseID: id, title: "Atlas", hash: "\(id)", filepath: "/synthetic/\(id).cbz",
                    isPrimaryVersion: primary)
    }

    @Test func missingMetadataIsUnknown() {
        var edition = book(1, primary: true)
        edition.filesize = 100_000
        let comparison = VersionComparison(books: [edition, book(2)], mode: .originalTitle, localizer: localizer)
        #expect(comparison.rows.allSatisfy { !$0.different })
        #expect(comparison.rows.filter { $0.field != .title }.allSatisfy { $0.values.isEmpty })
    }

    @Test func differencesUseLocalBytesAndSeparatePageCounts() {
        var a = book(1, primary: true)
        a.bundleSize = 8_000_001
        a.fileCount = 52
        a.pages = 50
        a.isTranslated = true
        var b = book(2)
        b.bundleSize = 8_000_002
        b.fileCount = 52
        b.pages = 49
        b.versionLabel = "HD"
        let comparison = VersionComparison(books: [a, b], mode: .originalTitle, localizer: localizer)
        #expect(comparison.rows.filter(\.different).map(\.field) == [.translation, .galleryPages, .size, .labels])
        #expect(comparison.rows.first(where: { $0.field == .translation })?.values == [a.id: localizer.string(.yes)])
    }

    @Test func switchingPrimaryReordersOnlyPinnedIdentity() {
        var editions = [book(1), book(2, primary: true), book(3)]
        let before = VersionComparison(books: editions, mode: .originalTitle, localizer: localizer)
        #expect(before.primary?.id == "2")
        #expect(before.others.map(\.id) == ["1", "3"])
        editions[1].isPrimaryVersion = false
        editions[2].isPrimaryVersion = true
        let after = VersionComparison(books: editions, mode: .originalTitle, localizer: localizer)
        #expect(after.primary?.id == "3")
        #expect(after.others.map(\.id) == ["1", "2"])
    }
}
