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
    /// v2.6.3 — 잠금 화면 미리보기(Face ID · 듀얼)를 노치에 띄우는 액션.
    var previewBiometric: ((LockScreenManager.PreviewKind) -> Void)? = nil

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
            HStack(spacing: 8) {
                SettingsButton(title: "Face ID 미리보기", systemImage: "faceid") {
                    previewBiometric?(.faceID)
                }
                SettingsButton(title: "듀얼 바이오메트릭 미리보기", systemImage: "touchid") {
                    previewBiometric?(.dual)
                }
                Spacer()
            }
            SettingsNoteText("잠금 화면 노치 왼쪽 날개는 기존 Apple SF Symbol 자물쇠(lock.fill → lock.open.fill), 오른쪽 날개는 Face ID 글리프예요. 실험실 Face ID와 Touch ID를 둘 다 쓸 수 있으면 아이폰 듀오식 듀얼 바이오메트릭(Face ID 브래킷 + Touch ID 지문 소나)으로 보이고, 해제 순간에는 실제로 풀린 방법(Face ID / 지문 / 비밀번호) 쪽으로 정리돼요. 잠금 화면이 열릴 때 두 날개가 알약의 열림 스프링(NotchMotion.expand)과 같은 박자로 하드웨어 노치 안쪽에서 바깥으로 미끄러져 나와요.")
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

// MARK: - 얼굴 등록 시트 (v2.6.3 — Apple HomeView 페이스 등록 절차)

/// v2.6.3 — 얼굴 등록 시트: Apple HomeView의 페이스 등록 절차를 그대로 옮겼다.
/// - 거울 모드 원형 웹캠 미리보기 가운데에 얼굴을 두고, 둘레의 **4개 아크(위·오른쪽·아래·왼쪽)**가 가리키는 방향으로
///   고개를 천천히 움직이면 Vision(yaw/pitch)이 방향을 감지해 그 아크가 흰색 → 애플 그린(`#30D158`)으로 채워지며
///   가벼운 햅틱(`틱`)이 울린다.
/// - 정면(중심) 샘플까지 더해 네 아크가 모두 초록이 되면 빈틈이 닫혀 완전한 초록 원이 되고 체크가 스스로 그려진다.
/// - 방향 감지가 안 되는 카메라거나 6초 안에 방향이 안 잡히면 지금 화면을 그 방향 템플릿으로 자동 저장해 절대 멈추지 않는다.
struct FaceIDEnrollmentSheet: View {
    @ObservedObject var faceID: FaceIDManager
    @ObservedObject var settings: SettingsStore
    let onClose: () -> Void

    @State private var password: String = ""
    @State private var didStart = false
    /// 방향 감지를 시작했고 아직 완료 안내를 기다리는 중인지(취소 시 성공 오판 방지).
    @State private var awaitingSuccess = false
    /// 등록이 막 끝난 순간의 초록 원 + 체크 드로우 연출을 잠깐 보여 준다.
    @State private var showingSuccess = false
    @State private var successDismissWork: DispatchWorkItem?

