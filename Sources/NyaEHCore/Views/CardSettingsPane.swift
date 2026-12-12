import SwiftUI

struct CardSettingsPane: View {
    @Bindable var preferences: AppPreferences
    let localizer: AppLocalizer

    var body: some View {
        Section {
            sample.setting(.settingsCardPreview)
            Picker(localizer.string(.bookTitleDisplayMode), selection: $preferences.bookTitleDisplayMode) {
                ForEach(BookTitleDisplayMode.allCases) { mode in
                    Text(localizer.string(mode.titleKey))
                        .tag(mode)
                }
            }.setting(.bookTitleDisplayMode)
        }

        Section(localizer.string(.cardMetadata)) {
            field(.language, .cardLanguage)
            field(.color, .fullColor)
            field(.censorship, .statusCensorshipShort)
            field(.pages, .pages)
        }
        Section(localizer.string(.cardEvaluation)) {
            field(.rating, .rating)
            field(.directRead, .cardDirectRead)
        }
        Section(localizer.string(.cardReading)) {
            field(.readingStatus, .cardReading)
            field(.readingNumbers, .cardReadingNumbers)
        }
        Button(localizer.string(.cardRestoreDefaults)) { preferences.bookCardFields = .all }
            .disabled(preferences.bookCardFields == .all)
            .setting(.cardRestoreDefaults)
    }

    private func field(_ value: BookCardFields, _ label: L10nKey) -> some View {
        Toggle(localizer.string(label), isOn: Binding {
            preferences.bookCardFields.contains(value)
        } set: { visible in
            if visible { preferences.bookCardFields.insert(value) }
            else { preferences.bookCardFields.remove(value) }
        }).setting(label)
    }

    // Pure presentation components only. The sample has neither a cover path nor a catalog action.
    private var sample: some View {
        let book = LibraryBook(title: "[NyaEH] " + localizer.string(.settingsSampleTitle), hash: "", filepath: "",
                               date: 0, rating: 4.5, titleJpn: "[NyaEH] 夏の海辺", pages: 120,
                               languageCode: "chinese", isFullColor: true, censorship: "mosaic censorship")
        let fields = preferences.bookCardFields
        return HStack(spacing: 20) {
            SettingsSampleCover().frame(width: 88, height: 116).clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 8) {
                Text(BookTitleFormatter.displayTitle(for: book, mode: preferences.bookTitleDisplayMode))
                    .font(.headline).lineLimit(2)
                if !fields.isDisjoint(with: .metadata) {
                    BookCardMetadataRow(metadata: BookCardMetadata(book: book), fields: fields, localizer: localizer)
                        .frame(width: BookCardMetrics.default.contentWidth)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        if fields.contains(.rating) { BookCardRating(rating: 4.5, localizer: localizer) }
                        if !fields.isDisjoint(with: .reading) {
                            BookCardReadingRow(reading: .reading(current: 32, total: 120), fields: fields, localizer: localizer)
                        }
                    }.frame(width: 120, alignment: .leading)
                    if fields.contains(.directRead) {
                        CardReadButtonLabel(width: 28, height: 35, focused: false)
                            .accessibilityLabel(localizer.string(.cardDirectRead))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }
}

struct SettingsSampleCover: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "mountain.2.fill").resizable().scaledToFit().padding(12)
                .foregroundStyle(.white.opacity(0.92))
        }
    }
}
