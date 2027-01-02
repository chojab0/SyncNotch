import SwiftUI
import AppKit
import AVFoundation

// MARK: - v2.6.0 설정 → 실험실 (Labs)

/// 실험실 탭 — Glance풍 **실험실 Face ID (Beta)** 와 보안 안내.
/// - 기본 꺼짐 · 보안 우선("대신에 그래도 보안은 챙겨주자").
/// - 얼굴 등록 시트 · Touch ID로 금고 열기 · 모든 얼굴·비밀번호 데이터 즉시 삭제.
struct LabsSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var faceID: FaceIDManager

    @State private var showEnrollSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            faceIDCard
            faceIDSecurityCard
            faceIDAnimationCard
            hapticQuickCard
        }
        .sheet(isPresented: $showEnrollSheet) {
            FaceIDEnrollmentSheet(faceID: faceID, settings: settings) {
                showEnrollSheet = false
            }
        }
        .onAppear { faceID.refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            faceID.refreshStatus()
        }
    }

    // MARK: - Face ID (Beta) 카드

    private var faceIDCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "실험실 Face ID (Beta) · 웹캠 얼굴 잠금 해제", systemImage: "faceid")
            SettingsToggleRow(
                title: "실험실 Face ID (Beta) · 기본 꺼짐",
                subtitle: "웹캠으로 얼굴을 확인해 잠금 화면을 풀어요. 켜져 있고 얼굴이 등록돼 있을 때만 잠금 화면에서 카메라가 켜지며, 등록 전에는 카메라를 전혀 켜지 않아요.",
                isOn: $settings.faceIDEnabled
            )

            if settings.faceIDEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text("생존 확인 엄격도")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Picker("", selection: $settings.faceIDStrictness) {
                        ForEach(FaceIDStrictness.allCases) { level in
                            Text(level.label).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    SettingsNoteText(settings.faceIDStrictness.detail)
                }

                SettingsInfoRow(label: "등록 상태", value: faceID.hasTemplates
                    ? "얼굴 템플릿 \(max(faceID.templateCount, 1))개 · 로그인 비밀번호 \(faceID.hasPassword ? "암호화 저장됨" : "없음")"
                    : "아직 등록 안 함 — '얼굴 등록…'을 눌러 주세요")
                SettingsInfoRow(label: "금고 상태", value: faceID.vaultUnlocked
                    ? "열림 (이번 앱 세션 동안 메모리에만 보관) · \(faceID.vaultProtectionLabel)"
                    : "잠김 — Touch ID로 금고를 열어야 잠금 화면에서 얼굴을 확인할 수 있어요")
                SettingsInfoRow(label: "카메라 권한", value: faceID.cameraAuthorized ? "허용됨 (온디바이스 처리 전용)" : "허용 안 됨 — 등록할 때 macOS가 물어봐요")
                SettingsInfoRow(label: "손쉬운 사용 권한", value: faceID.accessibilityTrusted
                    ? "허용됨 — 잠금 화면에 비밀번호를 입력(CGEvent)할 수 있어요"
                    : "필요함 — 얼굴 일치 후 비밀번호를 입력하려면 허용이 필요해요")

                HStack(spacing: 8) {
                    SettingsButton(title: "얼굴 등록…", systemImage: "faceid", prominent: true) {
                        faceID.refreshStatus()
                        showEnrollSheet = true
                    }
                    if faceID.hasTemplates && !faceID.vaultUnlocked {
                        SettingsButton(title: "Touch ID로 금고 열기", systemImage: "touchid") {
                            Task { @MainActor in await faceID.unlockVaultWithTouchID() }
                        }
                    }
                    if !faceID.accessibilityTrusted {
                        SettingsButton(title: "손쉬운 사용 권한 요청", systemImage: "hand.raised.fill") {
                            faceID.requestAccessibility()
                        }
                        SettingsButton(title: "권한 설정 열기", systemImage: "gearshape") {
                            faceID.openAccessibilitySettings()
                        }
                    }
                    if !faceID.cameraAuthorized {
                        SettingsButton(title: "카메라 설정 열기", systemImage: "video") {
                            faceID.openCameraSettings()
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    SettingsButton(title: "모든 얼굴·비밀번호 데이터 삭제", systemImage: "trash", prominent: true) {
                        faceID.deleteAllFaceData()
                        faceID.refreshStatus()
                    }
                    Spacer()
                }

                if !faceID.lastMessage.isEmpty {
                    SettingsNoteText("최근 상태: \(faceID.lastMessage)")
                }
                if let reason = faceID.lastRejectReason {
                    SettingsNoteText("마지막 거절 사유: \(reason.label)")
                }
            }
        }
    }

    // MARK: - 정직한 보안 안내 카드

    private var faceIDSecurityCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "Face ID (Beta) 보안 안내 — 정직하게", systemImage: "lock.shield.fill")
            SettingsNoteText("① 100% 온디바이스: 카메라 프레임은 RAM에서 AVFoundation + Vision(VNGenerateImageFeaturePrintRequest · VNDetectFaceLandmarksRequest · VNDetectRectanglesRequest)으로만 분석하고 즉시 버려요. 어떤 이미지도 디스크에 저장하지 않고 어디로도 보내지 않아요.")
            SettingsNoteText("② AES-GCM 암호화 금고: 얼굴 특징점(Feature Print)과 macOS 로그인 비밀번호는 256비트 AES-GCM으로 암호화해 ~/.syncnotch/FaceID/에 0600 권한으로만 저장해요(평문 저장 없음). 열쇠는 macOS 키체인에만 있고 kSecAccessControlBiometryAny(Touch ID) 접근 제어로 잠겨요 — 이 빌드/맥에서 생체 접근 제어가 거부되면 열쇠는 여전히 키체인에 두고 읽기 전에 Touch ID 인증을 반드시 통과하는 앱 수준 게이트로 대체해요.")
            SettingsNoteText("③ 두 겹 생존 확인: 화면·사진 사각 테두리(VNDetectRectanglesRequest)와 평면 반짝임 같은 스푸핑 단서는 거부해요. '강함'에서는 자연스러운 깜빡임(눈 랜드마크 높이 감소) 또 는 고개·코의 미세한 이동 시차 중 최소 하나를 확인해야 해요.")
            SettingsNoteText("④ 솔직한 한계 — Beta: 2D 웹캠이라 인쇄한 사진·화면에 띄운 사진은 생존 확인으로 막지만, 녹화한 영상을 카메라 앞에서 재생하는 리플레이 공격은 완전히 막지 못할 수 있어요. 현관문 열쇠가 아니라 '실험실 편의 기능'으로만 써 주세요. 잠금은 항상 Touch ID·비밀번호도 그대로 쓸 수 있어요.")
            SettingsNoteText("⑤ 잠금 게이트: CoreGraphics 세션 서버가 CGSSessionScreenIsLocked == true라고 알려 줄 때만 CGEvent로 저장된 비밀번호를 입력해요. 잠금 사이클당 딱 1회만 시도하고, 일치·실패·시간 초과(20초) 즉시 카메라를 꺼요. 앱을 다시 켜면 열쇠가 메모리에서 사라져 Touch ID로 금고를 한 번 열어야 해요.")
            SettingsNoteText("⑥ 즉시 삭제: 위의 '모든 얼굴·비밀번호 데이터 삭제' 버튼을 누르면 키체인 열쇠 · 암호문 파일 · 메모리 캐시가 그 즉시 모두 지워져요.")
        }
    }

    private var faceIDAnimationCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "Face ID 연출 미리보기", systemImage: "sparkles")
            FaceIDAnimationPreview()
            SettingsNoteText("잠금 화면 노치 왼쪽 날개는 기존 Apple SF Symbol 자물쇠(lock.fill → lock.open.fill), 오른쪽 날개는 Face ID 글리프예요. 잠금 화면이 열릴 때 두 날개가 알약의 열림 스프링(NotchMotion.expand)과 같은 박자로 하드웨어 노치 안쪽에서 바깥으로 미끄러져 나와요.")
        }
    }

    // MARK: - 햅틱 안내 (v2.6.0 개편)

    private var hapticQuickCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "햅틱 개편 (v2.6.0)", systemImage: "hand.tap.fill")
            SettingsNoteText("트랙패드 햅틱을 2~4ms 단발 임펄스의 짧고 또렷한 '톡' 클릭으로 바꿨어요. 기본 세기는 0.45, 슬라이더 범위는 0.15…0.85로 안전하게 제한해요 — 세기 조절과 테스트는 '일반 → 트랙패드 햅틱'에서 할 수 있어요.")
        }
    }
}

