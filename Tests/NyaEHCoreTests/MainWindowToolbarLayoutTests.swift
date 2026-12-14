import AppKit
import Observation
import SwiftUI
import Testing
@testable import NyaEHCore

@MainActor
@Suite("Main-window native toolbar layout", .serialized)
struct MainWindowToolbarLayoutTests {
    @Test("actions stay after a detail-column spacer through page changes, with and without identity",
          arguments: [false, true], [920, 1600])
    func trailingActions(identity: Bool, width: Int) throws {
        _ = NSApplication.shared
        let state = FixtureState()
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: width, height: 600),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: Fixture(state: state, identity: identity))
        defer {
            window.contentViewController = nil
            window.close()
        }
        // Never order the window on screen, activate the app, or instantiate stores.
        for page in [Page.home, .search, .coverSearch, .home, .categoryWide, .categoryCompact, .management, .detail, .management, .favorites, .detail, .home, .search] {
            state.page = page
            let deadline = Date().addingTimeInterval(1)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            } while actionIDs(in: window.toolbar) != page.actionIDs && Date() < deadline

            let toolbar = try #require(window.toolbar)
            let actual = actionIDs(in: toolbar)
            #expect(actual == page.actionIDs)
            #expect(Set(actual).count == actual.count)
            let firstIndex = try #require(toolbar.items.firstIndex { $0.itemIdentifier.rawValue == page.actionIDs.first })
            let previousItem = try #require(toolbar.items.prefix(firstIndex).last)
            // The broken outer-split layout puts the spacer before the sidebar
            // separator instead, so the first action has no spacer before it.
            #expect(previousItem.itemIdentifier == .flexibleSpace,
                    "Page: \(String(describing: page)), items: \(toolbar.items.map(\.itemIdentifier.rawValue))")
            let trailingItems = toolbar.items[firstIndex...]
            #expect(!trailingItems.contains { $0.itemIdentifier == .flexibleSpace })
            #expect(trailingItems.filter { $0.itemIdentifier == .space }.count == page.groups.count - 1)
            let centered = Set(toolbar.centeredItemIdentifiers.map(\.rawValue))
            #expect(centered.isDisjoint(with: actual))
            #expect(centered == (page.isCategory ? ["category-pages"] : (identity ? ["test-identity"] : [])))
            #expect(!window.isVisible)
        }
    }

    @Test func fileToolbarPriorities() {
        let wide = RootToolbarLayout(.fileManagement)
        #expect(wide.groups.map(\.id) == [.fileHistory, .filePath, .fileSearch, .fileView, .fileSort, .fileMore, .task, .filePreview])
        #expect(wide.group(for: "file-path") == .filePath)
        #expect(!wide.items.contains("file-refresh") && !wide.items.contains("file-type"))
        #expect(wide.geometry(for: "file-sort") == .menu)
        #expect(LibraryFileStore.Sort.allCases.map(\.symbol) == [
            "character.text.justify", "scalemass", "clock.badge", "xmark.triangle.circle.square"
        ])
        for sort in LibraryFileStore.Sort.allCases {
            #expect(NSImage(systemSymbolName: sort.symbol, accessibilityDescription: nil) != nil)
        }
        #expect(wide.trailing.first?.items == ["file-query"])
        #expect(wide.trailing.last?.id == .filePreview)
        let medium = RootToolbarLayout(.fileManagement, fileSpace: .init(width: 675))
        #expect(medium.items.contains("file-search") && medium.items.contains("file-list"))
        let narrow = RootToolbarLayout(.fileManagement, fileSpace: .init(width: 490))
        #expect(narrow.items.contains("file-view-menu") && !narrow.items.contains("file-grid"))
        let focused = RootToolbarLayout(.fileManagement, fileSpace: .init(width: 490), fileSearchOpen: true)
        #expect(focused.trailing.first?.items == ["file-query"] && !focused.items.contains("file-search"))
    }

    @Test func libraryPathKeepsCurrentFolderAndNearestParent() {
        let paths = ["/Comics", "/Comics/A", "/Comics/A/B", "/Comics/A/B/C"]
        func layout(_ width: CGFloat) -> LibraryBreadcrumbLayout {
            LibraryBreadcrumbLayout(paths: paths, available: width) { _, _ in 42 }
        }
        #expect(Array(layout(300).visible) == paths)
        #expect(Array(layout(160).visible) == Array(paths.suffix(2)))
        #expect(Array(layout(160).hidden) == Array(paths.prefix(2)))
        #expect(Array(layout(68).visible) == [paths[3]])
        #expect(layout(68).width == 68)
        let compact = LibraryToolbarSpace(width: 720, title: true)
        let active = LibraryToolbarSpace(width: 720, title: true, searching: true)
        #expect(compact.separateViews && !compact.wide && compact.compactPreview)
        #expect(active.pathWidth < compact.pathWidth)
        #expect(LibraryToolbarSpace(width: 920, title: true, fullWindow: true).wide)
    }

    @Test func fileDropsUseCurrentRowBoundsAndIgnoreRetiredAnchors() {
        let drag = LibraryFileDragSession()
        let row = UUID()
        drag.targets[UUID()] = .init(path: "/Library", frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        drag.targets[row] = .init(path: "/Library/A", frame: CGRect(x: 16, y: 85, width: 100, height: 30))
        let point = CGPoint(x: 65, y: 90)
        #expect(drag.destination(at: point)?.path == "/Library/A")
        drag.targets[row] = .init(path: "/Library/A", frame: CGRect(x: 16, y: 20, width: 100, height: 30))
        #expect(drag.destination(at: point)?.path == "/Library")
        #expect(drag.destination(at: CGPoint(x: 65, y: 28))?.id == row)
        let old = LibraryDropAnchor(), replacement = LibraryDropAnchor()
        old.session = drag
        replacement.id = old.id
        replacement.session = drag
        drag.breadcrumbs[replacement.id] = replacement
        old.unregister()
        #expect(drag.breadcrumbs[replacement.id] === replacement)
        replacement.unregister()
        #expect(drag.breadcrumbs.isEmpty)
    }

    @Test func libraryPanelLimitsProtectVisibleContent() {
        for width in stride(from: CGFloat(520), through: 1440, by: 20) {
            let shown = width >= LibraryToolbarSpace.inspectorThreshold
            let layout = LibraryFilePanelLayout(width: width, tree: 320, inspector: 400, showsInspector: shown)
            #expect((144...320).contains(layout.tree))
            #expect(shown ? (196...400).contains(layout.inspector) : layout.inspector == 0)
            #expect(width - layout.tree - layout.inspector - (shown ? 48 : 36) >= 270)
            #expect(layout.resized(.tree, by: 800) + layout.inspector <= layout.budget)
            if shown {
                #expect(layout.resized(.inspector, by: -800) + layout.tree <= layout.budget)
            }
        }
    }

    @Test func relationshipToolbarUsesStableGroupsOnRootAndDetail() {
        for width: CGFloat in [488, 1060] {
            let space = ResourceToolbarSpace(width: width)
            let root = RootToolbarLayout(.relationshipManagement, resourceSpace: space)
            let fromTopic = RootToolbarLayout(.home, route: .relationships, resourceSpace: space)
            #expect(root.items == fromTopic.items)
            #expect(root.groups.first { $0.id == .relationSection }?.items.count == 2)
            #expect(root.items.contains(width < 700 ? "relation-search" : "relation-query"))
            #expect(root.items.contains("relation-picker") == (width < 700))
            #expect(Array(root.groups.flatMap(\.items).suffix(5)) == ["relation-filter","relation-order","relation-direction","relation-more","root-task-center"])
        }
    }

    @Test("Every sidebar route can transition directly to every other route")
    func sidebarTransitionMatrix() {
        let pages: [LibraryDestination] = [.home, .search, .tagCategory(.work), .tagCategory(.creator), .tagCategory(.tags),
                                            .fileManagement, .resourceManagement, .relationshipManagement, .favoriteManagement, .collectionManagement, .versionManagement, .importLibrary, .developmentTools]
        func frames(_ layout: RootToolbarLayout) -> RootToolbarMorph.Frames {
            var right: CGFloat = 1120
            var result: RootToolbarMorph.Frames = [:]
            for group in layout.groups.reversed() {
                if group.id == .nativeSearch { right -= 90; continue }
                let width = CGFloat(group.items.count * 34)
                let x = group.id == .categoryPages ? 500 : right - width
                result[group.id] = CGRect(x: x, y: 8, width: width, height: 36)
                right -= width + 12
            }
            return result
        }
        for page in pages {
            let layout = RootToolbarLayout(page)
            #expect(layout.groups.flatMap(\.items).filter { $0 == "root-task-center" }.count == 1)
            for next in pages {
                let source = frames(layout), target = frames(RootToolbarLayout(next))
                let morph = RootToolbarMorph(source: source, target: target)
                #expect(morph.shapes(at: 0) == source)
                #expect(morph.shapes(at: 1) == target)
                for step in 1..<12 {
                    let visible = morph.shapes(at: CGFloat(step) / 12)
                    #expect(visible[.task] != nil)
                    #expect(visible.values.allSatisfy { !$0.isEmpty && !$0.isInfinite && !$0.isNull })
                    if let center = visible[.categoryPages] {
                        #expect(abs(center.midX - (source[.categoryPages] ?? target[.categoryPages])!.midX) < 1)
                    }
                    let reversed = RootToolbarMorph(source: visible, target: source)
                    #expect(reversed.shapes(at: 0) == visible)
                }
            }
        }
        #expect(RootToolbarLayout(.collectionManagement) == RootToolbarLayout(.versionManagement))
        #expect(RootToolbarLayout(.tagCategory(.work)) == RootToolbarLayout(.tagCategory(.creator)))
    }

    @Test func favoritesOwnLayoutAndNavigationTitle() {
        let wide = RootToolbarLayout(.favoriteManagement)
        #expect(wide.trailing.map(\.items) == Page.favorites.groups)
        let compact = RootToolbarLayout(.favoriteManagement, expanded: false)
        #expect(compact.trailing.map(\.items) == [["favorites-layout-menu"], ["root-task-center"]])
        #expect(wide.items.isDisjoint(with: RootToolbarLayout(.search).items.subtracting(["root-task-center"])))
        #expect(AppShortcutPreset.shortcut(.navigateFavorites).titleKey == .favorites)
    }

    @Test func resourceToolbarAndPaneBreakpoints() {
        #expect(ResourcePaneLayout.normalized(.nan) == 260)
        #expect(ResourcePaneLayout.normalized(0) == 260)
        for width in stride(from: CGFloat(520), through: 1440, by: 20) {
            let panel = ResourcePaneLayout(width: width, preferred: 420)
            #expect(panel.compact == (width < 700))
            if !panel.compact {
                #expect(width - panel.resized(by: 900) - 3 * ResourcePaneLayout.gap >= 444)
                #expect(panel.resized(by: -900) == 220)
            }
            for title in [false, true] {
                let space = ResourceToolbarSpace(width: width, title: title)
                let root = RootToolbarLayout(.resourceManagement, resourceSpace: space, resourceBack: true)
                let items = root.groups.flatMap(\.items)
                #expect(Set(items).count == items.count)
                #expect(root.items.contains("resource-picker") == panel.compact)
                #expect(root.items.contains("resource-back"))
                #expect(root.items.contains("resource-list") != root.items.contains("resource-view-menu"))
                #expect(root.items.contains("resource-query") != root.items.contains("resource-search"))
                #expect(root.items.isSuperset(of: ["resource-filter", "resource-sort-menu", "resource-direction"]))
                #expect(root.trailing.suffix(3).map(\.id) == [.resourceSort, .resourceMore, .task])
                #expect(root.group(for: "resource-more") == .resourceMore)
                #expect(root.geometry(for: "resource-more") == .standalone)
                #expect(root.trailing.last?.items == ["root-task-center"])
                #expect(root.group(for: "resource-sort-menu") == .resourceSort)
            }
        }
        let active = ResourceToolbarSpace(width: 520, title: true, searching: true)
        #expect(RootToolbarLayout(.resourceManagement, resourceSpace: active).items.contains("resource-query"))
        let detail = RootToolbarLayout(.resourceManagement, route: .workDetail(1))
        #expect(!detail.items.contains("resource-filter"))
        #expect(!detail.items.contains("resource-more"))
        #expect(ResourceMoreAction.allCases.map(\.title) == [.resourceUIRecheck, .resourceUIResetLayout])
        #expect(ResourceFilter.choices(for: .works).contains(.missingLogo))
        #expect(!ResourceFilter.choices(for: .works).contains(.missingPortrait))
        #expect(ResourceFilter.choices(for: .characters).contains(.missingPortrait))
        #expect(!ResourceFilter.choices(for: .characters).contains(.missingBackground))
    }

    @Test func resourceSectionRestoresSharedBackgroundConfiguration() throws {
        _ = NSApplication.shared
        let glass = RootToolbarGlass()
        let probe = ResourceBackgroundProbe()
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1340, height: 640),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: ResourceToolbarFixture(glass: glass, probe: probe))
        defer {
            window.contentViewController = nil
            window.close()
        }
        func waitUntil(_ ready: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(1)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            while !ready() && Date() < deadline
            return ready()
        }
        for (width, suffix) in [(CGFloat(1100), "-text"), (640, "")] {
            let layout = RootToolbarLayout(.resourceManagement, resourceSpace: .init(width: width, title: true))
            let works = "resource-works" + suffix, characters = "resource-characters" + suffix
            for resize in [false, true] {
                glass.select(RootToolbarLayout(.home), animated: false)
                try #require(waitUntil { self.actionIDs(in: window.toolbar) == Page.home.actionIDs })
                probe.backgrounds.removeAll()
                glass.navigate(to: layout, reduceMotion: false)
                try #require(waitUntil {
                    probe.backgrounds[works] == .hidden && probe.backgrounds[characters] == .hidden
                })
                if resize { glass.windowResized() } else { glass.endTransition() }
                #expect(waitUntil { probe.backgrounds[works] == .visible && probe.backgrounds[characters] == .visible })
                let ids = try #require(window.toolbar).items.map(\.itemIdentifier.rawValue)
                let first = try #require(ids.firstIndex(of: works))
                #expect(Array(ids[first...].prefix(3)) == [works, characters, NSToolbarItem.Identifier.space.rawValue])
                #expect(!window.isVisible)
            }
        }
    }

    @Test("Root and detail toolbars return glass ownership to AppKit on resize")
    func nativeGlassDuringResize() {
        let glass = RootToolbarGlass()
        let home = RootToolbarLayout(.home), search = RootToolbarLayout(.search)
        glass.select(home, animated: false)
        #expect(glass.usesNativeGlass && !glass.moving)
        glass.select(search, animated: true)
        #expect(!glass.usesNativeGlass && glass.moving)
        glass.windowResized()
        #expect(glass.usesNativeGlass && !glass.moving)
        glass.isLiveResizing = true
        glass.select(home, animated: true)
        #expect(glass.usesNativeGlass && !glass.moving)
        glass.isLiveResizing = false
        glass.select(RootToolbarLayout(.search, expanded: false), animated: false)
        #expect(glass.usesNativeGlass && !glass.moving)
        glass.select(RootToolbarLayout(.favoriteManagement), animated: true)
        glass.windowResized()
        #expect(glass.usesNativeGlass && !glass.moving)
        let detail = RootToolbarLayout(.favoriteManagement, route: .bookDetail("book"))
        #expect(detail.trailing.flatMap(\.items) == ["book-edit-metadata", "book-fetch-metadata", "book-rescan-cover", "root-task-center"])
        glass.select(detail, animated: true)
        glass.windowResized()
        #expect(glass.usesNativeGlass && !glass.moving)
        glass.navigate(to: home, reduceMotion: true)
        let held = glass.shapes
        glass.sample(at: 0, ready: false)
        #expect(glass.holdsUntilLayout && glass.shapes == held)
        glass.sample(at: 0.01, ready: true)
        #expect(glass.usesNativeGlass && !glass.moving && glass.layout == home)
    }

    @Test("The visible detail selects the actions and a task with a trailing neighbour moves with its glass")
    func detailActionsAndMovingTask() throws {
        for page in [LibraryDestination.search, .collectionManagement, .tagCategory(.work)] {
            let work = RootToolbarLayout(page, route: .workDetail(1), reservesQuerySpace: true)
            #expect(work.groups.map(\.id) == [.topic, .task] && !work.reservesQuerySpace)
            #expect(work == RootToolbarLayout(page, route: .characterDetail(2)))
            #expect(RootToolbarLayout(page, route: .collectionDetail("3")).groups.map(\.id) == [.task])
        }
        let glass = RootToolbarGlass()
        let management = RootToolbarLayout(.collectionManagement)
        let favorites = RootToolbarLayout(.favoriteManagement)
        let id = "root-task-center"
        let start = CGRect(x: 800, y: 8, width: 36, height: 36)
        let end = start.offsetBy(dx: 48, dy: 0)
        glass.select(management, animated: false)
        glass.updateFrames([id: start, "management-candidates": end])
        glass.recordNativeTrailingCenter(end.midX)
        glass.select(favorites, animated: true)
        // Favorites now supplies two layout controls. Glass resolves its offset
        // only once the entire destination has reported its final frames.
        glass.updateFrames([id: end.offsetBy(dx: 4, dy: 0),
                            "favorites-layout-card": start.offsetBy(dx: -36, dy: 0),
                            "favorites-layout-row": start])
        #expect(glass.targetOffsetX == -4)
        glass.sample(at: 1, ready: true)
        glass.sample(at: 1.12, ready: true)
        let center = try #require(glass.glyphs[id]?.center.x)
        #expect(center > start.midX && center < end.midX)
        #expect(glass.shapes[.task]?.midX == center)
        let halfway = glass.glyphs
        glass.select(management, animated: true)
        #expect(glass.glyphs == halfway)
    }

    @Test("Home and Search symbols follow the glass and reverse from their presented positions")
    func symbolMorphReversal() throws {
        let home = RootToolbarLayout(.home), search = RootToolbarLayout(.search)
        func itemFrames(_ layout: RootToolbarLayout) -> [String: CGRect] {
            var trailing: CGFloat = 1160
            var frames: [String: CGRect] = [:]
            for group in layout.groups.reversed() {
                for id in group.items.reversed() {
                    let width: CGFloat = id.hasSuffix("-menu") ? 50 : 36
                    trailing -= width
                    frames[id] = CGRect(x: trailing, y: 8, width: width, height: 36)
                }
                trailing -= 10
            }
            return frames
        }
        let homeFrames = itemFrames(home), searchFrames = itemFrames(search)
        let glass = RootToolbarGlass()
        glass.select(home, animated: false)
        glass.updateFrames(homeFrames)
        glass.select(search, animated: true)
        glass.updateFrames(searchFrames)
        glass.sample(at: 1, ready: false)
        #expect(glass.glyphs["home-shuffle"]?.visibility == 1)
        glass.sample(at: 2, ready: true)
        glass.sample(at: 2.105, ready: true)
        let partial = glass.glyphs
        for id in ["home-shuffle", "search-help", "search-mode-broad", "search-sort-menu", "search-layout-row"] {
            let glyph = try #require(partial[id])
            #expect(glyph.visibility > 0 && glyph.visibility < 1)
            #expect(glass.shapes[glyph.group]?.contains(glyph.center) == true)
        }
        let task = try #require(partial["root-task-center"])
        #expect(task.visibility == 1 && task.center.x == homeFrames["root-task-center"]?.midX)
        var crossing = try #require(partial["home-shuffle"])
        crossing.center = task.center
        #expect(crossing.opacity(among: partial) == 0)
        #expect(ToolbarButtonGeometry.standalone.slotWidth == ToolbarButtonGeometry.trailingTask.slotWidth)
        #expect(ToolbarButtonGeometry.segment.faceWidth == ToolbarButtonGeometry.trailingTask.faceWidth)
        glass.select(home, animated: true)
        #expect(glass.glyphs == partial)
        glass.updateFrames(homeFrames)
        glass.sample(at: 3, ready: true)
        glass.sample(at: 3.08, ready: true)
        let shuffle = try #require(glass.glyphs["home-shuffle"])
        let initialShuffle = try #require(partial[shuffle.id])
        let sort = try #require(glass.glyphs["search-sort-menu"])
        let initialSort = try #require(partial[sort.id])
        #expect(shuffle.visibility > initialShuffle.visibility)
        #expect(sort.visibility < initialSort.visibility)
        glass.windowResized()
        #expect(glass.glyphs.isEmpty && glass.usesNativeGlass)
        glass.select(search, animated: false)
        #expect(glass.glyphs.isEmpty && glass.usesNativeGlass)
    }

    private func actionIDs(in toolbar: NSToolbar?) -> [String] {
        toolbar?.items.map(\.itemIdentifier.rawValue).filter { Page.allActionIDs.contains($0) } ?? []
    }
}

