import Foundation
import AVFoundation
import Vision
import CoreImage
import AppKit
import Combine
import CryptoKit
import LocalAuthentication
import ApplicationServices

// MARK: - 공개 타입 (v2.6.0 실험실 Face ID · Beta)

/// v2.6.0 — 실험실 Face ID 생존 확인 엄격도.
enum FaceIDStrictness: String, CaseIterable, Identifiable {
    case normal
    case strong

    var id: String { rawValue }

    var label: String { self == .normal ? "보통" : "강함" }

    var detail: String {
        switch self {
        case .normal:
            return "스푸핑 단서(화면·사진 사각 테두리, 평면 반짝임)만 거부해요. 정면 얼굴이 등록된 특징점과 맞으면 바로 확인해요."
        case .strong:
            return "스푸핑 단서 거부에 더해, 자연스러운 깜빡임(눈 랜드마크 높이 감소) 또는 고개·코의 미세한 이동 시차 중 최소 하나를 확인해야 해요."
        }
    }
}

/// v2.6.0 — 얼굴 확인이 거절된 이유.
enum FaceIDRejectReason: String, Equatable {
    case timeout, noFace, mismatch, spoofRectangle, spoofGlare, livenessMissing
    case notLocked, vaultLocked, accessibility, injectFailed, camera, notEnrolled

    var label: String {
        switch self {
        case .timeout: return "시간 초과 — 얼굴을 찾지 못했어요"
        case .noFace: return "얼굴이 보이지 않아요"
        case .mismatch: return "등록된 얼굴과 달라요"
        case .spoofRectangle: return "화면·사진 테두리가 감지됐어요"
        case .spoofGlare: return "평면 화면 반짝임이 감지됐어요"
        case .livenessMissing: return "생체 확인(깜빡임·시차)을 확인하지 못했어요"
        case .notLocked: return "지금은 화면이 잠겨 있지 않아요"
        case .vaultLocked: return "금고가 잠겨 있어요 — Touch ID로 금고를 열어 주세요"
        case .accessibility: return "손쉬운 사용 권한이 없어 비밀번호를 입력할 수 없어요"
        case .injectFailed: return "잠금 화면에 비밀번호를 입력하지 못했어요"
        case .camera: return "카메라를 사용할 수 없어요"
        case .notEnrolled: return "등록된 얼굴이 없어요"
        }
    }
}

/// v2.6.0 — 얼굴 등록 포즈 5단계.
/// v2.6.3 — Apple HomeView 페이스 등록 절차처럼 안내 문구를 다듬고, Vision 좌표계 부호를 바로잡았다.
enum FaceIDEnrollPose: Int, CaseIterable {
    case straight, left, right, up, down

    var title: String {
        switch self {
        case .straight: return "정면을 봐 주세요"
        case .left: return "고개를 왼쪽으로 천천히 돌려 주세요"
        case .right: return "고개를 오른쪽으로 천천히 돌려 주세요"
        case .up: return "고개를 살짝 위로 들어 주세요"
        case .down: return "고개를 살짝 아래로 숙여 주세요"
        }
    }

    /// 홈뷰 4-아크 링에서 이 포즈가 채우는 방향(화면 기준: 위·오른쪽·아래·왼쪽).
    /// 정면(.straight)은 아크 없음 — 중심 샘플이다.
    var arcDirection: FaceIDArcDirection? {
        switch self {
        case .straight: return nil
        case .up: return .top
        case .right: return .right
        case .down: return .bottom
        case .left: return .left
        }
    }

    /// `VNFaceObservation.yaw` / `pitch`(라디안 · 비거울 `.up` 카메라 프레임)로 포즈 방향을 판정한다.
    ///
    /// Vision 시그니처 기준 (VNObservation.h):
    /// - `yaw`: 양수 = 반시계(이미지 오른쪽으로 코가 향함) → 비거울 프레임에서는 **사용자의 왼쪽**을 봄.
    ///   (거울 미리보기에서는 그대로 화면 왼쪽으로 보인다 — 그래서 화면 방향 = 사용자 방향)
    /// - `pitch`: 양수 = 고개를 숙임(아래) · 음수 = 고개를 들음(위).
    /// v2.6.0의 부호(왼쪽 <= -0.18 · 위 >= 0.10)는 거울 프레임 기준이라 실제 비거울 프레임과 반대였다.
    func matches(yaw: Double, pitch: Double) -> Bool {
        switch self {
        case .straight: return abs(yaw) < 0.20 && abs(pitch) < 0.16
        case .left: return yaw >= 0.18
        case .right: return yaw <= -0.18
        case .up: return pitch <= -0.10
        case .down: return pitch >= 0.10
        }
    }
}

/// v2.6.3 — Apple HomeView 등록 링의 네 방향 아크.
enum FaceIDArcDirection: Int, CaseIterable {
    case top, right, bottom, left

    /// SwiftUI `addArc` 각도(도) — 0° = 오른쪽, 시계 방향 증가.
    var centerDegrees: Double {
        switch self {
        case .top: return -90
        case .right: return 0
        case .bottom: return 90
        case .left: return 180
        }
    }
}

