import SwiftUI

enum ManagementSide: Hashable { case left, right }
enum ManagementGroupSort: String, Codable { case original, name, count }

struct ManagementSearchRequest: Equatable {
    let id = UUID()
    let side: ManagementSide
    let showCandidates: Bool
}

struct ManagementDisplayOptions: Codable, Equatable {
    var left: CGFloat = 280
    var right: CGFloat = 360
    var sort: ManagementGroupSort = .original
    var descending = false
    var pinRecommended = true

    static func load(_ data: Data?) -> Self {
        guard let data, var value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        value.left = min(380, max(220, value.left))
        value.right = min(480, max(310, value.right))
        return value
    }
}

/// Width is measured inside the navigation detail column. Temporary layouts never write preferences.
struct ManagementPaneLayout: Equatable {
    let left: CGFloat
    let right: CGFloat
    let leftPinned: Bool
    let rightPinned: Bool
    let leftWidthRange: ClosedRange<CGFloat>
    let rightWidthRange: ClosedRange<CGFloat>

    init(width: CGFloat, options: ManagementDisplayOptions, showRight: Bool, comparing: Bool) {
        let minimum: CGFloat = comparing ? 508 : 440
        let budget = max(0, width - minimum - 36)
        leftPinned = budget >= 220
        let fitsBoth = budget >= 220 + 310 + 12
        rightPinned = showRight && fitsBoth
        let leftMax = rightPinned ? budget - 322 : budget
        let maxLeft = leftPinned ? min(380, leftMax) : max(0, min(380, width - 24))
        let maxRight = rightPinned ? min(480, budget - 232) : max(0, min(480, width - 24))
        let leftWidth = min(options.left, maxLeft)
        let rightWidth = min(options.right, rightPinned ? budget - leftWidth - 12 : maxRight)
        left = leftWidth
        right = rightWidth
        let resizeLeftMax = rightPinned ? max(220, min(maxLeft, budget - 12 - rightWidth)) : maxLeft
        let resizeRightMax = rightPinned ? max(310, min(maxRight, budget - 12 - leftWidth)) : maxRight
        leftWidthRange = min(220, resizeLeftMax)...resizeLeftMax
        rightWidthRange = min(310, resizeRightMax)...resizeRightMax
    }
}

@MainActor @Observable
final class ManagementBrowserState {
    let series: Bool
    let preferences: AppPreferences
    var width: CGFloat = 1000 {
        didSet {
            if (overlay == .left && layout.leftPinned) || (overlay == .right && layout.rightPinned) { overlay = nil }
        }
    }
    var overlay: ManagementSide?
    var lastSide: ManagementSide?
    var searchRequest: ManagementSearchRequest?
    var hideCandidatesForReview = false {
        didSet { if hideCandidatesForReview && overlay == .right { overlay = nil } }
    }
    var comparing = false
    var reviewing = false

    init(series: Bool, preferences: AppPreferences) {
        self.series = series
        self.preferences = preferences
    }

    private var options: ManagementDisplayOptions {
        get { series ? preferences.seriesDisplay : preferences.versionsDisplay }
        set {
            if series { preferences.seriesDisplay = newValue }
            else { preferences.versionsDisplay = newValue }
        }
    }
    var sort: ManagementGroupSort {
        get { options.sort }
        set { options.sort = newValue }
    }
    var descending: Bool {
        get { options.descending }
        set { options.descending = newValue }
    }
    var pinRecommended: Bool {
        get { options.pinRecommended }
        set { options.pinRecommended = newValue }
    }
    private var prefersRight: Bool {
        get { series ? preferences.isCollectionCandidateAreaVisible : preferences.isVersionCandidateAreaVisible }
        set {
            if series { preferences.isCollectionCandidateAreaVisible = newValue }
            else { preferences.isVersionCandidateAreaVisible = newValue }
        }
    }
    var layout: ManagementPaneLayout {
        ManagementPaneLayout(width: width, options: options, showRight: prefersRight && !hideCandidatesForReview, comparing: comparing)
    }
    var rightVisible: Bool { !hideCandidatesForReview && (layout.rightPinned || overlay == .right) }

    func resize(_ side: ManagementSide, to width: CGFloat) {
        guard width.isFinite else { return }
        let range = side == .left ? layout.leftWidthRange : layout.rightWidthRange
        let proposed = min(range.upperBound, max(range.lowerBound, width.rounded()))
        if side == .left {
            options.left = max(220, proposed)
        } else {
            options.right = max(310, proposed)
        }
    }

    func resetWidths() {
        options.left = 280
        options.right = 360
    }

    func toggleCandidates() {
        guard !hideCandidatesForReview else { return }
        let canPin = ManagementPaneLayout(width: width, options: options, showRight: true, comparing: comparing).rightPinned
        if canPin {
            overlay = nil
            prefersRight.toggle()
        } else {
            overlay = overlay == .right ? nil : .right
        }
    }

    /// The window, the active list and the review panel can all receive Escape.
    /// The field editor handles marked text and clears its query first.
    func dismissOverlay() -> Bool {
        guard overlay != nil else { return false }
        overlay = nil
        return true
    }

    func focusSearch(candidates: Bool = false) {
        let side: ManagementSide = (candidates || lastSide == .right) && !hideCandidatesForReview ? .right : .left
        if side == .right && !rightVisible { toggleCandidates() }
        if side == .left { overlay = layout.leftPinned ? nil : .left }
        lastSide = side
        searchRequest = .init(side: side, showCandidates: candidates)
    }
}