// A window that is never ordered on screen installs toolbar items but does not
// composite their material. Observe what SwiftUI sends to the group instead.
@MainActor private final class ResourceBackgroundProbe {
    var backgrounds: [String: Visibility] = [:]
}

private struct ResourceToolbarFixture: View {
    let glass: RootToolbarGlass
    let probe: ResourceBackgroundProbe
    var body: some View {
        let layout = glass.layout ?? RootToolbarLayout(.home)
        let background: Visibility = glass.usesNativeGlass ? .visible : .hidden
        MainWindowSplitView {
            Text("Sidebar")
        } detail: {
            Text("Content")
        } actions: {
            if layout.group(for: "resource-more") != nil {
                ResourceLeadingToolbar(layout: layout, background: background) { group, visibility in
                    ForEach(group.items, id: \.self) { id in
                        item(id, visibility)
                    }
                }
                ToolbarItem(id: "file-environment", placement: MainWindowToolbarLayout.actionPlacement) { Text("Development") }
                    .sharedBackgroundVisibility(.hidden)
            }
            FixtureActions(groups: layout.trailing.map(\.items))
        }
        .toolbar(removing: .title)
    }

    private func item(_ id: String, _ background: Visibility) -> some ToolbarContent {
        probe.backgrounds[id] = background
        return ToolbarItem(id: id, placement: MainWindowToolbarLayout.actionPlacement) { Button(id) {} }
            .sharedBackgroundVisibility(background)
    }
}

