import SwiftUI
import Foundation

// MARK: - v2.4.3 오답 흔들림 + 애플 레드 플래시 곡선

/// 잠금 화면 인증 실패(지문 불일치·비밀번호 오답) 때 노치 알약과 지문/비밀번호 연출에 쓰는
/// 수학 곡선을 한 곳에 모아 둔다.
///
/// - 흔들림: `dx(t) = 13.0 * exp(-3.8 * t) * sin(2 * π * 4.2 * t)` for `t ∈ [0, 0.90]`초 (v2.4.4).
///   처음에는 활발하게 좌우로 움직이다가 지수가 완만하게 감쇠하며 0.90초에 정확히 0으로 멈춘다
///   (준우가 그린 손그림 감쇠 사인 곡선 그대로 — v2.4.3의 0.58초 꼬리를 더 길고 여유 있게).
/// - 레드 플래시: 흔들리는 0.82초 동안 애플 레드(`#FF453A`)로 꽉차게 유지하다가,
///   그 뒤 0.40초 동안 부드럽게(smoothstep) 원래 기본색(애주르 블루 / 흰색)으로 돌아온다(전체 1.22초).
/// - 알약 굵어짐(swell, v2.4.4): 오답 흔들림과 해제 성공(`.unlocking` · `.flash`) 동안
///   알약이 가로 1.055× · 세로 1.14×(anchor .top — 상단 베젤에 붙은 채 아래로만) 살짝 굵어졌다가
///   연출이 끝나면서 부드럽게 1.0으로 돌아온다.
enum LockScreenAuthFeedback {
    typealias RGB = (r: Double, g: Double, b: Double)

    /// Apple 시스템 레드 — #FF453A.
    static let appleRedRGB: RGB = (r: 1.0, g: 69.0 / 255.0, b: 58.0 / 255.0)
    static let whiteRGB: RGB = (r: 1.0, g: 1.0, b: 1.0)
    static let appleRed = Color(red: 1.0, green: 69.0 / 255.0, blue: 58.0 / 255.0)

    static let shakeDuration: Double = 0.90
    static let shakeAmplitude: Double = 13.0
    static let shakeDecay: Double = 3.8
    static let shakeFrequency: Double = 4.2
    static let redHoldDuration: Double = 0.82
    static let redFadeDuration: Double = 0.40
    /// 전체 연출(흔들림 + 레드 잦아듦) 길이 = 0.82 + 0.40 = 1.22초.
    static let totalDuration: Double = 1.22

    /// v2.4.4 — 오답·해제 순간 알약이 살짝 굵어지는(swell) 배율.
    static let swellScaleX: CGFloat = 1.055
    static let swellScaleY: CGFloat = 1.14
    /// 해제 성공 연출(`.unlocking` 0.42초 + `.flash` 0.34초) 길이.
    static let unlockSwellDuration: Double = 0.76

    /// t초 시점의 가로 흔들림 변위(pt). t가 범위를 벗어나면 0.
    static func shakeOffset(at date: Date, failureDate: Date?) -> CGFloat {
        guard let start = failureDate else { return 0 }
        let t = date.timeIntervalSince(start)
        guard t >= 0, t <= shakeDuration else { return 0 }
        return CGFloat(shakeAmplitude * exp(-shakeDecay * t) * sin(2.0 * .pi * shakeFrequency * t))
    }

    /// 0…1 — 흔들림 구간 안인지(레드 강도 계산과 같은 시간축).
    static func redAmount(at date: Date, failureDate: Date?) -> Double {
        guard let start = failureDate else { return 0 }
        let t = date.timeIntervalSince(start)
        guard t >= 0 else { return 0 }
        if t <= redHoldDuration { return 1.0 }
        if t >= totalDuration { return 0 }
        let p = (t - redHoldDuration) / redFadeDuration
        let smooth = p * p * (3.0 - 2.0 * p)
        return 1.0 - smooth
    }

    /// v2.4.4 — 오답 순간 알약 굵어짐(0…1): 0.16초 동안 빠르게 부풀었다가
    /// 흔들림·레드가 잦아드는 동안(totalDuration 안) 부드럽게 0으로 돌아온다.
    static func failureSwellAmount(at date: Date, failureDate: Date?) -> Double {
        guard let start = failureDate else { return 0 }
        let t = date.timeIntervalSince(start)
        guard t >= 0, t < totalDuration else { return 0 }
        let attack = smoothstep(0.0, 0.16, t)
        let release = 1.0 - smoothstep(totalDuration * 0.58, totalDuration, t)
        return attack * release
    }

