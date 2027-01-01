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
/// - 빈/공백 LRC 줄(타임스탬프만 있는 줄 포함)은 가사 행으로 절대 내보내지 않는다.
/// - 실제 가사 줄 사이 간격이 `interludeGap`(7.5초) 이상인 **진짜 간주**에만 `♪` 줄을 하나 끼워 넣는다.
///   (간주가 아닌 짧은 숨 고르기에는 `♪`가 생기지 않는다)
enum LyricDisplayList {
    static let interludeGap: Double = 7.5
    static let interludeText = "♪"

    static func build(from raw: [LyricLine]) -> [LyricLine] {
        let real = raw.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !real.isEmpty else { return [] }
        var out: [LyricLine] = []
        // 7.5초 이상의 긴 인트로(첫 가사 전)도 하나의 간주로 표시
        if real[0].time >= interludeGap {
            out.append(LyricLine(time: 0, text: interludeText, words: nil))
        }
        for (i, line) in real.enumerated() {
            out.append(line)
            guard i + 1 < real.count else { continue }
            let gap = real[i + 1].time - line.time
            if gap >= interludeGap {
                out.append(LyricLine(time: line.time + gap * 0.5, text: interludeText, words: nil))
            }
        }
        return out
    }
}
