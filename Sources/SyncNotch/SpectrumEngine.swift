import Foundation
import Combine

/// 6밴드 스펙트럼 데이터 소스.
/// - "실시간 시스템 오디오 반응"이 켜져 있고 권한이 있으면 ScreenCaptureKit 실제 오디오 FFT를 쓴다.
/// - 아니면 Apple Music 재생 상태에 맞춘 부드러운 재생 반응 애니메이션으로 대체한다
///   (재생 중일 때만 움직이고, 일시정지하면 조용히 가라앉는다).
@MainActor
final class SpectrumEngine: ObservableObject {

    static let restBars: [Double] = [0.10, 0.14, 0.18, 0.18, 0.14, 0.10]
    /// 밴드별 기본 높이와 진폭 — 왼쪽(저음)은 둥직하게, 오른쪽(고음)은 잔잔하고 섬세하게.
    private static let simBase: [Double] = [0.16, 0.20, 0.15, 0.17, 0.12, 0.10]
    private static let simGain: [Double] = [0.50, 0.60, 0.46, 0.50, 0.40, 0.34]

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
            let target: Double
            if playing {
                target = Self.simTarget(index: i, time: simTime)
            } else {
                target = Self.restBars[i]
            }
            let current = bars[i]
            let factor: Double
            if target > current {
                factor = playing ? 0.55 : 0.2
            } else {
                factor = playing ? 0.16 : 0.12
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

    /// 권한 없이 도는 기본 반응 모드도 왼쪽=저음 / 가운데=보컬 / 오른쪽=고음 특성을 살린다.
    private static func simTarget(index i: Int, time t: Double) -> Double {
        let base = simBase[i]
        let gain = simGain[i]
        switch i {
        case 0, 1:
            // 저음: 느리고 묵직한 파동 + 둥근 킥 펄스
            let slow = 0.5 + 0.5 * sin(t * (1.25 + Double(i) * 0.22) + Double(i) * 0.6)
            let kick = pow(max(0.0, sin(t * 3.6 + Double(i) * 0.35)), 4.0)
            return min(0.86, base + gain * (0.62 * slow + 0.38 * kick))
        case 2, 3:
            // 중음(보컬): 말하듯 리드미컬하게 오르내림
            let syllable = 0.5 + 0.5 * sin(t * 3.2 + Double(i) * 1.1)
            let phrase = 0.55 + 0.45 * sin(t * 0.9 + Double(i) * 0.7)
            let value = base + gain * (0.45 + 0.55 * syllable) * phrase
            return min(0.82, max(0.08, value))
        default:
            // 고음(존재감·공기): 빠르고 잔잔한 반짝임
            let sparkle = abs(sin(t * (5.6 + Double(i) * 0.9) + Double(i) * 1.3) * sin(t * 2.3 + Double(i) * 0.5))
            let airy = 0.5 + 0.5 * sin(t * 0.7 + Double(i) * 2.1)
            let value = base + gain * pow(sparkle, 1.4) * (0.55 + 0.45 * airy)
            return min(0.72, max(0.06, value))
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
