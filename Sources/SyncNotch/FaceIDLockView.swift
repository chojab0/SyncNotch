import SwiftUI
import Combine

/// v2.6.0 — 잠금 화면 노치 **오른쪽 날개의 Apple Face ID 연출** (실험실 Face ID · Beta).
///
/// v2.6.2 — 실제 Apple Face ID 모션 비트로 다듬었다:
/// - **기본 글리프**: 균일한 둥근 획의 네 모서리 브래킷 + 최소한의 얼굴(세로 눈 2개 · ㄱ자 코 · 살짝 웃는 입꼬리).
/// - **스캔 중** (`ScanState.scanning`): 브래킷은 또렷한 흰색 단색으로 고정, 얼굴만 좌우로 ±3° 끄덕이며 ±2pt 미끄러진다(~1.5초 주기).
/// - **일치** (`verified` · `.unlocking` · `.flash`): 얼굴이 0.7로 줄며 사라지고, 브래킷이 원형 링으로 모여들며(`trim 0→1` · easeOut),
///   체크가 스스로 그려진다(`trim 0→1` · 0.42초 easeInOut).
/// - **불일치·스푸핑** (`rejected`): 애플 레드(`#FF453A`) 획 + 기존 감쇠 사인 가로 흔들림.
///
/// v2.6.3 — **성공 연출은 `unlockMethod == .faceID`일 때만** 보여 준다.
/// 얼굴을 스캔하는 도중에 지문(Touch ID)이나 비밀번호로 풀리면 그 해제는 Face ID 성공이 아니므로,
/// 이 뷰는 링·체크로 넘어가지 않고 조용히 기본 글리프로 돌아간다.
///
/// 왼쪽 날개 자물쇠(`lock.fill → lock.open.fill`)는 `ApplePadlockView`가 그대로 담당한다.
struct FaceIDLockView: View {
    let stage: LockScreenManager.LockPresentation.Stage
    let state: FaceIDManager.ScanState
    /// v2.6.3 — 이번 해제를 실제로 일으킨 방법. `.faceID`일 때만 링+체크 성공 연출을 그린다.
    var unlockMethod: LockScreenManager.UnlockMethod? = nil
    /// v2.6.3 — 미리보기 타일처럼 실제 스캔 없이 스캔 연출을 보여 줄 때 강제로 `.scanning`으로 그린다.
    var forceScanning: Bool = false

