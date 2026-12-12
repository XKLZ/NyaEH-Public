import SwiftUI

enum NetworkTestTarget: String, CaseIterable {
    case proxy, ehentai, github, updateFeed

    var label: L10nKey {
        switch self {
        case .proxy: .testProxyConnectivity
        case .ehentai: .testEHentaiConnectivity
        case .github: .testGitHubConnectivity
        case .updateFeed: .testUpdateFeedConnectivity
        }
    }
}

/// Owned by the settings window so switching panes does not repeat or discard a running test.
@MainActor @Observable
final class SettingsConnectionTests {
    private let service: NetworkConnectivityService
    private(set) var results: [NetworkTestTarget: NetworkConnectivityResult] = [:]
    private(set) var running: NetworkTestTarget?
    private var task: Task<Void, Never>?

    init(service: NetworkConnectivityService = .init()) {
        self.service = service
    }

    @discardableResult
    func run(_ target: NetworkTestTarget, preferences: AppPreferences) -> Task<Void, Never>? {
        guard running == nil else { return nil }
        running = target
        results[target] = nil
        let proxy = preferences.proxySettings
        let site = target == .ehentai ? preferences.galleryMetadataFetchConfiguration : nil
        task = Task { [weak self, service] in
            guard !Task.isCancelled else { return }
            let result: NetworkConnectivityResult
            switch target {
            case .proxy: result = await service.testProxy(settings: proxy)
            case .github: result = await service.testGitHub(proxySettings: proxy)
            case .updateFeed: result = await service.testUpdateFeed()
            case .ehentai:
                guard let site else { return }
                result = await service.testEHentai(configuration: site)
            }
            guard !Task.isCancelled, let self else { return }
            results[target] = result
            running = nil
            task = nil
        }
        return task
    }

    func cancel() {
        task?.cancel()
        task = nil
        running = nil
        results.removeAll()
    }
}

struct NetworkSettingsPane: View {
    @Bindable var preferences: AppPreferences
    let localizer: AppLocalizer
    let navigation: SettingsNavigation
    let tests: SettingsConnectionTests

    var body: some View {
        Section {
            Toggle(localizer.string(.proxyEnabled), isOn: $preferences.isProxyEnabled)
                .setting(.proxyEnabled)
                .onChange(of: preferences.isProxyEnabled) { _, _ in navigation.showDisabledProxy = false }
            if preferences.isProxyEnabled || navigation.showDisabledProxy {
                Picker(localizer.string(.proxyType), selection: $preferences.proxyType) {
                    Text("HTTP/HTTPS").tag(NetworkProxyType.http)
                    Text("SOCKS").tag(NetworkProxyType.socks)
                }
                .pickerStyle(.segmented)
                .setting(.proxyType)
                TextField(localizer.string(.proxyHost), text: $preferences.proxyHost)
                    .setting(.proxyHost)
                TextField(localizer.string(.proxyPort), value: $preferences.proxyPort, format: .number.grouping(.never))
                    .setting(.proxyPort)
            }
        } header: {
            Text(localizer.string(.proxySettings))
        } footer: {
            Text(localizer.string(.settingsNetworkHelp))
        }

        Section(localizer.string(.connectivityTests)) {
            ForEach(NetworkTestTarget.allCases, id: \.self) { target in
                let result = tests.results[target]
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent {
                        if target == tests.running { ProgressView().controlSize(.small) }
                        Button(localizer.string(.settingsTest)) {
                            tests.run(target, preferences: preferences)
                        }
                        .disabled(tests.running != nil || (target == .proxy && !preferences.proxySettings.isUsable))
                        .accessibilityLabel(localizer.string(target.label))
                        .accessibilityIdentifier("network.test." + target.rawValue)
                    } label: {
                        Text(localizer.string(target.label))
                        Text(status(target, result)).foregroundStyle(result?.success == false ? Color.red : .secondary)
                    }
                    if let result, !result.success {
                        DisclosureGroup(localizer.string(.settingsErrorDetails)) {
                            Text(result.message).font(.caption).textSelection(.enabled)
                        }
                    }
                }.setting(target.label)
            }
        }
    }

    private func status(_ target: NetworkTestTarget, _ result: NetworkConnectivityResult?) -> String {
        if target == tests.running { return localizer.string(.settingsTesting) }
        guard let result else { return localizer.string(.settingsIdle) }
        return localizer.string(result.success ? .settingsReachable : .failed)
            + (result.statusCode.map { " · HTTP \($0)" } ?? "")
    }
}
