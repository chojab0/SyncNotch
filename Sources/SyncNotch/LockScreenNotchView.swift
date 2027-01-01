import SwiftUI

/// 잠금 화면 노치 연출 v2.2 — **iPhone Duo Touch ID 애니메이션**.
/// (YouTube `SDeponkMKzE` — “Touch ID and Airplane Mode animations on iPhone Duo.” by ShoesTuber 를
///  실제 프레임으로 한 장씩 확인해 옮겼다.)
///
/// 영상에서 확인한 Touch ID 연출 (30fps · 0.00~2.20초 구간):
/// - Apple 공식 `touchid` SF Symbol(둥근 획 지문)이 검은 배경 가득 크게 놓인다.
/// - 기본색은 애주르 블루(측정 RGB ≈ 2,123,196 · #027BC4).
/// - 지문 중심(코어)에서 바깥 능선으로 **밝은 시안(측정 RGB ≈ 4,238,255 · #04EEFF) 소나 펄스 링**이
///   약 0.95초마다 퍼져 나가며 능선을 훑는다 (1.10초 코어 → 1.20초 안쪽 고리 → 1.50초 바깥 고리 → 1.87초 잦아듦 → 2.07초 다시 코어).
/// - 등장(0.10~0.45초): 초점이 맞아오듯 흐린 블러 → 선명, 살짝 커지며(≈0.86 → 1.0) 페이드 인.
/// - 퇴장(2.07~2.20초): 다시 블러 + 페이드 아웃으로 사라진다.
///
/// 노치 안에서는 같은 연출을 작은 크기로 옮기고, 준우가 확정한 규칙을 지킨다:
/// - 해제 완료(`.unlocking`) 색은 **순수 흰색(`.white`)** — 초록/민트 없음.
/// - 검은 알약 바깥 테두리·글로우 스트로크 없음 — 알약은 `NotchRootView`의 **지속 알약 하나**만 그린다.
///   (잠금 중에도 같은 알약·같은 NSWindow가 살아 있고, 여기서는 아이콘만 그 위에 얹는다.)
/// - 해제되면 흰 체크가 작아지며 사라지고 **같은 스프링**으로 컴팩트 노치(앨범 아트·스펙트럼)가
///   들어와 끊김 없이 이어진다 (`flashDismissed` + `NotchMotion.seamless`).
/// - Touch ID가 없는 기기(비밀번호 모드)에서는 한 칸에서 글리프가 순서대로 페이드되는
///   `PasswordMaskField`(@ → # → $ → %)를 그대로 유지한다.
struct LockScreenNotchView: View {
    let presentation: LockScreenManager.LockPresentation
    let metrics: NotchMetrics
    let palette: NotchPalette

    private var stage: LockScreenManager.LockPresentation.Stage { presentation.stage }

    /// `.flash`(해제 모핑)가 시작되고 잠시 뒤 — 흰 체크가 컴팩트 노치로 자리를 내준다.
    @State private var flashDismissed = false

    private var contentOpacity: Double {
        switch stage {
        case .flash: return flashDismissed ? 0 : 1
        case .postUnlockClosed: return 0
        case .locked, .unlocking: return 1
        }
    }

    private var contentScale: CGFloat {
        switch stage {
        case .locked: return 1.0
        case .unlocking: return 1.04
        case .flash: return flashDismissed ? 0.80 : 1.0
        case .postUnlockClosed: return 0.80
        }
    }

    var body: some View {
        let m = metrics
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                // 왼쪽 (v2.3): Apple 풍 백터 자물쇠 — 해제 시 고리가 위로 들어 올려지며 오른쪽으로 스프링 스윙.
                ZStack {
                    ApplePadlockView(stage: stage)
                        .frame(width: 22, height: 22)
                }
                .frame(width: m.wingWidth, height: m.notchHeight)

                Spacer(minLength: 0)

                // 오른쪽: iPhone Duo Touch ID 지문 / 비밀번호 글리프 → 해제 순간 흰 체크
                ZStack {
                    if stage == .flash {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Color.white)
                            .symbolEffect(.bounce, value: stage)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else if presentation.biometric {
                        TouchIDDuoView(active: stage == .locked, completing: stage == .unlocking)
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
            .opacity(contentOpacity)
            .scaleEffect(contentScale, anchor: .top)
            .animation(.spring(response: 0.30, dampingFraction: 0.86), value: stage)
        }
        .frame(width: m.compactWidth, height: m.notchHeight, alignment: .top)
        .onAppear { flashDismissed = false }
        .onChange(of: stage) { _, newStage in
            if newStage == .flash {
                flashDismissed = false
                // 흰 체크를 잠깐(0.16초) 보여 준 뒤, 컴팩트 노치 내용이 들어오는 것과 같은 스프링으로
                // 작아지며 자리를 내준다 — 화면이 뚝 끊기지 않는다.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    withAnimation(NotchMotion.seamless) { flashDismissed = true }
                }
            } else {
                flashDismissed = false
            }
        }
    }
}

