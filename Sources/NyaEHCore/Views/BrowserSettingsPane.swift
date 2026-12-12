import AppKit
import SwiftUI

struct BrowserSettingsPane: View {
    @Bindable var preferences: AppPreferences
    let localHighlightServer: LocalHighlightServerController
    let localizer: AppLocalizer
    @State private var copyMessage: String?

    var body: some View {
        Section {
            Toggle(localizer.string(.localHighlightServerEnabled), isOn: $preferences.isLocalHighlightServerEnabled)
                .setting(.localHighlightServerEnabled)
            TextField(localizer.string(.localHighlightServerPort), value: $preferences.localHighlightServerPort,
                      format: .number.grouping(.never))
                .setting(.localHighlightServerPort)
                .onChange(of: preferences.localHighlightServerPort) { _, _ in copyMessage = nil }
            LabeledContent(localizer.string(.status)) {
                Text(statusMessage)
                    .foregroundStyle(statusColor)
            }

            LabeledContent(localizer.string(.url)) {
                Text(localHighlightURL)
                    .textSelection(.enabled)
            }
        } header: {
            Text(localizer.string(.localHighlightServer))
        } footer: {
            Text(localizer.string(.settingsBrowserHelp))
        }

        Section(localizer.string(.settingsScript)) {
            Text(localizer.string(.settingsScriptHelp)).foregroundStyle(.secondary)
            Button {
                copyUserscript()
            } label: {
                Label(localizer.string(.copyUserscript), systemImage: "doc.on.doc")
            }.setting(.copyUserscript)

            if let copyMessage {
                Text(copyMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var localHighlightURL: String {
        "http://127.0.0.1:\(preferences.localHighlightServerPort)/api/highlight/v1/galleries"
    }

    private var statusMessage: String {
        switch localHighlightServer.status {
        case .disabled:
            return localizer.string(.disabled)
        case .starting(let port):
            return "\(localizer.string(.starting)) :\(port)"
        case .running(let port):
            return "\(localizer.string(.running)) :\(port)"
        case .failed(_, let message):
            return "\(localizer.string(.failed)): \(message)"
        }
    }

    private var statusColor: Color {
        switch localHighlightServer.status {
        case .failed:
            return .red
        case .running:
            return .green
        default:
            return .secondary
        }
    }

    private func copyUserscript() {
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(
            LocalHighlightUserscriptTemplate.script(port: preferences.localHighlightServerPort),
            forType: .string
        )
        copyMessage = localizer.string(copied ? .userscriptCopied : .settingsScriptCopyError)
    }
}
