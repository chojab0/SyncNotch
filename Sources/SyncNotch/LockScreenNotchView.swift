import SwiftUI

/// 잠금 화면에서 노치에 뜨는 연출 — 모든 색은 순수 흰색(.white)만 사용한다 (초록/민트 없음).
/// 왼쪽: lock.fill → (해제) lock.open.fill
/// 오른쪽: Touch ID 지문 스캔(Gemini/Apple Face ID 등록 스타일의 분절 아크 다이얼이 touchid 심볼 주위를 돌며 물결처럼 빛난다)
///          또는 Touch ID가 없으면 비밀번호 글리프가 한 칸씩 순서대로 나타난다.
/// 해제 순간: 흰 글로우 링 + 다이나믹 아일랜드식 스케일 바운스 + 흰 체크 플래시.
struct LockScreenNotchView: View {
    let presentation: LockScreenManager.LockPresentation
    let metrics: NotchMetrics
    let palette: NotchPalette

    private var stage: LockScreenManager.LockPresentation.Stage { presentation.stage }
    /// 순수 흰색만 사용 — 해제 순간에도 초록/민트로 변하지 않는다.
    private var tint: Color { .white }

    var body: some View {
        let m = metrics
        let shape = CompactNotchShape(bottomRadius: m.hasNotch ? 12 : m.notchHeight / 2, roundTop: !m.hasNotch)
        ZStack(alignment: .top) {
            // 해제 순간 퍼지는 흰 글로우 링
            shape
                .stroke(tint, lineWidth: 2)
                .frame(width: m.compactWidth, height: m.notchHeight)
                .scaleEffect(1.0 + ringProgress * 0.10)
                .opacity(ringOpacity)

            shape
                .fill(Color.black)
                .frame(width: m.compactWidth, height: m.notchHeight)

            HStack(spacing: 0) {
                // 왼쪽: 잠금 아이콘 (white)
                ZStack {
                    Image(systemName: stage == .locked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(stage == .locked ? 0.94 : 1.0))
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: stage)
                }
                .frame(width: m.wingWidth, height: m.notchHeight)

                Spacer(minLength: 0)

                // 오른쪽: Touch ID 스캔 다이얼 또는 비밀번호 글리프 → 해제 순간 흰 체크
                ZStack {
                    if stage == .flash {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Color.white)
                            .symbolEffect(.bounce, value: stage)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else if presentation.biometric {
                        TouchIDScanView(active: stage == .locked, completed: stage == .unlocking)
                            .transition(.opacity)
                    } else {
                        PasswordMaskField(active: stage == .locked)
                            .transition(.opacity)
                    }
                }
                .frame(width: m.wingWidth + 4, height: m.notchHeight)
                .animation(.spring(response: 0.32, dampingFraction: 0.62), value: stage)
            }
            .frame(width: m.compactWidth, height: m.notchHeight)
        }
        .frame(width: m.compactWidth, height: m.notchHeight, alignment: .top)
        .scaleEffect(stage == .unlocking ? 1.05 : (stage == .flash ? 1.03 : 1.0), anchor: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.55), value: stage)
        .onAppear {
            if stage == .unlocking { startRing() }
        }
        .onChange(of: stage) { _, newValue in
            if newValue == .unlocking {
                startRing()
            } else if newValue == .locked {
                ringProgress = 1.0
                ringOpacity = 0.0
            }
        }
    }

    @State private var ringProgress: CGFloat = 1.0
    @State private var ringOpacity: Double = 0.0

    private func startRing() {
        ringProgress = 0.0
        ringOpacity = 0.95
        withAnimation(.easeOut(duration: 0.70)) {
            ringProgress = 1.0
            ringOpacity = 0.0
        }
    }
}

/// Apple의 Face ID 등록 애니메이션을 Touch ID 버전으로 옮긴 스캔 다이얼.
/// 가운데는 Apple 공식 `touchid` SF Symbol(흰색), 바깥은 둥근 끝의 분절 아크 4개(바깥 다이얼)와
/// 짧은 분절 아크 4개(안쪽 다이얼)가 천천히 회전하며 차례로 물결처럼 밝아진다.
/// 해제(.unlocking) 순간에는 모든 분절이 하나의 밝은 흰 링으로 완성된다.
struct TouchIDScanView: View {
    let active: Bool
    let completed: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active && !completed)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                if completed {
                    Circle()
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                        .frame(width: 28, height: 28)
                } else {
                    ZStack {
                        // 바깥 다이얼: 둥근 끝 분절 아크 4개
                        ForEach(0..<4, id: \.self) { i in
                            let wave = 0.5 + 0.5 * sin((t * 1.1 - Double(i) * 0.25) * 2 * .pi)
                            Circle()
                                .trim(from: CGFloat(i) / 4.0 + 0.045, to: CGFloat(i + 1) / 4.0 - 0.045)
                                .stroke(Color.white.opacity(active ? (0.30 + 0.62 * wave) : 0.32),
                                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                .frame(width: 28, height: 28)
                        }
                        // 안쪽 다이얼: 짧은 분절 아크 4개 (반대 위상으로 물결)
                        ForEach(0..<4, id: \.self) { i in
                            let wave = 0.5 + 0.5 * sin((t * 1.1 - Double(i) * 0.25 + 0.5) * 2 * .pi)
                            Circle()
                                .trim(from: CGFloat(i) / 4.0 + 0.24, to: CGFloat(i + 1) / 4.0 - 0.24)
                                .stroke(Color.white.opacity(active ? (0.20 + 0.42 * wave) : 0.24),
                                        style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                                .frame(width: 21, height: 21)
                        }
                    }
                    // 천천히 한 바퀴씩 도는 정밀 다이얼 느낌
                    .rotationEffect(.degrees((t.truncatingRemainder(dividingBy: 8.0)) * 45.0))
                }

                Image(systemName: "touchid")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: 30, height: 30)
    }
}

/// Touch ID가 없는(비밀번호 모드) 기기를 위한 연출:
/// `@ # $ % ^ & ! *` 글리프가 4칸에 **한 글자씩 순서대로** 부드럽게 나타난다 (비밀번호를 타이핑하는 느낌).
/// 네 칸이 다 채워지면 잠시 머문 뒤 지워지고, 새 글자로 다시 한 칸씩 채워진다.
struct PasswordMaskField: View {
    let active: Bool
    private let glyphs = ["@", "#", "$", "%", "^", "&", "!", "*"]
    private let slotInterval: Double = 0.30
    private let holdDuration: Double = 1.05

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let cycleLength = slotInterval * 4 + holdDuration
            let cycle = Int(t / cycleLength)
            let phase = t - Double(cycle) * cycleLength
            let revealed = active ? min(4, Int(phase / slotInterval) + 1) : 0
            let latest = revealed - 1

            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { slot in
                    let shown = slot < revealed
                    Text(shown ? glyph(cycle: cycle, slot: slot) : " ")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(shown ? (slot == latest ? 1.0 : 0.55) : 0.0))
                        .frame(width: 8)
                        .opacity(shown ? 1 : 0)
                        .animation(.easeOut(duration: 0.16), value: revealed)
                }
            }
        }
    }

    /// 같은 사이클·칸에서는 항상 같은 글자가 나오도록 고정된 해시로 고른다.
    private func glyph(cycle: Int, slot: Int) -> String {
        let seed = abs((cycle &* 7919) &+ (slot &* 104729) &+ 13)
        return glyphs[seed % glyphs.count]
    }
}
