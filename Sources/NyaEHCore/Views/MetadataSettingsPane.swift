import SwiftUI

struct MetadataSettingsPane: View {
    @Bindable var preferences: AppPreferences
    @Bindable var store: MaintenanceStore
    let localizer: AppLocalizer

    var body: some View {
        Section(localizer.string(.galleryMetadataSettings)) {
            Picker(localizer.string(.gallerySearchSite), selection: $preferences.gallerySearchSite) {
                ForEach(GallerySearchSite.allCases) { site in
                    Text(site.displayName)
                        .tag(site)
                }
            }.setting(.gallerySearchSite)
        }
        Section("ExHentai · " + localizer.string(.settingsAccount)) {
            Text(localizer.string(.localCredentialFileNotice))
                .font(.caption).foregroundStyle(.secondary)
                .setting(.settingsAccount)
            credential(.igneous, text: $preferences.exhentaiIgneous)
            credential(.ipbPassHash, text: $preferences.exhentaiIPBPassHash)
            credential(.ipbMemberID, text: $preferences.exhentaiIPBMemberID)
            credential(.star, text: $preferences.exhentaiStar, required: false)
            if let error = preferences.credentialStorageError {
                Text("\(localizer.string(.credentialSaveFailed)) \(error)").foregroundStyle(.red)
            }
        }

        Section(localizer.string(.tagTranslations)) {
            Toggle(localizer.string(.tagTranslationsEnabled), isOn: $preferences.isTagTranslationEnabled)
                .setting(.tagTranslationsEnabled)
            LabeledContent(localizer.string(.tagTranslationsLastUpdated)) {
                Text(formattedTimestamp(store.tagTranslationManifest?.downloadedAt) ?? localizer.string(.tagTranslationsNotDownloaded))
            }
            Button {
                Task {
                    await store.catalog.updateTagTranslations(
                        proxySettings: preferences.proxySettings,
                        localizer: localizer
                    )
                }
            } label: {
                if store.catalog.isUpdatingTagTranslations {
                    ProgressView()
                        .controlSize(.small)
                    Text(localizer.string(.tagTranslationsUpdating))
                } else {
                    Text(localizer.string(.tagTranslationsUpdate))
                }
            }
            .disabled(store.catalog.isUpdatingTagTranslations)
            .setting(.tagTranslationsUpdate)

            if let message = store.catalog.tagTranslationMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if !store.isUpdatingTagTranslations && store.tagTranslationManifest == nil {
                store.catalog.refreshTagTranslationStatus()
            }
        }

        Section(localizer.string(.metadataBatch)) {
            VStack(alignment: .leading, spacing: 8) {
                Text(String(format: localizer.string(.settingsRequestRange),
                            preferences.metadataBatchMinDelaySeconds, preferences.metadataBatchMaxDelaySeconds))
                    .font(.subheadline)
                HStack {
                    delay(.metadataBatchMinDelay, $preferences.metadataBatchMinDelaySeconds)
                    delay(.metadataBatchMaxDelay, $preferences.metadataBatchMaxDelaySeconds)
                }
            }.setting(.metadataBatchIntervalRange)

            Picker(localizer.string(.metadataBatchRetryCount), selection: $preferences.metadataBatchRetryCount) {
                ForEach(AppPreferences.metadataBatchRetryValues, id: \.self) { n in Text(n.formatted()).tag(n) }
            }.setting(.metadataBatchRetryCount)
            Picker(localizer.string(.metadataBatchLimit), selection: $preferences.metadataBatchLimit) {
                ForEach(AppPreferences.metadataBatchLimitValues, id: \.self) { n in
                    Text(n == 0 ? localizer.string(.unlimited) : n.formatted()).tag(n)
                }
            }.setting(.metadataBatchLimit)
        }
    }

    private func credential(_ key: L10nKey, text: Binding<String>, required: Bool = true) -> some View {
        LabeledContent {
            SecureField(localizer.string(key), text: text).labelsHidden()
                .textFieldStyle(.roundedBorder).frame(maxWidth: 300)
        } label: {
            Text(localizer.string(key))
            Text(localizer.string(required ? .settingsRequired : .settingsOptional))
        }.setting(key)
    }

    private func delay(_ key: L10nKey, _ seconds: Binding<Int>) -> some View {
        Picker(localizer.string(key), selection: seconds) {
            ForEach(AppPreferences.metadataBatchDelayValues, id: \.self) { n in
                Text("\(n) s").tag(n)
                    .disabled(key == .metadataBatchMaxDelay && n < preferences.metadataBatchMinDelaySeconds)
            }
        }
    }

    private func formattedTimestamp(_ milliseconds: Int64?) -> String? {
        guard let milliseconds else {
            return nil
        }

        return Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
            .formatted(date: .abbreviated, time: .shortened)
    }
}
