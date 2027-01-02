import Foundation
import AppKit

/// v2.6.5 — macOS 집중 모드(Focus) 켜짐/꺼짐 감시.
///
/// - **분산 알림**: `_NSDoNotDisturbEnabledNotification` · `_NSDoNotDisturbDisabledNotification`
///   (+ macOS가 보내는 집중 모드 변경 알림들)을 듣는다.
/// - **상태 파일**: `~/Library/DoNotDisturb/DB/Assertions.json`(지금 켜져 있는 집중 모드)과
///   `ModeConfigurations.json`(모드별 이름 · SF Symbol `symbolImageName` · `tintColorName`)을 읽어
///   실제 집중 모드 이름·아이콘·시스템 틴트 색을 알아낸다.
/// - 전체 디스크 접근 권한이 없어 파일을 읽을 수 없으면 **조용히** 알림 종류만으로 켜짐/꺼짐을 판단하고,
///   방해금지 기본값(`moon.fill` · 인디고)으로 폴백한다 — 권한 팝업을 띄우지 않고 실패해도 앱이 멈추지 않는다.
/// - 앱을 켠 직후의 첫 상태는 알리지 않는다(이미 켜 둔 집중 모드로 노치가 반짝이지 않게).
@MainActor
final class FocusModeMonitor {
    static let shared = FocusModeMonitor()

    /// 집중 모드가 실제로 켜지거나 꺼지는 순간(또는 켜진 채 다른 모드로 바뀌는 순간) 호출된다.
    var onChange: ((FocusModeNotice) -> Void)?

    private enum Hint {
        case enabled
        case disabled
        case reload

        var expectedOn: Bool? {
            switch self {
            case .enabled: return true
            case .disabled: return false
            case .reload: return nil
            }
        }
    }

    private struct ModeConfig {
        var name: String
        var symbol: String
        var tint: FocusModeTint
    }

    private var tokens: [NSObjectProtocol] = []
    private var dirSource: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var reloadWork: DispatchWorkItem?
    private var enabled = false
    private var started = false
    /// 마지막으로 확인한 켜짐 상태와 모드 식별자 — 같은 상태의 중복 알림을 무시한다.
    private var lastKey: String = ""
    private var isOn = false
    /// 마지막으로 켜져 있던 모드 — 꺼질 때도 그 모드의 아이콘·색을 그대로 보여 준다.
    private var lastActiveMode: ModeConfig?

    private init() {}

    // MARK: - 파일 경로

