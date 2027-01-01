import Foundation

/// 가사 검색 결과가 지금 재생 중인 곡이 맞는지 확인하는 정규화·유사도 매처
/// (윈도우 포크 LyricMatcher 이식).
enum LyricMatcher {

    /// 아티스트 이름이 서로 다른 문자권(한글 vs 영문)일 때 허용하는 길이 오차(초).
    static let scriptMismatchDurationToleranceSeconds: Double = 4.0
    private static let minSubTitleLength = 2

    private static let bracketRegex = try! NSRegularExpression(
        pattern: #"\([^)]*\)|\[[^\]]*\]|（[^）]*）|【[^】]*】"#)
    private static let nonWordRegex = try! NSRegularExpression(
        pattern: #"[^\p{L}\p{N}\s]"#)
    private static let whitespaceRegex = try! NSRegularExpression(
        pattern: #"\s+"#)
    private static let artistSeparatorRegex = try! NSRegularExpression(
        pattern: #"\s*(?:,|&|/|;|\bfeat\.?\b|\bft\.?\b|\bwith\b|\band\b)\s*"#,
        options: [.caseInsensitive])
    // 라이브 / 반주 / 노래방 / 커버 버전은 원곡 가사와 매칭하지 않는다.
    private static let versionTagRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z])(live|inst|instrumental|karaoke|cover|remix|acoustic|sped\s*up|slowed|nightcore|ver|version|edit|remaster|remastered|demo|mr|arr|tribute|parody|reprise|ost)(?![a-z])|라이브|반주|커버|리믹스|어쿠스틱|노래방|버전|리마스터|데모|경음악|연주"#,
        options: [.caseInsensitive])
    private static let hangulOrCJKRegex = try! NSRegularExpression(
        pattern: #"[\u1100-\u11FF\u2E80-\u9FFF\u3040-\u30FF\u3130-\u318F\uAC00-\uD7A3]"#)
    private static let asciiLetterRegex = try! NSRegularExpression(
        pattern: #"[A-Za-z]"#)
    private static let featureTagRegex = try! NSRegularExpression(
        pattern: #"^\s*(?:feat\.?|ft\.?|with)\b"#,
        options: [.caseInsensitive])
    // Enhanced LRC의 단어별 타임스탬프 `<?mm:ss.xx?>` — 있는 후보를 살짝 우선한다.
    private static let wordTimestampRegex = try! NSRegularExpression(
        pattern: #"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#)

    /// 후보가 재생 중인 곡과 '진짜 같은 제목'인지 판정하는 엄격 기준.
    /// 아티스트·길이가 아무리 잘 맞아도 이 기준을 통과하지 못한 후보는 다른 곡으로 본다.
    static let genuineTitleThreshold: Double = 0.85

    // MARK: - 문자열 도우미

    private static func regexReplace(_ regex: NSRegularExpression, in text: String, with replacement: String) -> String {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
    }

    private static func regexMatches(_ regex: NSRegularExpression, in text: String) -> Bool {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    static func regexSplit(_ regex: NSRegularExpression, in text: String) -> [String] {
        let ns = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        var parts: [String] = []
        var last = 0
        for m in matches {
            let r = m.range
            if r.location > last {
                parts.append(ns.substring(with: NSRange(location: last, length: r.location - last)))
            }
            last = r.location + r.length
        }
        if last < ns.length {
            parts.append(ns.substring(from: last))
        }
        return parts
    }

    // MARK: - 정규화

    /// NFKC 정규화 → 소문자 → (옵션) 괄호 내용 제거 → 문장부호 제거 → 공백 정리.
    static func normalize(_ text: String?, stripBrackets: Bool = true) -> String {
        guard let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var value = text.precomposedStringWithCompatibilityMapping.lowercased()
        if stripBrackets {
            value = regexReplace(bracketRegex, in: value, with: " ")
        }
        value = regexReplace(nonWordRegex, in: value, with: " ")
        value = regexReplace(whitespaceRegex, in: value, with: " ")
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func compact(_ value: String) -> String {
        return value.replacingOccurrences(of: " ", with: "")
    }

    /// "(Live)", "(Inst.)", "라이브" 같은 버전 표시가 제목에 있는지.
    static func hasVersionTag(_ text: String?) -> Bool {
        guard let text = text, !text.isEmpty else { return false }
        return regexMatches(versionTagRegex, in: text)
    }

    /// 제목의 모든 비교 후보: 괄호를 뺀 기본 제목 + 괄호 안 부제들.
    /// LRCLIB가 "ASTEARSGOBY (슬픔이여안녕)"처럼 부제를 괄호에 넣어 저장하므로
    /// 재생 중인 "슬픔이여안녕"을 괄호 안 부제와도 비교해야 한다.
    /// "(feat. ...)" 같은 피처링 표기와 "(Live)" 같은 버전 표기는 제외.
    static func titleVariants(_ text: String?) -> [String] {
        guard let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var variants: [String] = []

        let base = compact(normalize(text))
        if !base.isEmpty { variants.append(base) }

        let lowered = text.precomposedStringWithCompatibilityMapping.lowercased()
        let ns = lowered as NSString
        let matches = bracketRegex.matches(in: lowered, options: [], range: NSRange(location: 0, length: ns.length))
        for match in matches {
            if match.range.length <= 2 { continue }
            let innerRange = NSRange(location: match.range.location + 1, length: match.range.length - 2)
            let inner = ns.substring(with: innerRange)
            if regexMatches(featureTagRegex, in: inner) { continue }
            if hasVersionTag(inner) { continue }
            let subTitle = compact(normalize(inner))
            if subTitle.count < minSubTitleLength { continue }
            if !variants.contains(subTitle) { variants.append(subTitle) }
        }
        return variants
    }

    /// Enhanced LRC 단어 타임스탬프(<?mm:ss.xx?>)가 실제로 들어 있는지.
    static func hasWordTimestamps(_ lrc: String?) -> Bool {
        guard let lrc = lrc, !lrc.isEmpty else { return false }
        return regexMatches(wordTimestampRegex, in: lrc)
    }

    /// 후보 제목이 재생 중인 곡의 '진짜 제목'인지 엄격하게 판정한다.
    /// 정규화 완전 일치 · 포함 관계(길이비 0.6 이상) · 편집 유사도 0.85 이상만 통과.
    /// (아티스트·길이가 맞아도 제목이 다른 곡의 가사는 절대 띄우지 않는다 — 없으면 "가사가 없어요".)
    static func isGenuineTitleMatch(title: String?, candidateTitle: String?, candidateAliases: [String]? = nil) -> Bool {
        guard let title = title else { return false }
        return titleSimilarity(title, candidateTitle, aliases: candidateAliases) >= genuineTitleThreshold
    }

    static func isGenuineTitleMatch(titles: [String?], candidateTitle: String?, candidateAliases: [String]? = nil) -> Bool {
        var best = 0.0
        for title in titles {
            guard let title = title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            best = max(best, titleSimilarity(title, candidateTitle, aliases: candidateAliases))
        }
        return best >= genuineTitleThreshold
    }

    static func isExactTitle(_ title: String?, _ candidateTitle: String?) -> Bool {
        let queryVariants = titleVariants(title)
        if queryVariants.isEmpty { return false }
        let candidateVariants = titleVariants(candidateTitle)
        return queryVariants.contains { candidateVariants.contains($0) }
    }

    static func titleSimilarity(_ title: String?, _ candidateTitle: String?, aliases: [String]? = nil) -> Double {
        let queryVariants = titleVariants(title)
        if queryVariants.isEmpty { return 0 }

        var candidateVariants = titleVariants(candidateTitle)
        if let aliases = aliases {
            for alias in aliases {
                candidateVariants.append(contentsOf: titleVariants(alias))
            }
        }
        if candidateVariants.isEmpty { return 0 }

        var best = 0.0
        for query in queryVariants {
            for candidate in candidateVariants {
                if candidate == query { return 1.0 }
                var similarity = stringSimilarity(query, candidate)
                if candidate.contains(query) || query.contains(candidate) {
                    let lengthRatio = Double(min(query.count, candidate.count)) / Double(max(query.count, candidate.count))
                    if lengthRatio >= 0.6 { similarity = max(similarity, 0.9) }
                }
                best = max(best, similarity)
            }
        }
        return best
    }

    /// 한쪽은 한글/CJK만, 다른 쪽은 라틴 문자만으로 쓰인 이름인지 (잔나비 ↔ JANNABI).
    /// "JANNABI(잔나비)"처럼 섞인 이름은 불일치로 보지 않는다.
    static func isScriptMismatch(_ artist: String?, _ candidateArtist: String?) -> Bool {
        guard let artist = artist, let candidateArtist = candidateArtist,
              !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !candidateArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

        let artistAsian = regexMatches(hangulOrCJKRegex, in: artist)
        let artistLatin = regexMatches(asciiLetterRegex, in: artist)
        let candidateAsian = regexMatches(hangulOrCJKRegex, in: candidateArtist)
        let candidateLatin = regexMatches(asciiLetterRegex, in: candidateArtist)

        return (artistAsian && !artistLatin && candidateLatin && !candidateAsian)
            || (candidateAsian && !candidateLatin && artistLatin && !artistAsian)
    }

    static func artistSimilarity(_ artist: String?, candidateArtists: [String?]) -> Double {
        guard let artist = artist, !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }

        var variants: [String] = [artist]
        variants.append(contentsOf: regexSplit(artistSeparatorRegex, in: artist).filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })

        var best = 0.0
        for variant in variants {
            let query = normalize(variant, stripBrackets: false)
            let queryCompact = compact(query)
            if queryCompact.isEmpty { continue }

            for candidateArtist in candidateArtists {
                guard let candidateArtist = candidateArtist else { continue }
                let candidate = normalize(candidateArtist, stripBrackets: false)
                let candidateCompact = compact(candidate)
                if candidateCompact.isEmpty { continue }
                if candidateCompact == queryCompact { return 1.0 }

                if candidateCompact.count >= 2 && queryCompact.count >= 2
                    && (candidateCompact.contains(queryCompact) || queryCompact.contains(candidateCompact)) {
                    best = max(best, 0.9)
                    continue
                }

                let queryTokens = Set(query.split(separator: " ").map(String.init))
                let candidateTokens = Set(candidate.split(separator: " ").map(String.init))
                if !queryTokens.isEmpty && !candidateTokens.isEmpty {
                    let intersection = queryTokens.intersection(candidateTokens).count
                    let union = queryTokens.union(candidateTokens).count
                    if union > 0 {
                        best = max(best, Double(intersection) / Double(union))
                    }
                }
            }
        }
        return best
    }

    static func bestTitleSimilarity(titles: [String?], candidateTitle: String?, candidateAliases: [String]? = nil) -> Double {
        var best = 0.0
        for title in titles {
            guard let title = title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            best = max(best, titleSimilarity(title, candidateTitle, aliases: candidateAliases))
        }
        return best
    }

    static func bestArtistSimilarity(artists: [String?], candidateArtists: [String?]) -> Double {
        var best = 0.0
        for artist in artists {
            guard let artist = artist, !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            best = max(best, artistSimilarity(artist, candidateArtists: candidateArtists))
        }
        return best
    }

    private static func stringSimilarity(_ a: String, _ b: String) -> Double {
        let ac = Array(a)
        let bc = Array(b)
        if ac.isEmpty && bc.isEmpty { return 1.0 }
        if ac.isEmpty || bc.isEmpty { return 0.0 }

        var previous = Array(0...bc.count)
        var current = [Int](repeating: 0, count: bc.count + 1)

        for i in 1...ac.count {
            current[0] = i
            for j in 1...bc.count {
                let substitutionCost = ac[i - 1] == bc[j - 1] ? 0 : 1
                current[j] = min(min(current[j - 1] + 1, previous[j] + 1), previous[j - 1] + substitutionCost)
            }
            swap(&previous, &current)
        }
        return 1.0 - Double(previous[bc.count]) / Double(max(ac.count, bc.count))
    }

    /// "A & B", "A, B", "A feat. B" 같은 아티스트 목록에서 첫 번째(주 아티스트)만 뽑는다.
    static func primaryArtist(_ artist: String) -> String {
        var primary = artist
        for separator in [" & ", " , ", ",", " feat. ", " ft. ", " / "] {
            if let range = primary.range(of: separator, options: [.caseInsensitive]),
               range.lowerBound > primary.startIndex {
                primary = String(primary[primary.startIndex..<range.lowerBound])
            }
        }
        return primary.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
