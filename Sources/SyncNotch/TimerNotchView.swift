import SwiftUI
import AppKit
import Combine

// MARK: - 색 · 공통 타입 (v2.5.0)

extension Color {
    /// Apple 시스템 오렌지 `#FF9F0A` — 아이폰 다이나믹 아일랜드 타이머 색.
    static let timerOrange = Color(hexValue: 0xFF9F0A)
    /// 알람 글로우에 쓰는 따뜻한 앰버.
    static let timerAmber = Color(hexValue: 0xFFB340)
}

/// 지금 컴팩트 노치에 띄울 타이머 종류.
enum TimerCompactKind: Equatable {
    case none
    case timer
    case stopwatch
}

/// 타이머/스톱워치의 출처 — 내장(제어 가능) 또는 시계 앱(표시 전용).
enum TimerCompactSource: Equatable {
    case builtIn
    case clockApp
}

struct TimerCompactState: Equatable {
    var kind: TimerCompactKind
    var source: TimerCompactSource
}

/// 펼친 카드의 탭 (음악 ↔ 타이머).
enum TimerExpandedTab: Equatable {
    case music
    case timer
}

/// 빠른 시작 프리셋 (1 / 3 / 5 / 10 / 25분).
struct TimerPreset: Hashable {
    let minutes: Int
    var label: String { "\(minutes)분" }
    static let all: [TimerPreset] = [1, 3, 5, 10, 25].map { TimerPreset(minutes: $0) }
}

// MARK: - 시간 표기

/// 남은 시간 — 애플 시계 타이머처럼 올림해서 `05:00 → 04:59 … 00:00`.
func formatTimerCountdown(_ remaining: TimeInterval) -> String {
    let s = max(0, Int(ceil(max(0, remaining) - 0.0001)))
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%02d:%02d", s / 60, s % 60)
}

/// 알람 카드·설정에 보여 줄 원래 길이 표기 (`05:00`).
func formatTimerDuration(_ duration: TimeInterval) -> String {
    let s = max(0, Int(duration.rounded()))
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%02d:%02d", s / 60, s % 60)
}