    /// v2.4.4 — 해제 성공 순간 알약 굵어짐(0…1): `.unlocking` · `.flash` 0.76초 동안
    /// 부드럽게 부풀었다가 끝날 때 정확히 0(배율 1.0)으로 돌아온다.
    static func unlockSwellAmount(at date: Date, startDate: Date?) -> Double {
        guard let start = startDate else { return 0 }
        let t = date.timeIntervalSince(start)
        guard t >= 0, t < unlockSwellDuration else { return 0 }
        let attack = smoothstep(0.0, 0.16, t)
        let release = 1.0 - smoothstep(unlockSwellDuration * 0.58, unlockSwellDuration, t)
        return attack * release
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 > edge0 else { return x >= edge1 ? 1.0 : 0.0 }
        let t = min(1.0, max(0.0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> Color {
        let k = min(1.0, max(0.0, t))
        return Color(red: a.r + (b.r - a.r) * k,
                     green: a.g + (b.g - a.g) * k,
                     blue: a.b + (b.b - a.b) * k)
    }
}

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
/// - 해제되면 흰 체크가 `.flash`(0.34초) 동안 또렷하게 머문 뒤, 알약이 맨 하드웨어 노치까지 닫히고
///   다시 컴팩트 노치(앨범 아트·스펙트럼)가 스프링으로 열리며 끊김 없이 이어진다.
/// - 왼쪽 자물쇠(v2.3.1)는 직접 그린 백터 대신 **Apple SF Symbol**(`lock.fill` → `lock.open.fill`)을
///   순수 흰색으로 그대로 쓴다.
/// - Touch ID가 없는 기기(비밀번호 모드)에서는 한 칸에서 글리프가 순서대로 페이드되는
///   `PasswordMaskField`(@ → # → $ → %)를 그대로 유지한다.
struct LockScreenNotchView: View {
    let presentation: LockScreenManager.LockPresentation
    let metrics: NotchMetrics
    let palette: NotchPalette
    /// v2.4.3 — 오답 흔들림 시각(`authFailureDate`)과 키 입력 감지 상태(`typedWhileLocked`)를 읽는다.
    @ObservedObject var locks: LockScreenManager
    /// v2.4.3 — '키 입력 시 비밀번호 애니메이션으로 전환' 설정값.
    var autoSwitchToPasswordOnType: Bool = true
    /// v2.6.0 — 실험실 Face ID (Beta) — 오른쪽 날개를 Apple Face ID 연출로 그린다.
    @ObservedObject var faceID: FaceIDManager
    /// v2.6.0 — 실험실 Face ID 켜짐 설정(기본 꺼짐).
    var faceIDEnabled: Bool = false
    /// v2.5.3 — 검은 알약과 **똑같은 실루엣**으로 자르기 위한 상단 역라운드(이음새) 반지름.
    /// `NotchRootView`가 알약과 같은 `NotchEar.radius(...)` 값을 넘긴다(노치 없는 디스플레이·직각 옵션이면 0).
    var topEarRadius: CGFloat = 0

    /// v2.6.0 — 처음 잠금 화면(.locked)이 열릴 때 왼쪽 자물쇠·오른쪽 지문/Face ID 날개가
    /// 알약의 열림 스프링(`NotchMotion.expand`)과 **같은 박자로** 하드웨어 노치 안쪽에서 바깥으로 미끄러져 나온다.
    @State private var wingsRevealed = false
    @State private var wingEntranceToken = 0

    private var stage: LockScreenManager.LockPresentation.Stage { presentation.stage }
    /// v2.5.3 — 해제 직후 알약이 맨 하드웨어 노치까지 닫히는 단계.
    private var collapsed: Bool { stage == .postUnlockClosed }

    private var contentOpacity: Double { collapsed ? 0 : 1 }

    /// v2.5.3 — `.postUnlockClosed` 동안 아이콘은 알약과 **같은 스프링**으로 안쪽으로 오므라들며 사라진다.
    private var contentScale: CGFloat {
        switch stage {
        case .locked: return 1.0
        case .unlocking: return 1.04
        case .flash: return 1.0
        case .postUnlockClosed: return 0.72
        }
    }

    /// v2.5.3 — 접힐 때 각 아이콘이 가운데(하드웨어 노치 안)로 들어가는 가로 이동량(pt).
    private var retractDX: CGFloat { metrics.wingWidth * 0.9 }

    /// v2.6.0 — 잠금 화면이 처음 열릴 때 날개가 안쪽에서 시작하는 가로 이동량(pt) · 배율 · 투명도.
    private var entranceDX: CGFloat { 18 }
    private var entranceScale: CGFloat { 0.62 }

    /// 왼쪽 날개의 가로 이동 — 닫힘(안쪽으로 0.9 wingWidth) 또는 열림 입장(안쪽으로 18pt) → 제자리(0).
    private var leftWingDX: CGFloat {
        if collapsed { return retractDX }
        return wingsRevealed ? 0 : entranceDX
    }

    /// 오른쪽 날개의 가로 이동 — 왼쪽의 반대 방향.
    private var rightWingDX: CGFloat {
        if collapsed { return -retractDX }
        return wingsRevealed ? 0 : -entranceDX
    }

    private var wingScale: CGFloat {
        wingsRevealed ? 1.0 : entranceScale
    }

    private var wingOpacity: Double {
        wingsRevealed ? 1.0 : 0.0
    }

    /// v2.6.0 — 잠금 입장 안무: 알약이 하드웨어 노치에서 열리는 `NotchMotion.expand` 스프링과 같은 박자.
    private func startWingEntranceIfNeeded() {
        guard stage == .locked else {
            wingsRevealed = true
            return
        }
        wingEntranceToken += 1
        let token = wingEntranceToken
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { wingsRevealed = false }
        // 한 틱 뒤(접힌 날개 상태가 먼저 그려진 뒤) 알약 열림 스프링과 함께 바깥으로 미끄러진다.
        DispatchQueue.main.async {
            guard token == wingEntranceToken else { return }
            withAnimation(NotchMotion.expand) { wingsRevealed = true }
        }
    }

    /// v2.5.3 — 접힘(`.postUnlockClosed`)은 알약이 닫히는 `NotchMotion.collapse`와 같은 커브를 쓴다.
    private var stageAnimation: Animation {
        collapsed ? NotchMotion.collapse : .spring(response: 0.30, dampingFraction: 0.86)
    }

    var body: some View {
        let m = metrics
        // v2.5.3 — 알약(`NotchRootView.normalLayer`)과 **완전히 같은** 실루엣:
        // 잠금 중에는 컴팩트 알약, `.postUnlockClosed`에는 맨 하드웨어 노치(notchWidth · 아래 모서리 12pt).
        let pillWidth: CGFloat = collapsed ? m.notchWidth : m.compactWidth
        let pillRadius: CGFloat = collapsed
            ? (m.hasNotch ? 12 : m.notchHeight / 2)
            : (m.hasNotch ? NotchGeometry.auxInlineCornerRadius : m.notchHeight / 2)
        let ear: CGFloat = m.hasNotch ? max(0, topEarRadius) : 0
        let silhouetteWidth: CGFloat = pillWidth + ear * 2
        let silhouette = CompactNotchShape(bottomRadius: pillRadius, roundTop: !m.hasNotch, topEarRadius: ear)

        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                // 왼쪽 (v2.3.1): 진짜 Apple SF Symbol 자물쇠 — 잠김 `lock.fill` → 해제 `lock.open.fill`.
                // v2.5.3: 닫힐 때 알약과 같이 안쪽으로 밀려 들어가며 사라진다.
                // v2.6.0: 처음 열릴 때 하드웨어 노치 안쪽(18pt)에서 scale 0.62 · opacity 0으로 시작해
                //         알약 열림 스프링(NotchMotion.expand)과 함께 바깥 날개 자리로 미끄러져 나온다.
                ZStack {
                    ApplePadlockView(stage: stage)
                        .frame(width: 22, height: 22)
                }
                .frame(width: m.wingWidth, height: m.notchHeight)
                .offset(x: leftWingDX)
                .scaleEffect(wingScale)
                .opacity(wingOpacity)
                .animation(NotchMotion.expand, value: wingsRevealed)

                Spacer(minLength: 0)

                // 오른쪽 날개 (v2.6.3) — 아래 우선순위로 그린다:
                // ① 잠금 중 지문 불일치 → Touch ID 레드 흔들림  ② 잠금 중 비밀번호 입력/지문 없음 → 비밀번호 마스크
                // ③ 해제 중 → 실제 unlockMethod(.faceID/.touchID/.password)가 이끄는 연출만
                // ④ 잠금 중 기본 → Face ID+Touch ID 둘 다면 듀얼 · Face ID만 · Touch ID만
                LockRightWingView(
                    presentation: presentation,
                    locks: locks,
                    faceID: faceID,
                    faceIDEnabled: faceIDEnabled,
                    autoSwitchToPasswordOnType: autoSwitchToPasswordOnType
                )
                .frame(width: m.wingWidth, height: m.notchHeight)
                .animation(.spring(response: 0.32, dampingFraction: 0.80), value: stage)
                .offset(x: rightWingDX)
                .scaleEffect(wingScale)
                .opacity(wingOpacity)
                .animation(NotchMotion.expand, value: wingsRevealed)
            }
            .frame(width: m.compactWidth, height: m.notchHeight)
            .scaleEffect(contentScale, anchor: .top)
            .opacity(contentOpacity)
            .animation(stageAnimation, value: stage)
        }
        // v2.5.3 — 잠금 아이콘 전체(자물쇠·체크·지문 소나·비밀번호 글리프)를 검은 알약과 똑같은 실루엣 안으로만 그린다.
        // 실루엣 폭·아래 모서리 반지름·이음새 모두 알약과 같은 값이고, 접힘 스프링도 같은 커브라
        // 아이콘이 알약 밖에 남지 않고 하드웨어 노치 안으로 매끄럽게 들어가며 사라진다.
        .frame(width: silhouetteWidth, height: m.notchHeight, alignment: .top)
        .clipShape(silhouette)
        .animation(stageAnimation, value: stage)
        .onAppear { startWingEntranceIfNeeded() }
        .onChange(of: stage) { _, newStage in
            // 새 잠금 사이클(.locked로 다시 시작)일 때만 입장 안무를 다시 재생한다.
            if newStage == .locked { startWingEntranceIfNeeded() }
        }
    }
}

// MARK: - v2.6.3 잠금 화면 오른쪽 날개 (인증 방법별 연출 라우터)

/// 잠금 화면 노치 오른쪽 날개가 지금 무엇을 보여 줄지 고르는 뷰.
///
/// v2.6.3 — 실험실 Face ID가 켜져 있어도 **지문 실패·비밀번호 입력·해제 방법**을 절대 가로채지 않는다:
/// 1. `stage == .locked && fingerFailureActive` → 항상 `TouchIDDuoView` (지문 레드 흔들림)
/// 2. `stage == .locked && showPassword` (비밀번호 입력 중 · Touch ID 없음 · 비밀번호 미리보기) → 항상 `PasswordMaskField`
/// 3. `stage != .locked` (해제 완료) → 오직 `locks.lastUnlockMethod`(미리보기는 `previewKind`)를 따른다
///    · `.faceID` → 곧바로 통합 순백 체크(`UnlockCheckFlash`) → `.flash`에서 한 번 더 튀는 bounce
///    · `.touchID` → Touch ID 순백 완료 → 흰 체크 플래시
///    · `.password` → 흰 체크 플래시 (왼쪽 자물쇠 `lock.open.fill`과 함께)
/// 4. `stage == .locked` 기본(스캔/대기)
///    · Face ID + Touch ID 둘 다 → `DualBiometricLockView` (아이폰 듀오 듀얼 바이오메트릭)
///    · Face ID만 → `FaceIDLockView`
///    · Touch ID만 → `TouchIDDuoView`
struct LockRightWingView: View {
    let presentation: LockScreenManager.LockPresentation
    @ObservedObject var locks: LockScreenManager
    @ObservedObject var faceID: FaceIDManager
    var faceIDEnabled: Bool = false
    var autoSwitchToPasswordOnType: Bool = true

