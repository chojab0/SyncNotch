import Foundation
import AVFoundation
import Accelerate
import ScreenCaptureKit
import CoreMedia
import QuartzCore

/// ScreenCaptureKit의 오디오 전용 SCStream으로 시스템 소리를 받아 6밴드 스펙트럼으로 바꾼다.
/// — "실시간 시스템 오디오 반응"을 켰을 때만 start()가 호출되며, 그때 macOS가 권한을 묻는다.
/// — 권한이 없거나 실패하면 호출한 쪽(SpectrumEngine)이 재생 반응 애니메이션으로 조용히 대체한다.
final class SystemAudioSpectrumAnalyzer: NSObject, SCStreamOutput, SCStreamDelegate {

    var onBands: (([Double]) -> Void)?
    /// v2.6.2 — SCStream이 스스로 멈췄을 때(잠금·잠자기·디스플레이 전환 등) 알린다.
    /// `start()` 실패(권한·디스플레이 없음)와 구분해 SpectrumEngine이 상황에 맞게 재시도한다.
    var onStreamStopped: ((String) -> Void)?

    private var stream: SCStream?
    private let streamLock = NSLock()
    private let audioQueue = DispatchQueue(label: "com.chojab.syncnotch.spectrum.capture")
    private let fftQueue = DispatchQueue(label: "com.chojab.syncnotch.spectrum.fft")

    private let fftSize = 2048
    private let log2n: vDSP_Length = 11
    private var fftSetup: FFTSetup?
    private var window: [Float] = []
    private var pending: [Float] = []
    // v2.6.4 — FFT 작업 버퍼 재사용(호출마다 배열 4개 할당 → 0회) · FFT 연산 20Hz 상한.
    private var fftWindowed: [Float] = []
    private var fftReal: [Float] = []
    private var fftImag: [Float] = []
    private var fftMags: [Float] = []
    private var lastFFTTime: CFTimeInterval = 0
    private static let minFFTInterval: CFTimeInterval = 1.0 / 20.0
    // v2.6.4 — 재생 중이 아니거나 잠금·잠자기·화면 숨김 상태면 오디오 버퍼를 즉시 버린다(FFT 0회).
    private var processingActive = false
    private let activeLock = NSLock()
    /// 밴드별 비대칭 스무딩 상태 (attack 0.90 / release 0.36 — 비트에 즉각 튀고 탄력 있게 가라앉음).
    private var smoothed: [Double] = [0.08, 0.08, 0.08, 0.08, 0.08, 0.08]
    /// 왼쪽(저음) → 오른쪽(고음) 로그 밴드 경계 (48kHz, FFT 2048 기준).
    /// Bar 0 sub-bass 40–100 · 1 bass/kick 100–250 · 2 low-mid 250–700 ·
    /// 3 mid/vocal 700–2200 · 4 presence 2200–6000 · 5 treble/air 6000–14000 Hz
    private let bandEdgesHz: [Double] = [40, 100, 250, 700, 2200, 6000, 14000]
    /// 저역이 자연히 크고 고역이 작아지는 스펙트럼 기울기를 완만하게 보정하는 dB 오프셋.
    private let bandTiltDb: [Double] = [-6.0, -3.5, -0.5, 2.0, 4.5, 7.0]

    override init() {
        super.init()
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        fftWindowed = [Float](repeating: 0, count: fftSize)
        fftReal = [Float](repeating: 0, count: fftSize / 2)
        fftImag = [Float](repeating: 0, count: fftSize / 2)
        fftMags = [Float](repeating: 0, count: fftSize / 2)
    }

    /// v2.6.4 — 버퍼 처리 스위치. false면 들어오는 오디오 버퍼를 곧바로 버려 FFT·콜백 비용이 0이다.
    func setProcessingActive(_ active: Bool) {
        activeLock.lock()
        processingActive = active
        activeLock.unlock()
    }

    private var isProcessingActive: Bool {
        activeLock.lock()
        defer { activeLock.unlock() }
        return processingActive
    }

