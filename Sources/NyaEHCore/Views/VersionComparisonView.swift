import SwiftUI

/// Absent tags are not negative assertions. In particular a local-only scan
/// initializes both flag columns to false before any metadata is available.
enum VersionComparisonField: CaseIterable {
    case title, language, translation, censorship, color, localPages, galleryPages, size, labels

    var key: L10nKey {
        switch self {
        case .title: .advancedSearchSortTitle
        case .language: .cardLanguage
        case .translation: .translated
        case .censorship: .statusCensorshipShort
        case .color: .managementColor
        case .localPages: .managementLocalPages
        case .galleryPages: .managementGalleryPages
        case .size: .fileSize
        case .labels: .versionLabel
        }
    }

    var height: CGFloat {
        switch self {
        case .title: 56
        case .labels: 44
        default: 34
        }
    }

    func value(_ book: LibraryBook, mode: BookTitleDisplayMode, localizer: AppLocalizer) -> String? {
        switch self {
        case .title:
            return BookTitleFormatter.displayTitle(for: book, mode: mode)
        case .language:
            let code = book.languageCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard code != "unknown", !code.isEmpty else { return nil }
            return BookCardLanguageLabel(code, interfaceLanguage: localizer.language).fullName
        case .translation:
            if book.isTranslated { return localizer.string(.yes) }
            return TagParser.parseJSON(book.tags).contains { $0.rawValue == "language:untranslated" }
                ? localizer.string(.noValue) : nil
        case .censorship:
            let description = localizer.versionCensorshipDescription(book.censorship)
            return description == localizer.string(.unknown) ? nil : description
        case .color:
            if book.isFullColor { return localizer.string(.fullColor) }
            return TagParser.parseJSON(book.tags).contains {
                $0.rawValue == "other:monochrome" || $0.rawValue == "other:black and white"
            } ? localizer.string(.managementMonochrome) : nil
        case .localPages: return book.fileCount.map(String.init)
        case .galleryPages: return book.pages.map(String.init)
        case .size:
            return book.bundleSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        case .labels:
            let value = book.versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : value
        }
    }
}

struct VersionComparison {
    struct Row: Identifiable {
        let field: VersionComparisonField
        let values: [String: String]
        let different: Bool
        var id: VersionComparisonField { field }
    }

    let primary: LibraryBook?
    let pinned: LibraryBook?
    let others: [LibraryBook]
    let rows: [Row]

    init(books: [LibraryBook], mode: BookTitleDisplayMode, localizer: AppLocalizer,
         detailBookID: LibraryBook.ID? = nil) {
        let main = books.first(where: \.isPrimaryVersion)
        primary = main
        // A hidden primary must neither leak into the sheet nor transfer its badge.
        let fixed = main ?? books.first { $0.id == detailBookID }
        pinned = fixed
        others = books.filter { $0.id != fixed?.id }
        rows = VersionComparisonField.allCases.map { field in
            var values: [String: String] = [:]
            for book in books { values[book.id] = field.value(book, mode: mode, localizer: localizer) }
            // Compare the recorded bytes before display rounding.
            let different = field == .size ? Set(books.map(\.bundleSize)).count > 1
                : Set(books.map { values[$0.id] }).count > 1
            return Row(field: field, values: values, different: different)
        }
    }
}

