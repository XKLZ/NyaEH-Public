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

    @Test("Every sidebar route can transition directly to every other route")
    func sidebarTransitionMatrix() {
        let pages: [LibraryDestination] = [.home, .search, .tagCategory(.work), .tagCategory(.creator), .tagCategory(.tags),
                                            .favoriteManagement, .collectionManagement, .versionManagement, .importLibrary, .developmentTools]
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

    private func actionIDs(in toolbar: NSToolbar?) -> [String] {
        toolbar?.items.map(\.itemIdentifier.rawValue).filter { Page.allActionIDs.contains($0) } ?? []
    }
}

private enum Page {
    case home, search, coverSearch, categoryWide, categoryCompact, management, favorites, detail

    var isCategory: Bool { self == .categoryWide || self == .categoryCompact }
    var ownsToolbar: Bool { self == .detail }

    var actionIDs: [String] { groups.flatMap { $0 } }

    var groups: [[String]] {
        switch self {
        case .home: [["home-shuffle"], ["root-task-center"]]
        case .detail: [["book-edit-metadata", "book-fetch-metadata", "book-rescan-cover"], ["book-task-center"]]
        case .management: [["management-create", "management-update"], ["root-task-center"], ["management-candidates"]]
        case .favorites: [["root-task-center"]]
        case .search: [["search-mode-broad", "search-mode-exact"],
                       ["search-sort-menu", "search-sort-direction", "search-grouping"],
                       ["search-layout-card", "search-layout-row", "search-layout-expandedRow"],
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
/// in place of database-backed pages. Book details contribute their own actions.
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
                    if state.page.ownsToolbar { FixtureActions(groups: state.page.groups) }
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
            if !state.page.ownsToolbar { FixtureActions(groups: state.page.groups) }
        }
        .toolbar(removing: .title)
    }
}

private struct FixtureActions: ToolbarContent {
    let groups: [[String]]

    var body: some ToolbarContent {
        let task = groups.firstIndex { $0.contains("root-task-center") || $0.contains("book-task-center") }!
        MainWindowToolbarGroups(groups: groups, anchor: task, actions: buttons, anchoredActions: buttons)
    }

    @ToolbarContentBuilder
    private func buttons(_ ids: [String]) -> some ToolbarContent {
        ForEach(ids, id: \.self) { id in
            ToolbarItem(id: id, placement: MainWindowToolbarLayout.actionPlacement) { Button(id) {} }
        }
    }
}
