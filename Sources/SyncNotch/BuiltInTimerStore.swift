import Foundation
import AppKit
import Combine
import UserNotifications

/// 내장 타이머의 현재 단계 (v2.5.0).
enum BuiltInTimerPhase: String, Equatable {
    case idle
    case running
    case paused
    case ringing
}

/// v2.5.0 — 권한이 전혀 필요 없는 **내장 타이머 · 스톱워치 엔진**.
///
/// - 벽시계(`endDate`) 기준이라 잠자기·앱 재시작 뒤에도 시간이 어긋나지 않는다.
/// - 타이머가 도는 동안에만 0.1초 틱으로 종료를 감지하고, 멈춰 있으면 타이머가 아예 없다(0% CPU).
/// - `00:00`이 되면 macOS 로컬 알림(`UNUserNotificationCenter`)을 예약해 두고, 앱 안에서는
///   조용한 `Glass` 차임을 한 번 울린 뒤 `.ringing` 단계로 넘어가 노치 알람 UI를 띄운다.
/// - 설정이 없거나 알림 권한이 거부돼도 절대 크래시·오류 폭주 없이 조용히 동작한다.
@MainActor
final class BuiltInTimerStore: ObservableObject {

    // MARK: - 타이머 상태

    @Published private(set) var phase: BuiltInTimerPhase = .idle
    @Published private(set) var totalDuration: TimeInterval = 0
    @Published private(set) var endDate: Date?
    @Published private(set) var pausedRemaining: TimeInterval = 0
    @Published private(set) var label: String = ""
    /// 마지막으로 타이머 상태가 바뀐 시각 — 음악과 겨룰 때 "더 새로운 쪽" 판정에 쓴다.
    @Published private(set) var lastActivityAt: Date = .distantPast
    /// `타이머 알람 미리보기` — 실제 타이머와 별개로 알람 연출만 잠깐 띄운다.
    @Published private(set) var isPreviewRinging: Bool = false

    // MARK: - 내장 스톱워치 상태

    @Published private(set) var stopwatchRunning: Bool = false
    @Published private(set) var stopwatchStartedAt: Date?
    @Published private(set) var stopwatchAccumulated: TimeInterval = 0
    @Published private(set) var stopwatchLastActivityAt: Date = .distantPast

    var stopwatchActive: Bool { stopwatchRunning || stopwatchAccumulated > 0.05 }

    // MARK: - 내부 상태

    private weak var settings: SettingsStore?
    private var tickTimer: Timer?
    private var previewWork: DispatchWorkItem?
    private var hasRequestedNotificationAuth = false
    private let notificationID = "syncnotch.timer.finished"
    private static let persistedKey = "SyncNotch.builtInTimer.v1"

    // MARK: - 설정 · 복원

    func configure(settings: SettingsStore) {
        self.settings = settings
        restore()
    }

    func shutdown() {
        tickTimer?.invalidate()
        tickTimer = nil
        previewWork?.cancel()
        previewWork = nil
    }

    // MARK: - 남은 시간 · 스톱워치 경과

    func remaining(at date: Date) -> TimeInterval {
        switch phase {
        case .running:
            return max(0, endDate?.timeIntervalSince(date) ?? 0)
        case .paused:
            return max(0, pausedRemaining)
        case .ringing, .idle:
            return 0
        }
    }

    func stopwatchElapsed(at date: Date) -> TimeInterval {
        let run = (stopwatchRunning && stopwatchStartedAt != nil)
            ? max(0, date.timeIntervalSince(stopwatchStartedAt!))
            : 0
        return max(0, stopwatchAccumulated + run)
    }

    // MARK: - 타이머 동작

    /// 새 타이머 시작 (초 단위).
    func startTimer(seconds: TimeInterval, label: String = "타이머") {
        let s = max(1, seconds.rounded())
        cancelPreview()
        totalDuration = s
        self.label = label
        endDate = Date().addingTimeInterval(s)
        pausedRemaining = 0
        phase = .running
        lastActivityAt = Date()
        requestNotificationAuthorizationIfNeeded()
        scheduleNotification(after: s, label: label)
        startTick()
        save()
        AppLogger.shared.log("내장 타이머 시작: \(Int(s))초 · \(label)")
    }

