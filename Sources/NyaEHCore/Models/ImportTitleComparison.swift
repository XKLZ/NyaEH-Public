import Foundation

/// Display-only evidence. All highlight ranges refer to the original, displayed strings.
struct ImportTitleComparison: Equatable, Sendable {
    let localTitle: String
    let candidateTitle: String
    let usesJapaneseTitle: Bool
    let isComparable: Bool
    let score: Double
    let localMatches: [Range<String.Index>]
    let candidateMatches: [Range<String.Index>]

    init(archiveURL: URL, candidate: ImportGalleryCandidate) {
        self.init(local: ComparedTokens(archiveURL.deletingPathExtension().lastPathComponent), candidate: candidate)
    }

    fileprivate init(local: ComparedTokens, candidate: ImportGalleryCandidate) {
        localTitle = local.original
        let primary = candidate.metadata?.title.flatMap { $0.isEmpty ? nil : $0 } ?? candidate.title
        var text = primary
        var best = TitleAlignment(local: local, other: ComparedTokens(primary))
        if let alternative = candidate.metadata?.titleJpn, !alternative.isEmpty, alternative != primary {
            let japanese = TitleAlignment(local: local, other: ComparedTokens(alternative))
            if japanese.score > best.score {
                text = alternative
                best = japanese
            }
        }
        candidateTitle = text
        usesJapaneseTitle = text != primary
        score = best.score
        isComparable = best.score > 0
        localMatches = best.localMatches
        candidateMatches = best.otherMatches
    }
}