    static let appleGreenHex: UInt32 = 0x30D158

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
            } else if showingSuccess {
                successContent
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
        .onChange(of: faceID.isEnrolling) { _, enrolling in
            if enrolling {
                showingSuccess = false
            } else if awaitingSuccess && didStart && faceID.hasTemplates {
                // v2.6.3 — 등록 직후 잠깐 초록 원 + 체크 드로우 완료 연출을 보여 준 뒤 완료 화면으로 넘어간다.
                awaitingSuccess = false
                showingSuccess = true
                StrongHapticEngine.shared.thump(kind: .hover)
                successDismissWork?.cancel()
                let work = DispatchWorkItem { showingSuccess = false }
                successDismissWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.7, execute: work)
            }
        }
        .onDisappear {
            successDismissWork?.cancel()
            if faceID.isEnrolling { faceID.cancelEnrollment() }
        }
    }

    // MARK: 1) 시작 전 — 안내 + 비밀번호 입력

    private var startContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsNoteText("Apple HomeView의 페이스 등록처럼, 원형 프레임 안에 얼굴을 두고 고개를 **왼쪽 · 오른쪽 · 위 · 아래**로 천천히 움직여 주세요. 정면 중심 샘플 하나와 네 방향 아크가 하나씩 애플 그린으로 채워지면 등록이 끝나요.")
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
                    awaitingSuccess = true
                    showingSuccess = false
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

    // MARK: 2) 등록 중 — 홈뷰 원형 링 + 4방향 아크

    private var enrollingContent: some View {
        VStack(spacing: 12) {
            HomeViewEnrollmentStage(
                session: faceID.session,
                capturedCount: faceID.enrollCapturedCount,
                currentPoseIndex: faceID.enrollPoseIndex,
                poseCount: faceID.enrollPoseCount
            )
            .frame(maxWidth: .infinity)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "faceid")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.syncMint)
                Text(faceID.enrollHint.isEmpty ? "얼굴을 원 가운데에 맞춰 주세요" : faceID.enrollHint)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("\(min(faceID.enrollPoseIndex + 1, faceID.enrollPoseCount)) / \(faceID.enrollPoseCount)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                SettingsButton(title: "지금 촬영", systemImage: "camera.aperture", prominent: true) {
                    faceID.captureEnrollmentPoseNow()
                }
                SettingsButton(title: "등록 취소", systemImage: "xmark") {
                    awaitingSuccess = false
                    faceID.cancelEnrollment()
                    didStart = false
                }
                Spacer()
            }
            SettingsNoteText("안내한 방향이 잡히면 0.3초 뒤 자동 저장돼요. 6초 안에 안 잡히면 지금 화면을 그 방향으로 대신 저장하고, 방향 감지가 안 되는 카메라는 약 1.6초 만에 넘어가요 — '지금 촬영'을 눌러도 돼요.")
        }
        .onChange(of: faceID.enrollCapturedCount) { old, new in
            // v2.6.3 — 아크가 하나 초록으로 채워질 때마다 짧고 또렷한 '틱' 햅틱.
            if new > old {
                StrongHapticEngine.shared.thump(kind: .scrubTick)
            }
        }
    }

    // MARK: 2-1) 등록 직후 — 아크가 모여 초록 원이 되고 체크 드로우

    private var successContent: some View {
        VStack(spacing: 12) {
            HomeViewEnrollmentSuccessRing()
            Text("얼굴 등록 완료")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
            Text("네 방향 아크가 모두 초록으로 채워졌어요 — 얼굴 템플릿 \(faceID.templateCount)개를 AES-GCM으로 암호화해 저장했어요.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    // MARK: 3) 완료

    private var completedContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color(hexValue: Self.appleGreenHex))
                Text("얼굴 등록 완료 — 얼굴 템플릿 \(faceID.templateCount)개 · 로그인 비밀번호 암호화 저장됨")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                SettingsButton(title: "다시 등록", systemImage: "arrow.clockwise") {
                    didStart = false
                    awaitingSuccess = false
                    showingSuccess = false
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

// MARK: - v2.6.3 Apple HomeView 페이스 등록 화면 (원형 미리보기 + 4방향 아크 링)

/// 거울 모드 원형 웹캠 미리보기 가운데에 얼굴을 두고, 둘레의 네 방향 아크가
/// **흰색(대기) → 호흡하는 흰색(지금 안내 중) → 애플 그린(#30D158, 감지 완료)**으로 채워진다.
/// 정면(중심) 샘플이 저장되면 미리보기 아래에 작은 `✓ 정면` 배지를 띄운다.
struct HomeViewEnrollmentStage: View {
    let session: AVCaptureSession
    /// 지금까지 저장한 포즈 수(0…5 · 정면 → 왼쪽 → 오른쪽 → 위 → 아래 순서).
    let capturedCount: Int
    /// 지금 안내 중인 포즈 인덱스.
    let currentPoseIndex: Int
    let poseCount: Int

    static let greenHex: UInt32 = 0x30D158
    private static let previewDiameter: CGFloat = 212
    private static let ringDiameter: CGFloat = 268
    private static let arcSpan: Double = 58
    private static let arcWidth: CGFloat = 6

    private var green: Color { Color(hexValue: Self.greenHex) }

    /// 포즈는 정면(0) → 왼쪽(1) → 오른쪽(2) → 위(3) → 아래(4) 순서로 저장되므로
    /// `capturedCount`가 포즈 인덱스보다 크면 이미 저장된 것.
    private func isCaptured(_ pose: FaceIDEnrollPose) -> Bool {
        capturedCount > pose.rawValue
    }

    private var currentPose: FaceIDEnrollPose? {
        FaceIDEnrollPose(rawValue: currentPoseIndex)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            // 지금 안내 중인 방향 아크의 호흡 밝기.
            let pulse = 0.70 + 0.26 * (0.5 + 0.5 * sin(t * 2 * Double.pi / 1.35))
            ZStack {
                ZStack {
                    ForEach(FaceIDArcDirection.allCases, id: \.rawValue) { direction in
                        arcView(direction: direction, pulse: pulse)
                    }
                }
                .frame(width: Self.ringDiameter, height: Self.ringDiameter)

                // 거울 모드 원형 웹캠 미리보기 (인식에 쓰는 원본 픽셀은 그대로)
                FaceIDCameraPreview(session: session)
                    .frame(width: Self.previewDiameter, height: Self.previewDiameter)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
                    .background(Circle().fill(Color.black))

                // 정면(중심) 샘플 저장 배지
                if isCaptured(.straight) {
                    VStack {
                        Spacer()
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("정면")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(green)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.62)))
                        .offset(y: 12)
                    }
                }
            }
            .frame(width: Self.ringDiameter, height: Self.ringDiameter)
        }
    }

    private func arcView(direction: FaceIDArcDirection, pulse: Double) -> some View {
        let targetPose = pose(for: direction)
        let captured = targetPose.map { isCaptured($0) } ?? false
        let isTarget = !captured && currentPose?.arcDirection == direction
        let baseOpacity = captured ? 0.10 : (isTarget ? pulse : 0.30)
        return ZStack {
            HomeViewArcShape(centerDegrees: direction.centerDegrees, spanDegrees: Self.arcSpan)
                .stroke(Color.white.opacity(baseOpacity),
                        style: StrokeStyle(lineWidth: Self.arcWidth, lineCap: .round))
            HomeViewArcShape(centerDegrees: direction.centerDegrees, spanDegrees: Self.arcSpan)
                .trim(from: 0, to: captured ? 1 : 0)
                .stroke(green, style: StrokeStyle(lineWidth: Self.arcWidth, lineCap: .round))
                .shadow(color: green.opacity(captured ? 0.55 : 0), radius: 7)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.70), value: captured)
    }

    private func pose(for direction: FaceIDArcDirection) -> FaceIDEnrollPose? {
        switch direction {
        case .top: return .up
        case .right: return .right
        case .bottom: return .down
        case .left: return .left
        }
    }
}