private enum Page {
    case home, search, coverSearch, categoryWide, categoryCompact, management, favorites, detail

    var isCategory: Bool { self == .categoryWide || self == .categoryCompact }

    var actionIDs: [String] { groups.flatMap { $0 } }

    var groups: [[String]] {
        switch self {
        case .home: [["home-shuffle"], ["root-task-center"]]
        case .detail: [["book-edit-metadata", "book-fetch-metadata", "book-rescan-cover"], ["root-task-center"]]
        case .management: [["management-create", "management-update"], ["management-more"], ["root-task-center"], ["management-candidates"]]
        case .favorites: [["favorites-layout-card", "favorites-layout-row"], ["root-task-center"]]
        case .search: [["search-mode-broad", "search-mode-exact"],
                       ["search-sort-menu", "search-sort-direction", "search-grouping"],
                       ["search-layout-card", "search-layout-cover", "search-layout-row", "search-layout-expandedRow"],
                       ["search-help", "root-task-center"]]
        case .coverSearch: [["search-grouping"], ["search-layout-menu"], ["search-help", "root-task-center"]]
        case .categoryWide, .categoryCompact: [["category-sort", "category-direction"], ["root-task-center"]]
        }
    }

    static let allActionIDs: Set<String> = Set(
        [Page.home, .search, .coverSearch, .categoryWide, .categoryCompact, .management, .favorites, .detail].flatMap(\.actionIDs)
    )
}

