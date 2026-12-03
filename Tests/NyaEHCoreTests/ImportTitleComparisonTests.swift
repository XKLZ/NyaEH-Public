import Foundation
import Testing
@testable import NyaEHCore

@Suite("Import candidate title comparison")
struct ImportTitleComparisonTests {
    private func compare(_ filename: String, _ title: String, japanese: String? = nil) -> ImportTitleComparison {
        let candidate = ImportGalleryCandidate(id: "1/abc", title: title, url: URL(string: "https://example.test/g/1/abc/")!,
            metadata: GalleryMetadata(hash: "fixture", title: title, titleJpn: japanese))
        return ImportTitleComparison(archiveURL: URL(fileURLWithPath: "/\(filename)"), candidate: candidate)
    }

    private func highlights(_ match: ImportTitleComparison) -> (local: [String], candidate: [String]) {
        (match.localMatches.map { String(match.localTitle[$0]) },
         match.candidateMatches.map { String(match.candidateTitle[$0]) })
    }

    @Test("Uses the closer Japanese field and highlights shared words, leaving different volume numbers untouched")
    func japaneseVolume() {
        let match = compare("星の物語　第０２巻 [中文].cbz", "Story of the Stars Vol. 3", japanese: "星の物語 第03巻")
        #expect(match.usesJapaneseTitle && match.isComparable)
        #expect(match.localTitle == "星の物語　第０２巻 [中文]")
        #expect(highlights(match).local == ["星の物語", "第", "巻"])
        #expect(highlights(match).candidate == ["星の物語", "第", "巻"])
    }

    @Test("Canonical Unicode, width, case, whitespace and known release fields compare equally")
    func typographicDifferences() {
        let match = compare("ＣＡＦＥ\u{301}　Moon [重压缩] [1200px].zip", "Café  moon", japanese: "カフェ")
        #expect(!match.usesJapaneseTitle && match.isComparable)
        #expect(match.localTitle.hasSuffix("[1200px]"))
        #expect(highlights(match).local == ["ＣＡＦＥ\u{301}", "Moon"])
        #expect(highlights(match).candidate == ["Café", "moon"])
    }

    @Test("Distinct chapters, revision markers and unknown bracketed text remain visible")
    func significantEditionMarks() {
        let match = compare("桜の庭 前篇 [修訂版].cbz", "桜の庭 後篇 [通常版]")
        #expect(match.isComparable)
        #expect(highlights(match).local == ["桜の庭", "篇", "[", "版]"])
        #expect(highlights(match).candidate == ["桜の庭", "篇", "[", "版]"])
        #expect(match.localTitle.contains("[修訂版]") && match.candidateTitle.contains("[通常版]"))
        let edition = compare("桜の庭 [修訂版].cbz", "桜の庭 [通常版]", japanese: "桜の庭 [修訂版]")
        #expect(edition.usesJapaneseTitle)
    }

    @Test("Shared release information and numbering do not align unrelated languages")
    func differentLanguages() {
        let match = compare("[Studio Moon] 風の物語 Vol.02.cbz", "[Studio Moon] Wind across the Valley Vol.02")
        #expect(!match.usesJapaneseTitle && !match.isComparable)
        #expect(match.localMatches.isEmpty && match.candidateMatches.isEmpty)
        let weak = compare("風の物語.cbz", "水の庭園")
        #expect(!weak.isComparable)
        #expect(weak.localMatches.isEmpty && weak.candidateMatches.isEmpty)
    }

    @Test("A title inside an outer field matches the Japanese field without highlighting delimiters or credits")
    func wrappedTitle() {
        for file in ["【霧の庭】.cbz", "[霧の庭].cbz", "(C105) [Studio Moon] 【霧の庭】 第02巻 [中文].cbz"] {
            let match = compare(file, "Garden in the Mist", japanese: "霧の庭")
            #expect(match.usesJapaneseTitle && match.isComparable)
            #expect(highlights(match).local == ["霧の庭"])
            #expect(highlights(match).candidate == ["霧の庭"])
        }
        let bothQuoted = compare("【霧の庭】.zip", "「霧の庭」")
        #expect(highlights(bothQuoted).local == ["霧の庭"])
        #expect(highlights(bothQuoted).candidate == ["霧の庭"])
        let quotedEdition = compare("[Studio Moon] 【霧の庭】 [修訂版].zip", "[Studio Moon] 「霧の庭」 [通常版]")
        #expect(quotedEdition.isComparable && highlights(quotedEdition).local.contains("霧の庭"))
        let wrappedRelease = compare("[霧の庭] [1200px].cbz", "[霧の庭] [2400px]")
        #expect(wrappedRelease.isComparable && highlights(wrappedRelease).local.contains("[霧の庭]"))
    }

    @Test("A shared bracketed circle, convention or issue number cannot establish a title match")
    func bracketedCredits() {
        let examples = [
            ("[Studio Moon] 第02期.cbz", "Studio Moon 第02期"),
            ("(C105) 第02巻.zip", "C105 第02巻"),
            ("【第03号】.cbz", "第03号"),
            ("【霧の庭社團】 第02巻.cbz", "霧の庭社團 第02巻"),
            ("[月灯]【冬の空】 第02巻.cbz", "[月灯] 海の物語 第02巻"),
            ("[Moon Garden] 第03巻.cbz", "[Moon Garden] 第05巻"),
            ("[Moon Garden] 春夏秋冬.cbz", "Moon Garden"),
            ("[Blue] Issue 07.cbz", "Another Story Issue 07"),
            ("[Moon] No.02.cbz", "[Star] No.02")
        ]
        for (file, other) in examples {
            let match = compare(file, other)
            #expect(!match.isComparable)
            #expect(match.localMatches.isEmpty && match.candidateMatches.isEmpty)
        }
    }

