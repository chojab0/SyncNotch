import Foundation
import Carbon

/// v2.5.5 — 키보드 입력 소스(한/영) 전환 감시 — 권한 0 (Carbon HIToolbox TIS + 분산 알림).
/// - `kTISNotifySelectedKeyboardInputSourceChanged` 알림을 듣고, 현재 입력 소스의 ID·현지화 이름을 읽어
///   짧은 표시 이름(`두벌` · `세벌` · `ABC` …)으로 바꿔 알려 준다.
/// - 앱을 켤 때의 첫 상태(초기 이벤트)는 무시하고, 이전 `inputSourceID`에서 **실제로 바뀔 때만** 알린다.
@MainActor
final class InputSourceMonitor {
    /// 입력 소스가 실제로 바뀌었을 때 호출 — 짧은 표시 이름(두벌 · ABC …).
    var onChange: ((String) -> Void)?

    private var token: NSObjectProtocol?
    private var lastSourceID: String?
    private var enabled = false

    /// 지금 선택된 키보드 입력 소스 (ID, 현지화 이름).
    static func currentInputSource() -> (id: String, name: String)? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        var name = id
        if let namePtr = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) {
            name = Unmanaged<CFString>.fromOpaque(namePtr).takeUnretainedValue() as String
        }
        return (id, name)
    }

    /// v2.5.5 — 표시용 짧은 이름: "두벌식" → "두벌", "세벌식" → "세벌", "ABC"/English → "ABC",
    /// 그 밖에는 현지화 이름의 앞 2~3글자.
    static func shortLabel(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "ABC" }
        if trimmed.contains("두벌") { return "두벌" }
        if trimmed.contains("세벌") { return "세벌" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("abc") || lower.contains("english") || lower.contains("u.s.") || trimmed.contains("영어") {
            return "ABC"
        }
        let firstWord = trimmed.split(separator: " ").first.map(String.init) ?? trimmed
        let head = firstWord.components(separatedBy: "(").first ?? firstWord
        return shortLabelForNonEnglish(head.isEmpty ? firstWord : head)
    }

    private static func shortLabelForNonEnglish(_ word: String) -> String {
        if word.count <= 3 { return word }
        let isHangul = word.unicodeScalars.first.map { $0.value >= 0xAC00 && $0.value <= 0xD7A3 } ?? false
        return String(word.prefix(isHangul ? 2 : 3))
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard token == nil else { return }
        // 지금 상태를 기억해 두고(초기 상태로는 반짝이지 않게), 그 다음부터 변경 알림만 듣는다.
        lastSourceID = Self.currentInputSource()?.id
        token = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleInputSourceChanged() }
        }
    }

    func stop() {
        if let token = token {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        token = nil
        lastSourceID = nil
    }

    private func handleInputSourceChanged() {
        guard enabled, let current = Self.currentInputSource() else { return }
        // 같은 입력 소스에 대한 중복 알림은 무시 — 실제로 바뀐 순간에만 한 번 반짝인다.
        if let last = lastSourceID, last == current.id { return }
        lastSourceID = current.id
        onChange?(Self.shortLabel(for: current.name))
    }
}