/// v2.6.0 — 실험실 Face ID 동작 상수.
enum FaceIDConstants {
    /// 등록할 포즈 수 (정면 · 왼쪽 · 오른쪽 · 위 · 아래).
    static let poseCount = 5
    /// 등록 템플릿 중 최소 몇 개가 기준 안에 들어와야 일치로 볼지 (5개 중 2개 이상).
    static let requiredAgreements = 2
    /// 특징점 거리(VNFeaturePrintObservation.computeDistance) 기준 — 작을수록 같은 얼굴.
    static let normalMatchDistance: Float = 0.52
    static let strongMatchDistance: Float = 0.44
    /// 잠금 화면 스캔 제한 시간(초) — 넘으면 카메라를 끄고 실패 처리.
    static let scanTimeout: TimeInterval = 20
    /// 등록 시 한 포즈를 유지해야 하는 시간(초).
    static let enrollHoldDuration: TimeInterval = 0.30
    /// v2.6.3 — 방향 판정이 이 시간(초) 안에 안 잡히면 지금 보이는 얼굴을 그 방향 템플릿으로 자동 저장하고 넘어간다.
    /// (등록이 어떤 이유로도 멈추지 않게 하는 안전장치)
    static let enrollPoseFallbackDuration: TimeInterval = 6.0
    /// v2.6.3 — 카메라 프레임에 yaw/pitch 자체가 없을 때의 빠른 대체 저장 시간(초).
    static let enrollPoseSensorlessFallbackDuration: TimeInterval = 1.6
    /// 화면에서 얼굴 상자가 차지해야 하는 최소 면적 비율.
    static let minFaceAreaRatio: CGFloat = 0.04
    /// 평면 반짝임 판정: 이 밝기(0…1) 이상 픽셀 비율이 `glareFractionLimit`을 넘고
    /// 평균 밝기 기울기가 `glareFlatGradientLimit` 이하이면 화면·사진 반사로 본다.
    static let glareLumaThreshold: Double = 0.92
    static let glareFractionLimit: Double = 0.30
    static let glareFlatGradientLimit: Double = 0.035
    /// 강함 모드에서 코 위치의 프레임 간 흔들림 범위(얼굴 상자 대비 비율)가 이 값 이상이면 시차 확인.
    static let parallaxThreshold: Double = 0.035
}

// MARK: - 프레임 분석기 (Vision · 전부 메모리에서만 처리)

/// v2.6.0 — 카메라 프레임 한 장을 Vision으로 분석한다. **프레임은 RAM에서만 처리되고 즉시 버려진다**
/// (어떤 이미지도 디스크·네트워크로 나가지 않는다).
final class FaceIDFrameAnalyzer {
    struct FrameResult {
        var faceDetected = false
        var faceBox: CGRect = .zero
        var yaw: Double = 0
        var pitch: Double = 0
        /// v2.6.3 — 이 프레임에 머리 방향(yaw/pitch)이 실제로 계산됐는지.
        var yawAvailable = false
        var pitchAvailable = false
        var featurePrint: VNFeaturePrintObservation?
        var eyeAspect: Double?
        var noseX: Double?
        var rectangleBorder = false
        var flatGlare = false
    }

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let faceRequest = VNDetectFaceLandmarksRequest()
    private let rectangleRequest = VNDetectRectanglesRequest()
    private let featureRequest = VNGenerateImageFeaturePrintRequest()

    // 생체 확인(강함) 단서 — 깜빡임 · 시차 추적 상태
    private var blinkBaseline: Double = 0
    private var eyeClosing = false
    private(set) var blinkCount = 0
    private var noseSamples: [Double] = []

    var parallaxRange: Double {
        guard let mn = noseSamples.min(), let mx = noseSamples.max() else { return 0 }
        return mx - mn
    }

    init() {
        rectangleRequest.maximumObservations = 4
        rectangleRequest.minimumConfidence = 0.6
        rectangleRequest.minimumAspectRatio = 0.25
        rectangleRequest.minimumSize = 0.2
        rectangleRequest.quadratureTolerance = 25
    }

    func resetLiveness() {
        blinkBaseline = 0
        eyeClosing = false
        blinkCount = 0
        noseSamples.removeAll()
    }

    func analyze(pixelBuffer: CVPixelBuffer, needFeaturePrint: Bool, detectRectangles: Bool) -> FrameResult {
        var result = FrameResult()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        var requests: [VNRequest] = [faceRequest]
        if detectRectangles { requests.append(rectangleRequest) }
        do {
            try handler.perform(requests)
        } catch {
            return result
        }
        let faces = (faceRequest.results ?? []).compactMap { $0 as? VNFaceObservation }
        guard let face = faces.max(by: {
            $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
        }) else {
            return result
        }
        let box = face.boundingBox
        guard box.width * box.height >= FaceIDConstants.minFaceAreaRatio else { return result }
        result.faceDetected = true
        result.faceBox = box
        result.yaw = face.yaw?.doubleValue ?? 0
        result.pitch = face.pitch?.doubleValue ?? 0
        result.yawAvailable = face.yaw != nil
        result.pitchAvailable = face.pitch != nil
        result.eyeAspect = eyeAspectRatio(face.landmarks)
        result.noseX = noseOffsetX(face.landmarks)

        // 깜빡임 추적 — 눈 랜드마크의 높이/너비 비율(EAR)이 기준선보다 62% 아래로 내려갔다가
        // 다시 80% 위로 돌아오면 자연스러운 깜빡임 1회.
        if let ear = result.eyeAspect {
            if blinkBaseline <= 0.0001 { blinkBaseline = ear }
            if ear > blinkBaseline {
                blinkBaseline = blinkBaseline * 0.9 + ear * 0.1
            } else if ear < blinkBaseline * 0.62 {
                eyeClosing = true
            } else if eyeClosing, ear > blinkBaseline * 0.80 {
                eyeClosing = false
                blinkCount += 1
            }
        }
        if let nx = result.noseX {
            noseSamples.append(nx)
            if noseSamples.count > 60 { noseSamples.removeFirst(noseSamples.count - 60) }
        }

        if detectRectangles {
            let rects = (rectangleRequest.results ?? []).compactMap { $0 as? VNRectangleObservation }
            let faceArea = box.width * box.height
            for rect in rects {
                let inter = box.intersection(rect.boundingBox)
                if inter.isNull { continue }
                let interArea = inter.width * inter.height
                let rectArea = rect.boundingBox.width * rect.boundingBox.height
                // 얼굴을 둘러싼 더 큰 사각형(태블릿·인화지·화면 테두리)이 얼굴의 절반 넘게 겹치면 스푸핑 단서.
                if rectArea > faceArea * 1.45 && interArea > faceArea * 0.45 {
                    result.rectangleBorder = true
                    break
                }
            }
            result.flatGlare = glareCheck(pixelBuffer: pixelBuffer, faceBox: box)
        }

        if needFeaturePrint {
            result.featurePrint = featurePrint(from: pixelBuffer, faceBox: box)
        }
        return result
    }

    // MARK: 눈 EAR · 코 위치

