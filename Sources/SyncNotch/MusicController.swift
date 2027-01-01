import Foundation
import AppKit

/// Apple Music 재생 제어(재생/일시정지·이전/다음·탐색·좋아요)를 NSAppleScript로 보낸다.
final class MusicController {
    static let shared = MusicController()

    private let queue = DispatchQueue(label: "com.chojab.syncnotch.musiccontrol")

    private init() {}

    /// AppleScript 실행 (전용 직렬 큐). 결과 문자열 또는 nil.
    @discardableResult
    func run(_ source: String) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            queue.async {
                var errorInfo: NSDictionary?
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(returning: nil)
                    return
                }
                let descriptor = script.executeAndReturnError(&errorInfo)
                if let errorInfo = errorInfo {
                    let message = errorInfo["NSAppleScriptErrorMessage"] as? String
                    if let message = message {
                        AppLogger.shared.log("Music 제어 오류: \(message)")
                    }
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: descriptor.stringValue)
                }
            }
        }
    }

    func togglePlayPause() async {
        await run("tell application \"Music\" to playpause")
    }

    func next() async {
        await run("tell application \"Music\" to next track")
    }

    func previous() async {
        await run("""
        tell application "Music"
            try
                if player position > 3 then
                    set player position to 0
                else
                    previous track
                end if
            end try
        end tell
        """)
    }

    func seek(to seconds: Double) async {
        let clamped = max(0, seconds)
        await run("tell application \"Music\" to set player position to \(clamped)")
    }

    func setLoved(_ loved: Bool) async {
        let flag = loved ? "true" : "false"
        // macOS 14(Sonoma)+ Apple Music은 loved 대신 favorited를 쓴다.
        // favorited를 먼저 시도하고, 그 속성이 없는 구버전/오류일 때만 loved로 폴백한다.
        let result = await run("""
        tell application "Music"
            try
                set favorited of current track to \(flag)
                return "ok"
            end try
        end tell
        """)
        if result == "ok" { return }
        await run("""
        tell application "Music"
            try
                set loved of current track to \(flag)
            end try
        end tell
        """)
    }
}