    /// 해제가 시작됐고, **그 해제가 우리 웹캠 얼굴 파이프라인이 일으킨 것**일 때만 성공 연출.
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
                FaceIDSuccessGlyph()
                    .transition(.opacity)
            } else if let date = rejectionDate, isRejected {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    rejectedGlyph(at: timeline.date, failureDate: date)
                }
            } else if isScanning {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    scanningGlyph(at: timeline.date)
                }
            } else {
                // idle · 시작 전 · 금고 잠김/카메라 없음 — 은은한 정적 글리프.
                FaceIDGlyph(color: Color.white.opacity(0.82), bracketOpacity: 0.78)
            }
        }
        .frame(width: 30, height: 30)
        .animation(.easeInOut(duration: 0.22), value: isSuccess)
        .animation(.easeInOut(duration: 0.22), value: isScanning)
    }

    // MARK: - 스캔 중 — 고정 브래킷 + 좌우로 살짝 끄덕이는 얼굴

    private func scanningGlyph(at date: Date) -> some View {
        let t = date.timeIntervalSinceReferenceDate
        let phase = t * 2 * Double.pi / 1.5
        let nod = CGFloat(sin(phase))
        return ZStack {
            FaceIDCornerBracketsShape()
                .stroke(Color.white.opacity(0.96),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
            FaceIDMinimalFaceShape()
                .stroke(Color.white,
                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .offset(x: nod * 2.0)
                .rotationEffect(.degrees(Double(nod) * 3.0))
        }
    }

    // MARK: - 불일치·스푸핑 — Apple 레드 획 + 감쇠 사인 흔들림

    private func rejectedGlyph(at date: Date, failureDate: Date) -> some View {
        let t = date.timeIntervalSince(failureDate)
        let dx = CGFloat(6.5 * exp(-3.8 * t) * sin(2 * Double.pi * 4.2 * t))
        let red = LockScreenAuthFeedback.redAmount(at: date, failureDate: failureDate)
        let glyphColor = LockScreenAuthFeedback.mix(LockScreenAuthFeedback.whiteRGB,
                                                    LockScreenAuthFeedback.appleRedRGB,
                                                    max(0.35, red))
        return FaceIDGlyph(color: glyphColor, bracketOpacity: 1.0)
            .offset(x: dx)
            .shadow(color: LockScreenAuthFeedback.appleRed.opacity(0.6 * red), radius: 6)
    }
}

// MARK: - v2.6.3 iPhone Duo 듀얼 바이오메트릭 (Face ID + Touch ID 둘 다 사용 가능)

/// v2.6.3 — **아이폰 듀오식 얼굴+지문 듀얼 바이오메트릭** 오른쪽 날개.
///
/// - 실험실 Face ID(켜짐 + 등록됨)와 Touch ID(`deviceOwnerAuthenticationWithBiometrics`)를 **둘 다** 쓸 수 있는 Mac에서
///   보여 준다. 두 인증 수단을 한 글리프에 나란히 담는다: 밖은 Face ID의 둥근 네 모서리 브래킷,
///   안은 Touch ID 지문(애주르 블루 + 시안 소나 펄스).
/// - **얼굴 스캔 중**: 브래킷 밝기가 1.5초 주기로 호흡하듯 오르내리고(아이폰 듀오 Face Unlock의 테두리 밝기 변화),
///   지문은 0.95초 주기 시안 소나 펄스가 중심에서 바깥 능선으로 퍼진다.
/// - **해제 완료**: 실제로 그 해제를 일으킨 방법 쪽으로 깔끔하게 정리된다.
///   · `.faceID` → 얼굴이 0.7로 줄어들고 브래킷이 링으로 모여 체크가 그려진다(`FaceIDSuccessGlyph`).
///   · `.touchID` → 지문이 순백으로 차오르며(완료) 지문 글리프가 살짝 부풀고, 이어 흰 체크가 번쩍인다.
///   · `.password` → 흰 체크만.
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

    // MARK: 해제 완료 — 실제 해제 방법으로 정리

    @ViewBuilder private var successView: some View {
        if unlockMethod == .faceID {
            FaceIDSuccessGlyph()
                .transition(.opacity)
        } else if stage == .flash {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color.white)
                .symbolEffect(.bounce, value: stage)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else if unlockMethod == .touchID {
            TouchIDDuoView(active: false, completing: true, failureDate: nil)
        } else {
            // 비밀번호 해제 — 지문·얼굴 글리프 없이 흰 체크(.flash)만 보여 준다.
            Color.clear
        }
    }

    // MARK: 잠금 중 — 브래킷(호흡) + 지문(소나 펄스)

    private func lockedGlyph(at date: Date, elapsed: Double) -> some View {
        let t = date.timeIntervalSinceReferenceDate
        let scanning: Bool = {
            if forceScanning { return true }
            if case .scanning = state { return true }
            if case .verified = state { return true }
            return false
        }()
        // 브래킷 밝기 호흡 — 아이폰 듀오 Face Unlock 연출(테두리 밝기가 오르내림).
        let breath = 0.5 + 0.5 * sin(t * 2 * Double.pi / 1.5)
        let bracketOpacity = scanning ? (0.60 + 0.34 * breath) : 0.82
        let activeFailure = faceIDRejectionDate ?? failureDate
        let red = LockScreenAuthFeedback.redAmount(at: date, failureDate: activeFailure)
        let bracketColor = LockScreenAuthFeedback.mix(LockScreenAuthFeedback.whiteRGB,
                                                      LockScreenAuthFeedback.appleRedRGB,
                                                      red)
        // 얼굴 거부일 때만 이 뷰가 직접 흔든다(지문 실패는 알약 전체가 흔들림).
        let dx: CGFloat = faceIDRejectionDate.map {
            LockScreenAuthFeedback.shakeOffset(at: date, failureDate: $0) * 0.7
        } ?? 0

        return ZStack {
            FaceIDCornerBracketsShape()
                .stroke(bracketColor.opacity(bracketOpacity),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
            TouchIDFingerprintGlyph(elapsed: elapsed, date: date, completing: false,
                                    failureDate: activeFailure, glyphSize: 15.5, pulseRadius: 11.0)
                .frame(width: 22, height: 22)
        }
        .offset(x: dx)
        .shadow(color: LockScreenAuthFeedback.appleRed.opacity(0.55 * red), radius: 6)
    }
}

// MARK: - v2.6.2 글리프 모양 (둥근 브래킷 + 최소 얼굴)

/// 기본·스캔·실패 상태가 함께 쓰는 브래킷 + 얼굴 한 쌍.
private struct FaceIDGlyph: View {
    let color: Color
    let bracketOpacity: Double

    var body: some View {
        ZStack {
            FaceIDCornerBracketsShape()
                .stroke(color.opacity(bracketOpacity),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
            FaceIDMinimalFaceShape()
                .stroke(color,
                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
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

// MARK: - v2.6.2 성공 연출 — 브래킷 → 원형 링 + 그려지는 체크

/// v2.6.3 — 단독 Face ID 연출과 듀얼 바이오메트릭의 Face ID 해제가 함께 쓰는 성공 글리프.
struct FaceIDSuccessGlyph: View {
    @State private var ringTrim: CGFloat = 0
    @State private var checkTrim: CGFloat = 0
    @State private var faceGone = false

    var body: some View {
        ZStack {
            // 브래킷이 안쪽으로 모여들며 원형 링으로 이어진다.
            FaceIDCornerBracketsShape()
                .stroke(Color.white,
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                .scaleEffect(1.0 - 0.14 * ringTrim)
                .opacity(Double(max(0, 1.0 - ringTrim * 1.7)))

            // 얼굴은 0.7로 줄어들며 깔끔하게 사라진다.
            FaceIDMinimalFaceShape()
                .stroke(Color.white,
                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .scaleEffect(faceGone ? 0.70 : 1.0)
                .opacity(faceGone ? 0.0 : 1.0)
                .animation(.easeOut(duration: 0.20), value: faceGone)

            // 원형 링 (trim 0→1 · easeOut 0.44초)
            Circle()
                .trim(from: 0, to: ringTrim)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                .frame(width: 25, height: 25)
                .rotationEffect(.degrees(-90))

            // 체크 (trim 0→1 · easeInOut 0.42초 — 링이 거의 다 그려질 무렵 시작)
            FaceIDCheckShape()
                .trim(from: 0, to: checkTrim)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                .frame(width: 23, height: 23)
        }
        .onAppear {
            faceGone = true
            withAnimation(.easeOut(duration: 0.44)) { ringTrim = 1 }
            withAnimation(.easeInOut(duration: 0.42).delay(0.12)) { checkTrim = 1 }
        }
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