    private func eyeAspectRatio(_ landmarks: VNFaceLandmarks2D?) -> Double? {
        guard let landmarks = landmarks else { return nil }
        let regions = [landmarks.leftEye, landmarks.rightEye].compactMap { $0 }
        guard !regions.isEmpty else { return nil }
        var ratios: [Double] = []
        for region in regions {
            let pts = region.normalizedPoints
            guard pts.count >= 2 else { continue }
            let xs = pts.map { Double($0.x) }
            let ys = pts.map { Double($0.y) }
            let w = (xs.max() ?? 0) - (xs.min() ?? 0)
            let h = (ys.max() ?? 0) - (ys.min() ?? 0)
            guard w > 0.001 else { continue }
            ratios.append(h / w)
        }
        guard !ratios.isEmpty else { return nil }
        return ratios.reduce(0, +) / Double(ratios.count)
    }

    private func noseOffsetX(_ landmarks: VNFaceLandmarks2D?) -> Double? {
        guard let nose = landmarks?.nose else { return nil }
        let pts = nose.normalizedPoints
        guard !pts.isEmpty else { return nil }
        let cx = pts.map { Double($0.x) }.reduce(0, +) / Double(pts.count)
        return cx
    }

    // MARK: 평면 반짝임 (화면·사진 스푸핑 단서)

    private func glareCheck(pixelBuffer: CVPixelBuffer, faceBox: CGRect) -> Bool {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return false }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        guard pixelFormat == kCVPixelFormatType_32BGRA || pixelFormat == kCVPixelFormatType_32ARGB else { return false }
        let buffer = base.assumingMemoryBound(to: UInt8.self)
        // Vision 정규화 bbox(원점 왼쪽 아래) → 메모리 좌표(원점 왼쪽 위, BGRA 행 순서)
        let x0 = Int(max(0, faceBox.minX) * CGFloat(width))
        let x1 = Int(min(1, faceBox.maxX) * CGFloat(width))
        let y0 = Int((1 - min(1, faceBox.maxY)) * CGFloat(height))
        let y1 = Int((1 - max(0, faceBox.minY)) * CGFloat(height))
        guard x1 > x0 + 8, y1 > y0 + 8 else { return false }
        let step = max(2, (x1 - x0) / 32)
        var samples = 0
        var bright = 0
        var gradSum = 0.0
        var y = y0
        while y < y1 {
            var prevLuma = -1.0
            var x = x0
            while x < x1 {
                let idx = y * bytesPerRow + x * 4
                let b = Double(buffer[idx]) / 255.0
                let g = Double(buffer[idx + 1]) / 255.0
                let r = Double(buffer[idx + 2]) / 255.0
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                samples += 1
                if luma >= FaceIDConstants.glareLumaThreshold { bright += 1 }
                if prevLuma >= 0 { gradSum += abs(luma - prevLuma) }
                prevLuma = luma
                x += step
            }
            y += step
        }
        guard samples > 0 else { return false }
        let fraction = Double(bright) / Double(samples)
        let gradient = gradSum / Double(samples)
        // 얼굴 영역 대부분이 하얗게 타 버렸는데(반사) 픽셀 변화가 거의 없는 평면 → 화면/사진으로 판단.
        return fraction >= FaceIDConstants.glareFractionLimit && gradient <= FaceIDConstants.glareFlatGradientLimit
    }

    // MARK: 특징점 (얼굴 영역 잘라서 VNGenerateImageFeaturePrintRequest)

    private func featurePrint(from pixelBuffer: CVPixelBuffer, faceBox: CGRect) -> VNFeaturePrintObservation? {
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ci.extent
        let w = extent.width
        let h = extent.height
        guard w > 1, h > 1 else { return nil }
        let raw = CGRect(x: faceBox.minX * w, y: faceBox.minY * h,
                         width: faceBox.width * w, height: faceBox.height * h)
        let expanded = raw.insetBy(dx: -raw.width * 0.12, dy: -raw.height * 0.12)
            .intersection(CGRect(origin: .zero, size: extent.size))
        guard expanded.width > 24, expanded.height > 24 else { return nil }
        let cropped = ci.cropped(to: expanded)
            .transformed(by: CGAffineTransform(translationX: -expanded.minX, y: -expanded.minY))
        guard let cg = ciContext.createCGImage(cropped, from: CGRect(origin: .zero, size: expanded.size)) else {
            return nil
        }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([featureRequest])
            return featureRequest.results?.first as? VNFeaturePrintObservation
        } catch {
            return nil
        }
    }

    /// 등록 화면의 라이브 미리보기용 이미지 (화면에 그리기만 하고 저장하지 않는다).
    func makePreviewImage(pixelBuffer: CVPixelBuffer) -> NSImage? {
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cg = ciContext.createCGImage(ci, from: ci.extent) else { return nil }
        let size = NSSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        return NSImage(cgImage: cg, size: size)
    }
}

// MARK: - Vision 엔진 (전용 큐에서 동작하는 평범한 클래스)

/// v2.6.0 — 스캔·등록 상태 기계. 모든 메서드는 `FaceIDManager.visionQueue`에서만 호출한다.
/// 결과는 `onEvent`로 전달하고, 관리자가 메인 액터로 옮겨 UI 상태를 갱신한다.
final class FaceIDEngine {
    enum Event {
        case scanning
        case scanProgress(Double)
        case verified
        case rejected(FaceIDRejectReason)
        case enrollPose(Int, String)
        case enrollCaptured(count: Int)
        case enrollCompleted([Data])
        case preview(NSImage)
        /// v2.6.3 — 등록 중 안내 문구 갱신(얼굴이 안 보일 때 · 방향 감지 불가 등).
        case enrollHint(String)
    }

    private enum Mode { case idle, scanning, enrolling }

    var onEvent: ((Event) -> Void)?

    private let analyzer = FaceIDFrameAnalyzer()
    private var mode: Mode = .idle

    // 스캔
    private var templates: [VNFeaturePrintObservation] = []
    private var strictness: FaceIDStrictness = .normal
    private var scanStartedAt = Date()
    private var scanDone = true
    private var sawFace = false
    private var matchedOnce = false
    private var lastProgressAt: TimeInterval = 0

