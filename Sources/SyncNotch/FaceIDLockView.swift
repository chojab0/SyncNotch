import SwiftUI
import Combine

/// v2.6.0 — 잠금 화면 노치 **오른쪽 날개의 Apple Face ID 연출** (실험실 Face ID · Beta).
///
/// v2.6.5 — **iPhone 다이나믹 아일랜드 잠금화면 미니멀 Face ID** (준우 선택 ①):
/// - **글리프**: 또렷한 흰색 단색 Face ID 글리프(둥근 네 모서리 브래킷 + 최소 얼굴)를 19pt 상자에 담았다.
/// - **링**: 글리프를 감싸는 가늘고 차분한 애플 블루 원형 링(`#0A84FF` → `#04EEFF` 소프트 글로우).
///   스캔 중에만 링이 2.6초 주기로 아주 잔잔하게 숨을 쉬고, 짧은 밝은 호가 3.2초에 한 바퀴 천천히 돈다.
///   큰 스퀘어클 확장이나 요란한 애니메이션은 없다.
/// - **스캔 중 얼굴 끄덕임**: ±1.8° 이내 · 2.4초 주기로 아주 미세하게(±1.1pt)만 움직인다.
/// - **해제** (`unlockMethod == .faceID` · `.unlocking` · `.flash`): 얼굴이 사라지는 즉시 지문·비밀번호·듀얼과
///   **똑같은 순백 체크**(`UnlockCheckFlash`: `checkmark.circle.fill` 17pt bold · `.symbolEffect(.bounce)`)로 모핑한다.
/// - **불일치·스푸핑** (`rejected`): 애플 레드(`#FF453A`) 글리프 + 링 + 기존 감쇠 사인 가로 흔들림.
///
/// v2.6.3 — **성공 연출은 `unlockMethod == .faceID`일 때만** 보여 준다.
/// 얼굴을 스캔하는 도중에 지문(Touch ID)이나 비밀번호로 풀리면 그 해제는 Face ID 성공이 아니므로,
/// 이 뷰는 체크로 넘어가지 않고 조용히 기본 글리프로 돌아간다.
///
/// 왼쪽 날개 자물쇠(`lock.fill → lock.open.fill`)는 `ApplePadlockView`가 그대로 담당한다.
struct FaceIDLockView: View {
    let stage: LockScreenManager.LockPresentation.Stage
    let state: FaceIDManager.ScanState
    /// v2.6.3 — 이번 해제를 실제로 일으킨 방법. `.faceID`일 때만 링+체크 성공 연출을 그린다.
    var unlockMethod: LockScreenManager.UnlockMethod? = nil
    /// v2.6.3 — 미리보기 타일처럼 실제 스캔 없이 스캔 연출을 보여 줄 때 강제로 `.scanning`으로 그린다.
    var forceScanning: Bool = false

    /// 해제가 시작됐고, **그 해제가 우리 웹캠 얼굴 파이프라인이 일으킨 것**일 때만 성공 체크.
    /// v2.6.5 — `.unlocking`에서 곧바로 통합 순백 체크(`UnlockCheckFlash`)로 모핑하고,
    /// `.flash`에서도 같은 체크가 이어진다(지문·비밀번호·듀얼과 1:1).
    private var isSuccess: Bool {
        (stage == .unlocking || stage == .flash) && unlockMethod == .faceID
    }

    private var rejectionDate: Date? {
        if case .rejected(_, let date) = state { return date }
        return nil
    }

    private var isScanning: Bool {
        if forceScanning { return stage == .locked }
        if case .verified = state { return stage == .locked }
        if case .scanning = state { return stage == .locked }
        return false
    }

    private var isRejected: Bool {
        rejectionDate != nil && stage == .locked
    }