// MARK: - Apple 풍 백터 자물쇠 (v2.3 — 고리가 위로 들리고 오른쪽으로 스윙)

/// iOS 잠금 화면 자물쇠 해제 리듬을 따른 백터 자물쇠:
/// 1) 잠김: 순백의 둥근 몸통 + U자 고리가 몸통 안에 꼭 끼어 있다.
/// 2) `.unlocking`: 고리가 **위로 들리며**(스프링 오버슈트) 몸통이 살짝 아래로 퀵-딥-리바운드,
///    1박자(0.14초) 뒤 고리가 **오른쪽 다리를 축으로 오른쪽으로 스윙**하며 열린다.
/// 3) `.flash`: 열린 모습 그대로 흰 체크로 자리를 내준다. 색은 항상 순수 흰색(초록 없음).
/// 고리는 `PadlockShackleShape`(정확한 반원 + 두 다리)로 그려 크로스페이드 없이 100% 연속으로 움직인다.
struct ApplePadlockView: View {
    let stage: LockScreenManager.LockPresentation.Stage

    @State private var lift: CGFloat = 0      // 0...1 고리가 위로 들린 정도
    @State private var swing: CGFloat = 0     // 0...1 오른쪽 다리를 축으로 열린 각도
    @State private var dip: CGFloat = 0       // 0...1 몸통이 살짝 내려앉는 딥
    /// 빠른 잠금/해제 반복 시 지연된 스윙이 새 잠금 상태에 적용되지 않도록 하는 토큰
    @State private var unlockToken: Int = 0

    private static let liftDistance: CGFloat = 3.0
    private static let maxSwingDegrees: Double = 68
    /// 오른쪽 다리가 몸통에 닿는 지점을 회전 축으로 삼는다 (22×22 좌표).
    private static let pivot = UnitPoint(x: 14.9 / 22.0, y: 10.6 / 22.0)

    var body: some View {
        ZStack {
            // 고리를 먼저 그려 몸통 뒤로 다리가 감기게 한다.
            PadlockShackleShape()
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.05, lineCap: .round, lineJoin: .round))
                .frame(width: 22, height: 22)
                .offset(y: -Self.liftDistance * lift)
                .rotationEffect(.degrees(Self.maxSwingDegrees * Double(swing)), anchor: Self.pivot)

            // 몸통: 몸통이 쓸려 내려가는 딥은 offset으로 준다.
            ZStack {
                RoundedRectangle(cornerRadius: 2.9, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 14.2, height: 9.4)
                    .position(x: 11, y: 14.8)
                // 열쇠구멍 — 검은 알약 배경이 그대로 비치는 컷아웃 느낌
                Circle()
                    .fill(Color.black)
                    .frame(width: 2.0, height: 2.0)
                    .position(x: 11, y: 13.6)
                Capsule(style: .continuous)
                    .fill(Color.black)
                    .frame(width: 1.2, height: 2.2)
                    .position(x: 11, y: 15.3)
            }
            .frame(width: 22, height: 22)
            .offset(y: 1.2 * dip)
        }
        .frame(width: 22, height: 22)
        .onAppear { reset(animated: false) }
        .onChange(of: stage) { _, newStage in
            switch newStage {
            case .unlocking:
                unlockToken += 1
                let token = unlockToken
                // 1박자: 고리가 스프링 오버슈트로 쑥 들리고 몸통이 살짝 내려앉는다.
                withAnimation(.spring(response: 0.34, dampingFraction: 0.48)) {
                    lift = 1
                    dip = 1
                }
                // 2박자: 오른쪽 다리를 축으로 고리가 오른쪽으로 열린다 (한 번에 열리지 않고 살짝 늦게).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                    guard token == unlockToken else { return }
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.46)) {
                        swing = 1
                    }
                }
                // 3박자: 몸통이 스프링으로 제자리로 리바운드.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                    guard token == unlockToken else { return }
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.52)) {
                        dip = 0
                    }
                }
            case .locked:
                unlockToken += 1
                reset(animated: false)
            case .flash, .postUnlockClosed:
                // 열린 고리 모습을 유지한 채 흰 체크로 자리를 내준다.
                break
            }
        }
    }

    private func reset(animated: Bool) {
        if animated {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) { lift = 0; swing = 0; dip = 0 }
        } else {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { lift = 0; swing = 0; dip = 0 }
        }
    }
}