    // 등록
    private var poses: [FaceIDEnrollPose] = FaceIDEnrollPose.allCases
    private var poseIndex = 0
    private var holdStart: Date?
    private var capturedArchives: [Data] = []
    private var manualCapture = false
    private var enrollDone = false
    private var lastPreviewAt: TimeInterval = 0
    private var lastEnrollAnalyzeAt: TimeInterval = 0
    /// v2.6.3 — 현재 포즈를 안내하기 시작한 시각 · 마지막으로 보낸 안내 문구.
    private var poseStartedAt = Date()
    private var lastHintText = ""

    // MARK: 제어

    func updateStrictness(_ value: FaceIDStrictness) {
        strictness = value
    }

    func beginScan(templates: [VNFeaturePrintObservation], strictness: FaceIDStrictness) {
        self.templates = templates
        self.strictness = strictness
        analyzer.resetLiveness()
        scanStartedAt = Date()
        scanDone = templates.isEmpty
        sawFace = false
        matchedOnce = false
        lastProgressAt = 0
        if templates.isEmpty {
            mode = .idle
        } else {
            mode = .scanning
            onEvent?(.scanning)
        }
    }

    func beginEnrollment() {
        analyzer.resetLiveness()
        poses = FaceIDEnrollPose.allCases
        poseIndex = 0
        holdStart = nil
        capturedArchives = []
        manualCapture = false
        enrollDone = false
        lastPreviewAt = 0
        lastEnrollAnalyzeAt = 0
        poseStartedAt = Date()
        lastHintText = ""
        mode = .enrolling
        if let first = poses.first {
            onEvent?(.enrollPose(0, first.title))
        }
    }

    func requestManualCapture() {
        manualCapture = true
    }

    func stop() {
        mode = .idle
        scanDone = true
        enrollDone = true
    }

    // MARK: 프레임 처리

    func process(pixelBuffer: CVPixelBuffer) {
        switch mode {
        case .idle:
            return
        case .scanning:
            processScan(pixelBuffer)
        case .enrolling:
            processEnrollment(pixelBuffer)
        }
    }

    private func processScan(_ pixelBuffer: CVPixelBuffer) {
        guard !scanDone else { return }
        let now = Date()
        if now.timeIntervalSince(scanStartedAt) > FaceIDConstants.scanTimeout {
            let reason: FaceIDRejectReason = !sawFace ? .noFace : (matchedOnce ? .livenessMissing : .mismatch)
            finishScan(.rejected(reason))
            return
        }
        let result = analyzer.analyze(pixelBuffer: pixelBuffer, needFeaturePrint: true, detectRectangles: true)
        guard result.faceDetected else {
            publishScanProgress(now, fraction: 0)
            return
        }
        sawFace = true
        // 1) 거부 단서 — 화면/사진 사각 테두리 · 평면 반짝임
        if result.rectangleBorder {
            finishScan(.rejected(.spoofRectangle))
            return
        }
        if result.flatGlare {
            finishScan(.rejected(.spoofGlare))
            return
        }
        // 2) 특징점 거리 비교
        var matched = false
        if let fp = result.featurePrint, !templates.isEmpty {
            var distances: [Float] = []
            for template in templates {
                var distance: Float = 0
                if (try? fp.computeDistance(&distance, to: template)) != nil {
                    distances.append(distance)
                }
            }
            distances.sort()
            let threshold = strictness == .normal
                ? FaceIDConstants.normalMatchDistance
                : FaceIDConstants.strongMatchDistance
            let near = distances.filter { $0 <= threshold }
            let topCount = min(2, distances.count)
            let bestAvg = distances.prefix(topCount).reduce(0, +) / Float(max(1, topCount))
            matched = near.count >= FaceIDConstants.requiredAgreements && bestAvg <= threshold * 1.08
        }
        if matched { matchedOnce = true }
        // 3) 확인 단서 (강함): 자연스러운 깜빡임 또는 고개·코의 미세한 이동 시차 중 최소 하나
        let livenessOK: Bool
        if strictness == .strong {
            livenessOK = analyzer.blinkCount > 0 || analyzer.parallaxRange >= FaceIDConstants.parallaxThreshold
        } else {
            livenessOK = true
        }
        if matched && livenessOK {
            finishScan(.verified)
        } else {
            publishScanProgress(now, fraction: matched ? 0.6 : 0)
        }
    }

    private func publishScanProgress(_ now: Date, fraction: Double) {
        let t = now.timeIntervalSinceReferenceDate
        guard t - lastProgressAt >= 0.2 else { return }
        lastProgressAt = t
        onEvent?(.scanProgress(fraction))
    }

    private func finishScan(_ event: Event) {
        guard !scanDone else { return }
        scanDone = true
        mode = .idle
        onEvent?(event)
    }

