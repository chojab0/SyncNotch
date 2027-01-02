import Foundation

/// 재생 위치(초)로 현재 가사 줄·다음 줄·간주 여부를 계산한다.
enum LyricTimeline {

    /// 현재 시각에 해당하는 마지막 줄의 인덱스(없으면 nil = 첫 가사 전 인트로).
    static func lineIndex(at time: Double, in lyrics: [LyricLine]) -> Int? {
        guard !lyrics.isEmpty else { return nil }
        var lo = 0
        var hi = lyrics.count - 1
        var result: Int? = nil
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lyrics[mid].time <= time {
                result = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return result
    }

    /// 현재 인덱스 다음의 비어 있지 않은 가사 텍스트.
    static func nextText(after index: Int?, in lyrics: [LyricLine]) -> String {
        var i = (index ?? -1) + 1
        while i < lyrics.count {
            let text = lyrics[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
            i += 1
        }
        return ""
    }

    /// 현재 줄의 단어별 활성 개수(앞에서부터 time <= currentTime인 마지막 단어 다음 위치).
    static func activeWordCount(words: [LyricWord], at time: Double) -> Int {
        var count = 0
        for word in words {
            if word.time <= time { count += 1 } else { break }
        }
        return count
    }
}

/// 화면(노치 가사·펼친 카드·라이브 가사 바탕화면)에 내보내는 가사 목록.
/// - 빈/공백 LRC 줄·음표-only 줄(타임스탬프만 있는 줄 포함)은 가사 행으로 절대 내보내지 않는다.
/// - **진짜 긴 간주**에만 `♪` 줄을 하나 끼워 넣는다: 이전 줄의 실제 끝(있으면 `<p end>`, 없으면 줄 시작)부터
///   다음 줄 시작까지의 **무음이 `interludeGap`(10초) 이상**일 때만.
///   (v2.3.2: 예전에는 줄 시작→다음 줄 시작 7.5초면 ♪를 넣어서, 절반만 부르는 벌스 중간에도 ♪가 튀었다)
enum LyricDisplayList {
    static let interludeGap: Double = 10.0
    static let interludeText = "♪"

    /// v2.6.5 — 간주(`♪`) 줄의 **실제 무음 구간** `[start, end)`.
    /// - `start`: 이전 가사 줄의 실제 끝. `end`(Apple Music TTML `<p end>`)가 있으면 그 값, 없으면 마지막으로
    ///   끝나는 단어의 `end`, 그것도 없으면 줄 시작 시각 — `LyricDisplayList.build`가 간주를 끼워 넣은
    ///   `silenceStart`와 같은 값이다. 첫 줄(긴 인트로)이면 0.
    /// - `end`: 다음 가사 줄의 시작 시각. 이 시각부터는 절대 열려 있지 않다(다음 가사 줄과 겹치지 않는다).
    /// 간주 줄이 아니면 nil. Apple Music 스타일 점 3개(`• • •`)가 이 구간에만 열렸다가 진행률만큼 채워지고 닫힌다.
    /// v2.7.2 — `start`가 `line.time`(간주가 활성 줄이 되는 중간 시각)을 넘지 않게 잘라, 간주가 열리기도 전에
    ///   활성 줄이 되어 버리는 어긋남을 막는다.
    static func interludeWindow(at index: Int, in lines: [LyricLine]) -> (start: Double, end: Double)? {
        guard index >= 0, index < lines.count else { return nil }
        let line = lines[index]
        guard line.text.trimmingCharacters(in: .whitespacesAndNewlines) == interludeText else { return nil }
        let start: Double
        if index > 0 {
            let prev = lines[index - 1]
            let wordEnd = prev.words?.compactMap { $0.end }.max()
            let prevEnd = max(0.0, prev.end ?? wordEnd ?? prev.time)
            start = min(prevEnd, line.time)
        } else {
            start = 0
        }
        var end: Double
        if index + 1 < lines.count {
            end = lines[index + 1].time
        } else {
            end = line.time + 6.0
        }
        if end <= start { end = start + 1.0 }
        return (start, end)
    }

    static func build(from raw: [LyricLine]) -> [LyricLine] {
        let real = raw.filter {
            let trimmed = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed != interludeText && !LrcParser.isNoteOnly(trimmed)
        }
        guard !real.isEmpty else { return [] }
        var out: [LyricLine] = []
        // 10초 이상의 긴 인트로(첫 가사 전)도 하나의 간주로 표시
        if real[0].time >= interludeGap {
            out.append(LyricLine(time: 0, text: interludeText, words: nil))
        }
        for (i, line) in real.enumerated() {
            out.append(line)
            guard i + 1 < real.count else { continue }
            let nextBegin = real[i + 1].time
            // 이전 줄이 실제로 끝난 시각부터 다음 줄이 시작될 때까지의 '무음'만 간주로 센다.
            let silenceStart = min(line.end ?? line.time, nextBegin)
            let silence = nextBegin - silenceStart
            if silence >= interludeGap {
                out.append(LyricLine(time: silenceStart + silence * 0.5, text: interludeText, words: nil))
            }
        }
        return out
    }
}