    private var stage: LockScreenManager.LockPresentation.Stage { presentation.stage }
    private var isPreview: Bool { presentation.isPreview }
    private var previewKind: LockScreenManager.PreviewKind? { isPreview ? presentation.previewKind : nil }

    /// 이 연출에서 실험실 Face ID(웹캠)를 그리는지. 미리보기는 종류가 명시한다.
    private var faceIDActive: Bool {
        if isPreview {
            return previewKind == .faceID || previewKind == .dual
        }
        return faceIDEnabled && faceID.hasTemplates
    }

    /// 이 연출에서 Touch ID를 그리는지. 미리보기는 종류가 명시한다.
    private var touchIDAvailable: Bool {
        if isPreview {
            return previewKind == .touchID || previewKind == .dual
        }
        return presentation.biometric
    }

    private var dualActive: Bool { faceIDActive && touchIDAvailable }

    /// 미리보기에서 Face ID 연출은 실제 스캔이 없으므로 `.scanning` 글리프로 보여 준다.
    private var faceIDState: FaceIDManager.ScanState {
        if isPreview && faceIDActive {
            switch faceID.state {
            case .idle, .unavailable:
                return .scanning
            default:
                break
            }
        }
        return faceID.state
    }

    /// 해제 완료 연출의 주인공. 실제 잠금은 LockScreenManager가 확정한 방법만 믿는다.
    private var resolvedUnlockMethod: LockScreenManager.UnlockMethod? {
        if stage != .locked, let kind = previewKind {
            return kind.unlockMethod
        }
        return locks.lastUnlockMethod
    }