/// 홈뷰 등록 링의 한 방향 아크 — `centerDegrees`(0° = 오른쪽 · 시계 방향) 중심으로 `spanDegrees`만큼 그린다.
struct HomeViewArcShape: Shape {
    var centerDegrees: Double
    var spanDegrees: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(centerDegrees, spanDegrees) }
        set {
            centerDegrees = newValue.first
            spanDegrees = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let radius = min(rect.width, rect.height) / 2 - 3
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY),
                 radius: radius,
                 startAngle: .degrees(centerDegrees - spanDegrees / 2),
                 endAngle: .degrees(centerDegrees + spanDegrees / 2),
                 clockwise: false)
        return p
    }
}

/// v2.6.3 — 홈뷰 등록 완료: 네 아크의 빈틈(58° → 90°)이 닫혀 완전한 초록 원으로 합쳐지고,
/// 살짝 부풀었다 제자리로 돌아오며 체크가 스스로 그려진다(`trim 0 → 1`, 0.42초 easeInOut).
struct HomeViewEnrollmentSuccessRing: View {
    @State private var merged = false
    @State private var checkTrim: CGFloat = 0
    @State private var popped = false

    private let diameter: CGFloat = 268
    private let green = Color(hexValue: 0x30D158)

    var body: some View {
        ZStack {
            ForEach(FaceIDArcDirection.allCases, id: \.rawValue) { direction in
                HomeViewArcShape(centerDegrees: direction.centerDegrees, spanDegrees: merged ? 90 : 58)
                    .stroke(green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .shadow(color: green.opacity(0.55), radius: 7)
            }
            FaceIDCheckShape()
                .trim(from: 0, to: checkTrim)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                .frame(width: 96, height: 96)
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(popped ? 1.0 : 0.94)
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) {
                merged = true
                popped = true
            }
            withAnimation(.easeInOut(duration: 0.42).delay(0.28)) {
                checkTrim = 1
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