    private func processEnrollment(_ pixelBuffer: CVPixelBuffer) {
        guard !enrollDone, poseIndex < poses.count else { return }
        let now = Date()
        let stamp = now.timeIntervalSinceReferenceDate
        // 라이브 미리보기 — 약 12fps (RAM 안에서 화면 표시용으로만)
        if stamp - lastPreviewAt >= 1.0 / 12.0, let image = analyzer.makePreviewImage(pixelBuffer: pixelBuffer) {
            lastPreviewAt = stamp
            onEvent?(.preview(image))
        }
        // 분석은 약 14fps로 제한한다.
        guard stamp - lastEnrollAnalyzeAt >= 0.07 else { return }
        lastEnrollAnalyzeAt = stamp

        let result = analyzer.analyze(pixelBuffer: pixelBuffer, needFeaturePrint: true, detectRectangles: false)
        let pose = poses[poseIndex]
        guard result.faceDetected else {
            holdStart = nil
            manualCapture = false
            emitHint("얼굴이 보이지 않아요 — 얼굴을 원 안에 맞춰 주세요")
            return
        }
        let matchesPose = pose.matches(yaw: result.yaw, pitch: result.pitch)
        // v2.6.3 — 방향 감지(yaw/pitch)가 이 카메라에서 아예 비어 있으면 기다리지 않고 빠르게 대체 저장한다.
        let needsYaw = pose == .left || pose == .right
        let needsPitch = pose == .up || pose == .down
        let sensorless = (needsYaw && !result.yawAvailable) || (needsPitch && !result.pitchAvailable)
        var shouldCapture = manualCapture
        var usedFallback = false
        if !shouldCapture {
            if matchesPose {
                if holdStart == nil { holdStart = now }
                if now.timeIntervalSince(holdStart ?? now) >= FaceIDConstants.enrollHoldDuration {
                    shouldCapture = true
                }
            } else {
                holdStart = nil
                let fallbackDelay = sensorless
                    ? FaceIDConstants.enrollPoseSensorlessFallbackDuration
                    : FaceIDConstants.enrollPoseFallbackDuration
                if now.timeIntervalSince(poseStartedAt) >= fallbackDelay {
                    // 일정 시간 안에 방향이 안 잡혀도 등록이 멈추지 않게 지금 얼굴을 그 방향 템플릿으로 저장한다.
                    shouldCapture = true
                    usedFallback = true
                }
            }
        }
        if !shouldCapture {
            if sensorless {
                emitHint("이 카메라에서는 방향 감지가 안 돼요 — 잠시 뒤 지금 화면을 이 방향 템플릿으로 저장할게요")
            } else if pose != .straight && now.timeIntervalSince(poseStartedAt) >= 2.4 {
                emitHint("\(pose.title) · 조금 더 크게 움직여 주세요 (또는 '지금 촬영')")
            } else {
                emitHint(pose.title)
            }
        }
        manualCapture = false
        guard shouldCapture, let fp = result.featurePrint else { return }
        guard let archived = try? NSKeyedArchiver.archivedData(withRootObject: fp, requiringSecureCoding: true) else {
            return
        }
        if usedFallback {
            AppLogger.shared.log("FaceID: 등록 \(pose.title) — 방향 판정 대신 현재 프레임으로 자동 저장")
        }
        capturedArchives.append(archived)
        onEvent?(.enrollCaptured(count: capturedArchives.count))
        poseIndex += 1
        holdStart = nil
        poseStartedAt = now
        lastHintText = ""
        if poseIndex >= poses.count {
            enrollDone = true
            mode = .idle
            onEvent?(.enrollCompleted(capturedArchives))
        } else {
            onEvent?(.enrollPose(poseIndex, poses[poseIndex].title))
        }
    }

    /// v2.6.3 — 같은 안내 문구를 반복 전송하지 않고 바뀌었을 때만 보낸다.
    private func emitHint(_ text: String) {
        guard text != lastHintText else { return }
        lastHintText = text
        onEvent?(.enrollHint(text))
    }
}

// MARK: - 카메라 프레임 브리지 (AVCaptureVideoDataOutput delegate)

private final class FaceIDCaptureBridge: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer) -> Void)?

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixelBuffer)
    }
}

// MARK: - 실험실 Face ID 관리자 (Beta)

/// v2.6.0 — Glance풍 **실험실 Face ID (Beta)** — 보안 우선 · 기본 꺼짐.
///
/// - **100% 온디바이스**: `AVFoundation` 카메라 프레임은 RAM에서 `Vision`
///   (`VNGenerateImageFeaturePrintRequest` · `VNDetectFaceLandmarksRequest` · `VNDetectRectanglesRequest`)으로만
///   분석하고 즉시 버린다. **어떤 이미지도 디스크에 저장하거나 어디로도 보내지 않는다.**
/// - 얼굴 특징점과 macOS 로그인 비밀번호는 `FaceIDKeychainStore`의 **AES-GCM**(Touch ID로 잠긴 256비트 키체인 열쇠)으로
///   암호화해 저장한다 (평문 저장 없음).
/// - **두 겹 생존 확인** (엄격도: 보통/강함):
///   거부 단서 = 화면·사진 사각 테두리(`VNDetectRectanglesRequest`), 평면 반짝임(글레어 분석).
///   확인 단서(강함) = 자연스러운 깜빡임(눈 EAR 하강) 또는 고개·코의 미세한 이동 시차 중 1개 이상.
/// - **권위 있는 잠금 게이트**: `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"] == true`일 때만
///   `CGEvent`로 비밀번호를 주입한다. **잠금 사이클당 1회**만 시도하고, 일치·실패·시간 초과 즉시 카메라를 끈다.
/// - 정직한 Beta 한계: 2D 웹캠이라 인쇄 사진·화면 사진은 생존 확인으로 막지만, **녹화 영상 재생(replay)** 은
///   완전히 막지 못할 수 있다. 실험실의 `모든 얼굴·비밀번호 데이터 삭제` 버튼으로 언제든 즉시 지울 수 있다.
@MainActor
final class FaceIDManager: NSObject, ObservableObject {
    static let shared = FaceIDManager()

    enum ScanState: Equatable {
        case idle
        case scanning
        case verified
        case rejected(FaceIDRejectReason, Date)
        case unavailable(FaceIDRejectReason)
    }

    nonisolated static let templateCountKey = "faceIDTemplateCount.v1"

    // MARK: UI 상태

    @Published private(set) var state: ScanState = .idle
    @Published private(set) var hasTemplates: Bool = FaceIDKeychainStore.shared.hasTemplates
    @Published private(set) var hasPassword: Bool = FaceIDKeychainStore.shared.hasPassword
    @Published private(set) var templateCount: Int = UserDefaults.standard.integer(forKey: templateCountKey)
    @Published private(set) var vaultUnlocked: Bool = FaceIDKeychainStore.shared.isVaultUnlocked
    @Published private(set) var vaultProtectionLabel: String = FaceIDKeychainStore.shared.protectionModeLabel
    @Published private(set) var cameraAuthorized: Bool = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    @Published private(set) var accessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published private(set) var isEnrolling = false
    @Published private(set) var enrollPoseIndex: Int = 0
    @Published private(set) var enrollPoseCount: Int = FaceIDEnrollPose.allCases.count
    @Published private(set) var enrollProgress: Double = 0
    /// v2.6.3 — 지금까지 저장한 포즈 수(정면→왼쪽→오른쪽→위→아래 순서). 홈뷰 4-아크 링이 이 값으로 초록불을 켠다.
    @Published private(set) var enrollCapturedCount: Int = 0
    @Published private(set) var enrollHint: String = ""
    @Published private(set) var previewImage: NSImage?
    @Published private(set) var lastMessage: String = ""
    @Published private(set) var lastRejectReason: FaceIDRejectReason?

    // MARK: 내부

