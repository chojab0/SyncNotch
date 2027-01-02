import Foundation
import AppKit
import QuartzCore
import CoreGraphics
import Combine

/// 6밴드 스펙트럼 데이터 소스.
/// - "실시간 시스템 오디오 반응"이 켜져 있고 권한이 있으면 ScreenCaptureKit 실제 오디오 FFT를 쓴다.
/// - 아니면 Apple Music 재생 상태에 맞춘 부드러운 재생 반응 애니메이션으로 대체한다
///   (재생 중일 때만 움직이고, 일시정지하면 조용히 가라앉는다).
///
/// v2.4.0 — 배터리/에너지 최적화:
/// - `@Published bars` 발행을 22Hz(실시간 캡처는 최대 ~24Hz)로 스로틀 — 반응은 거의 그대로면서
///   스펙트럼을 구독하는 모든 뷰(노치·바탕화면·엣지 라이트·가사 호흡)의 리렌더 횟수를 줄인다.
/// - 일시정지·무음에서 이미 휴지(rest) 상태면 같은 값을 다시 발행하지 않고, 시뮬레이션 타이머는 정착 즉시 멈춘다.
/// - 일시정지가 4초 넘게 이어지면 ScreenCaptureKit 캡처(SCStream)를 깨끗이 멈추고,
///   다시 재생하면 자동으로 조용히 재시작한다.
///
/// v2.6.2 — 잠금/해제·잠자기 뒤 실시간 스펙트럼 복구:
/// - 화면이 잠기거나 잠들면 SCStream을 깨끗이 멈추고 **오류·권한 경고를 띄우지 않는다**.
/// - `com.apple.screenIsUnlocked` · `didWakeNotification` · `screensDidWakeNotification` 뒤
///   약 0.8초 안정화 시간을 두고 실시간 캡처를 다시 잡는다.
/// - 잠금 전환 중 `SCShareableContent`가 빈 디스플레이를 돌려주거나 `SCStream`이 스스로 멈춰도
///   권한 문제로 단정하지 않고 0.8s → 2.0s → 4.0s 백오프로 다시 시도하며, 복구되면
///   상태 메시지와 `lastError`를 실시간 모드로 되돌린다.
@MainActor
final class SpectrumEngine: ObservableObject {

    static let restBars: [Double] = [0.10, 0.14, 0.18, 0.18, 0.14, 0.10]
    /// 시뮬레이션 스펙트럼 발행 주기 — 20Hz (v2.6.4: 22Hz → 20Hz).
    private static let simFPS: Double = 20.0
    /// 실시간 캡처 발행 간 최소 간격(초) — 약 20Hz 상한 (v2.6.4: 26Hz → 20Hz).
    private static let minPublishGap: Double = 1.0 / 20.0
    /// v2.6.4 — 바 변화가 이 값(0.015)보다 작으면 발행을 건너뛰어 구독 뷰 리렌더를 줄인다.
    private static let minBarDelta: Double = 0.015
    /// 일시정지 후 이 시간(초)이 지나도 계속 멈춰 있으면 ScreenCaptureKit 캡처를 잠시 멈춘다.
    /// v2.6.4 — 4.0초 → 2.0초: 일시정지 중에는 SCStream·FFT를 더 빨리 끈다.
    /// v2.7.1 — 2.0초 → 1.5초: 일시정지하면 SCStream(과 replayd AudioTap)을 더 빨리 내린다.
    private static let idleCaptureStopDelay: Double = 1.5
    /// v2.7.1 — 재생 중이어도 실제 소리가 이 시간(초) 동안 계속 무음이면 SCStream을 멈춘다.
    /// 무음·idle 앱이 ScreenCaptureKit 오디오 탭의 `PreventUserIdleSystemSleep`을 무한히 붙들지 않게 한다.
    private static let silentCaptureStopDelay: Double = 6.0
    /// v2.6.2 — 잠금 해제·잠자기 깨어남 뒤 캡처를 다시 잡기까지의 안정화 지연(초).
    private static let unlockSettleDelay: Double = 0.8
    /// v2.6.2 — 일시적 캡처 실패(디스플레이 없음 · SCStream 중단) 자동 재시도 백오프(초). 마지막 값 반복.
    private static let retryBackoff: [Double] = [0.8, 2.0, 4.0]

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
    /// 일시정지가 길어져 SCStream 캡처를 잠시 멈춰 둔 상태 — 다시 재생하면 자동으로 재시작.
    private var captureIdleStopped = false
    private var idleStopWork: DispatchWorkItem?
    /// v2.7.1 — 실제 소리가 마지막으로 들린 시각. 6초 넘게 무음이면 캡처를 내린다.
    private var lastAudibleTime: CFTimeInterval = 0
    /// v2.7.1 — 무음이라 캡처를 내려 둔 상태. 정지→재생 엣지·곡 변경·설정 토글 때만 다시 무장한다.
    private var silentIdleStopped = false
    /// v2.7.1 — 무음 판정 예약 작업.
    private var silentCheckWork: DispatchWorkItem?
    private var lastPublishTime: CFTimeInterval = 0

