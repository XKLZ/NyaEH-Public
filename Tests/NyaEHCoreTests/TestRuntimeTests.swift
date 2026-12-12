import CryptoKit
import Foundation
import Testing
@testable import NyaEHCore

@Suite("Test host isolation")
struct TestRuntimeTests {
    private func fixture() throws -> (URL, [String: String], [String: Any]) {
        let root = TestRunResources.directory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let data = root.appendingPathComponent(".nyaeh-dev/Application Support/NyaEH")
        let source = root.appendingPathComponent(".nyaeh-dev/comic")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let env = ["NYAEH_APP_SUPPORT_DIR": data.path, "NYAEH_USER_DEFAULTS_SUITE": "NyaEH.Development",
                   "NYAEH_CREDENTIAL_STORE": "developmentPlaintext", "NYAEH_TEST_SESSION": "development", "NYAEH_TEST_SOURCE_ROOT": source.path]
        let info: [String: Any] = ["NyaEHTestProfile": "development", "NyaEHTestDataRoot": data.path, "NyaEHTestSourceRoot": source.path,
                                  "NyaEHTestDefaultsSuite": "NyaEH.Development", "NyaEHTestSession": "development", "CFBundleDisplayName": "NyaEH 开发版"]
        return (root, env, info)
    }

    @Test func developmentCredentialsNeverFallBackToKeychain() {
        let missing = CredentialStoreFactory.appDefault(environment: ["NYAEH_CREDENTIAL_STORE": "developmentPlaintext"])
        #expect(!(missing is FileCredentialStore))
        let unwritable = CredentialStoreFactory.appDefault(environment: ["NYAEH_CREDENTIAL_STORE": "developmentPlaintext", "NYAEH_APP_SUPPORT_DIR": "/dev/null/invalid"])
        #expect(unwritable is FileCredentialStore)
    }

    @Test @MainActor func importTestPersistsBookmarkAndSettingsInProject() throws {
        let (root, _, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(".nyaeh-dev/import-test")
        let data = folder.appendingPathComponent("Data")
        let source = folder.appendingPathComponent("Comics")
        let selected = root.appendingPathComponent("selected-comics")
        for url in [data, source, selected] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let id = "dev.gazelee.NyaEH.import-test"
        let env = ["NYAEH_APP_SUPPORT_DIR": data.path, "NYAEH_USER_DEFAULTS_SUITE": id,
                   "NYAEH_CREDENTIAL_STORE": "developmentPlaintext", "NYAEH_TEST_SESSION": "import-test", "NYAEH_TEST_SOURCE_ROOT": source.path]
        let info: [String: Any] = ["NyaEHTestProfile": "import-test", "NyaEHTestDataRoot": data.path, "NyaEHTestSourceRoot": source.path,
                                   "NyaEHTestDefaultsSuite": id, "NyaEHTestSession": "import-test", "NyaEHTestHost": "swiftpm", "CFBundleDisplayName": "导入测试版"]
        let runtime = try #require(try TestRuntime.resolve(environment: env, info: info, bundleID: id))
        #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: env, info: info, bundleID: "dev.gazelee.NyaEH") }
        let preferences = try AppPreferences.forHost(runtime)
        #expect(preferences.libraryRootURL == nil)
        try preferences.setLibraryRoot(url: selected)
        preferences.proxyPort = 8443
        preferences.selectLanguage(.en)
        preferences.exhentaiIgneous = "synthetic-import-test"

        let reopened = try AppPreferences.forHost(runtime)
        #expect(try reopened.resolvedLibraryRootURL()?.path == selected.path)
        #expect(reopened.proxyPort == 8443)
        #expect(reopened.language == .en)
        #expect(reopened.exhentaiIgneous == "synthetic-import-test")
        let file = folder.appendingPathComponent("Preferences.plist")
        let plist = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        #expect(plist["NyaEH.libraryRootBookmarkData"] as? Data == reopened.libraryRootBookmarkData)
        #expect(plist["AppleLanguages"] as? [String] == ["en"])
        #expect(!plist.keys.contains(where: { $0.hasPrefix("NyaEH.exhentai.") }))
        #expect(FileManager.default.fileExists(atPath: data.appendingPathComponent("Credentials/credentials.json").path))

        // Older import-test builds could save an ordinary Foundation bookmark.
        let oldBookmark = try selected.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        reopened.libraryRootBookmarkData = oldBookmark
        let savedFile = try Data(contentsOf: file)
        let restored = try AppPreferences.forHost(runtime)
        #expect(try restored.resolvedLibraryRootURL()?.path == selected.path)
        #expect(try Data(contentsOf: file) == savedFile)

        let brokenBookmark = Data("invalid bookmark".utf8)
        restored.libraryRootBookmarkData = brokenBookmark
        let damaged = try AppPreferences.forHost(runtime)
        #expect(throws: (any Error).self) { try damaged.resolvedLibraryRootURL() }
        #expect(damaged.libraryRootPath == selected.path && damaged.libraryRootBookmarkData == brokenBookmark)

        let corrupt = Data("damaged preferences".utf8)
        try corrupt.write(to: file)
        #expect(throws: (any Error).self) { try AppPreferences.forHost(runtime) }
        #expect(try Data(contentsOf: file) == corrupt)
    }

    @Test func productionHasNoTestProfile() throws {
        #expect(try TestRuntime.resolve(environment: [:], info: [:], bundleID: "com.gazelee.NyaEH") == nil)
    }

    @Test func developmentWithoutMarkerFailsClosed() {
        #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: [:], info: [:], bundleID: "dev.gazelee.NyaEH") }
        #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: [:], info: [:], bundleID: nil, requiresDevelopment: true) }
    }

    @Test func missingOrMismatchedInputsLeaveSentinelUnchanged() throws {
        let (root, env, info) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let sentinel = root.appendingPathComponent("production.sqlite")
        try Data("untouched".utf8).write(to: sentinel)
        for key in env.keys {
            var missing = env; missing[key] = nil
            #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: missing, info: info, bundleID: "dev.gazelee.NyaEH") }
            var wrong = env; wrong[key] = sentinel.path
            #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: wrong, info: info, bundleID: "dev.gazelee.NyaEH") }
        }
        #expect(try Data(contentsOf: sentinel) == Data("untouched".utf8))
        #expect(try TestRuntime.resolve(environment: env, info: info, bundleID: "dev.gazelee.NyaEH")?.profile == "development")
    }

    @Test func symlinkDataRootIsRejected() throws {
        let (root, originalEnv, originalInfo) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent(".nyaeh-dev"))
        var env = originalEnv; var info = originalInfo
        let path = link.appendingPathComponent("Application Support/NyaEH").path
        env["NYAEH_APP_SUPPORT_DIR"] = path; info["NyaEHTestDataRoot"] = path
        #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: env, info: info, bundleID: "dev.gazelee.NyaEH") }
    }

