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
