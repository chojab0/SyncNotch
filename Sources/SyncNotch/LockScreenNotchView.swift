import SwiftUI

/// 잠금 화면에서 노치에 뜨는 연출 — 모든 색은 순수 흰색(.white)만 사용한다 (초록/민트 없음).
/// 왼쪽: lock.fill → (해제) lock.open.fill
/// 오른쪽: Touch ID 지문 스캔(Gemini/Apple Face ID 등록 스타일의 분절 아크 다이얼이 touchid 심볼 주위를 돌며 물결처럼 빛난다)
///          또는 Touch ID가 없으면 비밀번호 글리프가 한 칸씩 순서대로 나타난다.
/// 해제 순간: 다이나믹 아일랜드식 스케일 바운스 + 흰 체크 플래시 (바깥 테두리·글로우 링 없음).
struct LockScreenNotchView: View {
    let presentation: LockScreenManager.LockPresentation
    let metrics: NotchMetrics
    let palette: NotchPalette

    private var stage: LockScreenManager.LockPresentation.Stage { presentation.stage }

    /// 해제 순간의 스케일 바운스. `.flash`에서는 곧바로 1.0으로 크리티컬 정착시켜
    /// 마지막 프레임이 뷰 제거(창 모드 전환)와 동시에 떨리지 않고 정확히 100%에서 끝나게 한다.
    private var contentScale: CGFloat {
        switch stage {
        case .locked: return 1.0
        case .unlocking: return 1.05
        case .flash: return 1.0
        }
    }

    var body: some View {
        let m = metrics
        let shape = CompactNotchShape(bottomRadius: m.hasNotch ? 12 : m.notchHeight / 2, roundTop: !m.hasNotch)
        ZStack(alignment: .top) {
            // 순수 #000000 검은 알약 — 바깥 테두리·스트로크·글로우 없음.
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
                .frame(width: m.wingWidth, height: m.notchHeight)
                .animation(.spring(response: 0.32, dampingFraction: 0.80), value: stage)
            }
            .frame(width: m.compactWidth, height: m.notchHeight)
        }
        .frame(width: m.compactWidth, height: m.notchHeight, alignment: .top)
        .scaleEffect(contentScale, anchor: .top)
        .animation(stage == .unlocking
                   ? .spring(response: 0.36, dampingFraction: 0.56)
                   : .spring(response: 0.30, dampingFraction: 1.0),
                   value: stage)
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
/// 오른쪽 날개 한가운데에서 **한 글자씩** (`@` → `#` → `$` → `%` → …) 부드럽게 떴다가 사라지기를 반복한다.
/// 네 글자를 나란히 나열하지 않고, 한 자리(dial)에서 페이드 인 → 머룸 → 페이드 아웃으로 교체된다.
struct PasswordMaskField: View {
    let active: Bool
    private let glyphs = ["@", "#", "$", "%", "^", "&", "!", "*"]
    /// 글자 하나가 머무는 주기(초) — 페이드 인/아웃 포함.
    private let glyphPeriod: Double = 0.46

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let cycle = max(0, Int(t / glyphPeriod))
            let phase = active ? (t - Double(cycle) * glyphPeriod) / glyphPeriod : 1.0
            // 앞 30% 페이드 인 → 중간 유지 → 뒤 30% 페이드 아웃 (경계에서 정확히 0 → 깔끔하게 교체)
            let fadeIn = min(1.0, phase / 0.30)
            let fadeOut = min(1.0, max(0.0, 1.0 - phase) / 0.30)
            let opacity = active ? min(fadeIn, fadeOut) : 0.0

            Text(glyph(for: cycle))
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(opacity))
                .scaleEffect(0.86 + 0.14 * CGFloat(opacity))
                .frame(width: 18, height: 18)
        }
    }

    /// 8글자를 서로 다른 순서로 한 바퀴 돌며, 연속으로 같은 글자가 나오지 않는 결정적 셔플 순서.
    private func glyph(for cycle: Int) -> String {
        glyphs[((cycle * 5 + 3) % glyphs.count + glyphs.count) % glyphs.count]
    }
}