// MARK: - 얼굴 등록 시트 (라이브 카메라 미리보기 + 진행 링 + 다각도 촬영)

/// v2.6.0 — 얼굴 등록 시트: 라이브 카메라 미리보기(저장하지 않음) + 진행 링 + 5방향 안내.
/// Mac 로그인 비밀번호를 입력받아 새 금고 열쇠로 AES-GCM 봉인해 저장한다.
struct FaceIDEnrollmentSheet: View {
    @ObservedObject var faceID: FaceIDManager
    @ObservedObject var settings: SettingsStore
    let onClose: () -> Void

    @State private var password: String = ""
    @State private var didStart = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "faceid")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.syncMint)
                Text("얼굴 등록 — 실험실 Face ID (Beta)")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
            }

            if faceID.isEnrolling {
                enrollingContent
            } else if didStart && faceID.hasTemplates {
                completedContent
            } else {
                startContent
            }

            if !faceID.lastMessage.isEmpty {
                SettingsNoteText("최근 상태: \(faceID.lastMessage)")
            }
            SettingsNoteText("카메라 미리보기와 촬영 프레임은 화면 표시·특징점 추출에만 쓰이고 저장되지 않아요. 로그인 비밀번호는 Touch ID로 잠긴 256비트 열쇠로 AES-GCM 암호화해 로컬 파일(~/.syncnotch/FaceID/)에만 저장해요.")
        }
        .padding(22)
        .frame(width: 500)
        .background(Color(hexValue: 0x12121C))
    }

    // MARK: 1) 시작 전 — 안내 + 비밀번호 입력

    private var startContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsNoteText("다음 5가지 방향으로 얼굴을 보여 주며 특징점(Feature Print)을 모아요: 정면 · 살짝 왼쪽 · 살짝 오른쪽 · 살짝 위 · 살짝 아래.")
            SettingsNoteText("잠금 화면에서 얼굴이 일치하면 저장해 둔 Mac 로그인 비밀번호를 자동으로 입력해 잠금을 풀어요. 비밀번호는 여기서 받아 AES-GCM으로 암호화해 저장하며 평문으로는 절대 남지 않아요.")
            VStack(alignment: .leading, spacing: 6) {
                Text("Mac 로그인 비밀번호")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                SecureField("로그인 비밀번호 (AES-GCM 암호화 저장)", text: $password)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            HStack(spacing: 8) {
                SettingsButton(title: "등록 시작", systemImage: "faceid", prominent: true, enabled: !password.isEmpty) {
                    didStart = true
                    faceID.beginEnrollment(password: password)
                }
                SettingsButton(title: "닫기") {
                    onClose()
                }
                Spacer()
            }
            SettingsNoteText("손쉬운 사용 권한이 없으면 잠금 화면에 비밀번호를 입력할 수 없어 등록을 시작할 수 없어요. 실험실 탭에서 권한을 먼저 허용해 주세요.")
        }
    }

    // MARK: 2) 등록 중 — 라이브 미리보기 + 진행 링

    private var enrollingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                FaceIDCameraPreview(session: faceID.session)
                    .frame(width: 456, height: 256)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .background(Color.black.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)))

                // 얼굴 위치 가이드 타원
                Ellipse()
                    .stroke(Color.syncMint.opacity(0.85), lineWidth: 2)
                    .frame(width: 132, height: 176)
                    .allowsHitTesting(false)

                // 진행 링 (오른쪽 위) — 촬영한 포즈 수 / 전체
                VStack {
                    HStack {
                        Spacer()
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.16), lineWidth: 3.5)
                            Circle()
                                .trim(from: 0, to: max(0.001, min(1, faceID.enrollProgress)))
                                .stroke(Color.syncMint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(.easeOut(duration: 0.25), value: faceID.enrollProgress)
                            Text("\(Int((faceID.enrollProgress * Double(faceID.enrollPoseCount)).rounded()))\n/\(faceID.enrollPoseCount)")
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white)
                        }
                        .frame(width: 44, height: 44)
                        .padding(10)
                    }
                    Spacer()
                }
                .frame(width: 456, height: 256)
            }

            HStack(spacing: 8) {
                Image(systemName: "faceid")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.syncMint)
                Text(faceID.enrollHint.isEmpty ? "얼굴을 카메라 가운데에 맞춰 주세요" : faceID.enrollHint)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Text("\(faceID.enrollPoseIndex + 1) / \(faceID.enrollPoseCount)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(spacing: 8) {
                SettingsButton(title: "지금 촬영", systemImage: "camera.aperture", prominent: true) {
                    faceID.captureEnrollmentPoseNow()
                }
                SettingsButton(title: "등록 취소", systemImage: "xmark") {
                    faceID.cancelEnrollment()
                    didStart = false
                }
                Spacer()
            }
            SettingsNoteText("안내에 맞는 방향이 잡히면 0.3초 뒤에 자동으로 촬영돼요. 자동 판정이 안 맞으면 '지금 촬영'을 눌러 지금 화면을 그 방향 템플릿으로 담아 주세요.")
        }
    }

    // MARK: 3) 완료

    private var completedContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.syncMint)
                Text("얼굴 등록 완료 — 얼굴 템플릿 \(faceID.templateCount)개 · 로그인 비밀번호 암호화 저장됨")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                SettingsButton(title: "다시 등록", systemImage: "arrow.clockwise") {
                    didStart = false
                    password = ""
                }
                SettingsButton(title: "닫기", systemImage: "checkmark", prominent: true) {
                    onClose()
                }
                Spacer()
            }
        }
    }
}