    private static var dbDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/DoNotDisturb/DB", isDirectory: true)
    }
    private static var assertionsURL: URL { dbDirectory.appendingPathComponent("Assertions.json") }
    private static var configurationsURL: URL { dbDirectory.appendingPathComponent("ModeConfigurations.json") }

    // MARK: - 시작 · 중지

    func setEnabled(_ on: Bool) {
        enabled = on
        if on { start() } else { stop() }
    }

    func start() {
        guard !started else { return }
        started = true
        // 첫 상태는 조용히 기억만 해 둔다 (앱 시작하자마자 반짝이지 않게).
        let initial = readCurrentState()
        isOn = initial.isOn
        lastActiveMode = initial.mode
        lastKey = initial.key

        let center = DistributedNotificationCenter.default()
        let enabledNames: [String] = [
            "_NSDoNotDisturbEnabledNotification"
        ]
        let disabledNames: [String] = [
            "_NSDoNotDisturbDisabledNotification"
        ]
        // macOS 버전에 따라 이름이 다른 집중 모드 변경 알림들 — 오면 상태 파일을 다시 읽는다.
        let reloadNames: [String] = [
            "com.apple.donotdnd.focusmodechanged",
            "com.apple.donotdnd.FocusModeDidChange",
            "com.apple.donotdnd.focusModeChanged",
            "com.apple.donotdnd.stateChanged"
        ]
        for name in enabledNames {
            tokens.append(center.addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.scheduleReload(.enabled) }
            })
        }
        for name in disabledNames {
            tokens.append(center.addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.scheduleReload(.disabled) }
            })
        }
        for name in reloadNames {
            tokens.append(center.addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.scheduleReload(.reload) }
            })
        }
        startWatchingDBDirectory()
    }

    func stop() {
        guard started else { return }
        started = false
        reloadWork?.cancel()
        reloadWork = nil
        let center = DistributedNotificationCenter.default()
        for token in tokens { center.removeObserver(token) }
        tokens.removeAll()
        if let source = dirSource {
            source.cancel()
            dirSource = nil
        }
        if dirFD >= 0 {
            close(dirFD)
            dirFD = -1
        }
    }

    /// DB 폴더가 읽히면(전체 디스크 접근 권한이 있으면) 파일이 바뀌는 순간도 감시한다 — 실패하면 조용히 넘어간다.
    private func startWatchingDBDirectory() {
        let path = Self.dbDirectory.path
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        dirFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in self?.scheduleReload(.reload) }
        }
        source.setCancelHandler { [weak self] in
            Task { @MainActor [weak self] in
                if let self = self, self.dirFD >= 0 {
                    close(self.dirFD)
                    self.dirFD = -1
                }
            }
        }
        source.resume()
        dirSource = source
    }

    // MARK: - 다시 읽기 (파일이 늦게 기록되는 경우를 위해 아주 짧게 한 번 더 기다린다)

    private func scheduleReload(_ hint: Hint) {
        guard enabled else { return }
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.reload(hint: hint, attempt: 0) }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    private func reload(hint: Hint, attempt: Int) {
        guard enabled else { return }
        let state = readCurrentState(hint: hint)
        // 알림과 파일이 아직 엇갈리면(파일 기록이 늦음) 한 번 더 기다렸다가 읽는다.
        if let expected = hint.expectedOn, state.fileReadable, state.isOn != expected, attempt < 2 {
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in self?.reload(hint: hint, attempt: attempt + 1) }
            }
            reloadWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.40, execute: work)
            return
        }
        guard state.key != lastKey else { return }
        lastKey = state.key
        isOn = state.isOn
        if state.isOn, let mode = state.mode { lastActiveMode = mode }

        // 꺼짐 알림은 마지막으로 켜져 있던 모드의 아이콘·색을 그대로 쓰고, 알면 방해금지 기본값.
        let fallback = lastActiveMode ?? ModeConfig(name: "방해금지", symbol: "moon.fill", tint: .doNotDisturb)
        let mode = state.mode ?? fallback
        let notice = FocusModeNotice(modeName: mode.name,
                                     symbol: mode.symbol,
                                     tint: mode.tint,
                                     isOn: state.isOn)
        onChange?(notice)
    }

    private struct ReadState {
        var isOn: Bool
        var mode: ModeConfig?
        var key: String
        var fileReadable: Bool
    }

    private func readCurrentState(hint: Hint = .reload) -> ReadState {
        let assertionsReadable = FileManager.default.isReadableFile(atPath: Self.assertionsURL.path)
        var fileOn: Bool?
        var identifier: String?
        var assertionName: String?
        if assertionsReadable, let data = try? Data(contentsOf: Self.assertionsURL) {
            let active = Self.parseAssertions(data)
            fileOn = !active.isEmpty
            identifier = active.first?.id
            assertionName = active.first?.name
        }
        let nowOn: Bool
        if let fileOn {
            nowOn = fileOn
        } else if let expected = hint.expectedOn {
            nowOn = expected
        } else {
            nowOn = isOn
        }
        if nowOn {
            let configs = Self.loadConfigurations()
            if let identifier, let config = configs[identifier] {
                return ReadState(isOn: true, mode: config, key: "on|\(identifier)", fileReadable: fileOn != nil)
            }
            // 설정 파일에서 모드를 못 찾았으면 — 방해금지 기본값 + (있으면) 단언에 적힌 이름.
            let name = assertionName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let mode = ModeConfig(name: (name?.isEmpty == false) ? name! : "방해금지",
                                  symbol: "moon.fill",
                                  tint: .doNotDisturb)
            return ReadState(isOn: true, mode: mode, key: "on|\(identifier ?? "dnd")", fileReadable: fileOn != nil)
        }
        return ReadState(isOn: false, mode: nil, key: "off", fileReadable: fileOn != nil)
    }

    // MARK: - JSON 파싱 (구조가 조금 달라도 동작하도록 재귀 탐색)

    /// `Assertions.json` — 지금 켜져 있는 집중 모드 단언들의 `(modeIdentifier, modeName)`.
    private static func parseAssertions(_ data: Data) -> [(id: String, name: String?)] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var found: [(id: String, name: String?)] = []
        func visit(_ value: Any) {
            if let dict = value as? [String: Any] {
                if let id = dict["AssertionDetailsModeIdentifier"] as? String, !id.isEmpty {
                    let name = dict["AssertionDetailsModeName"] as? String
                    found.append((id, name))
                }
                for (_, v) in dict { visit(v) }
            } else if let arr = value as? [Any] {
                for v in arr { visit(v) }
            }
        }
        visit(obj)
        return found
    }

    /// `ModeConfigurations.json` — 모드 식별자별 이름 · SF Symbol · 틴트 색.
    private static func loadConfigurations() -> [String: ModeConfig] {
        guard let data = try? Data(contentsOf: configurationsURL),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        var result: [String: ModeConfig] = [:]
        func visit(_ value: Any) {
            if let dict = value as? [String: Any] {
                if let configs = dict["ModeConfigurations"] as? [String: Any] {
                    for (identifier, raw) in configs {
                        guard let entry = raw as? [String: Any],
                              let mode = entry["mode"] as? [String: Any] else { continue }
                        let name = (mode["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let symbol = (mode["symbolImageName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let tintName = mode["tintColorName"] as? String
                        result[identifier] = ModeConfig(
                            name: (name?.isEmpty == false) ? name! : fallbackName(identifier),
                            symbol: (symbol?.isEmpty == false) ? symbol! : "moon.fill",
                            tint: FocusModeTint.named(tintName)
                        )
                    }
                }
                for (_, v) in dict { visit(v) }
            } else if let arr = value as? [Any] {
                for v in arr { visit(v) }
            }
        }
        visit(obj)
        return result
    }

    /// 설정 파일에 이름이 없을 때 식별자로 추정하는 한국어 이름.
    private static func fallbackName(_ identifier: String) -> String {
        let lower = identifier.lowercased()
        if lower.contains("sleep") { return "수면" }
        if lower.contains("work") { return "업무" }
        if lower.contains("personal") { return "개인" }
        if lower.contains("driving") { return "운전" }
        if lower.contains("mindfulness") { return "마음 챙김" }
        if lower.contains("reading") { return "독서" }
        if lower.contains("fitness") { return "피트니스" }
        if lower.contains("gaming") { return "게임" }
        if lower.contains("dnd") || lower.contains("default") { return "방해금지" }
        return "집중 모드"
    }
}