    var body: some View {
        ZStack {
            if isSuccess {
                // v2.6.5 — 미니멀 Face ID의 해제: 링·체크를 따로 그리지 않고 통합 순백 체크로 곧바로 모핑.
                UnlockCheckFlash(stage: stage)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else if let date = rejectionDate, isRejected {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    rejectedGlyph(at: timeline.date, failureDate: date)
                }
            } else if isScanning {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    FaceIDMinimalGlyph(date: timeline.date, scanning: true)
                }
            } else {
                // idle · 시작 전 · 금고 잠김/카메라 없음 — 은은한 정적 글리프 + 옅은 블루 링.
                FaceIDMinimalGlyph(date: Date(timeIntervalSinceReferenceDate: 0), scanning: false, idle: true)
            }
        }
        .frame(width: 30, height: 30)
        .animation(.easeInOut(duration: 0.22), value: isSuccess)
        .animation(.easeInOut(duration: 0.22), value: isScanning)
    }

    // MARK: - 불일치·스푸핑 — Apple 레드 글리프 + 링 + 감쇠 사인 흔들림

    private func rejectedGlyph(at date: Date, failureDate: Date) -> some View {
        let red = LockScreenAuthFeedback.redAmount(at: date, failureDate: failureDate)
        // 기존 감쇠 사인 흔들림(진폭 13pt의 절반 = 6.5pt)을 그대로 쓴다.
        let dx = LockScreenAuthFeedback.shakeOffset(at: date, failureDate: failureDate) * 0.5
        return FaceIDMinimalGlyph(date: date,
                                  scanning: false,
                                  redAmount: max(0.35, red))
            .offset(x: dx)
    }
}

// MARK: - v2.6.3 iPhone Duo 듀얼 바이오메트릭 (Face ID + Touch ID 둘 다 사용 가능)

/// v2.6.3 — **아이폰 듀오식 얼굴+지문 듀얼 바이오메트릭** 오른쪽 날개.
///
/// - 실험실 Face ID(켜짐 + 등록됨)와 Touch ID(`deviceOwnerAuthenticationWithBiometrics`)를 **둘 다** 쓸 수 있는 Mac에서
///   보여 준다.
/// - v2.6.4 — **겹쳐 그리지 않는다**: 얼굴 브래킷과 지문을 한 위에 포개면 어수선했다("듀오 느낌 못해?").
///   이제 **약 2.2초씩 번갈아** 보여 준다 — Face ID 글리프(브래킷 호흡 + 얼굴) → 0.38초 scale+opacity 크로스페이드
///   → Touch ID 지문(애주르 블루 + 시안 소나 펄스) → 다시 얼굴 … 한 번에 하나만 또렷하게 보인다.
///   v2.6.5 — 얼굴 쪽은 단독 Face ID와 **똑같은** 미니멀 블루 링 글리프(`FaceIDMinimalGlyph`)를 쓴다.
/// - **해제 완료**: 잠금이 풀리는 순간 번갈아 보기 연출은 즉시 끝나고, 실제로 그 해제를 일으킨 방법 쪽으로 정리된다.
///   · `.unlocking` + `.faceID` → 단독 모드와 같은 통합 순백 체크(`UnlockCheckFlash`)로 곧바로 모핑한다.
///   · `.unlocking` + `.touchID` → 지문이 순백으로 차오르며(완료) 살짝 부푼다.
///   · `.flash` → 얼굴·지문·비밀번호·듀얼 **모두 같은** 순백 체크 플래시(`UnlockCheckFlash`).
/// - **실패**: 지문 불일치(`failureDate`) 또는 얼굴 거부(`state.rejected`)면 전체가 애플 레드(`#FF453A`)로 물들고
///   얼굴 거부일 때는 기존 감쇠 사인 흔들림을 따른다(지문 실패의 알약 흔들림은 `NotchRootView`가 맡는다).
struct DualBiometricLockView: View {
    let stage: LockScreenManager.LockPresentation.Stage
    let state: FaceIDManager.ScanState
    /// v2.6.3 — 이번 해제를 실제로 일으킨 방법.
    var unlockMethod: LockScreenManager.UnlockMethod? = nil
    /// v2.4.3 — 지문·비밀번호 실패 시각(있으면 레드로 물든다).
    var failureDate: Date? = nil
    /// 미리보기 타일에서 스캔 연출을 강제로 보여 줄 때.
    var forceScanning: Bool = false

