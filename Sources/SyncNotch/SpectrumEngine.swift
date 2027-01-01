import Foundation
import Combine

/// 6밴드 스펙트럼 데이터 소스.
/// - "실시간 시스템 오디오 반응"이 켜져 있고 권한이 있으면 ScreenCaptureKit 실제 오디오 FFT를 쓴다.
/// - 아니면 Apple Music 재생 상태에 맞춘 부드러운 재생 반응 애니메이션으로 대체한다
///   (재생 중일 때만 움직이고, 일시정지하면 조용히 가라앉는다).
@MainActor
final class SpectrumEngine: ObservableObject {

    static let restBars: [Double] = [0.10, 0.14, 0.18, 0.18, 0.14, 0.10]
    private static let shapeWeights: [Double] = [0.56, 0.80, 1.0, 1.0, 0.80, 0.56]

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
        let t = Timer(timeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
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
        simTime += 1.0 / 24.0
        var next: [Double] = []
        var settled = true

        for i in 0..<6 {
            let weight = Self.shapeWeights[i]
            let target: Double
            if playing {
                let speedA = 2.3 + Double(i) * 0.41
                let speedB = 1.1 + Double(i) * 0.27
                let wave = abs(sin(simTime * speedA + Double(i) * 0.9))
                let swell = abs(sin(simTime * speedB + Double(i) * 1.7))
                let pulse = 0.55 + 0.45 * swell
                target = min(1.0, max(0.08, weight * wave * pulse + 0.12))
            } else {
                target = Self.restBars[i]
            }
            let current = bars[i]
            let factor: Double
            if target > current {
                factor = playing ? 0.55 : 0.2
            } else {
                factor = playing ? 0.22 : 0.12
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