/// 자물쇠 고리: 왼쪽 다리 → 정확한 반원(두 개의 3차 베지어) → 오른쪽 다리. (22×22 기준)
struct PadlockShackleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let s = side / 22.0
        let ox = rect.minX + (rect.width - side) / 2
        let oy = rect.minY + (rect.height - side) / 2
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }

        let centerX: CGFloat = 11.0
        let radius: CGFloat = 3.9
        let leftX = centerX - radius
        let rightX = centerX + radius
        let arcY: CGFloat = 7.1
        let legBottomY: CGFloat = 10.6
        // 90도 원호의 베지어 제어점 비율
        let k: CGFloat = 0.5522847498

        var p = Path()
        p.move(to: P(leftX, legBottomY))
        p.addLine(to: P(leftX, arcY))
        // 왼쪽 위에서 꼭대기로
        p.addCurve(to: P(centerX, arcY - radius),
                   control1: P(leftX, arcY - k * radius),
                   control2: P(centerX - k * radius, arcY - radius))
        // 꼭대기에서 오른쪽 위로
        p.addCurve(to: P(rightX, arcY),
                   control1: P(centerX + k * radius, arcY - radius),
                   control2: P(rightX, arcY - k * radius))
        p.addLine(to: P(rightX, legBottomY))
        return p
    }
}

/// iPhone Duo Touch ID 연출 재현 뷰.
/// - Apple 공식 `touchid` SF Symbol(둥근 획 지문)을 기본 애주르 블루로 그리고,
///   같은 심볼을 시안색으로 겹쳐 **중심에서 바깥 능선으로 퍼지는 소나 펄스 마스크**로 훑는다.
/// - 등장: 블러(초점 흐림) → 선명, 0.86 → 1.0 스케일, 페이드 인 (약 0.42초)
/// - 해제(`completing`): 지문 전체가 순수 흰색(`.white`)으로 차오르며 살짝 부풀어 오른다.
struct TouchIDDuoView: View {
    let active: Bool
    let completing: Bool

    @State private var startDate: Date = Date()

    /// 영상에서 잰 색 — 기본 블루 RGB(2,123,196) / 하이라이트 시안 RGB(4,238,255).
    private static let baseBlue = Color(red: 0.047, green: 0.482, blue: 0.784)
    private static let glowCyan = Color(red: 0.165, green: 0.925, blue: 1.000)
    private static let glyphSize: CGFloat = 17
    /// 시안 펄스가 지문 중심에서 바깥 능선까지 퍼지는 주기(초) — 영상 펄스 주기 ≈ 0.95초.
    private static let pulsePeriod: Double = 0.95
    /// 펄스 마스크의 반지름(pt) — 17pt 지문의 모서리 능선까지 닿는다.
    private static let pulseRadius: CGFloat = 12.5

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active && !completing)) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(startDate))
            glyph(elapsed: elapsed)
        }
        .frame(width: 30, height: 30)
        .onAppear { startDate = Date() }
    }

    private func glyph(elapsed: Double) -> some View {
        let intro = Self.easedOut(min(1.0, elapsed / 0.42))
        let blur = CGFloat((1.0 - intro) * 5.0)
        let scale = CGFloat(0.86 + 0.14 * intro)
        let opacity = intro

        return ZStack {
            Image(systemName: "touchid")
                .font(.system(size: Self.glyphSize, weight: .medium))
                .foregroundStyle(Self.baseBlue)

            Image(systemName: "touchid")
                .font(.system(size: Self.glyphSize, weight: .medium))
                .foregroundStyle(Self.glowCyan)
                .mask { pulseMask(elapsed: elapsed) }

            Image(systemName: "touchid")
                .font(.system(size: Self.glyphSize, weight: .medium))
                .foregroundStyle(Color.white)
                .opacity(completing ? 1 : 0)
        }
        .frame(width: 26, height: 26)
        .scaleEffect(completing ? 1.06 : scale, anchor: .center)
        .blur(radius: completing ? 0 : blur)
        .opacity(completing ? 1 : opacity)
        .animation(.spring(response: 0.26, dampingFraction: 0.76), value: completing)
    }

    /// 지문 중심에서 바깥으로 퍼져 나가는 시안 하이라이트 밴드.
    /// phase 0(중심) → 1(바깥 능선 너머)로 갈수록 밝은 띠가 바깥으로 이동하고, 끝에서 부드럽게 사그라든다.
    private func pulseMask(elapsed: Double) -> some View {
        let phase = elapsed.truncatingRemainder(dividingBy: Self.pulsePeriod) / Self.pulsePeriod
        let fade = phase < 0.80 ? 1.0 : max(0.0, 1.0 - (phase - 0.80) / 0.20)
        let half = 0.30
        let c = min(0.99, max(0.01, phase))
        let raw: [(Double, Double)] = [
            (0.0, 0.0),
            (c - half, 0.0),
            (c - half * 0.5, 0.62 * fade),
            (c, 1.0 * fade),
            (c + half * 0.5, 0.62 * fade),
            (c + half, 0.0),
            (1.0, 0.0)
        ]
        var stops: [Gradient.Stop] = []
        var lastLocation = 0.0
        for item in raw {
            let loc = min(1.0, max(lastLocation, item.0))
            lastLocation = loc
            let alpha = min(1.0, max(0.0, item.1))
            stops.append(Gradient.Stop(color: Color.white.opacity(alpha), location: CGFloat(loc)))
        }
        return RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: Self.pulseRadius)
    }

    private static func easedOut(_ x: Double) -> Double {
        let c = min(1.0, max(0.0, x))
        return 1.0 - pow(1.0 - c, 3.0)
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