    /// v2.6.2 — 화면 잠금·잠자기 중이라 캡처를 일부러 멈춘 상태(오류 아님).
    private var systemSuspended = false
    /// v2.6.2 — 자동 재시도 예약과 백오프 단계.
    private var retryWork: DispatchWorkItem?
    private var retryStep = 0
    /// v2.6.2 — 진행 중인 start()를 무효화하는 세대 번호(잠금·중지가 겹쳐도 늦게 끝난 시작이 되살아나지 않게).
    private var captureGeneration = 0
    /// v2.6.2 — 해제/깨우기 알림이 겹쳐도 마지막 한 번만 재시작하도록 하는 세대 번호.
    private var unlockGeneration = 0
    /// v2.6.2 — 실제 오디오 밴드가 마지막으로 들어온 시각. 해제 직후 스트림이 살아 있는지 판단한다.
    private var lastRealBandTime: CFTimeInterval = 0
    /// v2.6.2 — 이번 세션에서 실시간 캡처가 한 번이라도 성공했는지.
    /// (`CGPreflightScreenCaptureAccess()`가 권한을 막 부여한 직후 false로 남는 경우가 있어 보조 신호로 쓴다)
    private var hadRealCapture = false
    /// v2.6.2 — 잠금/해제·잠자기 알림 토큰.
    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    /// v2.6.4 — 스펙트럼을 소비하는 화면(노치·라이브 바탕화면·엣지 라이트)이 하나라도 보이는지.
    /// 모두 숨겨져 있으면 시뮬레이션 타이머·실시간 캡처를 완전히 쉰다.
    private var outputVisible = true

