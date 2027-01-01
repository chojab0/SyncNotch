import Foundation

/// LRC 가사 파서 (AMDiscordRP 이식 + Enhanced LRC 단어 타임스탬프 지원).
/// - `[mm:ss.xx]` (LRCLIB, 1/100초), `[mm:ss.xxx]` (NetEase, 1/1000초), `[mm:ss]`,
///   한 줄에 타임스탬프가 여러 개 붙은 형식을 모두 읽는다.
/// - 줄 안에 `<mm:ss.xx>` 단어 타임스탬프가 실제로 있을 때만 words를 채운다.
///   (줄 타임스탬프만 있으면 words = nil → 화면은 줄 크로스페이드로만 전환)
/// - 메타데이터 태그, 크레딧 줄, 안내 문구는 건너뛴다.
enum LrcParser {

    private static let timestampRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)

    private static let wordTagRegex = try! NSRegularExpression(
        pattern: #"<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>"#)

    private static let creditAsciiRegex = try! NSRegularExpression(
        pattern: #"\b(lyrics?|composed?|composer|arranged?|arranger|produced?|producer|mixed?|mixing|master(?:ed|ing)?|written?|writers?|writting|vocals?|guitars?|bass|drums?|piano|keys?|keyboards?|strings?|recorded?|recording|engineered?|engineer|audio|editor|directed|original|publisher|title|a&r|isrc|op|sp)\b\s*(?:by)?\s*[:：]"#,
        options: [.caseInsensitive])

    private static let creditKeywords: [String] = [
        "作词", "作詞", "作曲", "编曲", "編曲", "词", "詞", "曲", "词曲", "詞曲", "制作", "製作", "监制", "監製", "出品", "发行", "發行", "统筹", "企划", "企劃",
        "录音", "錄音", "混音", "缩混", "縮混", "母带", "母帶", "和声", "和聲", "合声", "合聲", "和音", "合音", "编写", "編寫", "人声", "人聲", "音频", "音頻",
        "演唱", "演奏", "配唱", "伴唱", "旁白", "主讲", "主唱", "原唱", "翻唱", "声乐", "聲樂", "合唱", "管乐", "管樂", "弦乐", "弦樂", "打击", "打擊", "打击乐", "打擊樂",
        "吉他", "贝斯", "貝斯", "贝司", "钢琴", "鋼琴", "键盘", "鍵盤", "琴", "鼓", "萨克斯", "薩克斯", "笛", "号", "號", "提琴", "口琴", "风琴", "風琴", "古筝", "古箏", "琵琶", "二胡",
        "合成", "效果", "采样", "採樣", "编程", "編程", "导演", "導演", "剪辑", "剪輯", "摄影", "攝影", "设计", "設計", "封面", "造型", "化妆", "化妝", "发型", "髮型",
        "版权", "版權", "厂牌", "廠牌", "营销", "營銷", "推广", "推廣", "出品人"
    ]

    private static let placeholderPhrases: [String] = [
        "暂无歌词", "暫無歌詞", "纯音乐", "純音樂", "请您欣赏", "請您欣賞", "此歌曲为没有填词的", "此歌曲為沒有填詞的"
    ]

    /// LRC 텍스트를 시간순 가사 줄 목록으로 바꾼다.
    static func parse(_ lrcContent: String?) -> [LyricLine] {
        guard let lrcContent = lrcContent, !lrcContent.isEmpty else { return [] }

        var lines: [LyricLine] = []
        var cleaned = lrcContent
        if cleaned.hasPrefix("\u{FEFF}") { cleaned.removeFirst() }

        let rawLines = cleaned.components(separatedBy: CharacterSet.newlines)
        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            let ns = line as NSString
            var timestamps: [NSTextCheckingResult] = []
            var position = 0

            while position < ns.length {
                let searchRange = NSRange(location: position, length: ns.length - position)
                guard let match = timestampRegex.firstMatch(in: line, options: [], range: searchRange) else { break }
                if match.range.location != position { break }
                timestamps.append(match)
                position = match.range.location + match.range.length
            }
            if timestamps.isEmpty { continue }

            let rawText = ns.substring(from: position).trimmingCharacters(in: .whitespacesAndNewlines)
            let parsed = parseWordTags(in: rawText)
            let text = parsed.text
            // 타임스탬프만 있거나 공백뿐인 빈 줄은 가사 행으로 만들지 않는다.
            // (예전에는 이 빈 줄이 화면에서 전부 "♪" 간주 행으로 보였다)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            if isCreditLine(text) || isPlaceholderLyric(text) { continue }

            for match in timestamps {
                let time = timestampValue(ns: ns, match: match)
                lines.append(LyricLine(time: time, text: text, words: parsed.words))
            }
        }

        // 시간 오름차순 안정 정렬 (같은 시간이면 원래 순서 유지)
        let indexed = lines.enumerated().map { (offset: $0.offset, line: $0.element) }
        let sorted = indexed.sorted { a, b in
            if a.line.time == b.line.time { return a.offset < b.offset }
            return a.line.time < b.line.time
        }
        return sorted.map { $0.line }
    }

    private static func timestampValue(ns: NSString, match: NSTextCheckingResult) -> Double {
        let minutes = Int(ns.substring(with: match.range(at: 1))) ?? 0
        let seconds = Int(ns.substring(with: match.range(at: 2))) ?? 0
        var fraction = 0.0
        let fractionRange = match.range(at: 3)
        if fractionRange.location != NSNotFound {
            fraction = Double("0." + ns.substring(with: fractionRange)) ?? 0.0
        }
        return Double(minutes) * 60.0 + Double(seconds) + fraction
    }

    /// `<mm:ss.xx>단어` 형태의 Enhanced LRC 단어 타임스탬프를 분리한다.
    /// 단어 태그가 없으면 words = nil, text는 원문 그대로.
    static func parseWordTags(in raw: String) -> (text: String, words: [LyricWord]?) {
        guard !raw.isEmpty, raw.contains("<") else { return (raw, nil) }
        let ns = raw as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let matches = wordTagRegex.matches(in: raw, options: [], range: fullRange)
        guard !matches.isEmpty else { return (raw, nil) }

        var words: [LyricWord] = []
        var display = ""
        for (index, match) in matches.enumerated() {
            let time = timestampValue(ns: ns, match: match)
            let textStart = match.range.location + match.range.length
            let textEnd = index + 1 < matches.count ? matches[index + 1].range.location : ns.length
            let segment = textEnd > textStart
                ? ns.substring(with: NSRange(location: textStart, length: textEnd - textStart))
                : ""
            if !segment.isEmpty {
                words.append(LyricWord(time: time, text: segment))
            }
            display += segment
        }

        // 첫 단어 타임스탬프 앞에 일반 텍스트가 있으면 버리지 않고 첫 단어 시간으로 붙인다.
        let firstTagLocation = matches[0].range.location
        if firstTagLocation > 0 {
            let lead = ns.substring(with: NSRange(location: 0, length: firstTagLocation))
            if !lead.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let firstTime = words.first?.time {
                words.insert(LyricWord(time: firstTime, text: lead), at: 0)
                display = lead + display
            }
        }

        let trimmedDisplay = display.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty {
            // 단어 타임스탬프는 있지만 전부 빈 텍스트 → 태그만 지운 표시 텍스트 사용
            return (trimmedDisplay, nil)
        }
        return (trimmedDisplay, words)
    }

    /// "작사 : 최정훈", "Lyrics by ..." 같은 크레딧 줄인지.
    static func isCreditLine(_ text: String) -> Bool {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        let chars = Array(text)
        guard let colonIndex = chars.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
        if colonIndex == 0 || colonIndex > 24 { return false }

        let prefix = String(chars[0..<colonIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let value = String(chars[(colonIndex + 1)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if prefix.isEmpty || value.isEmpty { return false }

        let head = String(chars[0...colonIndex])
        let headRange = NSRange(location: 0, length: (head as NSString).length)
        if creditAsciiRegex.firstMatch(in: head, options: [], range: headRange) != nil { return true }
        return creditKeywords.contains { prefix.contains($0) }
    }

    /// 음표 기호(♪ ♫ ♬ 🎵 🎶)와 공백만으로 된 줄인지 — 간주 표시는 LyricDisplayList가 실제 무음 간격으로만 만든다.
    static func isNoteOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let notes = CharacterSet(charactersIn: "♪♫♬🎵🎶")
        return trimmed.unicodeScalars.allSatisfy { notes.contains($0) || CharacterSet.whitespaces.contains($0) }
    }

    /// "暂无歌词", "纯音乐，请欣赏", "instrumental" 같은 안내 줄인지.
    static func isPlaceholderLyric(_ text: String) -> Bool {
        if text.isEmpty { return false }
        if text.lowercased() == "instrumental" { return true }
        if isNoteOnly(text) { return true }
        return placeholderPhrases.contains { text.contains($0) }
    }
}