extension ImportReviewMember {
    /// Ranking helps compare alternatives. Automatic eligibility continues to use the original discovery evidence.
    var rankedCandidates: [ImportGalleryCandidate] {
        guard let candidates = search?.candidates, candidates.count > 1 else { return search?.candidates ?? [] }
        let title = ComparedTokens(URL(fileURLWithPath: book.filepath).deletingPathExtension().lastPathComponent)
        let chosenID: String?
        switch decision {
        case .selected(let id): chosenID = id
        case .accepted(let id) where confirmationSource == .individual: chosenID = id
        default: chosenID = nil
        }
        return candidates.enumerated().map { index, candidate in
            let sources = candidate.evidence
            let choice = chosenID == candidate.id ? 0 : 1
            let direct = sources.contains("manualURL") ? 0 : sources.contains("webinfoURL") ? 1 : 2
            // Two percentage points form a tie band. Fixed bins keep ordering transitive.
            let titleBand = -Int((ImportTitleComparison(local: title, candidate: candidate).score * 50).rounded())
            let evidence = sources.contains("localCache") ? 0 : sources.contains("sha1") ? 1 : 2
            let counts = ImportPageComparison(local: book.fileCount, gallery: candidate.metadata?.pages)
            let distance: Int
            if let local = counts.local, let gallery = counts.gallery { distance = abs(local - gallery) }
            else { distance = Int.max }
            return (candidate, (choice, direct, titleBand, evidence, distance, index))
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }
}

private enum TokenKind { case word, ideograph, number, symbol }

fileprivate struct ComparedTokens {
    struct Token {
        var key: String
        var range: Range<String.Index>
        let kind: TokenKind
        let field: Int?
        let noise: Bool

        // Shared release metadata, dates or volume markers alone are not evidence
        // that comparing the two titles word by word is meaningful.
        var anchorWeight: Int {
            guard !noise, kind == .word || kind == .ideograph,
                  !ComparedTokens.nonTitleWords.contains(key) else { return 0 }
            return min(12, key.count)
        }

        var fullWeight: Double {
            if noise { return 0.08 }
            if kind == .symbol { return 0.3 }
            if kind == .number { return field == nil ? 3.0 : 1.5 }
            let length = Double(min(8, key.count))
            return field == nil ? 3 + length : 1 + 0.4 * length
        }
    }

    static let nonTitleWords: Set<String> = [
        "the", "and", "of", "a", "an", "vol", "volume", "ch", "chapter", "part", "ver", "version", "revision", "edition", "digital",
        "no", "nr", "num", "number", "issue", "comiket", "comitia", "c",
        "第", "話", "话", "巻", "卷", "期", "号", "號", "編", "篇", "集", "部", "上", "下", "中", "版", "の"
    ]
    private static let closingDelimiters = ["(": ")", "[": "]", "【": "】", "「": "」", "『": "』"]
    private static let creditWords: Set<String> = ["studio", "circle", "publisher", "press"]
    private static let releaseOrCredit = try! NSRegularExpression(
        pattern: #"(?i)^(?:c\d{1,4}|comiket\s*\d*|第?[0-9一二三四五六七八九十百〇零]+[期号號巻卷話话])$|社团|社團|サークル|工作室"#
    )
    private static let editionPattern = try! NSRegularExpression(pattern:
        #"(?i)(第\s*[0-9一二三四五六七八九十百〇零]+\s*[巻卷話话章期部]|\b(?:vol(?:ume)?|chapter|part|ch)\.?\s*[0-9]+|[前後后上下中][篇編编巻卷])|[修改][訂订正][版稿]?|(?:完全|増補|增补|特別|特别|初回|通常|原)[版本]|\b(?:rev(?:ision)?|ver(?:sion)?|v)\.?\s*\d+(?:\.\d+)*|\b(?:revised|standard|special) edition\b"#
    )

    let tokens: [Token]
    let valid: Bool
    let original: String

    var editionMarkers: Set<String> {
        let text = original.precomposedStringWithCompatibilityMapping.lowercased()
        let matches = Self.editionPattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var markers = Set(matches.compactMap { match -> String? in
            guard let range = Range(match.range, in: text) else { return nil }
            let marker = String(text[range])
            if match.range(at: 1).location != NSNotFound,
               let ordinal = SeriesTitleAnalysis(title: "Book " + marker)?.ordinalEvidence?.key {
                return "volume-" + ordinal
            }
            return marker.filter { !$0.isWhitespace }
        })
        if matches.isEmpty, let ordinal = SeriesTitleAnalysis(title: text)?.ordinalEvidence?.key { markers.insert("volume-" + ordinal) }
        return markers
    }

    init(_ title: String) {
        original = title
        // Don't run regexes or quadratic sequence alignment on unbounded remote text.
        // In particular, one extended grapheme cluster can contain thousands of scalars.
        guard title.utf8.prefix(8_193).count <= 8_192 else { tokens = []; valid = false; return }
        let noise = ImportFilenameSearch.noiseRanges(in: title)
        var result: [Token] = []
        var noiseIndex = 0
        var closing: [String] = []
        var bracketField: Int?
        var cursor = title.startIndex
        let locale = Locale(identifier: "en_US_POSIX")
        while cursor < title.endIndex {
            if noiseIndex < noise.count, cursor >= noise[noiseIndex].upperBound { noiseIndex += 1 }
            let isNoise = noiseIndex < noise.count && noise[noiseIndex].contains(cursor)
            let next = title.index(after: cursor)
            let character = title[cursor]
            let start = cursor
            cursor = next
            if character.isWhitespace { continue }
            let key = String(character).precomposedStringWithCompatibilityMapping
                .folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
            let kind: TokenKind
            if character.isNumber { kind = .number }
            else if character.isLetter {
                let isEastAsian = key.unicodeScalars.contains {
                    $0.properties.isIdeographic || (0x3040...0x30ff).contains($0.value)
                        || (0x1100...0x11ff).contains($0.value) || (0xac00...0xd7af).contains($0.value)
                }
                kind = isEastAsian ? .ideograph : .word
            } else { kind = .symbol }
            if let delimiter = Self.closingDelimiters[key] {
                if closing.isEmpty { bracketField = result.count }
                closing.append(delimiter)
            }
            if let last = result.indices.last, (kind == .word || kind == .number),
               result[last].kind == kind, result[last].range.upperBound == start {
                result[last].key += key
                result[last].range = result[last].range.lowerBound..<next
            } else {
                result.append(Token(key: key, range: start..<next, kind: kind, field: bracketField, noise: isNoise))
            }
            if closing.last == key {
                closing.removeLast()
                if closing.isEmpty { bracketField = nil }
            }
            if result.count > 256 { tokens = []; valid = false; return }
        }
        tokens = result
        valid = !result.isEmpty
    }

    // A bracketed field needs independent title evidence. The other title must
    // supply the whole text of its core, so a shared credit before two different
    // titles cannot legitimize itself. Explicit title quotes may also corroborate
    // each other when enclosing the entire title.
    func titleTokens(comparedWith other: Self) -> [Token] {
        let outside = tokens.filter { $0.field == nil && $0.kind != .symbol }
        // A substantive unbracketed title takes precedence over an unlabeled
        // author/circle field that happens to be the other gallery's entire title.
        guard Self.core(outside).isEmpty else { return outside }
        let fields = Dictionary(grouping: tokens.filter { $0.field != nil }, by: \.field)
        let plainCore = Self.core(other.tokens.filter { $0.field == nil })
        let expected = plainCore.isEmpty ? other.quotedCore : plainCore
        let confirmed = fields.compactMap { field, contents -> Int? in
            guard !expected.isEmpty, Self.eligibleCore(contents) == expected else { return nil }
            return field
        }
        return tokens.filter { token in
            guard token.kind != .symbol else { return false }
            guard let field = token.field else { return true }
            return confirmed.count == 1 && confirmed[0] == field
        }
    }

    private var quotedCore: [String] {
        let fields = Dictionary(grouping: tokens.filter { $0.field != nil && !$0.noise }, by: \.field)
        let titles = fields.values.compactMap { contents -> [String]? in
            guard let first = contents.first, let last = contents.last,
                  ["【", "「", "『"].contains(first.key), Self.closingDelimiters[first.key] == last.key else { return nil }
            let core = Self.eligibleCore(contents)
            return core.isEmpty ? nil : core
        }
        return titles.count == 1 ? titles[0] : []
    }

    private static func core(_ tokens: [Token]) -> [String] {
        tokens.filter { $0.anchorWeight > 0 }.map(\.key)
    }

    private static func eligibleCore(_ tokens: [Token]) -> [String] {
        let text = tokens.filter { $0.kind != .symbol }.map(\.key).joined()
        guard !tokens.contains(where: { creditWords.contains($0.key) }),
              releaseOrCredit.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
        else { return [] }
        return core(tokens)
    }
}

private struct TitleAlignment {
    var score = 0.0
    var localMatches: [Range<String.Index>] = []
    var otherMatches: [Range<String.Index>] = []