    func pauseTimer() {
        guard phase == .running, let end = endDate else { return }
        pausedRemaining = max(0, end.timeIntervalSinceNow)
        endDate = nil
        phase = .paused
        lastActivityAt = Date()
        stopTick()
        cancelPendingNotification()
        save()
    }

    func resumeTimer() {
        guard phase == .paused else { return }
        let remaining = max(1, pausedRemaining)
        endDate = Date().addingTimeInterval(remaining)
        pausedRemaining = 0
        phase = .running
        lastActivityAt = Date()
        requestNotificationAuthorizationIfNeeded()
        scheduleNotification(after: remaining, label: label)
        startTick()
        save()
    }

    /// 타이머를 완전히 취소하고 초기 상태로.
    func stopTimer() {
        stopTick()
        cancelPendingNotification()
        cancelPreview()
        endDate = nil
        pausedRemaining = 0
        phase = .idle
        isPreviewRinging = false
        lastActivityAt = Date()
        save()
    }

    /// 초기화(정지) — `stopTimer`와 같은 동작.
    func resetTimer() {
        stopTimer()
    }

    /// 스누즈 (+5분) — 알람을 끄고 같은 이름으로 5분 타이머를 다시 시작.
    func snoozeTimer(seconds: TimeInterval = 300) {
        let oldLabel = label.isEmpty ? "타이머" : label
        startTimer(seconds: seconds, label: oldLabel)
    }

    /// "다시" — 원래 길이 그대로 처음부터 다시 시작.
    func restartTimer() {
        let duration = max(1, totalDuration)
        let oldLabel = label.isEmpty ? "타이머" : label
        startTimer(seconds: duration, label: oldLabel)
    }

    /// 알람 끄기 — 울리는 타이머를 정지(초기 상태)하거나 미리보기를 끝낸다.
    func dismissRinging() {
        if isPreviewRinging {
            cancelPreview()
            lastActivityAt = Date()
            return
        }
        stopTick()
        cancelPendingNotification()
        endDate = nil
        pausedRemaining = 0
        phase = .idle
        lastActivityAt = Date()
        save()
    }

