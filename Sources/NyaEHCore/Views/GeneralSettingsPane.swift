import AppKit
import SwiftUI

struct GeneralSettingsPane: View {
    @Bindable var preferences: AppPreferences
    let localizer: AppLocalizer
    @State private var showingLanguageRestartPrompt = false
    @State private var languageChangeError: String?
    @State private var isRestartingForLanguage = false

    var body: some View {
        Section(localizer.string(.settingsAppearance)) {
            Picker(localizer.string(.theme), selection: $preferences.themeMode) {
                ForEach(ThemeMode.allCases) { mode in
                    Text(localizer.string(mode.titleKey))
                        .tag(mode)
                }
            }.setting(.theme)

            AccentColorSettingsRows(preferences: preferences, localizer: localizer)
        }

        Section {
            Picker(localizer.string(.appLanguage), selection: Binding(
                get: { preferences.language },
                set: { selected in
                    preferences.selectLanguage(selected)
                    if let error = preferences.languageStorageError {
                        languageChangeError = error
                    } else if preferences.languageChangeRequiresRestart {
                        showingLanguageRestartPrompt = true
                    }
                }
            )) {
                ForEach(AppLanguage.allCases) { language in
                    Text(localizer.string(language.titleKey))
                        .tag(language)
                }
            }.setting(.appLanguage)
            if preferences.languageChangeRequiresRestart {
                LabeledContent(localizer.string(.languageRestartRequired)) {
                    Button(localizer.string(.languageRestartNow)) { restartForLanguageChange() }
                        .disabled(isRestartingForLanguage)
                }
            }
            if let error = preferences.languageStorageError {
                Text("\(localizer.string(.languageChangeFailed)): \(error)")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .alert(localizer.string(.languageRestartTitle), isPresented: $showingLanguageRestartPrompt) {
            Button(localizer.string(.languageRestartNow)) { restartForLanguageChange() }
            Button(localizer.string(.languageRestartLater), role: .cancel) {}
        } message: {
            Text(localizer.string(.languageRestartMessage))
        }
        .alert(
            localizer.string(.languageChangeFailed),
            isPresented: Binding(
                get: { languageChangeError != nil },
                set: { if !$0 { languageChangeError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { languageChangeError = nil }
        } message: {
            Text(languageChangeError ?? "")
        }
    }

    private func restartForLanguageChange() {
        guard !isRestartingForLanguage else { return }
        isRestartingForLanguage = true
        Task {
            do { try await AppRelauncher.relaunch() }
            catch { languageChangeError = error.localizedDescription }
            isRestartingForLanguage = false
        }
    }
}

private struct AccentColorSettingsRows: View {
    @Bindable var preferences: AppPreferences
    let localizer: AppLocalizer

    private var customColor: Binding<Color> {
        Binding {
            AppAccentColor.custom.color(customHex: preferences.customAccentColorHex) ?? .blue
        } set: { color in
            preferences.customAccentColorHex = NSColor(color).nyaehHexString
            preferences.accentColorMode = .custom
        }
    }

    var body: some View {
        LabeledContent(localizer.string(.accentColor)) {
            HStack(spacing: 4) {
                ForEach([AppAccentColor.system] + AppAccentColor.standardCases) { mode in
                    AccentColorButton(
                        mode: mode,
                        customHex: preferences.customAccentColorHex,
                        isSelected: preferences.accentColorMode == mode,
                        title: localizer.string(mode.titleKey)
                    ) {
                        preferences.accentColorMode = mode
                    }
                }
            }
        }.setting(.accentColor)
        LabeledContent(localizer.string(.accentColorCustom)) {
            HStack(spacing: 8) {
                if preferences.accentColorMode == .custom {
                    Image(systemName: "checkmark").foregroundStyle(.secondary)
                } else {
                    Button(localizer.string(.settingsUseColor)) { preferences.accentColorMode = .custom }
                }
                ColorPicker(localizer.string(.accentColorCustom), selection: customColor, supportsOpacity: false)
                    .labelsHidden()
            }
        }.setting(.accentColorCustom)
    }
}

private struct AccentColorButton: View {
    let mode: AppAccentColor
    let customHex: String
    let isSelected: Bool
    let title: String
    let action: () -> Void

    private var swatchColor: Color {
        mode.color(customHex: customHex) ?? .accentColor
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if mode == .system {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.secondary, Color.accentColor)
                } else {
                    Circle()
                        .fill(swatchColor)
                        .frame(width: 18, height: 18)
                }

                if isSelected {
                    Circle()
                        .stroke(.primary.opacity(0.68), lineWidth: 2)
                        .frame(width: 26, height: 26)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(mode == .yellow ? .black.opacity(0.72) : .white)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}