    private var fingerFailureActive: Bool {
        stage == .locked && locks.authFailureActive && locks.authFailureWasTouchID
    }

    /// 잠금 중 비밀번호 마스크(@ # $ % …)를 보여야 하는지.
    private var showPassword: Bool {
        guard stage == .locked else { return false }
        if fingerFailureActive { return false }
        if previewKind == .faceID || previewKind == .dual { return false }
        if previewKind == .password { return true }
        if !touchIDAvailable && !faceIDActive { return true }
        return autoSwitchToPasswordOnType && locks.typedWhileLocked
    }

    var body: some View {
        ZStack {
            if stage == .locked {
                lockedContent
            } else {
                completedContent
            }
        }
        .animation(.easeInOut(duration: 0.32), value: showPassword)
    }

    // MARK: 잠금 중

    @ViewBuilder private var lockedContent: some View {
        let failureDate: Date? = locks.authFailureDate
        if fingerFailureActive {
            // ① 지문 불일치(등록되지 않은 지문) → 언제나 지문 레드 흔들림.
            TouchIDDuoView(active: true, completing: false, failureDate: failureDate)
        } else if showPassword {
            // ② 비밀번호 입력 중 · Touch ID 없음 · 비밀번호 미리보기 → 언제나 비밀번호 마스크.
            PasswordMaskField(active: true, failureDate: failureDate)
                .transition(.opacity)
        } else if dualActive {
            // ④ Face ID + Touch ID 둘 다 사용 가능 → 아이폰 듀오식 듀얼 바이오메트릭.
            DualBiometricLockView(stage: stage, state: faceIDState, failureDate: failureDate)
                .transition(.opacity)
        } else if faceIDActive {
            FaceIDLockView(stage: stage, state: faceIDState)
                .transition(.opacity)
        } else if touchIDAvailable {
            TouchIDDuoView(active: true, completing: false, failureDate: failureDate)
                .transition(.opacity)
        } else {
            PasswordMaskField(active: true, failureDate: failureDate)
                .transition(.opacity)
        }
    }

