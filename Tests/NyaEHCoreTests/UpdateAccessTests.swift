import Foundation
import Sparkle
import Testing
@testable import NyaEHCore

struct UpdateAccessTests {
    @Test("Sparkle owns automatic update preferences across settings instances")
    @MainActor
    func automaticUpdateSettingsPersist() throws {
        let bundleID = TestRunResources.newDefaultsDomain()
        let bundleURL = TestRunResources.directory.appendingPathComponent("\(bundleID).app")
        let contentsURL = bundleURL.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundleURL) }
        defer { UserDefaults(suiteName: bundleID)?.removePersistentDomain(forName: bundleID) }
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": "Update Settings Test",
            "CFBundleVersion": "1",
            "CFBundlePackageType": "APPL"
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contentsURL.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: bundleURL))

        let first = SPUUpdaterSettings(hostBundle: bundle)
        first.automaticallyChecksForUpdates = true
        #expect(first.allowsAutomaticUpdates)
        first.automaticallyDownloadsUpdates = true

        let reopened = SPUUpdaterSettings(hostBundle: bundle)
        #expect(reopened.automaticallyChecksForUpdates)
        #expect(reopened.automaticallyDownloadsUpdates)
        reopened.automaticallyChecksForUpdates = false
        #expect(!reopened.allowsAutomaticUpdates)
        #expect(!reopened.automaticallyDownloadsUpdates)
        reopened.automaticallyChecksForUpdates = true
        #expect(reopened.allowsAutomaticUpdates)
        #expect(reopened.automaticallyDownloadsUpdates)
    }

    @Test("the public signed feed is a nonisolated raw endpoint without authentication")
    func feedEndpoint() {
        #expect(UpdateManager.feedURL.absoluteString == "https://raw.githubusercontent.com/XKLZ/NyaEH-Public/main/updates/appcast.xml")
        #expect(UpdateManager.feedURL.host != "api.github.com")
        #expect(UpdateManager.feedURL.user == nil)
        #expect(UpdateManager.feedURL.password == nil)
    }

    @Test("startup delegates synchronously without a GitHub access check")
    @MainActor
    func startupDoesNotWaitForHTTP() {
        var starts = 0
        let manager = UpdateManager(checkActions: .init(
            startUpdater: { starts += 1 },
            checkForUpdates: { Issue.record("Startup must not request a manual check") }
        ))
        manager.start()
        #expect(starts == 1)
    }

    @Test("a manual check starts the same updater before checking without HTTP prerequisites")
    @MainActor
    func manualCheckStartsFirst() {
        var operations: [String] = []
        let manager = UpdateManager(checkActions: .init(
            startUpdater: { operations.append("start") },
            checkForUpdates: { operations.append("check") }
        ))
        manager.checkForUpdates()
        #expect(operations == ["start", "check"])
    }

    @Test("startup followed by repeated manual checks reuses the injected command owner")
    @MainActor
    func repeatedChecksKeepTheSameCommands() {
        var operations: [String] = []
        let manager = UpdateManager(checkActions: .init(
            startUpdater: { operations.append("start") },
            checkForUpdates: { operations.append("check") }
        ))
        manager.start()
        manager.checkForUpdates()
        manager.checkForUpdates()
        #expect(operations == ["start", "start", "check", "start", "check"])
    }

    @Test("public update downloads clear authentication and disable automatic cookies")
    @MainActor
    func publicDownloadsStayAnonymous() {
        let request = NSMutableURLRequest(url: URL(string: "https://github.com/example/release.zip")!)
        request.setValue("Bearer synthetic-test-token", forHTTPHeaderField: "Authorization")
        request.setValue("synthetic=test", forHTTPHeaderField: "Cookie")
        request.httpShouldHandleCookies = true
        UpdateManager.prepareDownloadRequest(request)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(!request.httpShouldHandleCookies)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/octet-stream")
    }
}