    @State private var startDate: Date = Date()

    private var isSuccessStage: Bool {
        stage == .unlocking || stage == .flash
    }

    /// 얼굴 거부(`state.rejected`)의 시각 — 있으면 이쪽이 실패 주인공.
    private var faceIDRejectionDate: Date? {
        if case .rejected(_, let date) = state { return date }
        return nil
    }

    var body: some View {
        ZStack {
            if isSuccessStage {
                successView
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: stage != .locked)) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(startDate))
                    lockedGlyph(at: timeline.date, elapsed: elapsed)
                }
            }
        }
        .frame(width: 30, height: 30)
        .onAppear { startDate = Date() }
        .animation(.easeInOut(duration: 0.22), value: stage)
    }

    // MARK: 해제 완료 — 잠금이 풀리는 순간 번갈아 보기를 멈추고 실제 해제 방법으로 정리

    @ViewBuilder private var successView: some View {
        if stage == .flash || unlockMethod == .faceID {
            // v2.6.4 — 듀얼도 얼굴·지문·비밀번호와 **똑같은 순백 체크 플래시**로 마무리한다.
            // v2.6.5 — Face ID로 풀린 순간(.unlocking)에도 단독 모드와 똑같이 이 체크로 곧바로 모핑한다.
            UnlockCheckFlash(stage: stage)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else if unlockMethod == .touchID {
            TouchIDDuoView(active: false, completing: true, failureDate: nil)
        } else {
            // 비밀번호 해제 — 지문·얼굴 글리프 없이 흰 체크(.flash)만 보여 준다.
            Color.clear
        }
    }

    // MARK: 잠금 중 — 얼굴 ↔ 지문 번갈아 보기 (약 2.2초 유지 · 0.38초 크로스페이드)

    /// 한 글리프가 머무는 시간(초)과 교대 크로스페이드 길이(초).
    private static let dualHold: Double = 2.2
    private static let dualCrossfade: Double = 0.38

    /// 시간만으로 결정되는 (얼굴 가중치, 지문 가중치)와 각 스케일 — 타이머 없이 TimelineView가 구동한다.
    private func dualWeights(elapsed: Double) -> (face: Double, touch: Double, faceScale: CGFloat, touchScale: CGFloat) {
        let hold = Self.dualHold
        let fade = Self.dualCrossfade
        let half = hold + fade
        let period = half * 2
        var t = elapsed.truncatingRemainder(dividingBy: period)
        if t < 0 { t += period }
        func smooth(_ x: Double) -> Double {
            let c = min(1.0, max(0.0, x))
            return c * c * (3.0 - 2.0 * c)
        }
        if t < hold {
            // 얼굴 유지
            return (1, 0, 1.0, 0.82)
        } else if t < half {
            // 얼굴 → 지문
            let p = smooth((t - hold) / fade)
            return (1 - p, p, CGFloat(1.0 - 0.18 * p), CGFloat(0.82 + 0.18 * p))
        } else if t < half + hold {
            // 지문 유지
            return (0, 1, 0.82, 1.0)
        } else {
            // 지문 → 얼굴
            let p = smooth((t - half - hold) / fade)
            return (p, 1 - p, CGFloat(0.82 + 0.18 * p), CGFloat(1.0 - 0.18 * p))
        }
    }

    private func lockedGlyph(at date: Date, elapsed: Double) -> some View {
        let scanning: Bool = {
            if forceScanning { return true }
            if case .scanning = state { return true }
            if case .verified = state { return true }
            return false
        }()
        let activeFailure = faceIDRejectionDate ?? failureDate
        let red = LockScreenAuthFeedback.redAmount(at: date, failureDate: activeFailure)
        // 얼굴 거부일 때만 이 뷰가 직접 흔든다(지문 실패는 알약 전체가 흔들림).
        let dx: CGFloat = faceIDRejectionDate.map {
            LockScreenAuthFeedback.shakeOffset(at: date, failureDate: $0) * 0.7
        } ?? 0
        let w = dualWeights(elapsed: elapsed)

        return ZStack {
            // 얼굴(Face ID) — v2.6.5 단독 모드와 똑같은 미니멀 블루 링 글리프. 지문과 번갈아 보여 준다.
            FaceIDMinimalGlyph(date: date,
                               scanning: scanning,
                               redAmount: red,
                               idle: !scanning)
                .opacity(w.face)
                .scaleEffect(w.faceScale)
            // 지문(Touch ID) — 애주르 블루 + 시안 소나 펄스.
            TouchIDFingerprintGlyph(elapsed: elapsed, date: date, completing: false,
                                    failureDate: activeFailure, glyphSize: 15.5, pulseRadius: 11.0)
                .frame(width: 22, height: 22)
                .opacity(w.touch)
                .scaleEffect(w.touchScale)
        }
        .offset(x: dx)
        .shadow(color: LockScreenAuthFeedback.appleRed.opacity(0.55 * red), radius: 6)
    }
}

