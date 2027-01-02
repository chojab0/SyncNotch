import Foundation
import AppKit
import ServiceManagement

/// ~/Library/LaunchAgents/com.chojab.syncnotch.plist 방식 (서명 없는 ad-hoc 빌드에서도 확실히 동작).
final class LaunchAgentSupport {
    /// v2.5.5 — 로그인 자동 실행으로 켜졌음을 앱에 알려 주는 인자. 이 인자가 있으면 설정 창을 열지 않는다.
    static let launchedAtLoginArgument = "--launched-at-login"

    let label: String

    init(label: String) {
        self.label = label
    }

    var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    private var executablePath: String {
        if let path = Bundle.main.executablePath { return path }
        return CommandLine.arguments[0]
    }

    private func plistData(executable: String) -> Data? {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, Self.launchedAtLoginArgument],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]
        return try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    private func registeredArguments() -> [String] {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String] else { return [] }
        return args
    }

    func registeredExecutablePath() -> String? {
        registeredArguments().first
    }

    /// 앱 위치가 바뀌었으면 plist를 조용히 갱신 (bootstrap은 하지 않음).
    /// v2.5.5 — 예전 버전이 만든 plist에 `--launched-at-login` 인자가 없으면 그것도 같이 고친다.
    func repairPathIfNeeded() {
        guard isEnabled else { return }
        let args = registeredArguments()
        let pathChanged = args.first != executablePath
        let flagMissing = !args.contains(Self.launchedAtLoginArgument)
        guard pathChanged || flagMissing else { return }
        guard let data = plistData(executable: executablePath) else { return }
        try? data.write(to: plistURL, options: .atomic)
    }

    @discardableResult
    func enable() -> Bool {
        do {
            try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = plistData(executable: executablePath) else { return false }
            try data.write(to: plistURL, options: .atomic)
            _ = runLaunchctl(["enable", "gui/\(getuid())/\(label)"])
            if !isLoaded() {
                _ = runLaunchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
            }
            return true
        } catch {
            AppLogger.shared.log("LaunchAgent 기록 실패: \(error.localizedDescription)")
            return false
        }
    }

    /// plist를 지우고 launchd에서 비활성화 표시만 남긴다 (현재 실행 중인 앱은 종료하지 않음).
    func disable() {
        _ = runLaunchctl(["disable", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: plistURL)
    }

    private func isLoaded() -> Bool {
        runLaunchctl(["print", "gui/\(getuid())/\(label)"]) == 0
    }

    @discardableResult
    private func runLaunchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}

/// 로그인 시 자동 실행: SMAppService.mainApp을 먼저 시도하고,
/// ad-hoc 서명 빌드에서 등록이 거부/승인 대기로 끝나면 LaunchAgent로 자동 폴백한다.
@MainActor
final class LaunchAtLoginManager: ObservableObject {
    @Published private(set) var systemStatus: SMAppService.Status = .notRegistered
    @Published private(set) var agentEnabled = false
    @Published private(set) var statusNote: String?

    private let service = SMAppService.mainApp
    private let agent = LaunchAgentSupport(label: Constants.bundleIdentifier)

    init() {
        refresh()
        agent.repairPathIfNeeded()
    }

    var isEnabled: Bool {
        systemStatus == .enabled || systemStatus == .requiresApproval || agentEnabled
    }

    var needsApproval: Bool {
        systemStatus == .requiresApproval
    }

    var statusDescription: String {
        if systemStatus == .enabled { return "시스템 로그인 항목(SMAppService)으로 등록됨" }
        if systemStatus == .requiresApproval { return "승인 대기 중 — 시스템 설정 → 일반 → 로그인 항목에서 SyncNotch를 켜 주세요" }
        if agentEnabled { return "LaunchAgent 방식으로 등록됨 (서명 없는 빌드에서도 동작)" }
        return "꺼짐"
    }

    func refresh() {
        systemStatus = service.status
        agentEnabled = agent.isEnabled
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            statusNote = nil
            do {
                try service.register()
                refresh()
                if systemStatus == .enabled {
                    agent.disable()
                    refresh()
                    statusNote = "시스템 로그인 항목으로 등록됐어요."
                    AppLogger.shared.log("SMAppService 등록 성공")
                    return
                }
                if systemStatus == .requiresApproval {
                    // 승인 전에는 시작되지 않으므로 시스템 등록을 정리하고 LaunchAgent로 확실히 등록한다.
                    try? service.unregister()
                }
            } catch {
                AppLogger.shared.log("SMAppService 등록 실패: \(error.localizedDescription) → LaunchAgent 폴백")
            }
            let ok = agent.enable()
            refresh()
            if ok {
                statusNote = "서명 없는 빌드라 LaunchAgent 방식으로 등록했어요."
            } else {
                statusNote = "자동 실행 등록에 실패했어요. 앱을 /Applications 폴더로 옮긴 뒤 다시 시도해 주세요."
            }
        } else {
            if systemStatus == .enabled || systemStatus == .requiresApproval {
                do {
                    try service.unregister()
                } catch {
                    AppLogger.shared.log("SMAppService 해제 실패: \(error.localizedDescription)")
                }
            }
            agent.disable()
            refresh()
            statusNote = nil
        }
    }

    func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
