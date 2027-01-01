import AppKit

/// 앱 진입점. regular 앱(Dock + 설정 창)으로 실행되고, 노치는 백그라운드에서 계속 돈다.
@main
@MainActor
struct SyncNotchApp {
    static func main() {
        // 단일 인스턴스 보장: LaunchAgent 등으로 중복 실행되면 먼저 켜진(낮은 PID) 쪽만 남긴다.
        let me = ProcessInfo.processInfo.processIdentifier
        let earlier = NSRunningApplication.runningApplications(withBundleIdentifier: Constants.bundleIdentifier)
            .filter { $0.processIdentifier != me && $0.processIdentifier < me }
        if !earlier.isEmpty {
            exit(0)
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
    }
}