    init(local: ComparedTokens, other: ComparedTokens) {
        guard local.valid, other.valid else { return }
        if local.tokens.elementsEqual(other.tokens, by: { $0.key == $1.key && $0.noise == $1.noise }),
           local.tokens.contains(where: { !$0.noise && $0.kind != .symbol }) {
            score = 1
            localMatches = [local.original.startIndex..<local.original.endIndex]
            otherMatches = [other.original.startIndex..<other.original.endIndex]
            return
        }
        let localContent = local.tokens.filter { !$0.noise }
        let otherContent = other.tokens.filter { !$0.noise }
        // A complete bracketed title can corroborate itself when only its release suffix changed.
        let sameContent = localContent.elementsEqual(otherContent, by: { $0.key == $1.key })
        let before = sameContent ? localContent : local.titleTokens(comparedWith: other)
        let after = sameContent ? otherContent : other.titleTokens(comparedWith: local)
        let localWeight = before.reduce(0) { $0 + $1.anchorWeight }
        let otherWeight = after.reduce(0) { $0 + $1.anchorWeight }
        guard min(localWeight, otherWeight) > 0 else { return }
        var shared = 0
        var run = 0
        var longest = 0
        var lastPair = (-2, -2)
        for (i, j) in Self.matches(before, after) {
            let weight = min(before[i].anchorWeight, after[j].anchorWeight)
            shared += weight
            if lastPair != (i - 1, j - 1) { run = 0 }
            run += weight
            longest = max(longest, run)
            lastPair = (i, j)
        }
        let sameCore = shared == localWeight && shared == otherWeight
        guard shared > 0, sameCore || (longest >= 2 && 2 * shared >= min(localWeight, otherWeight)) else { return }
        // Once the body establishes a relationship, compare the entire filename including credits and punctuation.
        let fullPairs = Self.matches(local.tokens, other.tokens)
        let total = local.tokens.reduce(0) { $0 + $1.fullWeight } + other.tokens.reduce(0) { $0 + $1.fullWeight }
        let overlap = fullPairs.reduce(0.0) { $0 + min(local.tokens[$1.0].fullWeight, other.tokens[$1.1].fullWeight) }
        score = 0.70 * Double(2 * shared) / Double(localWeight + otherWeight) + 0.30 * 2 * overlap / total
        let localEdition = local.editionMarkers, otherEdition = other.editionMarkers
        if localEdition != otherEdition {
            score *= localEdition.isEmpty || otherEdition.isEmpty ? 0.86 : 0.68
        }
        localMatches = Self.ranges(fullPairs.map(\.0), in: local.tokens)
        otherMatches = Self.ranges(fullPairs.map(\.1), in: other.tokens)
    }

    private static func matches(_ left: [ComparedTokens.Token], _ right: [ComparedTokens.Token]) -> [(Int, Int)] {
        let diff = right.map(\.key).difference(from: left.map(\.key))
        var removed = Set<Int>(), added = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        return Array(zip(left.indices.filter { !removed.contains($0) }, right.indices.filter { !added.contains($0) }))
    }

    private static func ranges(_ offsets: [Int], in tokens: [ComparedTokens.Token]) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for index in offsets {
            let range = tokens[index].range
            if let prior = ranges.last, prior.upperBound == range.lowerBound {
                ranges[ranges.count - 1] = prior.lowerBound..<range.upperBound
            } else {
                ranges.append(range)
            }
        }
        return ranges
    }
}