    @Test("Only matching words receive ranges, including around punctuation and extended graphemes")
    func originalRanges() {
        let match = compare("Quiet Garden 👩🏽‍🌾.cbz", "Quiet Garden")
        #expect(match.isComparable)
        #expect(highlights(match).local == ["Quiet", "Garden"])
        #expect(highlights(match).candidate == ["Quiet", "Garden"])
        let punctuation = compare("Quiet Garden – Rising.cbz", "Quiet garden – Setting")
        #expect(highlights(punctuation).local == ["Quiet", "Garden", "–"])
        #expect(highlights(punctuation).candidate == ["Quiet", "garden", "–"])
        let sameVolume = compare("Quiet Garden ０２.cbz", "Quiet Garden 02")
        #expect(highlights(sameVolume).local == ["Quiet Garden ０２"])
        #expect(highlights(sameVolume).candidate == ["Quiet Garden 02"])
    }

    @Test("a whole title match highlights both original strings, preserving brackets, punctuation, credits and width")
    func wholeTitleAndEdition() {
        let local = "(C105) [Atelier] ～星の庭～ 第０２巻 [修訂版] [1200px]"
        let title = "(C105) [Atelier] ～星の庭～ 第02巻 [修訂版] [1200px]"
        let match = compare(local + ".cbz", "Garden of Stars 2", japanese: title)
        #expect(match.usesJapaneseTitle && match.score == 1)
        #expect(highlights(match).local == [local] && highlights(match).candidate == [title])
        let credits = compare("星の庭 [Atelier Moon].cbz", "星の庭 [Atelier Moon] 増補")
        #expect(highlights(credits).local.contains("[Atelier"))
        #expect(highlights(credits).local.contains("Moon]"))
        for (right, wrong) in [("第02巻","第03巻"), ("上篇","下篇"), ("修訂版","通常版"), ("Rev. 2","Rev. 3")] {
            let file = "Quiet Garden [\(right)] [1200px].cbz"
            let correct = compare(file, "Quiet Garden [\(right)] [2400px]")
            let different = compare(file, "Quiet Garden [\(wrong)] [1200px]")
            #expect(correct.score - different.score > 0.1)
        }
    }

    @Test("ranking respects individual picks and URLs; bilingual full-title and volume match outranks image evidence")
    func rankedAlternatives() {
        let book = LibraryBook(title: "Local", hash: "file", filepath: "/[月灯] 夜の庭 第02巻.cbz", type: .archive, fileCount: 24)
        func candidate(_ id: Int, _ title: String, _ evidence: String, pages: Int = 24, japanese: String? = nil) -> ImportGalleryCandidate {
            let url = URL(string: "https://e-hentai.org/g/\(id)/abc/")!
            return ImportGalleryCandidate(id: "\(id)/abc", title: title, url: url,
                metadata: GalleryMetadata(hash: "file", title: title, titleJpn: japanese, status: .correct, pages: pages), evidence: [evidence])
        }
        let wrong = candidate(1, "[月灯] 夜の庭 第03巻", "sha1")
        let title = candidate(2, "Night Garden", "filename", japanese: "[月灯] 夜の庭 第02巻")
        let manual = candidate(3, "Unrelated", "manualURL")
        var member = ImportReviewMember(batchID: 1, bookID: 1, book: book)
        member.search = ImportCandidateSearch(candidates: [wrong, title, manual])
        #expect(member.rankedCandidates.map(\.id) == [manual.id, title.id, wrong.id])
        #expect(member.automaticCandidate == nil && member.decision == .undecided)
        member.decision = .selected(wrong.id)
        #expect(member.rankedCandidates.map(\.id) == [wrong.id, manual.id, title.id])

        let distant = candidate(4, title.metadata!.titleJpn!, "filename", pages: 35)
        let other = candidate(5, title.metadata!.titleJpn!, "filename")
        let sha = candidate(6, title.metadata!.titleJpn!, "sha1", pages: 30)
        member.search = ImportCandidateSearch(candidates: [distant, other, title, sha], preselectedID: sha.id, isComplete: false)
        member.decision = .undecided
        #expect(member.rankedCandidates.map(\.id) == [sha.id, other.id, title.id, distant.id])
        #expect(member.automaticCandidate == nil)
    }

    @Test("Inputs above the work budget retain their full original title without speculative highlights")
    func longTitles() {
        let repeated = String(repeating: "春秋", count: 10_000)
        let giantCluster = "a" + String(repeating: "\u{301}", count: 10_000)
        for title in [repeated, giantCluster, String(repeating: "星", count: 400)] {
            let match = compare("星の物語.cbz", title)
            #expect(match.candidateTitle == title)
            #expect(!match.isComparable)
            #expect(match.localMatches.isEmpty && match.candidateMatches.isEmpty)
        }
    }
}