// MARK: - v2.6.5 미니멀 다이나믹 아일랜드 Face ID 글리프 (단독 · 듀얼 공용)

/// 잠금 화면 미니멀 Face ID — **흰색 단색 글리프(둥근 브래킷 + 최소 얼굴)를 감싸는 차분한 애플 블루 링**.
///
/// - 링: `#0A84FF` → `#04EEFF` 앵귤러 그라데이션의 가는 원형 링 + 아주 옅은 소프트 글로우.
/// - `scanning`일 때만 — ① 링이 2.6초 주기로 잔잔하게 숨을 쉬고(굵기 1.35→1.6pt) ② 짧은 밝은 호(1/4 바퀴)가
///   3.2초에 한 바퀴 천천히 돌며 ③ 얼굴이 ±1.8° 이내 · ±1.1pt로 미세하게 끄덕인다(2.4초 주기).
/// - `redAmount`가 오르면 글리프·링이 애플 레드(`#FF453A`) 쪽으로 물든다(불일치·스푸핑).
/// - 큰 스퀘어클 확장·요란한 움직임은 없다 — iPhone 잠금화면 Face ID처럼 절제된 연출.
struct FaceIDMinimalGlyph: View {
    /// 현재 시각 — TimelineView가 넘겨 준다(대기 상태에서는 상수 시각).
    let date: Date
    /// 스캔 중: 링 호흡 + 아크 스윕 + 얼굴 끄덕임.
    var scanning: Bool = false
    /// 실패 레드 강도(0…1).
    var redAmount: Double = 0
    /// 스캔 전 대기: 글리프·링을 한 톤 낮춰 조용히 둔다.
    var idle: Bool = false

    // Apple 시스템 블루 #0A84FF · 시안 #04EEFF / 실패 시 밝은 레드(터치 ID 연출과 같은 톤).
    private static let appleBlueRGB: LockScreenAuthFeedback.RGB = (r: 10.0 / 255.0, g: 132.0 / 255.0, b: 1.0)
    private static let cyanRGB: LockScreenAuthFeedback.RGB = (r: 4.0 / 255.0, g: 238.0 / 255.0, b: 1.0)
    private static let redGlowRGB: LockScreenAuthFeedback.RGB = (r: 1.0, g: 0.560, b: 0.500)

    /// 링 지름 · 링 안쪽 글리프 상자 크기 — 30pt 날개 안에 여유 있게 들어간다.
    private static let ringSize: CGFloat = 28
    private static let glyphSize: CGFloat = 19

