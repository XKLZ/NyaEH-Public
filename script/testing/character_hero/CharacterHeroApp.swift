import SwiftUI
import GRDB
@testable import NyaEHCore

@main
struct CharacterHeroApp: App {
    let runtime: TestRuntime
    let model: NyaEHAppModel
    let preferences: AppPreferences
    let database: DatabaseQueue
    let reduced: Bool
    let unified: Bool
    let probe: String
    let freshSession: Bool
    @State private var started = false

    init() {
        do {
            guard let runtime = try TestRuntime.current.get(), runtime.profile == "qa",
                  let mode = Bundle.main.object(forInfoDictionaryKey: "NyaEHCharacterHeroAppearance") as? String,
                  ["light", "dark-reduced"].contains(mode) else {
                throw TestRuntime.failure("Start this host through verify.sh character-hero")
            }
            let probe = Bundle.main.object(forInfoDictionaryKey: "NyaEHNativeTopicProbe") as? String ?? "character-hero"
            guard ["character-hero", "unified-topic", "topic-creators", "topic-scroll"].contains(probe) else { throw TestRuntime.failure("Unknown topic probe") }
            self.runtime = runtime
            unified = probe == "unified-topic"
            self.probe = probe
            reduced = mode == "dark-reduced"
            freshSession = !FileManager.default.fileExists(atPath: runtime.dataRoot.appending(path: "NyaEH.sqlite").path)
            (model, database) = try HeroFixture.make(runtime: runtime, seed: freshSession, denseCreatorGroups: probe == "topic-creators")
            // TestRuntime requires bundleID == defaultsSuite for QA. Standard resolves to
            // exactly this newly generated domain. Creating a named suite of the same ID fails.
            let suite = UserDefaults.standard
            suite.set(["zh-Hans"], forKey: "AppleLanguages")
            preferences = AppPreferences(userDefaults: suite, applicationLanguageDefaults: suite,
                applicationLanguageDomain: runtime.defaultsSuite, preferencesDomain: runtime.defaultsSuite)
            preferences.isTagTranslationEnabled = true
            model.catalog.refresh()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(2)
        }
    }

    var body: some Scene {
        Window(unified ? "合并专题 · 原生验收" : "角色 Hero · 原生验收", id: "verification") {
            ContentView(appModel: model, preferences: preferences, developmentConfiguration: unified
                ? .init(readerTestArchiveURL: runtime.sourceRoot.appending(path: "QA-1.cbz")) : nil)
                .managedFocusAppearance()
                .background { TestWindowIdentity(name: runtime.name) }
                .toolbar {
                    ToolbarItem(placement: .principal) { Text(runtime.name).font(.caption) }
                        .sharedBackgroundVisibility(.hidden)
                }
                .preferredColorScheme(reduced ? .dark : .light)
                .environment(\._accessibilityReduceMotion, reduced)
                .task {
                    guard !started else { return }
                    started = true
                    // A retained failed session can be reopened for interactive inspection.
                    // Keep its fixture and recording exactly as the probe left them.
                    guard freshSession else {
                        do { try runtime.writeReady() }
                        catch { FileHandle.standardError.write(Data("\(error)\n".utf8)) }
                        return
                    }
                    await UnifiedTopicProbe(runtime: runtime, database: database, catalog: model.catalog,
                                            localizer: preferences.localizer, probe: probe).run()
                }
        }
        .defaultSize(width: 1120, height: 790)
    }
}