    deinit {
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    @available(macOS 13.0, *)
    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw NSError(domain: Constants.bundleIdentifier, code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "캡처할 디스플레이를 찾지 못했어요."])
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        // v2.6.4 — 우리는 오디오만 원한다: 비디오는 2×2px · 1fps로 최소화해 macOS가 데스크톱 프레임을
        // 변환·전달하는 숨은 비용을 없앤다(화면 출력(.screen)은 아예 붙이지 않는다).
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.scalesToFit = false
        config.showsCursor = false
        config.queueDepth = 3

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try await stream.startCapture()
        streamLock.lock()
        self.stream = stream
        streamLock.unlock()
        lastFFTTime = 0
        setProcessingActive(true)
    }

    func stop() async {
        setProcessingActive(false)
        streamLock.lock()
        let current = stream
        stream = nil
        streamLock.unlock()
        if let current = current {
            try? await current.stopCapture()
        }
    }

    /// 지금 살아 있는(또는 정리되지 않은) SCStream을 들고 있는지.
    var hasStream: Bool {
        streamLock.lock()
        defer { streamLock.unlock() }
        return stream != nil
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        guard isProcessingActive else { return }
        let samples = extractSamples(sampleBuffer)
        guard !samples.isEmpty else { return }

        fftQueue.async { [weak self] in
            guard let self = self, self.isProcessingActive else { return }
            self.pending.append(contentsOf: samples)
            if self.pending.count > 8192 {
                self.pending.removeFirst(self.pending.count - 4096)
            }
            guard self.pending.count >= self.fftSize else { return }
            // v2.6.4 — 버퍼는 약 23Hz로 들어오지만 FFT·콜백은 20Hz면 충분히 부드럽다.
            let now = CACurrentMediaTime()
            guard now - self.lastFFTTime >= Self.minFFTInterval else { return }
            self.lastFFTTime = now
            let bands = self.computeBands(self.pending)
            guard !bands.isEmpty else { return }
            self.onBands?(bands)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // v2.6.2 — 죽은 스트림을 깨끗이 비우고, 지금 쓰는 스트림이 멈춘 경우에만 알린다.
        streamLock.lock()
        let wasCurrent = (self.stream === stream)
        if wasCurrent { self.stream = nil }
        streamLock.unlock()
        guard wasCurrent else { return }
        AppLogger.shared.log("SCStream 중단: \(error.localizedDescription)")
        onStreamStopped?(error.localizedDescription)
    }

    // MARK: - 샘플 추출

    private func extractSamples(_ sampleBuffer: CMSampleBuffer) -> [Float] {
        var needed = 0
        _ = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &needed, bufferListOut: nil,
            bufferListSize: 0, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: 0, blockBufferOut: nil)
        let size = max(needed, MemoryLayout<AudioBufferList>.size)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let listPointer = raw.assumingMemoryBound(to: AudioBufferList.self)
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: listPointer,
            bufferListSize: size, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block)
        guard status == noErr else { return [] }

        let list = UnsafeMutableAudioBufferListPointer(listPointer)
        var out: [Float] = []
        for buffer in list {
            guard let data = buffer.mData else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            let floats = data.assumingMemoryBound(to: Float.self)
            out.append(contentsOf: UnsafeBufferPointer(start: floats, count: count))
        }
        return out
    }

    // MARK: - FFT → 6밴드

    private func computeBands(_ input: [Float]) -> [Double] {
        guard let setup = fftSetup, input.count >= fftSize else { return [] }
        // v2.6.4 — 미리 만들어 둔 버퍼를 재사용한다(fftQueue 직렬 큐에서만 호출).
        let start = input.count - fftSize
        input.withUnsafeBufferPointer { src in
            vDSP_vmul(src.baseAddress! + start, 1, window, 1, &fftWindowed, 1, vDSP_Length(fftSize))
        }
        fftReal.withUnsafeMutableBufferPointer { rp in
            fftImag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                fftWindowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(fftSize / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &fftMags, 1, vDSP_Length(fftSize / 2))
            }
        }
        let mags = fftMags

        let sampleRate = 48000.0
        let binHz = sampleRate / Double(fftSize)
        let half = fftSize / 2
        var bands: [Double] = [0.08, 0.08, 0.08, 0.08, 0.08, 0.08]
        for i in 0..<6 {
            let lo = max(1, Int((bandEdgesHz[i] / binHz).rounded(.up)))
            let hi = min(half - 1, Int((bandEdgesHz[i + 1] / binHz).rounded(.down)))
            var power: Double = 0
            if hi >= lo {
                var sum: Float = 0
                for b in lo...hi { sum += mags[b] }
                power = Double(sum / Float(hi - lo + 1))
            }
            let amp = sqrt(power) / Double(fftSize)
            // dB 스케일(-54 … -10 dB)을 0.08 … 0.93으로 매핑 + 밴드별 기울기 보정.
            // 바닥을 -54 dB까지 낮추고 천장을 -10 dB로 올려, 잔나비·wave to earth 같은 잔잔한 인디 곡도
            // 6개 바가 모두 또렷하게 출렁인다. 소프트 니(1-(1-x)^1.7)로 중간값을 부드럽게 끌어올려
            // 조용한 구간은 낮게, 드럼·보컬 피크는 높게 — 강약 대비를 살린다.
            let db = 20.0 * log10(amp + 1e-9) + bandTiltDb[i]
            let norm = max(0.0, min(1.0, (db + 54.0) / 44.0))
            let soft = 1.0 - pow(1.0 - norm, 1.7)
            let target = db < -55.0 ? 0.08 : (0.08 + 0.85 * soft)
            // 비대칭 어택/릴리즈: 즉각 튀고(0.90) 탄력 있게 가라앉는다(0.36).
            let prev = smoothed[i]
            let factor = target > prev ? 0.90 : 0.36
            let next = prev + (target - prev) * factor
            // 0.93 상한 — 바가 100%에서 평평하게 잘리지 않는다(flat-top 방지).
            smoothed[i] = max(0.05, min(0.93, next))
            bands[i] = smoothed[i]
        }
        return bands
    }
}