    var body: some View {
        let k = min(1.0, max(0.0, redAmount))
        let t = date.timeIntervalSinceReferenceDate

        let glyphColor = LockScreenAuthFeedback.mix(LockScreenAuthFeedback.whiteRGB,
                                                    LockScreenAuthFeedback.appleRedRGB,
                                                    k)
        let ringBlue = LockScreenAuthFeedback.mix(Self.appleBlueRGB, LockScreenAuthFeedback.appleRedRGB, k)
        let ringCyan = LockScreenAuthFeedback.mix(Self.cyanRGB, Self.redGlowRGB, k)

        // 링 호흡 — 2.6초 주기. 스캔 중에만 0.46 ↔ 0.86 사이로 잔잔하게 오르내린다.
        let breath = 0.5 + 0.5 * sin(t * 2 * Double.pi / 2.6)
        let ringOpacity: Double = scanning ? (0.46 + 0.40 * breath) : (idle ? 0.30 : 0.50)
        let ringWidth: CGFloat = scanning ? 1.35 + 0.25 * CGFloat(breath) : 1.25

        // 아크 스윕 — 스캔 중에만 3.2초에 한 바퀴 천천히 도는 짧은 호.
        let sweepDegrees = (t.truncatingRemainder(dividingBy: 3.2) / 3.2) * 360.0

        // 얼굴 끄덕임 — ±1.8° 이내 · 2.4초 주기로 아주 잔잔하게.
        let nod: CGFloat = scanning ? CGFloat(sin(t * 2 * Double.pi / 2.4)) : 0
        let glyphOpacity: Double = idle ? 0.82 : 0.97

        return ZStack {
            // 1) 소프트 글로우 — 링 뒤로 아주 옅게 번지는 블루/시안 빛.
            Circle()
                .stroke(ringCyan, lineWidth: 3.0)
                .frame(width: Self.ringSize - 1, height: Self.ringSize - 1)
                .blur(radius: 2.2)
                .opacity(ringOpacity * 0.55)

            // 2) 차분한 기본 링 — #0A84FF → #04EEFF 그라데이션.
            Circle()
                .stroke(
                    AngularGradient(colors: [ringBlue, ringCyan, ringBlue, ringCyan, ringBlue],
                                    center: .center),
                    style: StrokeStyle(lineWidth: ringWidth, lineCap: .round)
                )
                .frame(width: Self.ringSize, height: Self.ringSize)
                .opacity(ringOpacity)

            // 3) 스캔 중 아크 스윕 — 링 위를 천천히 도는 밝은 호(약 1/4 바퀴).
            if scanning {
                Circle()
                    .trim(from: 0, to: 0.24)
                    .stroke(ringCyan, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .frame(width: Self.ringSize, height: Self.ringSize)
                    .rotationEffect(.degrees(sweepDegrees - 90))
                    .opacity(0.50 + 0.35 * breath)
                    .shadow(color: ringCyan.opacity(0.65), radius: 2.4)
            }

            // 4) 단색 Face ID 글리프 — 브래킷은 고정, 얼굴만 아주 미세하게 끄덕인다.
            ZStack {
                FaceIDCornerBracketsShape()
                    .stroke(glyphColor.opacity(glyphOpacity),
                            style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                FaceIDMinimalFaceShape()
                    .stroke(glyphColor.opacity(glyphOpacity),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .rotationEffect(.degrees(Double(nod) * 1.8))
                    .offset(x: nod * 1.1)
            }
            .frame(width: Self.glyphSize, height: Self.glyphSize)
        }
        .frame(width: 30, height: 30)
        .shadow(color: LockScreenAuthFeedback.appleRed.opacity(k * 0.55), radius: 6)
    }
}

/// 네 모서리의 둥근 브래킷 — Apple Face ID 아이콘처럼 각 모서리가 둥근 사분원으로 이어진다.
struct FaceIDCornerBracketsShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let inset = side * 0.055
        let b = rect.insetBy(dx: inset, dy: inset)
        let r = min(b.width, b.height) * 0.30
        var p = Path()
        // 왼쪽 위
        p.move(to: CGPoint(x: b.minX + r, y: b.minY))
        p.addQuadCurve(to: CGPoint(x: b.minX, y: b.minY + r), control: CGPoint(x: b.minX, y: b.minY))
        // 왼쪽 아래
        p.move(to: CGPoint(x: b.minX, y: b.maxY - r))
        p.addQuadCurve(to: CGPoint(x: b.minX + r, y: b.maxY), control: CGPoint(x: b.minX, y: b.maxY))
        // 오른쪽 아래
        p.move(to: CGPoint(x: b.maxX - r, y: b.maxY))
        p.addQuadCurve(to: CGPoint(x: b.maxX, y: b.maxY - r), control: CGPoint(x: b.maxX, y: b.maxY))
        // 오른쪽 위
        p.move(to: CGPoint(x: b.maxX, y: b.minY + r))
        p.addQuadCurve(to: CGPoint(x: b.maxX - r, y: b.minY), control: CGPoint(x: b.maxX, y: b.minY))
        return p
    }
}

/// 최소한의 얼굴 — 세로 눈 2개 · ㄱ자 코 · 살짝 웃는 입꼬리(끝이 살짝 올라간 얕은 미소).
private struct FaceIDMinimalFaceShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + w * x, y: rect.minY + h * y)
        }
        var p = Path()
        // 눈 2개 (세로 짧은 선)
        p.move(to: pt(0.37, 0.355))
        p.addLine(to: pt(0.37, 0.445))
        p.move(to: pt(0.63, 0.355))
        p.addLine(to: pt(0.63, 0.445))
        // 코 (작은 ㄱ자)
        p.move(to: pt(0.50, 0.425))
        p.addLine(to: pt(0.50, 0.565))
        p.addLine(to: pt(0.555, 0.565))
        // 입 (얕은 미소 + 양끝이 살짝 올라간 틱)
        p.move(to: pt(0.315, 0.632))
        p.addLine(to: pt(0.332, 0.662))
        p.addQuadCurve(to: pt(0.668, 0.662), control: pt(0.50, 0.772))
        p.addLine(to: pt(0.685, 0.632))
        return p
    }
}

