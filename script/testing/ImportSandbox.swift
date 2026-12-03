import AppKit
import Darwin
@testable import NyaEHCore

// This executable is linked only into the isolated, re-signed verification bundle.
@main
private enum SandboxHost {
    @MainActor static func main() {
        do {
            guard let runtime = try TestRuntime.current.get(), runtime.profile == "qa", runtime.host == "sandbox",
                  Bundle.main.object(forInfoDictionaryKey: "NyaEHImportBookmarkProbe") as? Bool == true else {
                throw TestRuntime.failure("Missing sandbox verification identity")
            }
            let delegate = Probe(runtime: runtime)
            let app = NSApplication.shared
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
        } catch {
            FileHandle.standardError.write(Data(error.localizedDescription.utf8))
            exit(2)
        }
    }
}

@MainActor
private final class Probe: NSObject, NSApplicationDelegate {
    let runtime: TestRuntime
    let preferences: AppPreferences

    init(runtime: TestRuntime) {
        self.runtime = runtime
        let defaults = UserDefaults.standard
        preferences = AppPreferences(userDefaults: defaults, applicationLanguageDefaults: defaults,
            applicationLanguageDomain: runtime.defaultsSuite, preferencesDomain: runtime.defaultsSuite)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { try runtime.writeReady() } catch { report(error); return }
        if preferences.libraryRootBookmarkData != nil {
            Task {
                do { try await verifyRestoredBookmark() } catch { report(error) }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        do {
            guard urls.count == 1, let grant = urls.first, grant.standardizedFileURL.path == runtime.sourceRoot.path else {
                throw TestRuntime.failure("Unexpected folder open event")
            }
            try TestRuntime.validateSourceRoot(grant)
            // LaunchServices grants access to this folder for this process. Persist it via the app's preferences.
            try preferences.setLibraryRoot(url: grant)
            guard preferences.libraryRootBookmarkData != nil, UserDefaults.standard.synchronize() else {
                throw TestRuntime.failure("Could not save the granted folder bookmark")
            }
            try write("grant", ["saved": true])
        } catch { report(error) }
    }

    private func verifyRestoredBookmark() async throws {
        let sample = runtime.sourceRoot.appendingPathComponent("QA-1.cbz")
        // Use the read syscall's errno. FileHandle can label a denied read as a Cocoa write error.
        let descriptor = Darwin.open(sample.path, O_RDONLY | O_NOFOLLOW)
        if descriptor >= 0 {
            Darwin.close(descriptor)
            throw TestRuntime.failure("Unscoped source was readable after restart")
        }
        let denied = errno
        guard denied == EACCES || denied == EPERM else {
            throw TestRuntime.failure("Unscoped read failed for an unexpected reason: errno \(denied)")
        }
        guard let root = try preferences.resolvedLibraryRootURL(), root.startAccessingSecurityScopedResource() else {
            throw TestRuntime.failure("Restored bookmark did not supply a security scope")
        }
        root.stopAccessingSecurityScopedResource()
        // The scanner, archive hint reader, and source validator now each own their actual access lifetime.
        let db = try DatabaseManager.appDefault()
        let books = SQLiteLibraryBookRepository(dbQueue: db.dbQueue)
        let metadata = SQLiteGalleryMetadataRepository(dbQueue: db.dbQueue)
        let pipeline = SQLiteImportPipelineRepository(dbQueue: db.dbQueue)
        let service = BookLibraryService(bookRepository: books, metadataRepository: metadata,
            importPipelineRepository: pipeline, metadataFetchService: GalleryMetadataFetchService(httpClient: FixtureClient()),
            coverCache: nil)
        _ = try service.scanLibrary(rootURL: root)
        let scanned = try books.fetchAll()
        guard scanned.count == 2, scanned.allSatisfy({ $0.fileCount == 2 && $0.status == .unscanned }) else {
            throw TestRuntime.failure("Expected two readable synthetic ZIPs after bookmark restoration")
        }
        try pipeline.reconcile(books: scanned)
        guard let batch = try pipeline.createBatchFromPendingItems() else { throw TestRuntime.failure("Missing review batch") }
        let config = MetadataBatchConfiguration(fetchConfiguration: .init(), minDelaySeconds: 0, maxDelaySeconds: 0)
        for var member in try pipeline.importReviewMembers(batchID: batch.id) {
            if member.book.filepath == sample.path {
                let search = try await service.discoverImportCandidates(for: member.book, rootURL: root,
                    configuration: config, preferredURL: nil, keyword: nil)
                guard search.preselectedID == "1001/fixture", search.candidates.first?.evidence == ["webinfoURL"],
                      search.candidates.first?.metadata?.title == "Imported sandbox fixture" else {
                    throw TestRuntime.failure("Archive discovery did not use its embedded webinfo URL")
                }
                member.search = search
                member.decision = .accepted("1001/fixture")
            } else {
                member.decision = .localOnly
            }
            try pipeline.saveImportReviewMember(member)
        }
        let members = try pipeline.importReviewMembers(batchID: batch.id)
        guard try books.fetchAll().allSatisfy({ $0.url == nil && $0.status == .unscanned }),
              let index = members.firstIndex(where: { $0.search?.preselectedID != nil }) else {
            throw TestRuntime.failure("Draft discovery unexpectedly wrote live metadata")
        }
        var invalid = members
        invalid[index].book.mtime = -1
        var rejected = false
        do { try ImportSourceValidation.validate(members: invalid, rootURL: root) }
        catch { rejected = true }
        guard rejected else { throw TestRuntime.failure("Changed source snapshot was not rejected") }
        try ImportSourceValidation.validate(members: members, rootURL: root)
        try pipeline.commitImportReview(batchID: batch.id, expectedRevisions: Dictionary(uniqueKeysWithValues: members.map { ($0.bookID, $0.revision) }))
        guard try pipeline.fetchActiveBatch()?.stage == .versionAnalysis,
              try books.fetch(id: members[index].bookID)?.title == "Imported sandbox fixture" else {
            throw TestRuntime.failure("Confirmed review failed to enter version analysis")
        }
        try write("result", ["rawReadDenied": true, "resolvedSecurityScope": true, "webinfoMatched": true,
            "draftOnly": true, "changedSourceRejected": true, "sourceValidated": true, "committed": true])
    }

    private func write(_ marker: String, _ fields: [String: Any]) throws {
        var record = fields
        record["session"] = runtime.session
        record["pid"] = ProcessInfo.processInfo.processIdentifier
        try JSONSerialization.data(withJSONObject: record).write(
            to: runtime.dataRoot.appending(path: "import-sandbox-\(marker).json"), options: .atomic)
    }

    private func report(_ error: Error) { try? write("error", ["error": error.localizedDescription]) }
}

private struct FixtureClient: GalleryMetadataHTTPClient {
    func data(for request: URLRequest, proxySettings: NetworkProxySettings) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.host == "api.e-hentai.org", request.httpMethod == "POST",
              let body = request.httpBody, let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              let pairs = json["gidlist"] as? [[Any]], pairs.count == 1, pairs[0].count == 2,
              pairs[0][0] as? Int == 1001, pairs[0][1] as? String == "fixture",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            throw TestRuntime.failure("Unexpected network request in sandbox fixture")
        }
        let data = Data(#"{"gmetadata":[{"gid":1001,"token":"fixture","title":"Imported sandbox fixture","filecount":"2"}]}"#.utf8)
        return (data, response)
    }
}