// MARK: - AVCaptureVideoPreviewLayer 래퍼 (등록 화면 라이브 미리보기 — 저장 없음)

final class FaceIDPreviewNSView: NSView {
    override func layout() {
        super.layout()
        layer?.frame = bounds
        if let previewLayer = layer as? AVCaptureVideoPreviewLayer {
            FaceIDPreviewMirroring.apply(to: previewLayer)
        }
    }
}

/// v2.6.2 — Face ID 등록 화면의 셀프카메라 미리보기를 거울 모드로 보여 준다.
/// 미리보기 레이어 연결에만 좌우 반전을 걸고, 인식(등록)에 쓰는 원본 픽셀은 그대로 둔다.
private enum FaceIDPreviewMirroring {
    static func apply(to previewLayer: AVCaptureVideoPreviewLayer) {
        guard let connection = previewLayer.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = true
    }
}

struct FaceIDCameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> FaceIDPreviewNSView {
        let view = FaceIDPreviewNSView()
        view.wantsLayer = true
        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.frame = view.bounds
        view.layer = previewLayer
        FaceIDPreviewMirroring.apply(to: previewLayer)
        return view
    }

    func updateNSView(_ nsView: FaceIDPreviewNSView, context: Context) {
        if let previewLayer = nsView.layer as? AVCaptureVideoPreviewLayer {
            if previewLayer.session !== session {
                previewLayer.session = session
            }
            previewLayer.frame = nsView.bounds
            FaceIDPreviewMirroring.apply(to: previewLayer)
        }
    }
}