/// 그려지는 체크 표시 — `.trim(from: 0, to: progress)`로 획이 스스로 그려진다.
/// v2.6.3 — 홈뷰 얼굴 등록 완료 링(`LabsSettingsSection`)도 이 모양을 그대로 쓴다.
struct FaceIDCheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var p = Path()
        p.move(to: pt(0.20, 0.52))
        p.addLine(to: pt(0.42, 0.73))
        p.addLine(to: pt(0.81, 0.29))
        return p
    }
}

// MARK: - 실험실 미리보기용 글리프 루프

/// 실험실 탭에서 잠금 화면을 띄우지 않고도 Face ID 연출(스캔 → 체크 → 듀얼 → 실패)을 눈으로 확인하는 작은 미리보기.
struct FaceIDAnimationPreview: View {
    @State private var phase: Int = 0
    private let timer = Timer.publish(every: 1.9, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 14) {
            previewTile(title: "스캔") {
                FaceIDLockView(stage: .locked, state: .scanning, forceScanning: true)
            }
            previewTile(title: "일치") {
                FaceIDLockView(stage: .unlocking, state: .verified, unlockMethod: .faceID)
            }
            previewTile(title: "듀얼") {
                DualBiometricLockView(stage: .locked, state: .scanning, forceScanning: true)
            }
            previewTile(title: "불일치") {
                FaceIDLockView(stage: .locked,
                               state: .rejected(.mismatch, Date().addingTimeInterval(-0.05 * Double(phase))))
            }
        }
        .onReceive(timer) { _ in
            // 불일치 타일의 흔들림을 주기적으로 다시 시작한다.
            phase = (phase + 1) % 6
        }
    }

    private func previewTile<Content: View>(title: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black)
                content()
            }
            .frame(width: 58, height: 40)
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}
