// 创建、解析和更新书库书签时使用同一宿主的访问模式。

import Foundation

enum LibraryBookmarkService: Sendable {
    case ordinary, securityScoped

    func bookmarkData(for url: URL) throws -> Data {
        try TestRuntime.validateSourceRoot(url)
        return try url.bookmarkData(options: self == .ordinary ? [] : [.withSecurityScope],
                                    includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: self == .ordinary ? [.withoutUI, .withoutMounting] : [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        try TestRuntime.validateSourceRoot(url)
        return (url, isStale)
    }
}
