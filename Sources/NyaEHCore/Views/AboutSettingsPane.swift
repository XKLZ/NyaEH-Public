import AppKit
import SwiftUI

struct AboutSettingsPane: View {
    let localizer: AppLocalizer
    let updateManager: UpdateManager?

    private var version: String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return [version ?? localizer.string(.settingsBuildDev), build.map { "(" + $0 + ")" }]
            .compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        Section {
            HStack(spacing: 16) {
                if let icon = NSApp?.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable().scaledToFit().frame(width: 76, height: 76)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("NyaEH").font(.title2.bold())
                    Text(version).foregroundStyle(.secondary).textSelection(.enabled)
                        .accessibilityLabel(localizer.string(.settingsBuild) + " " + version)
                }
            }
            .padding(.vertical, 6)
            .setting(.settingsBuild)
        }
        if let updateManager {
            Section(localizer.string(.softwareUpdates)) {
                Button(localizer.string(.checkForUpdates)) {
                    updateManager.checkForUpdates()
                }.setting(.checkForUpdates)

                Toggle(
                    localizer.string(.automaticallyCheckForUpdates),
                    isOn: Binding(
                        get: { updateManager.automaticallyChecksForUpdates },
                        set: { updateManager.setAutomaticallyChecksForUpdates($0) }
                    )
                ).setting(.automaticallyCheckForUpdates)

                Toggle(
                    localizer.string(.automaticallyDownloadAndInstallUpdates),
                    isOn: Binding(
                        get: { updateManager.automaticallyDownloadsUpdates },
                        set: { updateManager.setAutomaticallyDownloadsUpdates($0) }
                    )
                )
                .disabled(!updateManager.allowsAutomaticUpdates)
                .setting(.automaticallyDownloadAndInstallUpdates)

                Text(localizer.string(.updateDialogsFollowAppLanguage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        Section(localizer.string(.settingsSupport)) {
            projectLink(.settingsGuide, path: "/blob/main/docs/user-guide.md")
            projectLink(.settingsProject, path: "")
            projectLink(.settingsFeedback, path: "/issues")
            projectLink(.settingsChanges, path: "/blob/main/CHANGELOG.md")
        }
    }

    private func projectLink(_ label: L10nKey, path: String) -> some View {
        Link(destination: URL(string: "https://github.com/XKLZ/NyaEH-Public" + path)!) {
            HStack {
                Text(localizer.string(label))
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption)
            }
        }.setting(label)
    }
}
