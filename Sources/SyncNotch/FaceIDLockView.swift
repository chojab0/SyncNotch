import SwiftUI
import Combine

/// v2.6.0 — 잠금 화면 노치 **오른쪽 날개의 Apple Face ID 연출** (실험실 Face ID · Beta).
///
/// 실제 Apple 기기의 Face ID 잠금 해제 리듬을 옮겼다:
/// - **스캔 중** (`ScanState.scanning`): `faceid` SF Symbol 글리프 주위를 밝은 스캔 호가 한 바퀴씩 돈다 (30fps).
/// - **일치** (`verified` · `.unlocking` · `.flash`): 순수 흰색 `checkmark`로 모프하며 살짝 튀어 오른다.
/// - **불일치·스푸핑** (`rejected`): Apple 레드(`#FF453A`)로 물들고 감쇠 사인으로 짧게 흔들린다.
///   (약 1.25초 뒤 관리자가 상태를 `.idle`로 되돌려 은은한 기본 글리프로 돌아온다)
///
/// 왼쪽 날개 자물쇠(`lock.fill → lock.open.fill`)는 `ApplePadlockView`가 그대로 담당한다.
struct FaceIDLockView: View {
    let stage: LockScreenManager.LockPresentation.Stage
    let state: FaceIDManager.ScanState

    /// 해제가 시작됐거나 얼굴이 일치한 순간 — 흰 체크로 모프한다.
    private var isSuccess: Bool {
        stage == .unlocking || stage == .flash || state == .verified
    }

    private var rejectionDate: Date? {
        if case .rejected(_, let date) = state { return date }
        return nil
    }

    private var isScanning: Bool {
        if case .scanning = state { return stage == .locked }
        return false
    }

    private var isRejected: Bool {
        rejectionDate != nil && stage == .locked
    }

    var body: some View {
        ZStack {
            if isSuccess {
                Image(systemName: "checkmark")
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(Color.white)
                    .contentTransition(.symbolEffect(.replace))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            } else if let date = rejectionDate, isRejected {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    rejectedGlyph(at: timeline.date, failureDate: date)
                }
            } else if isScanning {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    scanningGlyph(at: timeline.date)
                }
            } else {
                // idle · 시작 전 · 금고 잠김/카메라 없음 — 은은한 정적 faceid 글리프.
                Image(systemName: "faceid")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.82))
            }
        }
        .frame(width: 30, height: 30)
        .animation(.spring(response: 0.34, dampingFraction: 0.64), value: isSuccess)
        .animation(.easeInOut(duration: 0.22), value: isScanning)
    }

    // MARK: - 스캔 중 — 회전하는 스캔 링 + faceid 글리프

    private func scanningGlyph(at date: Date) -> some View {
        let t = date.timeIntervalSinceReferenceDate
        let angle = (t * 360.0 / 1.15).truncatingRemainder(dividingBy: 360.0)
        let breath = 0.86 + 0.14 * (0.5 + 0.5 * sin(t * 2 * Double.pi / 1.2))
        return ZStack {
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Color.white.opacity(0.92),
                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .frame(width: 27, height: 27)
                .rotationEffect(.degrees(angle))
            Image(systemName: "faceid")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.white.opacity(breath))
        }
    }

    // MARK: - 불일치·스푸핑 — Apple 레드 + 감쇠 사인 흔들림

    private func rejectedGlyph(at date: Date, failureDate: Date) -> some View {
        let t = date.timeIntervalSince(failureDate)
        let dx = CGFloat(6.5 * exp(-3.8 * t) * sin(2 * Double.pi * 4.2 * t))
        let red = LockScreenAuthFeedback.redAmount(at: date, failureDate: failureDate)
        let glyphColor = LockScreenAuthFeedback.mix(LockScreenAuthFeedback.whiteRGB,
                                                    LockScreenAuthFeedback.appleRedRGB,
                                                    max(0.35, red))
        return ZStack {
            Circle()
                .stroke(LockScreenAuthFeedback.appleRed.opacity(0.55 * red), lineWidth: 1.8)
                .frame(width: 27, height: 27)
            Image(systemName: "faceid")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(glyphColor)
        }
        .offset(x: dx)
        .shadow(color: LockScreenAuthFeedback.appleRed.opacity(0.6 * red), radius: 6)
    }
}

// MARK: - 실험실 미리보기용 글리프 루프

/// 실험실 탭에서 잠금 화면을 띄우지 않고도 Face ID 연출(스캔 → 체크 → 실패)을 눈으로 확인하는 작은 미리보기.
struct FaceIDAnimationPreview: View {
    @State private var phase: Int = 0
    private let timer = Timer.publish(every: 1.9, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 14) {
            previewTile(title: "스캔", stage: .locked, state: .scanning)
            previewTile(title: "일치", stage: .locked, state: .verified)
            previewTile(title: "불일치", stage: .locked, state: .rejected(.mismatch, Date().addingTimeInterval(-0.12)))
        }
        .onReceive(timer) { _ in
            // 불일치 타일의 흔들림을 주기적으로 다시 시작한다.
            phase = (phase + 1) % 3
        }
    }

    private func previewTile(title: String, stage: LockScreenManager.LockPresentation.Stage,
                             state: FaceIDManager.ScanState) -> some View {
        let shown: FaceIDManager.ScanState = {
            if case .rejected(let reason, _) = state {
                return .rejected(reason, Date().addingTimeInterval(-0.05 * Double(phase)))
            }
            return state
        }()
        return VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black)
                FaceIDLockView(stage: stage, state: shown)
            }
            .frame(width: 58, height: 40)
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}
