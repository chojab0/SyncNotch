import SwiftUI
import AppKit

// MARK: - v2.5.0 타이머 설정 (시계 앱 연동 · 내장 타이머 · 스톱워치 · 알람 미리보기)

struct TimerSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var timer: BuiltInTimerStore
    @ObservedObject var clockApp: ClockAppMonitor

    @State private var customInput: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            clockAppCard
            builtInTimerCard
            stopwatchCard
            previewCard
        }
    }

    // MARK: - 시계 앱 (Clock.app) 연동

    private var clockStatusColor: Color {
        switch clockApp.status {
        case .connected: return Color.syncMint
        case .noAccess, .schemaChanged: return Color.orange
        case .checking: return Color.white.opacity(0.45)
        case .disabled: return Color.white.opacity(0.3)
        }
    }

    private var clockAppCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "시계 앱 (Clock.app) 연동", systemImage: "clock.fill")
            SettingsToggleRow(title: "시계 앱 타이머 · 스톱워치 표시",
                              subtitle: "시계 앱에서 돌리는 타이머와 스톱워치를 노치 다이나믹 아일랜드에 그대로 띄워요. 시계 앱 데이터를 읽기만 하고 절대 바꾸지 않아요.",
                              isOn: $settings.clockAppSyncEnabled)
            HStack(spacing: 8) {
                Circle()
                    .fill(clockStatusColor)
                    .frame(width: 7, height: 7)
                Text(clockApp.status.text)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(clockApp.status == .noAccess ? Color.orange : Color.white.opacity(0.85))
                Spacer()
                if clockApp.status == .noAccess {
                    SettingsButton(title: "설정 열기", systemImage: "gearshape", prominent: true) {
                        ClockAppMonitor.openFullDiskAccessSettings()
                    }
                }
                SettingsButton(title: "지금 확인", systemImage: "arrow.clockwise", enabled: settings.clockAppSyncEnabled) {
                    clockApp.forceRefresh()
                }
            }
            if let info = clockApp.timer {
                SettingsInfoRow(label: "타이머", value: clockTimerSummary(info))
            }
            if let sw = clockApp.stopwatch, sw.isActive {
                SettingsInfoRow(label: "스톱워치", value: sw.isRunning ? "실행 중" : "일시정지")
            }
            if let error = clockApp.lastError, clockApp.status == .schemaChanged {
                SettingsNoteText("최근 상태: \(error)")
            }
            SettingsNoteText("시계 앱 타이머는 공개 API가 없어서 Apple 내부 저장소(~/Library/Group Containers/group.com.apple.mobiletimerd/local.sqlite)를 읽기 전용으로만 읽어요. macOS는 다른 앱의 컨테이너를 보호하므로 '전체 디스크 접근 권한'이 필요하고, 권한이 없으면 위에 '전체 디스크 접근 권한 필요'와 '설정 열기' 버튼이 떠요. macOS가 내부 형식을 바꾸거나 권한이 없어도 크래시·오류 없이 조용히 상태만 바꾸고, 아래 내장 타이머는 권한 없이 언제든 동작해요.")
        }
    }

    private func clockTimerSummary(_ info: ClockAppTimerInfo) -> String {
        let rem = formatTimerCountdown(info.remaining())
        if info.isFiring { return "울리는 중 · \(info.displayTitle)" }
        return "\(info.isPaused ? "일시정지" : "실행 중") · \(rem) 남음 · \(info.displayTitle)"
    }

    // MARK: - 내장 타이머

    private var builtInTimerCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "내장 타이머 (권한 필요 없음)", systemImage: "timer")
            HStack(spacing: 7) {
                ForEach(TimerPreset.all, id: \.self) { preset in
                    SettingsButton(title: preset.label, systemImage: "timer", prominent: isCurrentPreset(preset)) {
                        timer.startTimer(seconds: TimeInterval(preset.minutes * 60), label: "타이머")
                    }
                }
                Spacer()
            }
            HStack(spacing: 8) {
                TextField("직접 입력 — 예: 7, 1:30, 90초", text: $customInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                    .frame(width: 210)
                    .onSubmit { startCustomTimer() }
                SettingsButton(title: "직접 입력 시작", systemImage: "play.fill", prominent: true, enabled: parseCustomDuration(customInput) != nil) {
                    startCustomTimer()
                }
                Spacer()
            }
            TimelineView(.periodic(from: .now, by: 0.2)) { timeline in
                timerStatusRow(at: timeline.date)
            }
            HStack(spacing: 8) {
                SettingsButton(title: timer.phase == .paused ? "계속" : "일시정지",
                               systemImage: timer.phase == .paused ? "play.fill" : "pause.fill",
                               enabled: timer.phase == .running || timer.phase == .paused) {
                    if timer.phase == .paused { timer.resumeTimer() } else { timer.pauseTimer() }
                }
                SettingsButton(title: "다시 시작", systemImage: "arrow.counterclockwise",
                               enabled: timer.totalDuration > 0 && timer.phase != .running) {
                    timer.restartTimer()
                }
                SettingsButton(title: "초기화 · 정지", systemImage: "stop.fill", enabled: timer.phase != .idle) {
                    timer.resetTimer()
                }
                Spacer()
            }
            SettingsToggleRow(title: "종료 로컬 알림",
                              subtitle: "타이머가 00:00이 되면 macOS 알림 센터로 알려 줘요. 알림 권한이 없으면 조용히 넘어가요.",
                              isOn: $settings.timerNotificationEnabled)
            SettingsToggleRow(title: "종료 알림음",
                              subtitle: "00:00에 조용한 Glass 차임을 한 번 울려요.",
                              isOn: $settings.timerChimeEnabled)
        }
    }

    private func isCurrentPreset(_ preset: TimerPreset) -> Bool {
        (timer.phase == .running || timer.phase == .paused)
            && Int(timer.totalDuration.rounded()) == preset.minutes * 60
    }

    private func timerStatusRow(at date: Date) -> some View {
        let remaining = timer.remaining(at: date)
        let total = max(timer.totalDuration, 0.001)
        let progress = min(1, max(0, 1 - remaining / total))
        let phaseText: String = {
            switch timer.phase {
            case .idle: return "대기 중"
            case .running: return "실행 중"
            case .paused: return "일시정지됨"
            case .ringing: return "알람 울리는 중"
            }
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(timer.phase == .idle ? "--:--" : formatTimerCountdown(remaining))
                    .font(.system(size: 30, weight: .bold).monospacedDigit())
                    .foregroundStyle(timer.phase == .idle ? Color.white.opacity(0.35) : (timer.phase == .ringing ? Color.timerOrange : Color.white))
                Text(phaseText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(timer.phase == .running ? Color.timerOrange : Color.white.opacity(0.5))
                if !timer.label.isEmpty {
                    Text(timer.label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
            }
            TimerProgressCapsule(progress: timer.phase == .running || timer.phase == .paused ? progress : 0, height: 5)
        }
    }

    private func startCustomTimer() {
        guard let seconds = parseCustomDuration(customInput) else { return }
        timer.startTimer(seconds: seconds, label: "타이머")
        customInput = ""
    }

    // MARK: - 내장 스톱워치

    private var stopwatchCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "내장 스톱워치", systemImage: "stopwatch")
            TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: !timer.stopwatchRunning)) { timeline in
                let date = timer.stopwatchRunning ? timeline.date : Date()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(formatStopwatchElapsed(timer.stopwatchElapsed(at: date)))
                        .font(.system(size: 30, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                    Text(timer.stopwatchRunning ? "실행 중" : (timer.stopwatchActive ? "일시정지됨" : "대기 중"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(timer.stopwatchRunning ? Color.timerOrange : Color.white.opacity(0.45))
                    Spacer()
                }
            }
            HStack(spacing: 8) {
                SettingsButton(title: timer.stopwatchRunning ? "일시정지" : "시작",
                               systemImage: timer.stopwatchRunning ? "pause.fill" : "play.fill",
                               prominent: true) {
                    timer.toggleStopwatch()
                }
                SettingsButton(title: "리셋", systemImage: "arrow.counterclockwise", enabled: timer.stopwatchActive) {
                    timer.resetStopwatch()
                }
                Spacer()
            }
            SettingsNoteText("스톱워치는 노치 왼쪽에 초침 아이콘, 오른쪽에 경과 시간(00:00.0)을 보여 줘요. 시계 앱 스톱워치가 켜져 있으면 그것도 함께 감지해 표시해요.")
        }
    }

    // MARK: - 타이머 알람 미리보기

    private var previewCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "타이머 알람 미리보기", systemImage: "bell.fill")
            SettingsNoteText("노치가 주황빛으로 번지며 벨이 아이폰 다이나믹 아일랜드처럼 [0, 20, -15, 12.5, -10, 10, -7.5, 7.5, -5, 5, 0]° 키프레임으로 흔들리는 알람 장면을 12초간(또는 끌 때까지) 재생해요.")
            HStack(spacing: 8) {
                SettingsButton(title: "타이머 알람 미리보기", systemImage: "bell.badge.fill", prominent: true) {
                    timer.previewRinging()
                }
                if timer.isPreviewRinging || timer.phase == .ringing {
                    SettingsButton(title: "알람 끄기", systemImage: "xmark") {
                        timer.dismissRinging()
                    }
                }
                Spacer()
            }
        }
    }
}

