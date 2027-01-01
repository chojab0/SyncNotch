import Foundation
import AppKit

/// Apple Music(Music.app)의 현재 재생 정보를 NSAppleScript로 1초마다 읽는다.
/// Music 앱이 실행 중이 아닐 때는 스크립트를 실행하지 않아(앱이 저절로 켜지지 않게) 바로 stopped를 돌려준다.
final class MusicMonitor {
    static let shared = MusicMonitor()

    private let queue = DispatchQueue(label: "com.chojab.syncnotch.applescript")
    private let logger = AppLogger.shared

    // 결과 구분자: Unit Separator(0x1F). 곡 이름에 줄바꿈이 있어도 안전하다.
    private static let separator = "\u{1F}"

    private static let scriptSource = """
    set sep to ASCII character 31
    tell application "Music"
        set ps to player state as string
        if ps is not "playing" and ps is not "paused" then return ps
        try
            set t to current track
            set n to ""
            set a to ""
            set al to ""
            set d to "0"
            set pos to "0"
            set lv to "0"
            try
                set n to (name of t) as string
            end try
            try
                set a to (artist of t) as string
            end try
            try
                set al to (album of t) as string
            end try
            try
                set d to (duration of t) as string
            end try
            try
                set pos to (player position) as string
            end try
            -- macOS 14(Sonoma)+ / macOS 27: Apple Music은 '좋아요'를 favorited에 저장한다.
            -- (loved는 예전 속성이라 스트리밍 곡에서 false로 읽히곤 한다). favorited 우선, 실패 시 loved 폴백.
            try
                if favorited of t then set lv to "1"
            on error
                try
                    if loved of t then set lv to "1"
                end try
            end try
            return ps & sep & n & sep & a & sep & al & sep & d & sep & pos & sep & lv
        on error errMsg number errNum
            return ps & sep & "!ERROR" & sep & (errNum as string)
        end try
    end tell
    """

    private init() {}

    private struct ScriptOutcome {
        var output: String?
        var errorMessage: String?
        var errorNumber: Int?
    }

    private func runScript() async -> ScriptOutcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<ScriptOutcome, Never>) in
            queue.async {
                let script = NSAppleScript(source: MusicMonitor.scriptSource)
                var errorInfo: NSDictionary?
                let descriptor = script?.executeAndReturnError(&errorInfo)
                if let errorInfo = errorInfo {
                    let message = errorInfo["NSAppleScriptErrorMessage"] as? String
                    let number = errorInfo["NSAppleScriptErrorNumber"] as? Int
                    continuation.resume(returning: ScriptOutcome(output: nil, errorMessage: message, errorNumber: number))
                } else {
                    continuation.resume(returning: ScriptOutcome(output: descriptor?.stringValue, errorMessage: nil, errorNumber: nil))
                }
            }
        }
    }

    /// 현재 재생 정보를 읽는다.
    func readNowPlaying() async -> MusicSnapshot {
        var snapshot = MusicSnapshot()

        let musicRunning: Bool = await MainActor.run {
            NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" }
        }
        if !musicRunning { return snapshot }

        let outcome = await runScript()
        guard let output = outcome.output else {
            logger.log("AppleScript 오류 \(outcome.errorNumber ?? 0): \(outcome.errorMessage ?? "unknown")")
            if let fallback = await MediaRemoteFallback.readNowPlaying() {
                return fallback
            }
            return snapshot
        }

        let parts = output.components(separatedBy: MusicMonitor.separator)
        let stateText = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "stopped"
        switch stateText {
        case "playing": snapshot.state = .playing
        case "paused": snapshot.state = .paused
        default:
            snapshot.state = .stopped
            return snapshot
        }

        if parts.count >= 6 {
            snapshot.name = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            snapshot.artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
            snapshot.album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
            snapshot.duration = parseNumber(parts[4])
            snapshot.position = parseNumber(parts[5])
            if parts.count >= 7 {
                snapshot.loved = parts[6].trimmingCharacters(in: .whitespacesAndNewlines) == "1"
            }
        } else if parts.count >= 3 && parts[1] == "!ERROR" {
            // macOS 26 일부 환경: 보관함에 없는 스트리밍 곡은 current track 읽기가 -1728 오류를 낸다.
            logger.log("Music current track을 읽지 못함 (AppleScript 오류 \(parts[2]))")
        }

        if snapshot.name.isEmpty && snapshot.state == .playing {
            if let fallback = await MediaRemoteFallback.readNowPlaying() {
                return fallback
            }
        }

        if snapshot.duration < 0 { snapshot.duration = 0 }
        if snapshot.position < 0 { snapshot.position = 0 }
        return snapshot
    }

    private func parseNumber(_ text: String) -> Double {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        return Double(cleaned) ?? 0
    }
}