    // MARK: 해제 완료 (.unlocking · .flash · .postUnlockClosed)

    @ViewBuilder private var completedContent: some View {
        let method = resolvedUnlockMethod
        if stage == .flash || (method == .faceID && faceIDActive) {
            // v2.6.4 — 얼굴 · 지문 · 비밀번호 · 듀얼 **모두** 똑같은 순백 체크 플래시로 마무리한다.
            // v2.6.5 — 미니멀 Face ID 해제(.unlocking + .faceID)도 링·체크를 따로 그리지 않고
            //   **곧바로** 이 통합 순백 체크로 모핑한다(지문·비밀번호·듀얼과 1:1). 같은 뷰가 .unlocking →
            //   .flash 동안 유지되어 .flash 진입 때 .symbolEffect(.bounce)가 한 번 튄다.
            UnlockCheckFlash(stage: stage)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else if method == .touchID && touchIDAvailable {
            // ③-Touch ID (.unlocking): 지문이 순백으로 차오르며 살짝 부푼다.
            TouchIDDuoView(active: false, completing: true, failureDate: nil)
                .transition(.opacity)
        } else {
            // ③-비밀번호 (.unlocking): 오른쪽 날개는 조용히 비워 두고 .flash의 흰 체크로 마무리한다.
            Color.clear
        }
    }
}

// MARK: - v2.6.4 모든 해제 방법 공용 — 순백 체크 플래시

/// 얼굴 · 지문 · 비밀번호 · 듀얼 바이오메트릭이 `.flash`에서 **똑같이** 쓰는 해제 완료 체크.
/// 예전에는 Face ID만 링+그려지는 체크(`FaceIDSuccessGlyph`)로 끝나 지문·비밀번호의 체크와 달라 보였다.
struct UnlockCheckFlash: View {
    let stage: LockScreenManager.LockPresentation.Stage

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Color.white)
            .symbolEffect(.bounce, value: stage)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
    }
}

