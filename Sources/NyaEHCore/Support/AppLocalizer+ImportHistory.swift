import Foundation

extension AppLocalizer {
    var importHistoryVisitedPages: String {
        switch language {
        case .zhHans: "已检索的站点页"
        case .zhHant: "已檢索的網站頁面"
        case .ja: "検索済みのサイトページ"
        case .ko: "검색한 사이트 페이지"
        case .en, .system: "Site pages searched"
        }
    }

    var importHistoryRemainingPages: String {
        switch language {
        case .zhHans: "尚未检索的站点页"
        case .zhHant: "尚未檢索的網站頁面"
        case .ja: "未検索のサイトページ"
        case .ko: "아직 검색하지 않은 사이트 페이지"
        case .en, .system: "Site pages still available"
        }
    }

    func importHistoryBatchSize(_ count: Int) -> String {
        switch language {
        case .zhHans, .zhHant: "本批 \(count) 本"
        case .ja: "このバッチは \(count) 冊"
        case .ko: "이 배치에 \(count)권"
        case .en, .system: count == 1 ? "1 book in this batch" : "\(count) books in this batch"
        }
    }
}