/// v2.6.0 — 컴팩트 노치 타이머 카운트다운 — **분이 한 자리여도 앞에 0을 붙이지 않는다** (`0:48`, `4:12`, `12:05`).
/// (참고 사진 `IMG_4856.jpg` — 아이폰 다이나믹 아일랜드 라이브 액티비티 타이머)
func formatTimerCompactClock(_ remaining: TimeInterval) -> String {
    let s = max(0, Int(ceil(max(0, remaining) - 0.0001)))
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// 스톱워치 경과 — 0.1초까지 `00:01.4` (1시간 넘으면 `1:02:03.4`).
func formatStopwatchElapsed(_ elapsed: TimeInterval) -> String {
    let tenths = Int(max(0, elapsed) * 10)
    let t = tenths % 10
    let totalSeconds = tenths / 10
    let s = totalSeconds % 60
    let m = (totalSeconds / 60) % 60
    let h = totalSeconds / 3600
    if h > 0 {
        return String(format: "%d:%02d:%02d.%d", h, m, s, t)
    }
    return String(format: "%02d:%02d.%d", m, s, t)
}

// MARK: - 공통 데이터 모델

struct TimerDisplayData: Equatable {
    var kind: TimerCompactKind
    var source: TimerCompactSource
    var label: String
    var paused: Bool
    var remaining: TimeInterval
    var elapsed: TimeInterval
    var total: TimeInterval
    var progress: Double
}

/// 현재 컴팩트/펼침에 표시할 타이머·스톱워치 값을 한 곳에서 계산한다.
@MainActor
func makeTimerDisplayData(state: TimerCompactState,
                          timer: BuiltInTimerStore,
                          clockApp: ClockAppMonitor,
                          at date: Date) -> TimerDisplayData? {
    switch (state.kind, state.source) {
    case (.timer, .builtIn):
        guard timer.phase == .running || timer.phase == .paused else { return nil }
        let rem = timer.remaining(at: date)
        let total = max(timer.totalDuration, 0.001)
        return TimerDisplayData(kind: .timer,
                                source: .builtIn,
                                label: timer.label.isEmpty ? "타이머" : timer.label,
                                paused: timer.phase == .paused,
                                remaining: rem,
                                elapsed: max(0, total - rem),
                                total: total,
                                progress: min(1, max(0, 1 - rem / total)))
    case (.stopwatch, .builtIn):
        guard timer.stopwatchActive else { return nil }
        let e = timer.stopwatchElapsed(at: date)
        return TimerDisplayData(kind: .stopwatch,
                                source: .builtIn,
                                label: "스톱워치",
                                paused: !timer.stopwatchRunning,
                                remaining: 0,
                                elapsed: e,
                                total: 0,
                                progress: 1)
    case (.timer, .clockApp):
        guard let info = clockApp.timer, info.isActive, !info.isFiring else { return nil }
        let rem = info.remaining(at: date)
        let total = max(info.duration, 0.001)
        return TimerDisplayData(kind: .timer,
                                source: .clockApp,
                                label: info.displayTitle,
                                paused: info.isPaused,
                                remaining: rem,
                                elapsed: max(0, total - rem),
                                total: total,
                                progress: min(1, max(0, 1 - rem / total)))
    case (.stopwatch, .clockApp):
        guard let sw = clockApp.stopwatch, sw.isActive else { return nil }
        let e = sw.elapsed(at: date)
        return TimerDisplayData(kind: .stopwatch,
                                source: .clockApp,
                                label: "스톱워치",
                                paused: !sw.isRunning,
                                remaining: 0,
                                elapsed: e,
                                total: 0,
                                progress: 1)
    default:
        return nil
    }
}

/// 알람(울림) 카드에 표시할 내용.
struct TimerRingingContext: Equatable, Hashable {
    enum Source: Equatable, Hashable {
        case builtIn
        case preview
        case clockApp
    }

    var source: Source
    var title: String
    var detail: String
    var durationText: String

    @MainActor
    static func make(timer: BuiltInTimerStore, clockApp: ClockAppMonitor) -> TimerRingingContext? {
        if timer.isPreviewRinging {
            let previewDuration = timer.totalDuration > 0 ? timer.totalDuration : 300
            return TimerRingingContext(source: .preview,
                                       title: "타이머 종료",
                                       detail: "알람 미리보기",
                                       durationText: formatTimerDuration(previewDuration))
        }
        if timer.phase == .ringing {
            return TimerRingingContext(source: .builtIn,
                                       title: "타이머 종료",
                                       detail: timer.label.isEmpty ? "타이머" : timer.label,
                                       durationText: formatTimerDuration(timer.totalDuration))
        }
        if let info = clockApp.timer, info.isFiring {
            return TimerRingingContext(source: .clockApp,
                                       title: "타이머 종료",
                                       detail: "\(info.displayTitle) · 시계 앱",
                                       durationText: formatTimerDuration(info.duration))
        }
        return nil
    }
}

// MARK: - 아이폰 다이나믹 아일랜드 벨 흔들림 키프레임

/// 애플 다이나믹 아일랜드 알람 벨의 감쇠 회전 키프레임.
/// `[0, 20, -15, 12.5, -10, 10, -7.5, 7.5, -5, 5, 0]` 도(°)를 약 1.8초 주기로 부드럽게 반복한다.
enum TimerBellSwing {
    static let keyframes: [Double] = [0, 20, -15, 12.5, -10, 10, -7.5, 7.5, -5, 5, 0]
    static let period: Double = 1.8
    /// 키프레임 한 칸의 길이(초) — 10칸 = 0.9초 흔들림 + 0.9초 휴식 = 1.8초 주기.
    static let step: Double = 0.09

    static func angle(at date: Date) -> Double {
        var t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
        if t < 0 { t += period }
        let raw = t / step
        let idx = Int(raw)
        guard idx >= 0, idx < keyframes.count - 1 else { return 0 }
        let frac = raw - Double(idx)
        // smoothstep — 키프레임 사이를 부드럽게 잇는다.
        let eased = frac * frac * (3 - 2 * frac)
        return keyframes[idx] + (keyframes[idx + 1] - keyframes[idx]) * eased
    }
}

// MARK: - 원형 진행 링

/// v2.6.0 — 아이폰 다이나믹 아일랜드 라이브 액티비티 타이머 링 (참고 사진 `IMG_4856.jpg`).
/// - 어둡게 깔린 반투명 주황 트랙 원 + 선명한 `#FF9F0A` 남은 시간 호
/// - 호의 끝(남은 시간이 끝나는 지점)을 가리키는 **짧은 주황 시계바늘 틱** — 링 중심에서 호 끝 방향으로 뻗는다.
struct TimerProgressRing: View {
    /// 경과 비율 0…1 (링은 `1 - progress` 만큼 남는다).
    var progress: Double
    var lineWidth: CGFloat = 2.2
    var size: CGFloat = 20
    var paused: Bool = false
    var glow: Bool = true

    private var remainingFraction: CGFloat {
        CGFloat(min(1, max(0.0001, 1 - progress)))
    }

    /// 시계바늘 틱의 각도(도) — 12시(-90°)에서 남은 호를 따라 시계 방향으로 끝까지.
    private var handAngle: Double {
        -90 + 360 * Double(remainingFraction)
    }

    /// 시계바늘 틱 길이 — 링 중심에서 반지름의 약 70%까지.
    private var handLength: CGFloat {
        max(4, (size / 2 - lineWidth / 2) * 0.72)
    }

    var body: some View {
        ZStack {
            // 어두운 반투명 트랙 원
            Circle()
                .stroke(Color.timerOrange.opacity(0.24), lineWidth: lineWidth)
            // 남은 시간 호
            Circle()
                .trim(from: 0, to: remainingFraction)
                .stroke(Color.timerOrange.opacity(paused ? 0.55 : 1.0),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: Color.timerOrange.opacity(glow && !paused ? 0.45 : 0), radius: 2.5)
            if paused {
                Image(systemName: "pause.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Color.timerOrange.opacity(0.9))
            } else {
                // 시계바늘 틱 — 중심에서 호 끝 방향으로 짧게 뻗는다.
                Capsule(style: .continuous)
                    .fill(Color.timerOrange)
                    .frame(width: handLength, height: max(1.8, lineWidth * 0.9))
                    .offset(x: handLength / 2)
                    .rotationEffect(.degrees(handAngle))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 컴팩트 실행 중 (접힌 노치 날개)

/// 접힌 노치의 좌우 날개: 왼쪽 주황 진행 링(또는 스톱워치 아이콘) + 오른쪽 모노스페이스 카운트다운.
struct TimerCompactNotchView: View {
    let state: TimerCompactState
    @ObservedObject var timer: BuiltInTimerStore
    @ObservedObject var clockApp: ClockAppMonitor
    let metrics: NotchMetrics

    private var wingWidth: CGFloat {
        state.kind == .stopwatch ? NotchGeometry.stopwatchCompactWingWidth : NotchGeometry.timerCompactWingWidth
    }

    private var totalWidth: CGFloat {
        NotchGeometry.timerCompactWidth(metrics, kind: state.kind)
    }

    /// 일시정지 상태면 TimelineView를 멈춰 0fps (표시 값은 Date() 기준으로 고정).
    private var isPausedNow: Bool {
        switch (state.kind, state.source) {
        case (.timer, .builtIn):
            return timer.phase == .paused
        case (.stopwatch, .builtIn):
            return !timer.stopwatchRunning
        case (.timer, .clockApp):
            return clockApp.timer?.isPaused ?? true
        case (.stopwatch, .clockApp):
            return !(clockApp.stopwatch?.isRunning ?? false)
        default:
            return true
        }
    }

    var body: some View {
        let paused = isPausedNow
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { timeline in
            let date = paused ? Date() : timeline.date
            let data = makeTimerDisplayData(state: state, timer: timer, clockApp: clockApp, at: date)
            HStack(spacing: 0) {
                leading(data: data)
                    .frame(width: wingWidth, height: metrics.notchHeight, alignment: .center)
                Color.clear
                    .frame(width: metrics.notchWidth, height: 1)
                trailing(data: data)
                    .frame(width: wingWidth, height: metrics.notchHeight, alignment: .center)
            }
            .frame(width: totalWidth, height: metrics.notchHeight, alignment: .center)
        }
    }

    @ViewBuilder private func leading(data: TimerDisplayData?) -> some View {
        if let data = data {
            if data.kind == .stopwatch {
                Image(systemName: "stopwatch")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Color.timerOrange.opacity(data.paused ? 0.6 : 1.0))
                    .shadow(color: Color.timerOrange.opacity(data.paused ? 0 : 0.55), radius: 4)
            } else {
                TimerProgressRing(progress: data.progress, lineWidth: 2.2, size: 20, paused: data.paused)
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder private func trailing(data: TimerDisplayData?) -> some View {
        if let data = data {
            // v2.6.0 — 굵은 tabular `#FF9F0A` 시간, 한 자리 분에는 앞 0을 붙이지 않는다 (`0:48` · `4:12` · `12:05`).
            Text(data.kind == .stopwatch
                 ? formatStopwatchElapsed(data.elapsed)
                 : formatTimerCompactClock(data.remaining))
                .font(.system(size: data.kind == .stopwatch ? 11 : 13, weight: .bold).monospacedDigit())
                .foregroundStyle(Color.timerOrange.opacity(data.paused ? 0.62 : 1.0))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            Color.clear
        }
    }
}

// MARK: - 알람(울림) 카드

/// 00:00이 되면 노치가 주황빛으로 번지며 벨이 흔들리고, 아이폰 다이나믹 아일랜드처럼 원형 아이콘 버튼(다시 · 끄기)만 보여 준다.
/// v2.5.2 — 스누즈 버튼 제거 · 글자 없는 40pt 원형 아이콘 버튼만.
struct TimerRingingView: View {
    let context: TimerRingingContext
    @ObservedObject var timer: BuiltInTimerStore
    @ObservedObject var clockApp: ClockAppMonitor
    let metrics: NotchMetrics
    let width: CGFloat
    let height: CGFloat

    @State private var textPopped = false

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: metrics.hasNotch ? metrics.notchHeight : 10)
            VStack(spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                        Image(systemName: "bell.fill")
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(Color.timerOrange)
                            .shadow(color: Color.timerOrange.opacity(0.7), radius: 7)
                            .rotationEffect(.degrees(TimerBellSwing.angle(at: timeline.date)), anchor: .top)
                            .frame(width: 32, height: 30)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(context.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(context.detail)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Text(context.durationText)
                        .font(.system(size: 26, weight: .heavy).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .scaleEffect(textPopped ? 1 : 0.86)
                .blur(radius: textPopped ? 0 : 5)
                .opacity(textPopped ? 1 : 0)

                // v2.5.2 — 아이폰 다이나믹 아일랜드 알람처럼 원형 아이콘 버튼만 (글자 없음 · 스누즈 없음).
                HStack(spacing: 8) {
                    if context.source == .clockApp {
                        ringCircleButton(icon: "arrow.up.forward.app", label: "시계 앱 열기", filled: true) {
                            clockApp.dismissRinging()
                            ClockAppMonitor.openClockApp()
                        }
                    } else {
                        ringCircleButton(icon: "arrow.counterclockwise", label: "다시", filled: true, action: restartTapped)
                    }
                    Spacer(minLength: 4)
                    ringCircleButton(icon: "xmark", label: "끄기", filled: false, action: closeTapped)
                }
                .opacity(textPopped ? 1 : 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
        .frame(width: width, height: height, alignment: .top)
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.66)) {
                textPopped = true
            }
        }
    }

    /// v2.5.2 — 아이폰 다이나믹 아일랜드 스타일 원형 아이콘 버튼 (40×40pt · 글자 없음).
    /// - `filled: true` → 주황 원형(주요 동작: 다시 / 시계 앱 열기) · `false` → 짙은 회색 원형(끄기)
    private func ringCircleButton(icon: String, label: String, filled: Bool,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: filled ? 15.5 : 13.5, weight: .bold))
                .foregroundStyle(filled ? Color.black.opacity(0.92) : Color.white.opacity(0.92))
                .frame(width: 40, height: 40)
                .background(
                    Circle().fill(filled ? Color.timerOrange : Color.white.opacity(0.16))
                )
                .overlay(
                    Circle().stroke(filled ? Color.clear : Color.white.opacity(0.10), lineWidth: 1)
                )
        }
        .buttonStyle(TimerPressButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private func restartTapped() {
        switch context.source {
        case .preview:
            timer.previewRinging()
        case .builtIn:
            timer.restartTimer()
        case .clockApp:
            ClockAppMonitor.openClockApp()
        }
    }

    private func closeTapped() {
        if context.source == .clockApp {
            clockApp.dismissRinging()
        } else {
            timer.dismissRinging()
        }
    }
}

// MARK: - v2.6.0 알람 테두리 제거

/// v2.6.0 — 알람(울림) 카드에서는 주황 키라인 테두리·앰버 헤일로를 없앴다("끝나면 나오는 테두리 주황색 이거 없얔줘").
/// 순수한 검은 다이나믹 아일랜드 알약 안에 흔들리는 종·카운트다운·원형 아이콘 버튼만 남는다.
/// (예전 `TimerRingHalo` · `RingTopFadeMask`는 `NotchRootView`에서 사용을 제거해 삭제했다.)

// MARK: - 펼친 카드: 타이머 탭

/// 펼친 카드의 타이머 탭 — 실행 중이면 큰 카운트다운 + Pause/Resume · 취소,
/// 아무것도 없으면 빠른 시작 프리셋(1 / 3 / 5 / 10 / 25분 + 스톱워치 시작)을 보여 준다.
struct TimerExpandedIslandView: View {
    @ObservedObject var timer: BuiltInTimerStore
    @ObservedObject var clockApp: ClockAppMonitor

    /// v2.5.4 — 눈금자 슬라이더로 고른 분 (1…60, 기본 5분).
    @State private var quickStartMinutes: Int = 5
    /// v2.6.0 — 타이머 눈금자를 드래그하는 동안 노치가 접히지 않도록 알려 주는 콜백.
    var onDragActive: (Bool) -> Void = { _ in }

    private var hasActive: Bool {
        timer.phase == .running || timer.phase == .paused || timer.stopwatchActive
            || (clockApp.timer?.isActive == true && !(clockApp.timer?.isFiring ?? false))
            || (clockApp.stopwatch?.isActive == true)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !hasActive)) { timeline in
            content(at: hasActive ? timeline.date : Date())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    @ViewBuilder private func content(at date: Date) -> some View {
        if timer.phase == .running || timer.phase == .paused {
            builtInTimerView(at: date)
        } else if timer.stopwatchActive {
            builtInStopwatchView(at: date)
        } else if let info = clockApp.timer, info.isActive, !info.isFiring {
            clockTimerView(info: info, at: date)
        } else if let sw = clockApp.stopwatch, sw.isActive {
            clockStopwatchView(info: sw, at: date)
        } else {
            quickStartView
        }
    }

    // MARK: 내장 타이머 실행 중

    private func builtInTimerView(at date: Date) -> some View {
        let rem = timer.remaining(at: date)
        let total = max(timer.totalDuration, 0.001)
        let progress = min(1, max(0, 1 - rem / total))
        let paused = timer.phase == .paused
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Image(systemName: "timer")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.timerOrange)
                        Text(timer.label.isEmpty ? "타이머" : timer.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.timerOrange)
                            .lineLimit(1)
                        if paused {
                            Text("일시정지됨")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    Text(formatTimerCountdown(rem))
                        .font(.system(size: 40, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                Spacer(minLength: 6)
                HStack(spacing: 8) {
                    TimerControlButton(title: paused ? "계속" : "일시정지",
                                       icon: paused ? "play.fill" : "pause.fill",
                                       style: .orange) {
                        if paused { timer.resumeTimer() } else { timer.pauseTimer() }
                    }
                    TimerControlButton(title: "취소", icon: "xmark", style: .gray) {
                        timer.stopTimer()
                    }
                }
            }
            TimerProgressCapsule(progress: progress, height: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 내장 스톱워치

    private func builtInStopwatchView(at date: Date) -> some View {
        let elapsed = timer.stopwatchElapsed(at: date)
        let running = timer.stopwatchRunning
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Image(systemName: "stopwatch")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.timerOrange)
                        Text("스톱워치")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.timerOrange)
                        if !running {
                            Text("일시정지됨")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    Text(formatStopwatchElapsed(elapsed))
                        .font(.system(size: 38, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                Spacer(minLength: 6)
                HStack(spacing: 8) {
                    TimerControlButton(title: running ? "일시정지" : "계속",
                                       icon: running ? "pause.fill" : "play.fill",
                                       style: .orange) {
                        timer.toggleStopwatch()
                    }
                    TimerControlButton(title: "리셋", icon: "arrow.counterclockwise", style: .gray) {
                        timer.resetStopwatch()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 시계 앱 타이머 (표시 전용)

    private func clockTimerView(info: ClockAppTimerInfo, at date: Date) -> some View {
        let rem = info.remaining(at: date)
        let progress = info.progress(at: date)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Image(systemName: "clock.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.timerOrange)
                        Text(info.displayTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.timerOrange)
                            .lineLimit(1)
                        Text(info.isPaused ? "시계 앱 · 일시정지됨" : "시계 앱")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Text(formatTimerCountdown(rem))
                        .font(.system(size: 40, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                Spacer(minLength: 6)
                TimerControlButton(title: "시계 앱 열기", icon: "arrow.up.forward.app", style: .orange) {
                    ClockAppMonitor.openClockApp()
                }
            }
            TimerProgressCapsule(progress: progress, height: 5)
            Text("시계 앱에서 돌고 있는 타이머예요 — 잠시 멈추거나 끄려면 시계 앱에서 눌러 주세요.")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.42))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 시계 앱 스톱워치 (표시 전용)

    private func clockStopwatchView(info: ClockAppStopwatchInfo, at date: Date) -> some View {
        let elapsed = info.elapsed(at: date)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Image(systemName: "stopwatch")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.timerOrange)
                        Text("스톱워치")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.timerOrange)
                        Text(info.isRunning ? "시계 앱" : "시계 앱 · 일시정지됨")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Text(formatStopwatchElapsed(elapsed))
                        .font(.system(size: 38, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                Spacer(minLength: 6)
                TimerControlButton(title: "시계 앱 열기", icon: "arrow.up.forward.app", style: .orange) {
                    ClockAppMonitor.openClockApp()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 빠른 시작 (아무것도 없을 때) — v2.5.4 눈금자 슬라이더

    private var quickStartView: some View {
        let minutes = min(60, max(1, quickStartMinutes))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                // 큰 모노스페이스 카운트다운 미리보기 (05:00)
                Text(formatTimerDuration(TimeInterval(minutes * 60)))
                    .font(.system(size: 36, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.16), value: minutes)
                Spacer(minLength: 6)
                // 은은한 스톱워치 버튼
                Button {
                    timer.startStopwatch()
                } label: {
                    Image(systemName: "stopwatch")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.68))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.white.opacity(0.09)))
                        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                }
                .buttonStyle(TimerPressButtonStyle())
                .help("스톱워치 시작")
                // 둥근 오렌지 시작 버튼
                Button {
                    timer.startTimer(seconds: TimeInterval(minutes * 60), label: "타이머")
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.86))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.timerOrange))
                        .shadow(color: Color.timerOrange.opacity(0.45), radius: 6, y: 1)
                }
                .buttonStyle(TimerPressButtonStyle())
                .help("\(minutes)분 타이머 시작")
            }
            TimerMinuteRuler(minutes: $quickStartMinutes, onDragActive: onDragActive)
                .frame(height: 36)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - v2.5.4 타이머 눈금자 슬라이더 (1…60분 · Apple Crown 또또또또또독 햅틱)

/// 좌우로 드래그해 분을 고르는 가로 눈금자.
/// - 5분마다 굵고 긴 오렌지-화이트 눈금, 1분마다 가는 보조 눈금, 가운데 오렌지 바늘.
/// - 정수 분이 바뀔 때마다 `StrongHapticEngine.shared.thump(.scrubTick)`(5의 배수는 더 또렷한 `.hover`)로
///   Apple Digital Crown을 돌릴 때의 "또또또또또독" 촉감을 만든다.
struct TimerMinuteRuler: View {
    @Binding var minutes: Int
    var range: ClosedRange<Int> = 1...60
    var spacing: CGFloat = 9
    /// v2.6.0 — 드래그 시작(true)/끝(false) 알림 — 드래그 중 마우스가 노치 밖으로 나가도 접히지 않는 가드.
    var onDragActive: (Bool) -> Void = { _ in }

    @State private var dragValue: CGFloat
    @State private var dragStartValue: CGFloat? = nil

    init(minutes: Binding<Int>, range: ClosedRange<Int> = 1...60, spacing: CGFloat = 9,
         onDragActive: @escaping (Bool) -> Void = { _ in }) {
        self._minutes = minutes
        self.range = range
        self.spacing = spacing
        self.onDragActive = onDragActive
        self._dragValue = State(initialValue: CGFloat(min(range.upperBound, max(range.lowerBound, minutes.wrappedValue))))
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let centerX = w / 2
            ZStack {
                // 눈금 — 가운데 바늘이 가리키는 위치가 지금 분(dragValue)이다.
                Canvas { context, size in
                    let cx = size.width / 2
                    let span = max(1, cx / spacing)
                    let lo = max(range.lowerBound, Int(floor(dragValue - span)) - 1)
                    let hi = min(range.upperBound, Int(ceil(dragValue + span)) + 1)
                    guard lo <= hi else { return }
                    for m in lo...hi {
                        let x = cx + (CGFloat(m) - dragValue) * spacing
                        let major = m % 5 == 0
                        let tickHeight: CGFloat = major ? 20 : 11
                        let tickWidth: CGFloat = major ? 2 : 1
                        let rect = CGRect(x: x - tickWidth / 2,
                                          y: size.height - tickHeight - 4,
                                          width: tickWidth,
                                          height: tickHeight)
                        context.fill(Path(rect), with: .color(major ? Color.timerOrange.opacity(0.95) : Color.white.opacity(0.36)))
                    }
                }
                .mask(
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.88),
                        .init(color: .clear, location: 1.0)
                    ], startPoint: .leading, endPoint: .trailing)
                )

                // 가운데 오렌지 바늘
                Capsule(style: .continuous)
                    .fill(Color.timerOrange)
                    .frame(width: 2.5, height: 28)
                    .shadow(color: Color.timerOrange.opacity(0.75), radius: 4)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .allowsHitTesting(false)

                // 왼쪽 끝 · 오른쪽 끝 분 표시 (1분 · 60분)
                HStack {
                    Text("\(range.lowerBound)분")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.34))
                    Spacer()
                    Text("\(range.upperBound)분")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.34))
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .offset(y: 1)
                .allowsHitTesting(false)
            }
            .frame(width: w, height: max(geo.size.height, 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if dragStartValue == nil {
                            dragStartValue = dragValue
                            // v2.6.0 — 드래그 시작: 마우스가 노치 밖으로 나가도 접힘 방지
                            onDragActive(true)
                        }
                        let start = dragStartValue ?? dragValue
                        // 왼쪽으로 끌면 눈금이 왼쪽으로 흐르며 분이 커진다 (실제 눈금자 스크롤).
                        let raw = start - g.translation.width / spacing
                        let clamped = min(CGFloat(range.upperBound), max(CGFloat(range.lowerBound), raw))
                        dragValue = clamped
                        let newMinute = Int(clamped.rounded())
                        guard newMinute != minutes else { return }
                        minutes = newMinute
                        // 1분마다 또독 — 5의 배수는 조금 더 또렷한 .hover로 "또또또또또독".
                        if newMinute % 5 == 0 {
                            StrongHapticEngine.shared.thump(kind: .hover)
                        } else {
                            StrongHapticEngine.shared.thump(kind: .scrubTick)
                        }
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                        let snapped = CGFloat(min(range.upperBound, max(range.lowerBound, Int(dragValue.rounded()))))
                        dragValue = snapped
                        if minutes != Int(snapped) { minutes = Int(snapped) }
                        // v2.6.0 — 드래그 끝: 이제 마우스가 바깥에 있으면 평소 접힘 지연대로 닫힌다.
                        onDragActive(false)
                    }
            )
        }
    }
}

// MARK: - 작은 UI 조각

struct TimerProgressCapsule: View {
    var progress: Double
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.16))
                Capsule(style: .continuous)
                    .fill(Color.timerOrange)
                    .frame(width: max(height, geo.size.width * CGFloat(min(1, max(0, progress)))))
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: height)
    }
}