// MARK: - 왼쪽 자물쇠 (v2.3.1 — 진짜 Apple SF Symbol)

/// 왼쪽 자물쇠 — 직접 그린 백터를 버리고 **Apple SF Symbol 그대로** 쓴다.
/// - 잠김: `lock.fill` (순백)
/// - 해제(`.unlocking`·`.flash`): `lock.open.fill` — `.contentTransition(.symbolEffect(.replace))`로
///   걸쇠가 톡 열리고, 스프링으로 1.0 → 1.08 → 1.0 살짝 부풀었다 제자리로 돌아온다.
/// 색은 항상 순수 흰색(초록 없음).
struct ApplePadlockView: View {
    let stage: LockScreenManager.LockPresentation.Stage

    @State private var pulse = false
    /// 빠른 잠금/해제 반복 시 지연된 펄스 복귀가 새 상태에 적용되지 않도록 하는 토큰
    @State private var pulseToken = 0

    private var isUnlocked: Bool {
        stage == .unlocking || stage == .flash || stage == .postUnlockClosed
    }

    var body: some View {
        Image(systemName: isUnlocked ? "lock.open.fill" : "lock.fill")
            .font(.system(size: 16.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .contentTransition(.symbolEffect(.replace))
            .scaleEffect(pulse ? 1.08 : 1.0)
            .frame(width: 22, height: 22)
            .animation(.spring(response: 0.32, dampingFraction: 0.64), value: isUnlocked)
            .onAppear { pulse = false }
            .onChange(of: stage) { _, newStage in
                switch newStage {
                case .unlocking:
                    pulseToken += 1
                    let token = pulseToken
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.52)) { pulse = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                        guard token == pulseToken else { return }
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.70)) { pulse = false }
                    }
                case .locked:
                    pulseToken += 1
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { pulse = false }
                case .flash, .postUnlockClosed:
                    break
                }
            }
    }
}

/// iPhone Duo Touch ID 연출 재현 뷰.
/// - Apple 공식 `touchid` SF Symbol(둥근 획 지문)을 기본 애주르 블루로 그리고,
///   같은 심볼을 시안색으로 겹쳐 **중심에서 바깥 능선으로 퍼지는 소나 펄스 마스크**로 훑는다.
/// - 등장: 블러(초점 흐림) → 선명, 0.86 → 1.0 스케일, 페이드 인 (약 0.42초)
/// - 해제(`completing`): 지문 전체가 순수 흰색(`.white`)으로 차오르며 살짝 부풀어 오른다.
/// - v2.6.3 — 지문 글리프 자체는 `TouchIDFingerprintGlyph`로 분리해 듀얼 바이오메트릭
///   (`DualBiometricLockView`)도 같은 소나 펄스를 공유한다.
struct TouchIDDuoView: View {
    let active: Bool
    let completing: Bool
    /// v2.4.3 — 인증 실패 순간이면 지문·소나 링을 애플 레드(#FF453A)로 물들이고 잦아든다.
    var failureDate: Date? = nil

    @State private var startDate: Date = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active && !completing)) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(startDate))
            let intro = Self.easedOut(min(1.0, elapsed / 0.42))
            let blur = CGFloat((1.0 - intro) * 5.0)
            let scale = CGFloat(0.86 + 0.14 * intro)
            let opacity = intro
            TouchIDFingerprintGlyph(elapsed: elapsed, date: timeline.date, completing: completing,
                                    failureDate: failureDate, glyphSize: 17, pulseRadius: 12.5)
                .frame(width: 26, height: 26)
                .scaleEffect(completing ? 1.06 : scale, anchor: .center)
                .blur(radius: completing ? 0 : blur)
                .opacity(completing ? 1 : opacity)
                .animation(.spring(response: 0.26, dampingFraction: 0.76), value: completing)
        }
        .frame(width: 30, height: 30)
        .onAppear { startDate = Date() }
    }

    private static func easedOut(_ x: Double) -> Double {
        let c = min(1.0, max(0.0, x))
        return 1.0 - pow(1.0 - c, 3.0)
    }
}