@MainActor
@Observable
private final class FixtureState {
    var page = Page.home
}

/// Uses the production split/toolbar boundary and placement, with inert actions
/// in place of database-backed pages. Details contribute the navigation back button.
private struct Fixture: View {
    let state: FixtureState
    let identity: Bool

    var body: some View {
        MainWindowSplitView {
            Text("Sidebar")
        } detail: {
            Text("Content")
                .navigationTitle("Content")
                .toolbar {
                    if state.page == .detail {
                        ToolbarItem(id: "detail-back", placement: .navigation) {
                            Button("Back") {}
                        }
                    }
                }
        } actions: {
            if identity {
                if state.page.isCategory {
                    ToolbarItem(id: "category-identity", placement: .navigation) { Text("Development") }
                } else {
                    ToolbarItem(id: "test-identity", placement: .principal) { Text("Development") }
                }
            }
            if state.page.isCategory {
                ToolbarItem(id: "category-pages", placement: .principal) { Button("Category") {} }
            }
            FixtureActions(groups: state.page.groups)
        }
        .toolbar(removing: .title)
    }
}

private struct FixtureActions: ToolbarContent {
    let groups: [[String]]

    var body: some ToolbarContent {
        let task = groups.firstIndex { $0.contains("root-task-center") }!
        MainWindowToolbarGroups(groups: groups, anchor: task, actions: buttons, anchoredActions: buttons)
    }

    @ToolbarContentBuilder
    private func buttons(_ ids: [String]) -> some ToolbarContent {
        ForEach(ids, id: \.self) { id in
            ToolbarItem(id: id, placement: MainWindowToolbarLayout.actionPlacement) { Button(id) {} }
        }
    }
}