    init() {
        analyzer.onBands = { [weak self] bands in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRealCapturing, bands.count == 6 else { return }
                self.lastRealBandTime = CACurrentMediaTime()
                self.accept(bands)
            }
        }
        // v2.7.1 — 실제 소리가 들리는 순간을 기록한다. 6초 넘게 무음이면 SCStream을 멈춘다.
        analyzer.onAudible = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRealCapturing, !self.silentIdleStopped else { return }
                self.lastAudibleTime = CACurrentMediaTime()
            }
        }
        // v2.6.2 — SCStream이 스스로 멈췄을 때. 잠금 중이면 조용히 기다리고,
        // 잠금 상태가 아니면 일시적 오류로 보고 백오프 재시도한다(권한 오류로 단정하지 않음).
        analyzer.onStreamStopped = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isRealCapturing = false
                self.captureIdleStopped = false
                self.silentIdleStopped = false
                self.cancelSilentCheck()
                self.updateSimTimer()
                if self.systemSuspended || LockScreenManager.screenIsActuallyLocked() {
                    self.lastError = nil
                    if self.playing && self.realRequested {
                        self.statusMessage = "화면 잠금 중 — 잠금을 풀면 실시간 스펙트럼을 다시 켤게요."
                    }
                    return
                }
                self.lastError = message
                self.statusMessage = "실시간 스펙트럼을 다시 연결하는 중이에요…"
                AppLogger.shared.log("실시간 오디오 캡처가 끊겨 자동 재연결 예약: \(message)")
                self.retryStep = 0
                self.scheduleCaptureRetry()
            }
        }
        observeLockAndWake()
    }

    // MARK: - v2.6.2 잠금/해제 · 잠자기 알림

    private func observeLockAndWake() {
        let dnc = DistributedNotificationCenter.default()
        distributedTokens.append(dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleSystemWillSuspend() }
        })
        distributedTokens.append(dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleSystemDidResume() }
        })
        let wc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspaceTokens.append(wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleSystemWillSuspend() }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceTokens.append(wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.handleSystemDidResume() }
            })
        }
    }

    /// 화면 잠금·잠자기 시작: SCStream을 깨끗이 멈추고 오류 메시지·권한 경고를 남기지 않는다.
    private func handleSystemWillSuspend() {
        systemSuspended = true
        unlockGeneration += 1
        cancelRetry()
        cancelIdleStop()
        cancelSilentCheck()
        lastError = nil
        analyzer.setProcessingActive(false)
        if startingCapture || isRealCapturing {
            captureGeneration += 1
            startingCapture = false
            isRealCapturing = false
            if playing && realRequested {
                statusMessage = "화면 잠금 중 — 잠금을 풀면 실시간 스펙트럼을 다시 켤게요."
            }
            updateSimTimer()
            Task { @MainActor [weak self] in
                await self?.analyzer.stop()
            }
        }
        AppLogger.shared.log("화면 잠금/잠자기 — 실시간 스펙트럼 캡처 일시 정지")
    }

    /// 잠금 해제·잠자기 깨어남: 안정화 시간 뒤 실시간 캡처를 다시 잡는다.
    private func handleSystemDidResume() {
        systemSuspended = false
        guard realRequested else { return }
        // 아직 잠금 화면이거나 디스플레이가 꺼져 있으면 다음 해제/깨우기 알림을 기다린다.
        guard !LockScreenManager.screenIsActuallyLocked(), CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        unlockGeneration += 1
        let gen = unlockGeneration
        cancelRetry()
        cancelSilentCheck()
        retryStep = 0
        if !playing {
            // 일시정지 중이면 캡처를 지금 다시 열지 않고, 재생을 누르면 새로 연결한다.
            captureIdleStopped = true
            silentIdleStopped = false
            if startingCapture || isRealCapturing {
                captureGeneration += 1
                startingCapture = false
                isRealCapturing = false
                updateSimTimer()
                Task { @MainActor [weak self] in await self?.analyzer.stop() }
            }
            return
        }
        // 잠금·잠자기 동안 SCStream이 말없이 멈췄을 수 있어, 살아 있든 아니든 한 번 깨끗이 정리하고
        // 약 0.8초 안정화 뒤 새로 잡는다. 방금까지 실제 밴드가 들어오고 있었다면 그대로 둔다.
        let streamHealthy = isRealCapturing && (CACurrentMediaTime() - lastRealBandTime) < 2.0
        if streamHealthy { return }
        statusMessage = "실시간 스펙트럼을 다시 연결하는 중이에요…"
        Task { @MainActor [weak self] in
            guard let self = self, gen == self.unlockGeneration else { return }
            if self.startingCapture || self.isRealCapturing || self.analyzer.hasStream {
                self.captureGeneration += 1
                self.startingCapture = false
                self.isRealCapturing = false
                self.updateSimTimer()
                await self.analyzer.stop()
            }
            guard gen == self.unlockGeneration else { return }
            guard self.realRequested, self.playing, !self.systemSuspended else { return }
            self.scheduleCaptureRetry(after: Self.unlockSettleDelay)
        }
    }

    // MARK: - 재생 상태 연동

    func setPlaying(_ isPlaying: Bool) {
        let wasPlaying = playing
        playing = isPlaying
        // v2.6.4 — 일시정지 즉시 FFT·콜백을 건너뛴다(SCStream은 잠시 뒤 완전히 정지).
        if isRealCapturing { analyzer.setProcessingActive(isPlaying) }
        if isPlaying {
            cancelIdleStop()
            // v2.7.1 — 무음 잠금은 정지→재생 엣지에서만 푼다. '재생 중' 스냅샷이 반복될 때마다 다시 잡으면
            // 6초마다 켜고 끄는 진동이 생기기 때문이다.
            if !wasPlaying {
                silentIdleStopped = false
                cancelSilentCheck()
            }
            if realRequested && !isRealCapturing && !startingCapture && !systemSuspended && outputVisible && !silentIdleStopped {
                // 일시정지 중 잠시 멈춰 둔 캡처, 또는 잠금 중 끊긴 캡처를 다시 켠다.
                captureIdleStopped = false
                retryStep = 0
                cancelRetry()
                Task { @MainActor [weak self] in
                    _ = await self?.performStartCapture(autoRetry: true)
                }
            }
        } else if wasPlaying && realRequested && isRealCapturing {
            scheduleIdleCaptureStop()
        }
        updateSimTimer()
    }

    /// v2.6.4 — 스펙트럼을 보여 줄 화면이 하나도 없으면 캡처·시뮬레이션을 모두 쉰다(깨움 0).
    func setOutputVisible(_ visible: Bool) {
        guard outputVisible != visible else { return }
        outputVisible = visible
        if visible {
            if realRequested && playing && !isRealCapturing && !startingCapture && !systemSuspended {
                captureIdleStopped = false
                silentIdleStopped = false
                retryStep = 0
                cancelRetry()
                Task { @MainActor [weak self] in
                    _ = await self?.performStartCapture(autoRetry: true)
                }
            }
        } else {
            cancelIdleStop()
            cancelRetry()
            cancelSilentCheck()
            if isRealCapturing || startingCapture {
                captureGeneration += 1
                startingCapture = false
                isRealCapturing = false
                captureIdleStopped = true
                Task { @MainActor [weak self] in await self?.analyzer.stop() }
            }
        }
        updateSimTimer()
    }

    private func updateSimTimer() {
        if isRealCapturing || !outputVisible {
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
        if simTimer != nil || !outputVisible { return }
        let t = Timer(timeInterval: 1.0 / Self.simFPS, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.simTick()
            }
        }
        // v2.6.4 — 톨러런스로 시스템 타이머 병합을 허용(깨움 절감).
        t.tolerance = 0.006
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

        accept(next)
        if !playing && settled && !isRealCapturing {
            stopSimTimer()
            simTime = 0
        }
    }

    /// 스펙트럼 값 발행 — 22–24Hz 스로틀 + 같은 값·휴지 상태 중복 발행 생략 (v2.4.0).
    private func accept(_ next: [Double]) {
        guard next.count == 6 else { return }
        if next == bars { return }
        let now = CACurrentMediaTime()
        if now - lastPublishTime < Self.minPublishGap { return }
        // 일시정지·무음: 이미 휴지 상태면 같은 값을 다시 발행하지 않는다.
        if !playing && isNearRest(next) && isNearRest(bars) { return }
        // v2.6.4 — 바 변화가 아주 미세하면(< 0.015) 중복 발행을 건너뛴다.
        var maxDelta = 0.0
        for i in 0..<6 { maxDelta = max(maxDelta, abs(next[i] - bars[i])) }
        if maxDelta < Self.minBarDelta { return }
        lastPublishTime = now
        bars = next
    }

    private func isNearRest(_ values: [Double]) -> Bool {
        guard values.count == Self.restBars.count else { return false }
        for i in 0..<values.count where abs(values[i] - Self.restBars[i]) > 0.004 { return false }
        return true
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
        cancelIdleStop()
        cancelRetry()
        cancelSilentCheck()
        captureIdleStopped = false
        silentIdleStopped = false
        retryStep = 0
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
        _ = await performStartCapture(autoRetry: false)
    }

    /// v2.6.2 — 캡처 시작 공통 경로.
    /// - `autoRetry == false`: 사용자가 직접 켠 시도(권한 팝업 가능). 실패가 권한 문제인지 확인해 안내한다.
    /// - `autoRetry == true`: 잠금 해제·중단 복구용 자동 시도. `CGPreflightScreenCaptureAccess()`로
    ///   권한을 먼저 확인해 **TCC 팝업을 다시 띄우지 않고**, 디스플레이가 아직 없으면 백오프로 다시 시도한다.
    @discardableResult
    private func performStartCapture(autoRetry: Bool) async -> Bool {
        if isRealCapturing || startingCapture { return isRealCapturing }
        if systemSuspended || LockScreenManager.screenIsActuallyLocked() { return false }
        // v2.6.4 — 스펙트럼을 보여 줄 화면이 하나도 없으면 캡처를 열지 않는다.
        if !outputVisible { return false }
        if autoRetry && !hadRealCapture && !CGPreflightScreenCaptureAccess() {
            // 권한이 없으면 start()를 부르지 않는다 — 불필요한 TCC 팝업 방지.
            isRealCapturing = false
            lastError = "화면 기록 권한이 필요해요."
            statusMessage = "실시간 오디오 권한이 없어 기본 반응 모드로 동작해요."
            updateSimTimer()
            return false
        }
        startingCapture = true
        captureGeneration += 1
        let gen = captureGeneration
        if !autoRetry { lastError = nil }
        statusMessage = autoRetry ? "실시간 스펙트럼을 다시 연결하는 중이에요…" : "시스템 오디오 권한을 확인하는 중…"
        do {
            try await analyzer.start()
            guard gen == captureGeneration else {
                // 기다리는 사이 잠금·중지가 들어왔으면 방금 연 스트림을 바로 닫는다.
                await analyzer.stop()
                return false
            }
            startingCapture = false
            isRealCapturing = true
            hadRealCapture = true
            captureIdleStopped = false
            silentIdleStopped = false
            realRequested = true
            lastPublishTime = 0
            lastRealBandTime = CACurrentMediaTime()
            // v2.7.1 — 캡처를 새로 잡았으니 무음 판정 시계도 지금부터 다시 잰다.
            lastAudibleTime = CACurrentMediaTime()
            scheduleSilentCaptureCheck()
            lastError = nil
            retryStep = 0
            statusMessage = "실시간 시스템 오디오 반응 중 (FFT 6밴드)"
            // 재생 중일 때만 FFT를 돌린다(일시정지 중에는 버퍼를 즉시 버림).
            analyzer.setProcessingActive(playing)
            stopSimTimer()
            AppLogger.shared.log("실시간 오디오 스펙트럼 캡처 시작")
            return true
        } catch {
            guard gen == captureGeneration else { return false }
            startingCapture = false
            isRealCapturing = false
            let message = error.localizedDescription
            if systemSuspended || LockScreenManager.screenIsActuallyLocked() {
                // 잠금 전환 중 실패 — 오류로 단정하지 않는다. 해제 알림에서 다시 잡는다.
                lastError = nil
                if playing && realRequested {
                    statusMessage = "화면 잠금 중 — 잠금을 풀면 실시간 스펙트럼을 다시 켤게요."
                }
                updateSimTimer()
                return false
            }
            if hadRealCapture || CGPreflightScreenCaptureAccess() {
                // v2.6.2 — 권한은 있는데 잠금/잠자기 전환 중 디스플레이를 못 찾았거나 스트림이 끊긴 경우.
                // 영구 실패로 보지 않고 백오프로 다시 시도한다.
                lastError = message
                statusMessage = "실시간 스펙트럼을 다시 연결하는 중이에요…"
                AppLogger.shared.log("실시간 오디오 캡처 일시 실패 — 재시도 예약: \(message)")
                scheduleCaptureRetry()
            } else {
                lastError = message
                statusMessage = "실시간 오디오 권한이 없어 기본 반응 모드로 동작해요."
                AppLogger.shared.log("실시간 오디오 캡처 시작 실패: \(message)")
            }
            updateSimTimer()
            return false
        }
    }

    func stopRealCapture() async {
        cancelIdleStop()
        cancelRetry()
        cancelSilentCheck()
        captureIdleStopped = false
        silentIdleStopped = false
        captureGeneration += 1
        startingCapture = false
        analyzer.setProcessingActive(false)
        if isRealCapturing || analyzer.hasStream {
            await analyzer.stop()
        }
        isRealCapturing = false
        lastError = nil
        statusMessage = "기본 반응 모드 — Apple Music 재생에 맞춰 부드럽게 움직여요."
        updateSimTimer()
    }

    // MARK: - v2.6.2 자동 재시도 (0.8s → 2.0s → 4.0s 백오프)

    private func cancelRetry() {
        retryWork?.cancel()
        retryWork = nil
    }

    /// 다음 백오프 간격으로 캡처 재시도를 예약한다. 재생 중이고 잠겨 있지 않을 때만.
    private func scheduleCaptureRetry(after overrideDelay: TimeInterval? = nil) {
        guard realRequested, playing, !systemSuspended, outputVisible else { return }
        cancelRetry()
        let delay: TimeInterval
        if let overrideDelay = overrideDelay {
            delay = overrideDelay
        } else {
            delay = Self.retryBackoff[min(retryStep, Self.retryBackoff.count - 1)]
            retryStep += 1
        }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.retryWork = nil
                await self?.runScheduledRetry()
            }
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func runScheduledRetry() async {
        guard realRequested, playing, !systemSuspended, outputVisible else { return }
        guard !LockScreenManager.screenIsActuallyLocked(), CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        if isRealCapturing || startingCapture { return }
        // 첫 시도(사용자가 켠 경우)와 달리 자동 재시도는 권한 팝업을 띄우지 않는다.
        let started = await performStartCapture(autoRetry: true)
        if !started, realRequested, playing, !systemSuspended, !isRealCapturing, !startingCapture {
            // performStartCapture가 이미 다음 백오프를 예약하는 경우가 아니면 여기서 이어 간다.
            if retryWork == nil, hadRealCapture || CGPreflightScreenCaptureAccess() {
                scheduleCaptureRetry()
            }
        }
    }

    // MARK: - 일시정지 중 캡처 유휴 중단 (v2.4.0)

    private func scheduleIdleCaptureStop() {
        cancelIdleStop()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.idleStopWork = nil
                self?.idleStopCaptureIfNeeded()
            }
        }
        idleStopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleCaptureStopDelay, execute: work)
    }

    private func cancelIdleStop() {
        idleStopWork?.cancel()
        idleStopWork = nil
    }

    private func idleStopCaptureIfNeeded() {
        guard !playing, realRequested, isRealCapturing else { return }
        captureIdleStopped = true
        cancelSilentCheck()
        analyzer.setProcessingActive(false)
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            await self.analyzer.stop()
            guard self.captureIdleStopped else { return }
            self.isRealCapturing = false
            self.statusMessage = "일시정지 중 — 다시 재생하면 실시간 스펙트럼을 자동으로 다시 켤게요."
            self.updateSimTimer()
            AppLogger.shared.log("일시정지 \(Int(Self.idleCaptureStopDelay))초 경과 → 시스템 오디오 캡처 일시 중단")
        }
    }

    // MARK: - v2.7.1 무음 지속 시 SCStream 자동 중단 (잠자기 차단 방지)

    private func scheduleSilentCaptureCheck(after delay: Double? = nil) {
        cancelSilentCheck()
        let wait = max(0.25, delay ?? Self.silentCaptureStopDelay)
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.silentCheckWork = nil
                self?.checkSilentCapture()
            }
        }
        silentCheckWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func cancelSilentCheck() {
        silentCheckWork?.cancel()
        silentCheckWork = nil
    }

    private func checkSilentCapture() {
        guard isRealCapturing, realRequested, !silentIdleStopped, outputVisible, !systemSuspended, !startingCapture else { return }
        let silentFor = CACurrentMediaTime() - lastAudibleTime
        if silentFor >= Self.silentCaptureStopDelay {
            AppLogger.shared.log(String(format: "시스템 오디오 무음 %.1f초 지속 → SCStream 중단(잠자기 차단 방지)", silentFor))
            stopSilentCapture()
        } else {
            // 아직 6초가 안 됐으면 남은 시간 뒤에 다시 확인한다.
            scheduleSilentCaptureCheck(after: Self.silentCaptureStopDelay - silentFor)
        }
    }

    /// 무음이 6초 이어져 SCStream을 내린다. `silentIdleStopped`가 다시 풀릴 때(재생 엣지·곡 변경·토글)까지
    /// 자동으로 다시 잡지 않는다.
    private func stopSilentCapture() {
        silentIdleStopped = true
        captureIdleStopped = true
        analyzer.setProcessingActive(false)
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.isRealCapturing = false
            await self.analyzer.stop()
            guard self.silentIdleStopped else {
                // 정리하는 사이 새 재생/곡 변경으로 다시 무장됐다 — 그 경로가 새 스트림을 잡는다.
                self.updateSimTimer()
                return
            }
            self.statusMessage = "조용한 구간 — 새 곡이 재생되면 실시간 스펙트럼을 다시 켤게요."
            self.updateSimTimer()
            AppLogger.shared.log("6초 연속 무음 → 시스템 오디오 캡처 중단(잠자기 차단 방지)")
        }
    }

    /// v2.7.1 — 곡이 바뀌면 무음으로 잠가 둔 실시간 캡처를 다시 무장한다.
    func noteTrackChanged() {
        guard realRequested else { return }
        let wasIdleStopped = silentIdleStopped || captureIdleStopped
        silentIdleStopped = false
        captureIdleStopped = false
        guard playing, outputVisible, !systemSuspended else { return }
        if isRealCapturing {
            // 새 곡이 시작됐으니 무음 판정 시계를 지금부터 다시 잰다.
            lastAudibleTime = CACurrentMediaTime()
            scheduleSilentCaptureCheck()
            return
        }
        guard wasIdleStopped, !startingCapture else { return }
        retryStep = 0
        cancelRetry()
        Task { @MainActor [weak self] in
            _ = await self?.performStartCapture(autoRetry: true)
        }
    }

    /// v2.7.1 — 앱 종료(applicationWillTerminate) 때 모든 예약 작업을 취소하고 SCStream/AudioTap을
    /// 동기적으로 정리한다. 종료 중에는 어떤 재시작도 하지 않는다(systemSuspended).
    func shutdown() {
        systemSuspended = true
        captureGeneration += 1
        unlockGeneration += 1
        startingCapture = false
        isRealCapturing = false
        captureIdleStopped = true
        silentIdleStopped = false
        cancelRetry()
        cancelIdleStop()
        cancelSilentCheck()
        stopSimTimer()
        analyzer.setProcessingActive(false)
        let finished = analyzer.stopBlocking(timeout: 0.4)
        for token in distributedTokens {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        distributedTokens.removeAll()
        for token in workspaceTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceTokens.removeAll()
        let resultText = finished ? "완료" : "시간 초과"
        AppLogger.shared.log("SpectrumEngine 종료 — SCStream 정리 \(resultText)")
    }
}