/// v2.6.3 — Touch ID 지문 글리프 + 시안 소나 펄스(애주르 블루 · 시안 `#04EEFF` · 0.95초 주기).
/// 단독 Touch ID 연출(`TouchIDDuoView`)과 듀얼 바이오메트릭(`DualBiometricLockView`)이 함께 쓴다.
struct TouchIDFingerprintGlyph: View {
    let elapsed: Double
    let date: Date
    var completing: Bool = false
    /// v2.4.3 — 인증 실패 순간이면 지문·소나 링을 애플 레드(#FF453A)로 물들이고 잦아든다.
    var failureDate: Date? = nil
    var glyphSize: CGFloat = 17
    /// 펄스 마스크의 반지름(pt) — 17pt 지문의 모서리 능선까지 닿는다.
    var pulseRadius: CGFloat = 12.5

    /// 영상에서 잰 색 — 기본 블루 RGB(2,123,196) / 하이라이트 시안 RGB(4,238,255).
    private static let baseBlueRGB: LockScreenAuthFeedback.RGB = (r: 0.047, g: 0.482, b: 0.784)
    private static let glowCyanRGB: LockScreenAuthFeedback.RGB = (r: 0.165, g: 0.925, b: 1.000)
    /// 오답 플래시 때 소나 링에 쓰는 밝은 레드 — 기본 레드보다 한 톤 밝아 링이 계속 눈에 보인다.
    private static let redGlowRGB: LockScreenAuthFeedback.RGB = (r: 1.000, g: 0.560, b: 0.500)
    /// 시안 펄스가 지문 중심에서 바깥 능선까지 퍼지는 주기(초) — 영상 펄스 주기 ≈ 0.95초.
    private static let pulsePeriod: Double = 0.95

    var body: some View {
        let red = LockScreenAuthFeedback.redAmount(at: date, failureDate: failureDate)
        let baseColor = LockScreenAuthFeedback.mix(Self.baseBlueRGB, LockScreenAuthFeedback.appleRedRGB, red)
        let glowColor = LockScreenAuthFeedback.mix(Self.glowCyanRGB, Self.redGlowRGB, red)
        return ZStack {
            Image(systemName: "touchid")
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(baseColor)

            Image(systemName: "touchid")
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(glowColor)
                .mask { pulseMask(elapsed: elapsed) }

            Image(systemName: "touchid")
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(Color.white)
                .opacity(completing ? 1 : 0)
        }
        .shadow(color: LockScreenAuthFeedback.appleRed.opacity(0.55 * red), radius: 7)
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
        return RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: pulseRadius)
    }
}

/// Touch ID가 없는(비밀번호 모드) 기기를 위한 연출:
/// 오른쪽 날개 한가운데에서 **한 글자씩** (`@` → `#` → `$` → `%` → …) 부드럽게 떴다가 사라지기를 반복한다.
/// 네 글자를 나란히 나열하지 않고, 한 자리(dial)에서 페이드 인 → 머룸 → 페이드 아웃으로 교체된다.
struct PasswordMaskField: View {
    let active: Bool
    /// v2.4.3 — 인증 실패 순간이면 글리프를 애플 레드(#FF453A)로 물들이고 잦아든다.
    var failureDate: Date? = nil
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
            let red = LockScreenAuthFeedback.redAmount(at: timeline.date, failureDate: failureDate)
            let glyphColor = LockScreenAuthFeedback.mix(LockScreenAuthFeedback.whiteRGB,
                                                        LockScreenAuthFeedback.appleRedRGB, red)

            Text(glyph(for: cycle))
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundStyle(glyphColor.opacity(opacity))
                .scaleEffect(0.86 + 0.14 * CGFloat(opacity))
                .shadow(color: LockScreenAuthFeedback.appleRed.opacity(0.6 * red * opacity), radius: 6)
                .frame(width: 18, height: 18)
        }
    }

    /// 8글자를 서로 다른 순서로 한 바퀴 돌며, 연속으로 같은 글자가 나오지 않는 결정적 셔플 순서.
    private func glyph(for cycle: Int) -> String {
        glyphs[((cycle * 5 + 3) % glyphs.count + glyphs.count) % glyphs.count]
    }
}