struct TimerControlButton: View {
    enum Style {
        case orange
        case gray
    }

    let title: String
    let icon: String
    var style: Style = .orange
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(style == .orange ? Color.black.opacity(0.92) : Color.white.opacity(0.88))
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(
                Capsule(style: .continuous)
                    .fill(style == .orange ? Color.timerOrange : Color.white.opacity(0.14))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(style == .orange ? Color.clear : Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(TimerPressButtonStyle())
    }
}

struct TimerPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

/// 펼친 카드 왼쪽 날개의 음악 ↔ 타이머 탭 전환 (아이콘 2개).
struct ExpandedTabSwitcher: View {
    let selected: TimerExpandedTab
    let onSelect: (TimerExpandedTab) -> Void

    var body: some View {
        HStack(spacing: 3) {
            tabButton(.music, icon: "music.note", help: "음악")
            tabButton(.timer, icon: "timer", help: "타이머")
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(Color.white.opacity(0.08)))
    }

    private func tabButton(_ tab: TimerExpandedTab, icon: String, help: String) -> some View {
        let isSelected = selected == tab
        let fill: Color = {
            if !isSelected { return Color.clear }
            return tab == .timer ? Color.timerOrange : Color.white.opacity(0.9)
        }()
        return Button {
            onSelect(tab)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isSelected ? Color.black.opacity(0.9) : Color.white.opacity(0.7))
                .frame(width: 26, height: 20)
                .background(Capsule(style: .continuous).fill(fill))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