/// One vertical scroll view owns the whole table. Only the secondary columns
/// scroll horizontally, so labels and primary are never out of sync.
struct VersionComparisonView: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    let books: [LibraryBook]
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void
    var detailBookID: LibraryBook.ID?
    var proposedID: LibraryBook.ID?
    var selectedID: LibraryBook.ID?
    var onSelectMember: ((LibraryBook.ID) -> Void)?
    var onOpenReader: ((LibraryBook) -> Void)?
    var onSetPrimary: ((LibraryBook) -> Void)?

    @State private var differencesOnly = false

    var body: some View {
        let model = VersionComparison(books: books, mode: titleDisplayMode, localizer: localizer,
                                      detailBookID: detailBookID)
        let rows = model.rows.filter { !differencesOnly || $0.different }
        VStack(spacing: 8) {
            HStack {
                Toggle(localizer.string(.managementDifferencesOnly), isOn: $differencesOnly)
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("version-differences")
                if rows.isEmpty {
                    Text(localizer.string(.managementNoDifferences))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 6)
            GeometryReader { proxy in
                let labelWidth = min(118, max(74, proxy.size.width * 0.20))
                let room = proxy.size.width - labelWidth - 2
                let visible = max(2, min(books.count, Int(room / 190)))
                let width = max(140, min(260, floor(room / CGFloat(visible))))
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        labels(rows)
                            .frame(width: labelWidth)
                        if let pinned = model.pinned {
                            column(pinned, position: 1, rows: rows, width: width)
                                .background(accentColor.opacity(0.045))
                        }
                        Divider()
                        if !model.others.isEmpty {
                            secondaryColumns(model, rows: rows, width: width)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 8)
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
            .clipShape(.rect(cornerRadius: 12))
        }
    }

    private func secondaryColumns(_ model: VersionComparison, rows: [VersionComparison.Row], width: CGFloat) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(model.others.enumerated()), id: \.element.id) { index, book in
                        column(book, position: index + 2, rows: rows, width: width)
                            .id(book.id)
                    }
                }
            }
            .onChange(of: model.pinned?.id, initial: true) { previous, current in
                // A newly promoted selection moves into the fixed column. Keep
                // its previous counterpart alongside it, even after reordering.
                let wanted = selectedID == current ? previous : selectedID
                if let target = wanted ?? proposedID, model.others.contains(where: { $0.id == target }) {
                    reader.scrollTo(target, anchor: .center)
                }
            }
        }
    }

    private func labels(_ rows: [VersionComparison.Row]) -> some View {
        VStack(spacing: 0) {
            Text(localizer.string(.managementCover))
                .frame(height: 140)
            ForEach(rows) { row in
                Text(localizer.string(row.field.key))
                    .lineLimit(2)
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity)
                    .frame(height: row.field.height)
                    .background(row.different ? accentColor.opacity(0.10) : .clear)
            }
            Text(localizer.string(.commandMenuAction)).frame(height: 60)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }

    private func column(_ book: LibraryBook, position: Int, rows: [VersionComparison.Row], width: CGFloat) -> some View {
        let primary = book.isPrimaryVersion
        let proposed = book.id == proposedID
        let name = proposed ? localizer.string(.managementReviewProposed) : primary ? localizer.string(.primaryVersion)
            : String(format: localizer.string(.managementEditionNumber), position)
        return VStack(spacing: 0) {
            VStack(spacing: 7) {
                HStack(spacing: 4) {
                    if detailBookID == book.id {
                        Image(systemName: "eye.fill")
                            .accessibilityLabel(localizer.string(.cardCurrentVersion))
                            .help(localizer.string(.cardCurrentVersion))
                    }
                    Text(name).lineLimit(1)
                }
                .foregroundStyle(primary || proposed || detailBookID == book.id ? accentColor : Color.primary)
                .font(.callout.weight(.semibold))
                ManagementCoverButton(book: book, width: 70, height: 98, cornerRadius: 7, onSelect: onSelect)
                    .help(BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode))
            }
            .frame(height: 140)
            ForEach(rows) { row in
                let text = row.values[book.id] ?? "—"
                Text(text)
                    .font(.callout)
                    .foregroundStyle(row.different && row.values[book.id] != nil ? Color.primary : .secondary)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .lineLimit(row.field == .title ? 3 : 2)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .frame(height: row.field.height)
                    .background(row.different ? accentColor.opacity(0.10) : .clear)
                    .help(row.field == .size ? book.bundleSize.map { "\($0) B" } ?? text : text)
                    .accessibilityLabel("\(name) · \(localizer.string(row.field.key)) · \(text)")
            }
            HStack(spacing: 6) {
                Button { onSelect(book) } label: {
                    Label(localizer.string(.details), systemImage: "info.circle")
                }
                .help(localizer.string(.details))
                .accessibilityIdentifier("version-compare-detail-\(book.id)")
                if let onOpenReader {
                    Button { onOpenReader(book) } label: {
                        Label(localizer.string(.readerOpen), systemImage: "book.pages")
                    }
                    .help(localizer.string(.readerOpen))
                    .accessibilityIdentifier("version-compare-read-\(book.id)")
                }
                if !primary, let onSetPrimary {
                    Button {
                        onSelectMember?(book.id)
                        onSetPrimary(book)
                    } label: {
                        Label(localizer.string(.setPrimaryVersion), systemImage: "checkmark.circle")
                    }
                    .help(localizer.string(.setPrimaryVersion))
                    .accessibilityIdentifier("version-compare-promote-\(book.id)")
                }
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .frame(height: 60)
        }
        .frame(width: width)
        .contentShape(.rect)
        .onTapGesture { onSelectMember?(book.id) }
        .overlay {
            if selectedID == book.id {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("version-column-\(book.id)")
    }
}