    @Test func qaMovesFollowOnlyRegisteredIdentityInsideTheFixture() throws {
        let (root, _, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Comics")
        let folder = source.appendingPathComponent("Shelf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = source.appendingPathComponent("one.cbz")
        let moved = folder.appendingPathComponent("renamed.cbz")
        let bytes = Data("book".utf8)
        try bytes.write(to: original)
        let runtime = TestRuntime(profile: "qa", session: "session", dataRoot: root, sourceRoot: source,
                                  defaultsSuite: "", bundleID: "", name: "QA", host: "sandbox")
        let stamp = try LibraryFileDisk.entry(original.path).identity
        let file = TestRuntime.OwnedFile(path: original.path, device: stamp.volume, inode: stamp.inode,
            size: UInt64(bytes.count), sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        try JSONEncoder().encode(TestRuntime.Ownership(session: "session", files: [file]))
            .write(to: root.appendingPathComponent("ownership.json"))
        try runtime.validateFixtureMove(original)
        try FileManager.default.moveItem(at: original, to: moved)
        try runtime.validateFixtureMove(moved)
        try bytes.write(to: original)
        #expect(throws: (any Error).self) { try runtime.validateFixtureMove(original) }
        let outside = root.appendingPathComponent("outside.cbz")
        try FileManager.default.moveItem(at: moved, to: outside)
        #expect(throws: (any Error).self) { try runtime.validateFixtureMove(outside) }
        try FileManager.default.moveItem(at: outside, to: moved)
        try Data("fake".utf8).write(to: moved)
        #expect(throws: (any Error).self) { try runtime.validateFixtureMove(moved) }
    }

    @Test func qaRequiresMatchingOwnership() throws {
        let (root, _, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let session = UUID().uuidString.lowercased(), id = "dev.gazelee.NyaEH.qa."
        let data = root.appendingPathComponent(session + "/Data"), source = root.appendingPathComponent(session + "/Comics")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let env = ["NYAEH_APP_SUPPORT_DIR": data.path, "NYAEH_USER_DEFAULTS_SUITE": id + session,
                   "NYAEH_CREDENTIAL_STORE": "developmentPlaintext", "NYAEH_TEST_SESSION": session, "NYAEH_TEST_SOURCE_ROOT": source.path]
        let info: [String: Any] = ["NyaEHTestProfile": "qa", "NyaEHTestDataRoot": data.path, "NyaEHTestSourceRoot": source.path,
                                  "NyaEHTestDefaultsSuite": id + session, "NyaEHTestSession": session, "CFBundleDisplayName": "QA"]
        #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: env, info: info, bundleID: id + session) }
        try JSONEncoder().encode(TestRuntime.Ownership(session: session, files: [])).write(to: data.appendingPathComponent("ownership.json"))
        #expect(try TestRuntime.resolve(environment: env, info: info, bundleID: id + session)?.session == session)
        try JSONEncoder().encode(TestRuntime.Ownership(session: UUID().uuidString, files: [])).write(to: data.appendingPathComponent("ownership.json"))
        #expect(throws: (any Error).self) { try TestRuntime.resolve(environment: env, info: info, bundleID: id + session) }
    }
}