    private let store = FaceIDKeychainStore.shared
    private let engine = FaceIDEngine()
    private let bridge = FaceIDCaptureBridge()
    let session = AVCaptureSession()

    private var settings: SettingsStore?
    private weak var locks: LockScreenManager?
    private var cancellables = Set<AnyCancellable>()

    private let sessionQueue = DispatchQueue(label: "com.chojab.syncnotch.faceid.session")
    private let visionQueue = DispatchQueue(label: "com.chojab.syncnotch.faceid.vision")

    private var isSessionConfigured = false
    private var isCaptureRunning = false
    /// 잠금 사이클당 1회 가드.
    private var attemptedThisLockCycle = false
    /// 등록 중 입력받아 둔 로그인 비밀번호 (등록 완료 시 즉시 AES-GCM 봉인 후 메모리에서 지운다).
    private var pendingEnrollPassword = ""

    // MARK: - 설정

    func configure(settings: SettingsStore, locks: LockScreenManager) {
        self.settings = settings
        self.locks = locks
        refreshStatus()

        let engine = self.engine
        let queue = self.visionQueue
        engine.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        bridge.onFrame = { pixelBuffer in
            queue.async { engine.process(pixelBuffer: pixelBuffer) }
        }

        settings.$faceIDEnabled.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if !on {
                    self.stopEverything()
                    self.store.lockVault()
                    self.vaultUnlocked = false
                }
                self.refreshStatus()
            }
        }.store(in: &cancellables)

        settings.$faceIDStrictness.receive(on: RunLoop.main).sink { [weak self] value in
            guard let self = self else { return }
            let engine = self.engine
            self.visionQueue.async { engine.updateStrictness(value) }
        }.store(in: &cancellables)

        // 잠금 상태 감시 — 실제 잠금(.locked · 미리보기 아님)이 시작되면 한 잠금 사이클에 한 번만 얼굴 스캔을 시작한다.
        // v2.6.3 — LockScreenManager가 해제 방법(얼굴/지문/비밀번호)을 가릴 수 있게 한다.
        //  · externalUnlockHandler: 지문·비밀번호로 풀린 순간 즉시 웹캠 얼굴 스캔 취소
        locks.externalUnlockHandler = { [weak self] in
            Task { @MainActor [weak self] in self?.handleExternalUnlock() }
        }
        locks.$isLocked.receive(on: RunLoop.main).sink { [weak self] locked in
            guard let self = self else { return }
            if !locked {
                // 해제되면 스캔·카메라를 즉시 멈춘다 (연출 체크는 LockScreenNotchView가 stage로 계속 그린다).
                self.cancelScan()
            } else {
                self.attemptedThisLockCycle = false
                self.scheduleScanIfNeeded()
            }
        }.store(in: &cancellables)

        locks.$presentation.receive(on: RunLoop.main).sink { [weak self] pres in
            guard let self = self else { return }
            if pres == nil {
                self.cancelScan()
                if case .verified = self.state { self.state = .idle }
            } else if pres?.stage == .locked, pres?.isPreview == false {
                self.scheduleScanIfNeeded()
            }
        }.store(in: &cancellables)
    }

    func shutdown() {
        isEnrolling = false
        previewImage = nil
        stopCapture()
        let engine = self.engine
        visionQueue.async { engine.stop() }
        store.lockVault()
    }

    func refreshStatus() {
        hasTemplates = store.hasTemplates
        hasPassword = store.hasPassword
        templateCount = hasTemplates ? max(templateCount, UserDefaults.standard.integer(forKey: Self.templateCountKey)) : 0
        vaultUnlocked = store.isVaultUnlocked
        vaultProtectionLabel = store.protectionModeLabel
        cameraAuthorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        accessibilityTrusted = AXIsProcessTrusted()
    }

    // MARK: - 권한

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshStatus()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openCameraSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - 금고 (Touch ID)

    /// 실험실에서 'Touch ID로 금고 열기' — 이번 세션 동안 얼굴 잠금 해제에 쓸 열쇠를 메모리에 올린다.
    func unlockVaultWithTouchID() async {
        guard store.hasVaultKey else {
            lastMessage = "금고 열쇠가 없어요 — 먼저 얼굴 등록을 해 주세요."
            vaultUnlocked = false
            return
        }
        do {
            _ = try await store.unlockVault(reason: "SyncNotch 실험실 얼굴 잠금 금고를 열려고 합니다")
            vaultUnlocked = true
            vaultProtectionLabel = store.protectionModeLabel
            lastMessage = "금고를 열었어요 — 이번 앱 세션 동안 얼굴로 잠금을 풀 수 있어요."
        } catch {
            vaultUnlocked = false
            lastMessage = "Touch ID 확인을 통과하지 못했어요: \(error.localizedDescription)"
        }
    }

    // MARK: - 모든 얼굴·비밀번호 데이터 즉시 삭제

    func deleteAllFaceData() {
        flushEverything()
        store.deleteAll()
        hasTemplates = false
        hasPassword = false
        templateCount = 0
        vaultUnlocked = false
        state = .idle
        lastRejectReason = nil
        previewImage = nil
        isEnrolling = false
        enrollProgress = 0
        enrollCapturedCount = 0
        enrollHint = ""
        lastMessage = "모든 얼굴·비밀번호 데이터를 즉시 삭제했어요. (키체인 열쇠 · 암호문 파일 · 메모리 캐시)"
        AppLogger.shared.log("FaceID: 모든 얼굴 템플릿·비밀번호·키체인 열쇠 삭제")
    }

    // MARK: - 얼굴 등록

    /// 등록 시작 — Mac 로그인 비밀번호를 받아 새 금고 열쇠를 만들고 카메라 등록을 시작한다.
    /// 비밀번호는 등록이 끝나면 곧바로 AES-GCM으로 봉인해 저장하고 메모리에서도 지운다.
    func beginEnrollment(password: String) {
        guard let settings = settings else { return }
        guard settings.faceIDEnabled else {
            lastMessage = "먼저 '실험실 Face ID'를 켜 주세요."
            return
        }
        guard !password.isEmpty else {
            lastMessage = "Mac 로그인 비밀번호를 입력해 주세요."
            return
        }
        guard AXIsProcessTrusted() else {
            accessibilityTrusted = false
            lastMessage = "손쉬운 사용 권한이 필요해요 — 비밀번호를 잠금 화면에 입력하려면 권한을 허용해 주세요."
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startEnrollmentFlow(password: password)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.cameraAuthorized = granted
                    if granted {
                        self.startEnrollmentFlow(password: password)
                    } else {
                        self.lastMessage = "카메라 권한이 필요해요 — 시스템 설정에서 SyncNotch 카메라를 허용해 주세요."
                    }
                }
            }
        default:
            cameraAuthorized = false
            lastMessage = "카메라 권한이 꺼져 있어요 — 시스템 설정 → 개인정보 보호 및 보안 → 카메라에서 SyncNotch를 허용해 주세요."
        }
    }

    private func startEnrollmentFlow(password: String) {
        // 등록 전에 금고를 새 256비트 열쇠로 잠근다 — 키체인에만 저장 (kSecAccessControlBiometryAny 우선).
        do {
            try store.createAndCacheVaultKey()
        } catch {
            lastMessage = "금고 열쇠를 만들지 못했어요: \(error.localizedDescription)"
            return
        }
        vaultUnlocked = true
        vaultProtectionLabel = store.protectionModeLabel
        pendingEnrollPassword = password
        isEnrolling = true
        enrollPoseIndex = 0
        enrollCapturedCount = 0
        enrollProgress = 0
        enrollHint = FaceIDEnrollPose.straight.title
        previewImage = nil
        state = .idle
        startCapture()
        let engine = self.engine
        visionQueue.async { engine.beginEnrollment() }
        lastMessage = "얼굴 등록을 시작했어요 — 안내에 따라 5가지 방향을 차례로 보여 주세요."
    }

    /// 현재 프레임을 지금 바로 등록 템플릿으로 촬영한다 (자동 포즈 판정이 안 맞을 때의 수동 버튼).
    func captureEnrollmentPoseNow() {
        let engine = self.engine
        visionQueue.async { engine.requestManualCapture() }
    }

    func cancelEnrollment() {
        pendingEnrollPassword = ""
        isEnrolling = false
        previewImage = nil
        enrollHint = ""
        enrollProgress = 0
        enrollCapturedCount = 0
        stopCapture()
        let engine = self.engine
        visionQueue.async { engine.stop() }
        lastMessage = "얼굴 등록을 취소했어요."
    }

    private func finishEnrollment(archived: [Data]) {
        guard archived.count >= 3 else {
            pendingEnrollPassword = ""
            isEnrolling = false
            previewImage = nil
            stopCapture()
            let engine = self.engine
            visionQueue.async { engine.stop() }
            lastMessage = "얼굴 촬영이 부족해요 — 다시 시도해 주세요."
            return
        }
        do {
            try store.saveTemplates(archived)
            try store.savePassword(pendingEnrollPassword)
            pendingEnrollPassword = ""
            hasTemplates = true
            hasPassword = true
            templateCount = archived.count
            UserDefaults.standard.set(archived.count, forKey: Self.templateCountKey)
            enrollProgress = 1
            isEnrolling = false
            previewImage = nil
            lastMessage = "얼굴 등록 완료 — 얼굴 템플릿 \(archived.count)개와 로그인 비밀번호를 AES-GCM으로 암호화해 저장했어요."
            AppLogger.shared.log("FaceID: 등록 완료 — 템플릿 \(archived.count)개 (AES-GCM · 키체인 열쇠)")
        } catch {
            pendingEnrollPassword = ""
            isEnrolling = false
            lastMessage = "암호화 저장에 실패했어요: \(error.localizedDescription)"
        }
        stopCapture()
        let engine = self.engine
        visionQueue.async { engine.stop() }
    }

    // MARK: - 잠금 화면 스캔

    private func scheduleScanIfNeeded() {
        guard let settings = settings, settings.faceIDEnabled else { return }
        guard let pres = locks?.presentation, pres.stage == .locked, !pres.isPreview else { return }
        guard hasTemplates else { return }
        guard !attemptedThisLockCycle else { return }
        attemptedThisLockCycle = true

        guard store.isVaultUnlocked else {
            unavailableScan(.vaultLocked)
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAuthorized = true
            startFaceScan()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.cameraAuthorized = granted
                    if granted {
                        self.startFaceScan()
                    } else {
                        self.unavailableScan(.camera)
                    }
                }
            }
        default:
            cameraAuthorized = false
            unavailableScan(.camera)
        }
    }

    private func startFaceScan() {
        guard let archived = try? store.loadTemplates(), !archived.isEmpty else {
            hasTemplates = false
            unavailableScan(.notEnrolled)
            return
        }
        let observations = archived.compactMap { data -> VNFeaturePrintObservation? in
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data)
        }
        guard !observations.isEmpty else {
            unavailableScan(.mismatch)
            return
        }
        state = .scanning
        lastRejectReason = nil
        lastMessage = "얼굴을 확인하는 중…"
        let strictness = settings?.faceIDStrictness ?? .normal
        startCapture()
        let engine = self.engine
        visionQueue.async { engine.beginScan(templates: observations, strictness: strictness) }
    }

    private func cancelScan() {
        if case .scanning = state { state = .idle }
        if isCaptureRunning { stopCapture() }
        let engine = self.engine
        visionQueue.async { engine.stop() }
    }

    /// v2.6.3 — 얼굴 스캔 중에 화면이 **지문·비밀번호**로 풀린 순간: 웹캠 얼굴 스캔을 즉시 멈추고
    /// Face ID 성공 표시를 지운다(해제 완료 연출은 LockScreenManager의 lastUnlockMethod를 따른다).
    private func handleExternalUnlock() {
        var wasScanning = false
        if case .scanning = state { wasScanning = true }
        cancelScan()
        if case .verified = state { state = .idle }
        if wasScanning {
            AppLogger.shared.log("FaceID: 지문/비밀번호로 해제 감지 → 웹캠 얼굴 스캔 즉시 취소")
        }
    }

    /// 스푸핑·불일치·시간 초과 등 **실제 인증 실패** — 오른쪽 날개가 Apple 레드로 흔들린 뒤 기본 글리프로 돌아간다.
    private func failScan(_ reason: FaceIDRejectReason) {
        stopCapture()
        let engine = self.engine
        visionQueue.async { engine.stop() }
        state = .rejected(reason, Date())
        lastRejectReason = reason
        lastMessage = "얼굴 잠금 해제 실패: \(reason.label)"
        AppLogger.shared.log("FaceID: 스캔 중단 — \(reason.label)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if case .rejected = self.state { self.state = .idle }
            }
        }
    }

    /// 스캔을 시작할 수 없는 상태(금고 잠김 · 카메라 없음 · 권한 없음) — 레드 없이 은은한 기본 글리프만.
    private func unavailableScan(_ reason: FaceIDRejectReason) {
        stopCapture()
        state = .unavailable(reason)
        lastRejectReason = reason
        lastMessage = "얼굴 잠금 해제를 시작하지 못했어요: \(reason.label)"
        AppLogger.shared.log("FaceID: 스캔 시작 불가 — \(reason.label)")
    }

    // MARK: - 엔진 이벤트 처리 (메인 액터)

    private func handle(_ event: FaceIDEngine.Event) {
        switch event {
        case .scanning:
            guard !isEnrolling else { return }
            state = .scanning
        case .scanProgress:
            break
        case .verified:
            guard case .scanning = state else { return }
            state = .verified
            stopCapture()
            let engine = self.engine
            visionQueue.async { engine.stop() }
            injectStoredPasswordIfAuthorized()
        case .rejected(let reason):
            guard case .scanning = state else { return }
            failScan(reason)
        case .enrollPose(let index, let hint):
            guard isEnrolling else { return }
            enrollPoseIndex = index
            enrollHint = hint
            if enrollPoseCount > 0 {
                enrollProgress = max(enrollProgress, Double(index) / Double(enrollPoseCount))
            }
        case .enrollCaptured(let count):
            guard isEnrolling else { return }
            let n = max(0, min(enrollPoseCount, count))
            enrollCapturedCount = n
            enrollProgress = Double(n) / Double(max(1, enrollPoseCount))
        case .enrollHint(let hint):
            guard isEnrolling else { return }
            enrollHint = hint
        case .enrollCompleted(let archived):
            guard isEnrolling else { return }
            finishEnrollment(archived: archived)
        case .preview(let image):
            guard isEnrolling else { return }
            previewImage = image
        }
    }

    // MARK: - 권위 있는 잠금 게이트 · 비밀번호 주입

    /// 얼굴이 일치했을 때만 호출된다.
    /// - CoreGraphics 세션 서버가 `CGSSessionScreenIsLocked == true`라고 알려 줄 때만 비밀번호를 입력한다.
    /// - 손쉬운 사용 권한(CGEvent 주입)이 없으면 입력하지 않고 조용히 상태만 알린다.
    private func injectStoredPasswordIfAuthorized() {
        guard LockScreenManager.screenIsActuallyLocked() else {
            unavailableScan(.notLocked)
            return
        }
        guard AXIsProcessTrusted() else {
            accessibilityTrusted = false
            unavailableScan(.accessibility)
            return
        }
        do {
            let password = try store.loadPassword()
            guard !password.isEmpty else {
                unavailableScan(.injectFailed)
                return
            }
            // v2.6.3 — 이 해제는 우리 웹캠 얼굴 파이프라인이 일으킨 것임을 LockScreenManager에 기록한다.
            // 이 기록(4초 창)이 있을 때만 해제 방법을 `.faceID`로 확정한다.
            locks?.noteFaceIDUnlockTriggered()
            typeIntoLockScreen(password)
            lastMessage = "얼굴 일치 — 잠금 화면에 비밀번호를 입력했어요 (1회성)"
            AppLogger.shared.log("FaceID: 얼굴 일치 → CGEvent 잠금 화면 비밀번호 주입")
        } catch {
            unavailableScan(.injectFailed)
            lastMessage = "비밀번호를 읽지 못했어요: \(error.localizedDescription)"
        }
    }

    /// 저장된 로그인 비밀번호를 CGEvent 유니코드 키 이벤트로 잠금 화면에 입력하고 Return을 누른다.
    /// (접근성 권한이 필요하며, 잠금 해제 성공 시 비밀번호 원문은 로그·파일에 남지 않는다)
    private func typeIntoLockScreen(_ password: String) {
        let source = CGEventSource(stateID: .hidSystemState)
        let utf16 = Array(password.utf16)
        var index = 0
        while index < utf16.count {
            let chunk = Array(utf16[index..<min(index + 20, utf16.count)])
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                chunk.withUnsafeBufferPointer { buf in
                    if let base = buf.baseAddress {
                        down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: base)
                    }
                }
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                chunk.withUnsafeBufferPointer { buf in
                    if let base = buf.baseAddress {
                        up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: base)
                    }
                }
                up.post(tap: .cghidEventTap)
            }
            index += 20
            usleep(12_000)
        }
        // kVK_Return = 36
        usleep(30_000)
        CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false)?.post(tap: .cghidEventTap)
    }

    // MARK: - 카메라 세션

    private func configureSessionIfNeeded() -> Bool {
        if isSessionConfigured { return true }
        guard let device = AVCaptureDevice.default(for: .video) else { return false }
        guard let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(bridge, queue: visionQueue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return false
        }
        session.addOutput(output)
        session.commitConfiguration()
        isSessionConfigured = true
        return true
    }

    private func startCapture() {
        guard configureSessionIfNeeded() else {
            cameraAuthorized = false
            unavailableScan(.camera)
            return
        }
        let session = self.session
        isCaptureRunning = true
        sessionQueue.async {
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    private func stopCapture() {
        guard isCaptureRunning else { return }
        isCaptureRunning = false
        let session = self.session
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    // MARK: - 정리

    private func stopEverything() {
        pendingEnrollPassword = ""
        isEnrolling = false
        previewImage = nil
        enrollHint = ""
        state = .idle
        attemptedThisLockCycle = false
        stopCapture()
        let engine = self.engine
        visionQueue.async { engine.stop() }
    }

    private func flushEverything() {
        pendingEnrollPassword = ""
        attemptedThisLockCycle = false
        stopCapture()
        let engine = self.engine
        visionQueue.async { engine.stop() }
    }
}
