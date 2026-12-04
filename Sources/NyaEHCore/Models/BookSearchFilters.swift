import Foundation

/// A saved search describes calendar days, including when it is reopened in another time zone.
struct SearchDay: Codable, Hashable, Sendable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    init(_ date: Date, timeZone: TimeZone = .current) {
        let calendar = Self.calendar(in: timeZone)
        year = calendar.component(.year, from: date)
        month = calendar.component(.month, from: date)
        day = calendar.component(.day, from: date)
    }

    func interval(in timeZone: TimeZone = .current) -> DateInterval? {
        let calendar = Self.calendar(in: timeZone)
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components), SearchDay(date, timeZone: timeZone) == self else { return nil }
        return calendar.dateInterval(of: .day, for: date)
    }

    var inputText: String { String(format: "%04d-%02d-%02d", year, month, day) }

    init?(input: String) {
        let parts = input.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, (1...2).contains(parts[1].count),
              (1...2).contains(parts[2].count),
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let y = Int(parts[0]), y > 0, let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        year = y
        month = m
        day = d
        guard interval() != nil else { return nil }
    }

    private static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

enum SearchDateField: String, Codable, CaseIterable, Sendable {
    case posted, added

    var titleKey: L10nKey { self == .posted ? .searchGalleryUploadDate : .searchLibraryImportDate }
}

struct SearchDateRange: Hashable, Codable, Sendable {
    var field: SearchDateField = .posted
    var from: SearchDay?
    var through: SearchDay?

    var isEmpty: Bool { from == nil && through == nil }

    var isOrdered: Bool {
        guard let from, let through else { return true }
        return from <= through
    }

    func summary(_ localizer: AppLocalizer) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
            .locale(localizer.language.localizationIdentifier.map(Locale.init(identifier:)) ?? .current)
        let start = from?.interval()?.start.formatted(style)
        let end = through?.interval()?.start.formatted(style)
        let period: String
        switch (start, end) {
        case let (start?, end?): period = start == end ? start : "\(start) – \(end)"
        case let (start?, nil): period = "\(localizer.string(.searchDateFrom)) \(start)"
        case let (nil, end?): period = "\(localizer.string(.searchDateThrough)) \(end)"
        default: return ""
        }
        return "\(localizer.string(field.titleKey)) · \(period)"
    }
}

struct BookSearchFilters: Hashable, Codable, Sendable {
    var dates: SearchDateRange?

    static func arrivals(on date: Date) -> Self {
        let day = SearchDay(date)
        return Self(dates: SearchDateRange(field: .added, from: day, through: day))
    }

    /// History includes deleted editions. Older snapshots can have only the original member book.
    static func arrivals(for members: [ImportReviewMember]) -> Self? {
        let timestamps = members.map { ($0.bookAtImport ?? $0.book).createdAt }.filter { $0 > 0 }
        guard let first = timestamps.min(), let last = timestamps.max() else { return nil }
        func day(_ milliseconds: Int64) -> SearchDay {
            SearchDay(Date(timeIntervalSince1970: Double(milliseconds) / 1000))
        }
        return Self(dates: SearchDateRange(field: .added, from: day(first), through: day(last)))
    }
}