    /// `타이머 알람 미리보기` — 벨 흔들림 연출을 12초간(또는 끌 때까지) 재생.
    func previewRinging() {
        isPreviewRinging = true
        lastActivityAt = Date()
        playChime()
        previewWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.isPreviewRinging else { return }
                self.cancelPreview()
                self.lastActivityAt = Date()
            }
        }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func cancelPreview() {
        previewWork?.cancel()
        previewWork = nil
        if isPreviewRinging { isPreviewRinging = false }
    }

    // MARK: - 내장 스톱워치

    func startStopwatch() {
        guard !stopwatchRunning else { return }
        stopwatchRunning = true
        stopwatchStartedAt = Date()
        stopwatchLastActivityAt = Date()
        save()
    }

    func pauseStopwatch() {
        guard stopwatchRunning else { return }
        stopwatchAccumulated = stopwatchElapsed(at: Date())
        stopwatchRunning = false
        stopwatchStartedAt = nil
        stopwatchLastActivityAt = Date()
        save()
    }

    func toggleStopwatch() {
        if stopwatchRunning { pauseStopwatch() } else { startStopwatch() }
    }

    func resetStopwatch() {
        stopwatchRunning = false
        stopwatchStartedAt = nil
        stopwatchAccumulated = 0
        stopwatchLastActivityAt = Date()
        save()
    }

    // MARK: - 틱 (타이머가 도는 동안에만)

    private func startTick() {
        guard tickTimer == nil else { return }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        t.tolerance = 0.04
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t
    }

    private func stopTick() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func tick() {
        guard phase == .running, let end = endDate else {
            stopTick()
            return
        }
        if end.timeIntervalSinceNow <= 0 {
            finishTimer()
        }
    }

    private func finishTimer() {
        stopTick()
        phase = .ringing
        endDate = nil
        pausedRemaining = 0
        lastActivityAt = Date()
        save()
        playChime()
        AppLogger.shared.log("내장 타이머 종료: \(label.isEmpty ? "타이머" : label)")
    }

    // MARK: - 알림 · 차임

    private var notificationsAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    private func requestNotificationAuthorizationIfNeeded() {
        guard notificationsAvailable, settings?.timerNotificationEnabled ?? true else { return }
        guard !hasRequestedNotificationAuth else { return }
        hasRequestedNotificationAuth = true
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error {
                AppLogger.shared.log("타이머 알림 권한 요청 오류: \(error.localizedDescription)")
            } else if !granted {
                AppLogger.shared.log("타이머 알림 권한이 거부됨 — 앱 안 알람 UI와 차임으로만 알려요")
            }
        }
    }

    private func scheduleNotification(after seconds: TimeInterval, label: String) {
        guard notificationsAvailable, settings?.timerNotificationEnabled ?? true else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        let content = UNMutableNotificationContent()
        content.title = "타이머 종료"
        content.body = label.isEmpty ? "타이머가 끝났어요!" : "\(label) 타이머가 끝났어요!"
        // 차임을 켜 두면 알림 자체는 조용히(중복 소리 방지), 꺼 두면 알림 기본 소리로 알린다.
        content.sound = (settings?.timerChimeEnabled ?? true) ? nil : UNNotificationSound.default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        let request = UNNotificationRequest(identifier: notificationID, content: content, trigger: trigger)
        center.add(request) { error in
            if let error = error {
                AppLogger.shared.log("타이머 알림 예약 실패: \(error.localizedDescription)")
            }
        }
    }

    private func cancelPendingNotification() {
        guard notificationsAvailable else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationID])
    }

    private func playChime() {
        guard settings?.timerChimeEnabled ?? true else { return }
        if let sound = NSSound(named: NSSound.Name("Glass")) {
            sound.stop()
            _ = sound.play()
        } else {
            NSSound.beep()
        }
    }

    // MARK: - 상태 저장 · 복원

    private struct Persisted: Codable {
        var phase: String
        var totalDuration: Double
        var endDate: Date?
        var pausedRemaining: Double
        var label: String
        var stopwatchRunning: Bool
        var stopwatchStartedAt: Date?
        var stopwatchAccumulated: Double
    }

    private func save() {
        let p = Persisted(phase: phase.rawValue,
                          totalDuration: totalDuration,
                          endDate: endDate,
                          pausedRemaining: pausedRemaining,
                          label: label,
                          stopwatchRunning: stopwatchRunning,
                          stopwatchStartedAt: stopwatchStartedAt,
                          stopwatchAccumulated: stopwatchAccumulated)
        if let data = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(data, forKey: Self.persistedKey)
        }
    }

    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.persistedKey),
              let p = try? JSONDecoder().decode(Persisted.self, from: data) else { return }
        totalDuration = max(0, p.totalDuration)
        label = p.label
        pausedRemaining = max(0, p.pausedRemaining)
        switch BuiltInTimerPhase(rawValue: p.phase) ?? .idle {
        case .running:
            if let end = p.endDate, end.timeIntervalSinceNow > 0 {
                phase = .running
                endDate = end
                startTick()
                scheduleNotification(after: end.timeIntervalSinceNow, label: label)
            } else if p.totalDuration > 0 {
                // 앱이 꺼져 있는 사이에 시간이 다 됐다 → 알람 단계로 복원.
                phase = .ringing
                lastActivityAt = Date()
            } else {
                phase = .idle
            }
        case .paused:
            phase = .paused
            endDate = nil
        case .ringing:
            if totalDuration > 0 {
                phase = .ringing
                lastActivityAt = Date()
            } else {
                phase = .idle
            }
        case .idle:
            phase = .idle
        }
        stopwatchRunning = p.stopwatchRunning && p.stopwatchStartedAt != nil
        stopwatchStartedAt = stopwatchRunning ? p.stopwatchStartedAt : nil
        stopwatchAccumulated = max(0, p.stopwatchAccumulated)
        if stopwatchActive || phase != .idle { lastActivityAt = Date() }
        if stopwatchActive { stopwatchLastActivityAt = Date() }
    }
}
