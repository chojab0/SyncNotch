import Foundation
import Combine

/// 6밴드 스펙트럼 데이터 소스.
/// - "실시간 시스템 오디오 반응"이 켜져 있고 권한이 있으면 ScreenCaptureKit 실제 오디오 FFT를 쓴다.
/// - 아니면 Apple Music 재생 상태에 맞춘 부드러운 재생 반응 애니메이션으로 대체한다
///   (재생 중일 때만 움직이고, 일시정지하면 조용히 가라앉는다).
@MainActor
final class SpectrumEngine: ObservableObject {

    static let restBars: [Double] = [0.10, 0.14, 0.18, 0.18, 0.14, 0.10]
    private static let simFPS: Double = 30.0

    @Published private(set) var bars: [Double] = SpectrumEngine.restBars
    @Published private(set) var isRealCapturing = false
    @Published private(set) var statusMessage = "기본 반응 모드 — Apple Music 재생에 맞춰 부드럽게 움직여요."
    @Published private(set) var lastError: String? = nil

    private let analyzer = SystemAudioSpectrumAnalyzer()
    private var simTimer: Timer?
    private var simTime: Double = 0
    private var playing = false
    private var realRequested = false
    private var startingCapture = false

    init() {
        analyzer.onBands = { [weak self] bands in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRealCapturing, bands.count == 6 else { return }
                self.bars = bands
            }
        }
        analyzer.onError = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isRealCapturing = false
                self.lastError = message
                self.statusMessage = "오디오 캡처가 멈춰 재생 반응 모드로 전환했어요."
                self.updateSimTimer()
            }
        }
    }

    // MARK: - 재생 상태 연동

    func setPlaying(_ isPlaying: Bool) {
        playing = isPlaying
        updateSimTimer()
    }

    private func updateSimTimer() {
        if isRealCapturing {
            stopSimTimer()
            return
        }
        if playing {
            startSimTimer()
        } else if simTimer == nil {
            // 일시정지 상태에서도 잠깐 가라앉는 애니메이션을 위해 타이머 유지
            startSimTimer()
        }
    }

    private func startSimTimer() {
        if simTimer != nil { return }
        let t = Timer(timeInterval: 1.0 / Self.simFPS, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.simTick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        simTimer = t
    }

    private func stopSimTimer() {
        simTimer?.invalidate()
        simTimer = nil
    }

    private func simTick() {
        simTime += 1.0 / Self.simFPS
        var next: [Double] = []
        var settled = true

        for i in 0..<6 {
            let target: Double
            if playing {
                target = Self.simTarget(index: i, time: simTime)
            } else {
                target = Self.restBars[i]
            }
            let current = bars[i]
            // 실제 오디오 모드와 같은 비대칭 스무딩: 재생 중엔 어택 0.90 / 릴리즈 0.36으로 즉각적이고 탄력 있게,
            // 일시정지하면 빠르게 잔잔한 휴지 상태로 가라앉는다.
            let factor: Double
            if target > current {
                factor = playing ? 0.90 : 0.25
            } else {
                factor = playing ? 0.36 : 0.16
            }
            var value = current + (target - current) * factor
            if !playing && abs(value - Self.restBars[i]) < 0.015 {
                value = Self.restBars[i]
            } else {
                settled = false
            }
            next.append(value)
        }

        bars = next
        if !playing && settled && !realRequested {
            stopSimTimer()
            simTime = 0
        }
    }

    /// 권한 없이 도는 기본 반응 모드 — 왼쪽=저음 / 가운데=보컬 / 오른쪽=고음 특성을 살리면서
    /// 날카로운 킥 트랜지언트와 통통 튀는 피크로 실제 스펙트럼처럼 격렬하게 움직인다.
    private static func simTarget(index i: Int, time t: Double) -> Double {
        let twoPi = 2.0 * Double.pi
        switch i {
        case 0, 1:
            // 저음(킥·베이스): 0.5초 주기(120BPM)의 더 날카로운 킥 트랜지언트 + 둥근 베이스 그루브
            let beat = twoPi * t / 0.5 + Double(i) * 0.18
            let kick = pow(max(0.0, sin(beat)), 8.0)
            let accent = 0.70 + 0.30 * sin(twoPi * t / 1.0 + Double(i) * 0.5)
            let groove = 0.5 + 0.5 * sin(t * (1.9 + Double(i) * 0.45) + Double(i) * 0.9)
            let value = 0.06 + 0.84 * kick * accent + 0.22 * groove
            return min(0.94, max(0.06, value))
        case 2, 3:
            // 중음(보컬): 음절 리듬의 통통 튀는 피크 + 프레이즈 강약
            let syl = pow(0.5 + 0.5 * sin(twoPi * t * 3.1 + Double(i) * 1.3), 3.0)
            let phrase = 0.30 + 0.70 * (0.5 + 0.5 * sin(twoPi * t * 0.47 + Double(i) * 0.8))
            let value = 0.06 + 0.88 * syl * phrase + 0.12 * phrase
            return min(0.93, max(0.06, value))
        default:
            // 고음(존재감·공기): 빠른 스파클 버스트 + 숨쉬는 강약
            let spark = abs(sin(t * (6.6 + Double(i) * 0.9) + Double(i) * 1.3)
                            * sin(t * 3.1 + Double(i) * 0.6))
            let air = 0.5 + 0.5 * sin(twoPi * t * 0.78 + Double(i) * 2.1)
            let value = 0.06 + 0.82 * pow(spark, 1.6) * (0.36 + 0.64 * air) + 0.12 * air
            return min(0.90, max(0.06, value))
        }
    }

    // MARK: - 실시간 시스템 오디오

    func setRealAudio(enabled: Bool) {
        realRequested = enabled
        if enabled {
            Task { @MainActor [weak self] in
                await self?.startRealCapture()
            }
        } else {
            Task { @MainActor [weak self] in
                await self?.stopRealCapture()
            }
        }
    }

    func startRealCapture() async {
        if isRealCapturing || startingCapture { return }
        startingCapture = true
        lastError = nil
        statusMessage = "시스템 오디오 권한을 확인하는 중…"
        do {
            try await analyzer.start()
            startingCapture = false
            isRealCapturing = true
            statusMessage = "실시간 시스템 오디오 반응 중 (FFT 6밴드)"
            stopSimTimer()
            AppLogger.shared.log("실시간 오디오 스펙트럼 캡처 시작")
        } catch {
            startingCapture = false
            isRealCapturing = false
            let message = error.localizedDescription
            lastError = message
            statusMessage = "실시간 오디오 권한이 없어 기본 반응 모드로 동작해요."
            AppLogger.shared.log("실시간 오디오 캡처 시작 실패: \(message)")
            updateSimTimer()
        }
    }

    func stopRealCapture() async {
        if isRealCapturing {
            await analyzer.stop()
        }
        isRealCapturing = false
        statusMessage = "기본 반응 모드 — Apple Music 재생에 맞춰 부드럽게 움직여요."
        updateSimTimer()
    }
}