// MARK: - 직접 입력 파서

/// "7"(분) · "1:30" · "1:02:03" · "90초" · "90s" · "2분" · "1.5m" → 초.
func parseCustomDuration(_ raw: String) -> TimeInterval? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !s.isEmpty else { return nil }
    if s.contains(":") {
        let parts = s.split(separator: ":").map { String($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let nums = parts.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard nums.count == parts.count, nums.allSatisfy({ $0 >= 0 }) else { return nil }
        let seconds: Double
        if parts.count == 2 {
            seconds = nums[0] * 60 + nums[1]
        } else {
            seconds = nums[0] * 3600 + nums[1] * 60 + nums[2]
        }
        guard seconds >= 1, seconds <= 24 * 3600 else { return nil }
        return seconds.rounded()
    }
    var numberPart = s
    var multiplier: Double = 60
    if numberPart.hasSuffix("초") || numberPart.hasSuffix("s") {
        multiplier = 1
        numberPart.removeLast()
    } else if numberPart.hasSuffix("분") || numberPart.hasSuffix("m") {
        multiplier = 60
        numberPart.removeLast()
    }
    guard let value = Double(numberPart.trimmingCharacters(in: .whitespaces)), value > 0 else { return nil }
    let seconds = value * multiplier
    guard seconds >= 1, seconds <= 24 * 3600 else { return nil }
    return seconds.rounded()
}
