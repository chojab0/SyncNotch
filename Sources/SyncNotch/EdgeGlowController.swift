import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

/// 오디오에 반응하는 **엣지 라이트** (v2.3.3 — 선이 아니라 진짜 빛).
/// - 화면 네 변: 하드한 스트로크 없이 안쪽으로 지수적으로 사라지는 빛 비네트 + 천천히 회전하는 색 스윕
/// - 상단 중앙 노치 알약 둘레 랩 글로우는 설정 `edgeGlowShowOnNotch`(기본 꺼짐)를 켰을 때만 그린다.
///   기본값에서는 화면 가장자리 빛이 **배경화면 위(모든 앱 창 뒤)에만** 산다.
/// - 밝기와 스윕 회전 속도는 SpectrumEngine의 실시간 6밴드(서브베이스 + 전체 RMS)에 반응한다.
/// - 클릭 통과(ignoresMouseEvents) 창이라 다른 앱 조작을 막지 않고, 잠금 중·화면 잠자기 중에는 숨긴다.
@MainActor
final class EdgeGlowController: ObservableObject {

    @Published private(set) var isActive = false
    @Published private(set) var energy: Double = 0        // 0...1 평활된 오디오 에너지
    /// v2.5.2 — 재생 중일 때만 빛난다: 0…1 페이드 프레즌스.
    /// 일시정지·정지는 0.40초 easeOut으로 0까지 가라앉은 뒤 창을 `orderOut`(0% GPU/CPU),
    /// 재생이 시작되면 0.50초 easeOut으로 0→1 떠오른다. 화면 가장자리 빛과 노치 랩 글로우 모두 이 값을 곱한다.
    @Published private(set) var presence: Double = 0
    @Published private(set) var sweepDegrees: Double = 0  // 회전 스윕 각도(도)
    /// v2.6.8 — 박자 반응 위상(rad). `consume`에서 `speed = 0.55 + energy * 3.4`로 누적된다.
    /// 조용한 구간은 천천히, 킥·드롭에서는 빠르게 빛이 숨 쉬며 박자에 맞춰 빨라지고 느려진다 (타이머 추가 0).
    @Published private(set) var beatPhase: Double = 0
    /// v2.7.0 — 엣지 라이트 스타일 (기본 · 유성 체이스). 설정 `edgeGlowStyle`과 동기화된다.
    @Published private(set) var style: EdgeGlowStyle = .basic
    /// v2.7.0 — 유성(체이스) 머리의 둘레 위상 (0..1). 0 = 화면 맨 위 중앙(노치), 1을 넘으면 다시 0으로 이어진다.
    /// `consume` 안에서만 누적된다 — 일시정지·가림·잠금이면 0회(타이머 추가 없음).
    @Published private(set) var travelPhase: Double = 0
    @Published private(set) var topColor: Color = .white
    @Published private(set) var bottomColor: Color = Color(white: 0.72)
    @Published private(set) var statusText = "꺼짐"
    /// 설정 슬라이더와 동기화되는 엣지 값 (v2.3)
    @Published private(set) var thickness: Double = 20      // 4…48pt
    @Published private(set) var intensity: Double = 1.0     // 0.2…1.5
    @Published private(set) var blurRadius: Double = 20     // 6…48pt

    private weak var settings: SettingsStore?
    private weak var engine: PlayerEngine?
    private weak var notch: NotchController?
    private weak var spectrum: SpectrumEngine?
    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var screenObserver: NSObjectProtocol?
    /// v2.4.0 — 엣지 창 가려짐(occlusion) 감시·상태.
    private var occlusionToken: NSObjectProtocol?
    private var occluded = false
    private var enabled = false
    private var suspended = false
    private var musicPlaying = false
    private var lastTick: CFTimeInterval = CACurrentMediaTime()

    // MARK: - v2.5.2 재생 중일 때만 빛난다 (페이드 상태)

    /// 재생 시작 → 0.50초 easeOut 페이드인 · 일시정지·정지 → 0.40초 easeOut 페이드아웃 후 `orderOut`.
    static let revealDuration: Double = 0.50
    static let hideDuration: Double = 0.40
    static let idleStatusText = "재생 중일 때만 빛나요 — 일시정지·정지 중에는 엣지에 빛이 없어요"

    private enum FadeKind { case revealing, hiding }
    private var fadeKind: FadeKind?
    private var fadeStart: CFTimeInterval = 0
    private var fadeDuration: Double = 0.4
    private var fadeFrom: Double = 0
    private var fadeTo: Double = 0
    private var fadeTimer: Timer?
    /// 창이 지금 `orderOut`된 상태인지 (아직 한 번도 안 떴으면 true).
    private var windowOrderedOut = true

    func configure(settings: SettingsStore, engine: PlayerEngine, notch: NotchController,
                   spectrum: SpectrumEngine, locks: LockScreenManager) {
        guard self.settings == nil else { return }
        self.settings = settings
        self.engine = engine
        self.notch = notch
        self.spectrum = spectrum

        // 실시간 오디오 에너지 → 밝기 · 스윕 속도
        spectrum.$bars.receive(on: RunLoop.main).sink { [weak self] bars in
            Task { @MainActor [weak self] in self?.consume(bars) }
        }.store(in: &cancellables)

        // 표시 상태: 설정 ON && 잠금/화면 잠자기 아님
        Publishers.CombineLatest3(settings.$edgeGlowEnabled, locks.$isLocked, locks.$displayAsleep)
            .receive(on: RunLoop.main)
            .sink { [weak self] combo in
                Task { @MainActor [weak self] in
                    self?.setEnabled(combo.0, suspended: combo.1 || combo.2)
                }
            }
            .store(in: &cancellables)

        // 색: 앨범 표지 색 자동 ↔ 직접 지정
        engine.$albumPalette.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshColors() }
        }.store(in: &cancellables)
        settings.$edgeGlowColorMode.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshColors() }
        }.store(in: &cancellables)
        // v2.7.0 — 엣지 라이트 스타일(기본 ↔ 유성 체이스) 변경 → 배경 엣지와 노치 둘레 빛이 같은 스타일을 공유한다.
        settings.$edgeGlowStyle.receive(on: RunLoop.main).sink { [weak self] style in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.style != style { self.style = style }
            }
        }.store(in: &cancellables)
        settings.$customColorHex.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshColors() }
        }.store(in: &cancellables)

        // v2.3: 두께·강도·번짐 슬라이더 + 재생 상태(일시정지 즉시 가라앉힘)
        settings.$edgeGlowThickness.receive(on: RunLoop.main).sink { [weak self] value in
            Task { @MainActor [weak self] in self?.thickness = min(48, max(4, value)) }
        }.store(in: &cancellables)
        settings.$edgeGlowIntensity.receive(on: RunLoop.main).sink { [weak self] value in
            Task { @MainActor [weak self] in self?.intensity = min(1.5, max(0.2, value)) }
        }.store(in: &cancellables)
        settings.$edgeGlowBlur.receive(on: RunLoop.main).sink { [weak self] value in
            Task { @MainActor [weak self] in self?.blurRadius = min(48, max(6, value)) }
        }.store(in: &cancellables)
        engine.$snapshot.receive(on: RunLoop.main).sink { [weak self] snap in
            Task { @MainActor [weak self] in self?.setMusicPlaying(snap.state == .playing) }
        }.store(in: &cancellables)

        // 현재 설정값을 즉시 반영 (발행 시작값과 동기화)
        thickness = min(48, max(4, settings.edgeGlowThickness))
        intensity = min(1.5, max(0.2, settings.edgeGlowIntensity))
        blurRadius = min(48, max(6, settings.edgeGlowBlur))
        style = settings.edgeGlowStyle
        musicPlaying = (engine.snapshot.state == .playing)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.positionWindow()
                // v2.5.2 — 재생 중이라 빛이 살아 있을 때만 다시 올린다(정지 중에는 창이 내려가 있다).
                // v2.7.0 — 이미 보이는 창은 절대 다시 orderFrontRegardless하지 않는다(Space 전환 때
                // WindowServer가 SyncNotch 스페이스로 따라오며 데스크톱 이동을 가로채는 원인). 숨어 있을 때만
                // 앱을 활성화하지 않는 `orderFront(nil)`로 조용히 제자리에 올린다.
                if self.enabled && !self.suspended && !self.windowOrderedOut, let w = self.window, !w.isVisible {
                    w.orderFront(nil)
                    self.windowOrderedOut = false
                }
            }
        }
        refreshColors()
    }

    // MARK: - 표시 상태 (v2.5.2 — 재생 중일 때만 빛난다)

    func setEnabled(_ enabled: Bool, suspended: Bool) {
        self.enabled = enabled
        self.suspended = suspended
        if enabled && !suspended {
            if musicPlaying {
                reveal()
            } else {
                fadeOutAndOrderOut()
                statusText = Self.idleStatusText
            }
        } else {
            hideImmediately()
            statusText = enabled ? "잠금 중에는 숨겨요" : "꺼짐"
        }
    }

    /// 재생 상태가 바뀐 순간 — 재생 시작이면 페이드인, 일시정지·정지면 페이드아웃 후 `orderOut`.
    private func setMusicPlaying(_ playing: Bool) {
        guard musicPlaying != playing else { return }
        musicPlaying = playing
        guard enabled, !suspended else { return }
        if playing {
            reveal()
        } else {
            fadeOutAndOrderOut()
            statusText = Self.idleStatusText
        }
    }

    /// 재생 시작 → 창을 올리고 0.50초 easeOut 페이드인 (이미 켜져 있으면 그대로 둔다).
    private func reveal() {
        guard enabled, !suspended else { return }
        if window == nil { window = makeWindow() }
        guard let w = window else { return }
        positionWindow()
        if fadeKind == .revealing { return }
        // v2.7.0 — 이미 떠 있는 창은 다시 올리지 않고, 숨어 있을 때만 비활성 `orderFront(nil)`로 올린다
        // (Space 전환·창 포커스 되돌림 방지).
        if !w.isVisible { w.orderFront(nil) }
        windowOrderedOut = false
        if !isActive { isActive = true }
        if occluded { occluded = false }
        lastTick = CACurrentMediaTime()
        // 창이 막 올라오면 occlusionState가 아직 안 갱신될 수 있어 잠시 뒤 한 번 더 확인한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            Task { @MainActor [weak self] in self?.refreshOcclusion() }
        }
        statusText = "켜짐 — 배경화면 위(앱 창 뒤)에서 화면 가장자리가 음악에 맞춰 빛나요"
        if presence >= 0.999 { return }
        startFade(.revealing, from: presence, to: 1.0, duration: Self.revealDuration)
    }

    /// 일시정지·정지 → 0.40초 easeOut 페이드아웃 → `orderOut` (그 뒤 0% GPU/CPU).
    private func fadeOutAndOrderOut() {
        guard window != nil, !windowOrderedOut else {
            if presence != 0 { presence = 0 }
            if isActive { isActive = false }
            return
        }
        if fadeKind == .hiding { return }
        if presence <= 0.001 { completeHide(); return }
        startFade(.hiding, from: presence, to: 0.0, duration: Self.hideDuration)
    }

    /// 잠금·화면 잠자기·설정 끔처럼 즉시 숨겨야 할 때 (애니메이션 없음).
    private func hideImmediately() {
        stopFadeTimer()
        fadeKind = nil
        completeHide()
    }

    /// 창을 내리고 프레즌스·에너지를 0으로 — 그 뒤 렌더링 0회.
    private func completeHide() {
        stopFadeTimer()
        fadeKind = nil
        if presence != 0 { presence = 0 }
        if energy != 0 { energy = 0 }
        if beatPhase != 0 { beatPhase = 0 }
        if travelPhase != 0 { travelPhase = 0 }
        window?.orderOut(nil)
        windowOrderedOut = true
        if isActive { isActive = false }
        refreshOcclusion()
    }

    private func startFade(_ kind: FadeKind, from: Double, to: Double, duration: Double) {
        stopFadeTimer()
        fadeKind = kind
        fadeStart = CACurrentMediaTime()
        fadeFrom = from
        fadeTo = to
        fadeDuration = max(0.01, duration)
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stepFade() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
        stepFade()
    }

    private func stopFadeTimer() {
        fadeTimer?.invalidate()
        fadeTimer = nil
    }

    private func stepFade() {
        guard fadeKind != nil else { stopFadeTimer(); return }
        let raw = min(1.0, max(0.0, (CACurrentMediaTime() - fadeStart) / fadeDuration))
        // easeOutCubic — 빠르게 시작해 끝에서 부드럽게 정착한다.
        let eased = 1.0 - pow(1.0 - raw, 3.0)
        let value = min(1.0, max(0.0, fadeFrom + (fadeTo - fadeFrom) * eased))
        if abs(value - presence) > 0.0004 { presence = value }
        if raw >= 1.0 {
            let target = fadeTo
            stopFadeTimer()
            fadeKind = nil
            if target <= 0.001 {
                completeHide()
            } else if presence < 1.0 {
                presence = 1.0
            }
        }
    }

    // MARK: - 가려짐(occlusion) 감시 (v2.4.0 — 가려진 엣지 라이트는 0 fps)

    private func refreshOcclusion() {
        let visible = window?.isVisible == true && (window?.occlusionState.contains(.visible) ?? false)
        let nowOccluded = !visible
        guard occluded != nowOccluded else { return }
        occluded = nowOccluded
        lastTick = CACurrentMediaTime()
        // 완전히 가려지면 이미 차오른 빛을 한 번에 가라앉히고, 그 뒤로는 에너지·스윕을 전혀 발행하지 않는다.
        if occluded && energy > 0.003 { energy = 0 }
        if occluded && beatPhase != 0 { beatPhase = 0 }
    }

    private func positionWindow() {
        guard let w = window, let screen = NotchGeometry.primaryScreen() else { return }
        if w.frame != screen.frame {
            w.setFrame(screen.frame, display: true)
        }
    }

    private func makeWindow() -> NSWindow? {
        guard let screen = NotchGeometry.primaryScreen() else { return nil }
        let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.isMovable = false
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.isExcludedFromWindowsMenu = true
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .transient]
        // v2.3.3: 별도 앱 창처럼 보이지 않도록 **배경화면 레벨**(desktopWindow + 2)에 고정한다.
        // 라이브 가사 바탕화면(desktopWindow + 1) 바로 위·모든 일반 앱 창과 Dock 아래다.
        // → 엣지 라이트는 원칙적으로 앱 창 위에 절대 뜨지 않는다.
        // (노치 알약 둘레의 랩 글로우는 NotchRootView 안에서 별도 토글 edgeGlowShowOnNotch로만 그린다)
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        w.level = NSWindow.Level(rawValue: desktop + 2)
        let host = NSHostingView(rootView: EdgeGlowView(controller: self))
        host.frame = NSRect(origin: .zero, size: screen.frame.size)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.setFrame(screen.frame, display: true)
        // v2.4.0: 다른 앱 창이 이 전체 화면 창을 완전히 덮으면 애니메이션 루프를 0 fps로 멈춘다.
        if let token = occlusionToken {
            NotificationCenter.default.removeObserver(token)
        }
        occlusionToken = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: w,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshOcclusion()
            }
        }
        return w
    }

    // MARK: - 오디오 에너지 · 색

    private func consume(_ bars: [Double]) {
        // v2.4.0: 창이 다른 앱에 완전히 가려지면 에너지·스윕을 발행하지 않는다(리렌더 0회 · 깨움 최소).
        // v2.6.1 — 재생 중이 아니어서 창이 `orderOut`된 뒤에는(페이드아웃 완료 포함) 어떤 값도 발행하지 않는다.
        guard enabled, !suspended, !occluded, !windowOrderedOut else { return }
        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0.0, now - lastTick))
        lastTick = now
        // 일시정지되면 새 에너지를 받지 않고 0으로 빠르게 가라앉은 뒤 발행을 멈춘다 (프레임 낭비 없음).
        if !musicPlaying && energy < 0.003 { return }
        let target = musicPlaying ? Self.energy(from: bars) : 0
        let next = energy + (target - energy) * (target > energy ? 0.62 : 0.13)
        if abs(next - energy) > 0.0015 { energy = next }
        // 재생 중이거나 아직 빛이 남았을 때만 스윕을 돌린다 — 멈추면 회전도 멈춘다.
        if musicPlaying || next > 0.001 {
            let angle = (sweepDegrees + dt * (18.0 + 220.0 * max(0.0, next))).truncatingRemainder(dividingBy: 360.0)
            if abs(angle - sweepDegrees) > 0.02 { sweepDegrees = angle }
            // v2.6.8 — 박자 반응 빛 속도: 조용하면느리게(0.55 rad/s), 에너지가 클수록 빠르게(최대 ~3.95 rad/s).
            // 새 타이머 없이 오디오 콜백(consume) 안에서만 누적된다 — 정지·가림·잠금이면 0회.
            let phase = (beatPhase + dt * (0.55 + max(0.0, next) * 3.4)).truncatingRemainder(dividingBy: 2.0 * Double.pi * 16.0)
            if abs(phase - beatPhase) > 0.003 { beatPhase = phase }
            // v2.7.0 — 유성 체이스 둘레 위상: 조용하면 천천히(약 22초에 한 바퀴), 에너지가 클수록 빠르게(최대 약 2.4초에 한 바퀴).
            // 에너지에 따라 속도가 연속적으로 변하므로 킥·드롭에서 확 빨라지고 잔잔해지면 다시 느려진다.
            let energyLevel = max(0.0, min(1.0, next))
            let cyclesPerSecond = 0.045 + 0.40 * pow(energyLevel, 1.35)
            let cycle = (travelPhase + dt * cyclesPerSecond).truncatingRemainder(dividingBy: 1.0)
            if abs(cycle - travelPhase) > 0.0003 { travelPhase = cycle }
        }
    }

    /// 6밴드에서 뽑은 에너지(0...1): 서브베이스·저음(킥)에 더 무게를 싣고 전체 RMS를 더한다 (v2.3 — 더 쨍한 반응).
    static func energy(from bars: [Double]) -> Double {
        guard bars.count >= 6 else { return 0 }
        let bass = bars[0] * 0.62 + bars[1] * 0.38
        let rms = sqrt(bars.reduce(0.0) { $0 + $1 * $1 } / Double(bars.count))
        return min(1.0, max(0.0, bass * 0.62 + rms * 0.52))
    }

    private func refreshColors() {
        guard let settings = settings, let engine = engine else { return }
        if settings.edgeGlowColorMode == .custom {
            let palette = NotchPalette.from(hexString: settings.customColorHex)
            topColor = palette.topColor
            bottomColor = palette.bottomColor
        } else {
            topColor = engine.albumPalette.topColor
            bottomColor = engine.albumPalette.bottomColor
        }
    }

    func shutdown() {
        stopFadeTimer()
        fadeKind = nil
        if let o = screenObserver {
            NotificationCenter.default.removeObserver(o)
            screenObserver = nil
        }
        if let token = occlusionToken {
            NotificationCenter.default.removeObserver(token)
            occlusionToken = nil
        }
        window?.orderOut(nil)
        window = nil
        cancellables.removeAll()
        isActive = false
        occluded = false
    }
}

// MARK: - 엣지 라이트 뷰 (v2.3.3 — 배경화면 레벨 화면 네 변 빛 비네트, Metal 가속)

/// 배경화면 위에서 화면 네 변을 따라 번지는 엣지 라이트 (v2.3.3 — 하드한 선 없이 진짜 빛으로).
/// - 예전의 5겹 `RoundedRectangle.stroke()` 동심 하드 라인을 완전히 지웠다.
/// - 대신 위·아래·왼쪽·오른쪽 **네 개의 안쪽으로 스며드는 `LinearGradient` 비네트**가
///   지수 곡선(1.00 → 0.58 → 0.24 → 0.07 → 0)으로 부드럽게 사라진다 — 경계에 어떤 하드한 선도 없다.
/// - `sweepDegrees`에 따라 각 변의 색이 `topColor`/`bottomColor` 사이를 유기적으로 오가고,
///   네 모서리에는 부드러운 `RadialGradient`를 겹쳐 이음매(X자 교차) 없이 빛이 모서리를 감싼다.
/// - `.blur` 필터를 전혀 쓰지 않고 `.drawingGroup()`으로 Metal 텍스처 한 장에 합성해 60fps로 가볍다.
struct EdgeGlowView: View {
    @ObservedObject var controller: EdgeGlowController

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let thickness = CGFloat(controller.thickness)
            let intensity = CGFloat(controller.intensity)
            let spread = CGFloat(controller.blurRadius)
            let energy = controller.energy
            // v2.6.8 — 박자 반응 빛: sin(위상) 기본 파동 + 은은한 2차 반짝임. 위상 속도가 에너지에 따라 변한다.
            let beat = CGFloat(0.5 + 0.5 * sin(controller.beatPhase))
            let shimmer = CGFloat(0.5 + 0.5 * sin(controller.beatPhase * 2.0 + 1.3))
            // v2.5.2 — 재생 중일 때만 빛난다: 페이드 프레즌스(0…1)를 모든 빛 알파에 곱한다.
            let presence = CGFloat(min(1.0, max(0.0, controller.presence)))
            // v2.6.8 — 에너지 대비를 넓혀(0.28 + 0.72) 킥·드롭에서 빛이 확실히 튀게 한다.
            let peak = min(1.0, max(0.0, (0.28 + 0.72 * energy) * intensity)) * presence
            // 빛이 화면 안쪽으로 스며드는 깊이 — 두께·번짐 슬라이더 + 박자 파동(최대 ±0.10)으로 숨 쉰다.
            let depth = max(24, (thickness * 2.2 + spread * 2.0) * (0.92 + 0.12 * beat + 0.03 * shimmer))
            let sweep = controller.sweepDegrees
            let top = swept(controller.topColor, controller.bottomColor, degrees: sweep)
            let bottom = swept(controller.bottomColor, controller.topColor, degrees: sweep + 150)
            let left = swept(controller.topColor, controller.bottomColor, degrees: sweep + 75)
            let right = swept(controller.bottomColor, controller.topColor, degrees: sweep + 225)
            // v2.6.8 — 박자 파동이 빛 밝기 정지점에도 들어간다(조용한 구간에서도 천천히 숨 쉼).
            let pulseGain = 0.78 + 0.30 * beat + 0.06 * shimmer
            // v2.7.0 — '유성 체이스'에서는 사방 비네트는 은은한 바탕빛(0.34×)으로 낮추고 유성이 주인공이 된다.
            let vignetteScale: CGFloat = (controller.style == .comet) ? 0.34 : 1.0
            let bandAlpha = min(1.0, 0.56 * peak * pulseGain * vignetteScale)
            let cornerAlpha = min(1.0, 0.30 * peak * pulseGain * vignetteScale)

            ZStack {
                // 위 · 아래 · 왼쪽 · 오른쪽 — 각 변에서 안쪽으로 지수적으로 사라지는 빛 비네트
                LinearGradient(stops: falloffStops(top, alpha: bandAlpha), startPoint: .top, endPoint: .bottom)
                    .frame(width: w, height: depth)
                    .position(x: w / 2, y: depth / 2)
                LinearGradient(stops: falloffStops(bottom, alpha: bandAlpha), startPoint: .bottom, endPoint: .top)
                    .frame(width: w, height: depth)
                    .position(x: w / 2, y: h - depth / 2)
                LinearGradient(stops: falloffStops(left, alpha: bandAlpha), startPoint: .leading, endPoint: .trailing)
                    .frame(width: depth, height: h)
                    .position(x: depth / 2, y: h / 2)
                LinearGradient(stops: falloffStops(right, alpha: bandAlpha), startPoint: .trailing, endPoint: .leading)
                    .frame(width: depth, height: h)
                    .position(x: w - depth / 2, y: h / 2)

                // 네 모서리 — 화면 모서리에서 안쪽으로 번지는 원형 라디얼 빛으로 변과 변 사이를 이어 X자 이음매를 없앤다.
                cornerGlow(color: blend(top, left, fraction: 0.5), alpha: cornerAlpha, depth: depth, anchor: .topLeading)
                    .frame(width: depth, height: depth)
                    .position(x: depth / 2, y: depth / 2)
                cornerGlow(color: blend(top, right, fraction: 0.5), alpha: cornerAlpha, depth: depth, anchor: .topTrailing)
                    .frame(width: depth, height: depth)
                    .position(x: w - depth / 2, y: depth / 2)
                cornerGlow(color: blend(bottom, left, fraction: 0.5), alpha: cornerAlpha, depth: depth, anchor: .bottomLeading)
                    .frame(width: depth, height: depth)
                    .position(x: depth / 2, y: h - depth / 2)
                cornerGlow(color: blend(bottom, right, fraction: 0.5), alpha: cornerAlpha, depth: depth, anchor: .bottomTrailing)
                    .frame(width: depth, height: depth)
                    .position(x: w - depth / 2, y: h - depth / 2)

                // v2.7.0 — 유성 / 체이스: 밝은 머리(시작점) + 길게 사라지는 꼬리(끝부분)가 화면 둘레를 따라 달린다.
                if controller.style == .comet, peak > 0.002 {
                    cometRunner(w: w, h: h, thickness: thickness, spread: spread,
                                strength: peak * pulseGain, presence: presence)
                }
            }
            .frame(width: w, height: h)
            // v2.6.1 — 프레임 드랍 수정: `.drawingGroup(colorMode: .linear)`는 매 프레임 화면 전체 크기의
            // 16비트 하프플로트 텍스처를 새로 할당·합성해 WindowServer/GPU를 갉아먹었다.
            // 엣지 라이트는 그라데이션·스트로크 레이어뿐이라 CoreAnimation이 직접 합성하는 편이 훨씬 가볍다.
            .animation(.easeOut(duration: 0.12), value: thickness)
            .animation(.easeOut(duration: 0.12), value: spread)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - v2.7.0 유성 / 체이스 (시작점 → 끝부분)

    /// 화면 둘레를 한 바퀴 도는 빛 유성. `travelPhase` 0 = 맨 위 중앙(노치), 시계 방향으로 0→1→0을 끊김 없이 반복한다.
    /// - 하드한 가는 선이 아니라, 같은 각도 그라데이션을 넓고 옅게 겹친 발광 스트로크 4겹으로 번짐을 만든다
    ///   (`.blur`·`.drawingGroup` 없이 CoreAnimation 스트로크만 — 프레임 드랍 없음).
    /// - 머리는 흰빛으로 타오르고 꼬리는 앨범 색(top → bottom)으로 길게 사라진다. 각도 그라데이션이 360° 주기라
    ///   한 바퀴를 넘어가는 이음매(1.0 → 0.0)에서도 팝이나 끊김이 없다.
    @ViewBuilder
    private func cometRunner(w: CGFloat, h: CGFloat, thickness: CGFloat, spread: CGFloat,
                             strength: CGFloat, presence: CGFloat) -> some View {
        let headDeg = controller.travelPhase * 360.0 - 90.0
        // 머리(가장 밝은 지점)는 스톱 0.895 → 각도 = startAngle + 0.895×360 이 headDeg 가 되도록 시작 각도를 맞춘다.
        let startAngle = headDeg - 0.895 * 360.0
        let core = max(2.6, min(6.5, 2.0 + thickness * 0.09))
        let spreadGain = max(0.6, min(2.4, (thickness * 0.5 + spread * 0.55) / 14.0))
        let corner = max(26, min(52, h * 0.048))
        // (두께 배수, 불투명도 배수) — 안쪽은 또렷한 머리, 바깥으로 갈수록 넓고 옅은 빛 번짐.
        let layers: [(width: CGFloat, alpha: CGFloat)] = [
            (core, 1.0),
            (core * (1.9 + 0.9 * spreadGain), 0.42),
            (core * (3.6 + 2.0 * spreadGain), 0.20),
            (core * (6.0 + 3.6 * spreadGain), 0.085)
        ]
        ZStack {
            ForEach(0..<layers.count, id: \.self) { i in
                let layer = layers[i]
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(
                        AngularGradient(gradient: Gradient(stops: cometStops(alpha: strength * layer.alpha * presence)),
                                        center: .center, angle: .degrees(startAngle)),
                        style: StrokeStyle(lineWidth: layer.width, lineCap: .round, lineJoin: .round)
                    )
                    .padding(layer.width / 2 + 1.5)
            }
        }
        .frame(width: w, height: h)
    }

    /// 유성 꼬리 → 머리 → 앞쪽 여운의 각도 그라데이션 스톱 (0…1 = 한 바퀴).
    /// 앞(−)쪽 0.50은 완전히 사라진 꼬리 끝, 0.895가 흰빛 머리, 그 뒤 0.93에서 빠르게 꺼진다.
    private func cometStops(alpha: CGFloat) -> [Gradient.Stop] {
        let a = max(0, min(1, Double(alpha)))
        let top = controller.topColor
        let bottom = controller.bottomColor
        return [
            .init(color: Color.clear, location: 0.00),
            .init(color: Color.clear, location: 0.48),
            .init(color: bottom.opacity(0.10 * a), location: 0.64),
            .init(color: top.opacity(0.34 * a), location: 0.78),
            .init(color: bottom.opacity(0.68 * a), location: 0.855),
            .init(color: top.opacity(0.92 * a), location: 0.885),
            .init(color: Color.white.opacity(0.98 * a), location: 0.898),
            .init(color: Color.white.opacity(0.0), location: 0.932),
            .init(color: Color.clear, location: 1.00)
        ]
    }

    /// 지수 곡선으로 부드럽게 사라지는 그라데이션 정지점 — 경계에 하드한 선이 생기지 않는다.
    private func falloffStops(_ color: Color, alpha: Double) -> [Gradient.Stop] {
        [
            .init(color: color.opacity(min(1.0, alpha * 1.00)), location: 0.0),
            .init(color: color.opacity(min(1.0, alpha * 0.58)), location: 0.14),
            .init(color: color.opacity(min(1.0, alpha * 0.24)), location: 0.36),
            .init(color: color.opacity(min(1.0, alpha * 0.07)), location: 0.64),
            .init(color: color.opacity(0.0), location: 1.0)
        ]
    }

    /// 화면 모서리에서 안쪽으로 부드럽게 사라지는 원형 빛.
    private func cornerGlow(color: Color, alpha: Double, depth: CGFloat, anchor: UnitPoint) -> some View {
        RadialGradient(
            gradient: Gradient(stops: [
                .init(color: color.opacity(min(1.0, alpha * 1.00)), location: 0.0),
                .init(color: color.opacity(min(1.0, alpha * 0.55)), location: 0.30),
                .init(color: color.opacity(min(1.0, alpha * 0.18)), location: 0.62),
                .init(color: color.opacity(0.0), location: 1.0)
            ]),
            center: anchor,
            startRadius: 0,
            endRadius: depth * 0.95
        )
    }

    /// 두 색을 선형으로 섞는다.
    private func blend(_ a: Color, _ b: Color, fraction: CGFloat) -> Color {
        guard let ca = NSColor(a).usingColorSpace(.sRGB), let cb = NSColor(b).usingColorSpace(.sRGB) else { return a }
        let f = Double(max(0, min(1, fraction)))
        return Color(red: Double(ca.redComponent) + (Double(cb.redComponent) - Double(ca.redComponent)) * f,
                     green: Double(ca.greenComponent) + (Double(cb.greenComponent) - Double(ca.greenComponent)) * f,
                     blue: Double(ca.blueComponent) + (Double(cb.blueComponent) - Double(ca.blueComponent)) * f)
    }

    /// `sweepDegrees` 위상으로 두 색 사이를 유기적으로 오간다.
    private func swept(_ a: Color, _ b: Color, degrees: Double) -> Color {
        let fraction = CGFloat(0.5 + 0.5 * sin(degrees * .pi / 180.0))
        return blend(a, b, fraction: fraction)
    }
}

// MARK: - 노치 알약 둘레 랩 글로우 (노치 패널 레벨 — 설정 edgeGlowShowOnNotch로만 켜짐)

/// 노치 패널(NotchRootView) 안에서 검은 알약 바로 뒤에 그리는 엣지 랩 글로우 (v2.3.3 — 부드러운 빛).
/// - 설정 `edgeGlowShowOnNotch`(기본 꺼짐)가 켜져 있을 때만 그려진다 — 기본값에서는 엣지 라이트가
///   배경화면 위에만 살고 어떤 앱 창 위에도 뜨지 않는다.
/// - 3겹 하드 스트로크를 지우고, 알약보다 살짝 큰 그라데이션 알약을 부드럽게 번지게 해
///   검은 알약 바깥으로 새어 나오는 빛 꼬리만 보이게 했다(하드한 선 없음).
struct NotchWrapGlow: View {
    @ObservedObject var glow: EdgeGlowController
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    let roundTop: Bool
    /// v2.5.2 — 상단 역라운드 이음새 반지름(0 = 기존 직각).
    var topEarRadius: CGFloat = 0

    var body: some View {
        let presence = CGFloat(min(1.0, max(0.0, glow.presence)))
        let thickness = CGFloat(glow.thickness)
        let intensity = CGFloat(glow.intensity)
        let spread = CGFloat(glow.blurRadius)
        // v2.5.2 — 재생 중일 때만 빛난다: 프레즌스를 곱해 일시정지·정지 중에는 0으로 가라앉힌다(0이면 아예 그리지 않는다).
        // v2.6.8 — 박자 반응: 넓힌 에너지 대비(0.28 + 0.72) + 위상 파동. 배경 엣지와 완전히 같은 곡선을 쓴다.
        let beatShimmer = CGFloat(0.86 + 0.10 * sin(glow.beatPhase) + 0.04 * sin(glow.beatPhase * 2.0 + 1.3))
        let comet = (glow.style == .comet)
        // v2.7.0 — 유성 체이스: 화면 둘레를 도는 유성의 머리 각도(0 = 맨 위 중앙 = 노치 위치)를 그대로 공유해서
        // 유성이 노치를 지날 때는 노치 둘레가 환하게 타오르고, 반대편(아래·옆)에 있을 때는 잔잔히 가라앉는다.
        let phaseAngle = 2.0 * Double.pi * glow.travelPhase
        let nearTop = CGFloat(0.5 + 0.5 * cos(phaseAngle))          // 1 = 머리가 노치 위, 0 = 정반대(아래)
        let topSweep: CGFloat = comet ? (0.26 + 0.74 * CGFloat(pow(Double(nearTop), 1.5))) : 1.0
        // 머리가 노치를 좌 → 우로 지나갈 때 빛의 초점도 알약을 따라 미끄러진다.
        let headDX = CGFloat(sin(phaseAngle))                         // −1(왼쪽) … +1(오른쪽)
        let peak = min(1.0, max(0.0, (0.28 + 0.72 * glow.energy) * intensity)) * presence * beatShimmer * topSweep
        // 같은 앨범 색 · 같은 스윕/유성 각도.
        let gradientAngle: Double = comet ? (glow.travelPhase * 360.0 - 90.0) : glow.sweepDegrees
        let gradient = AngularGradient(
            gradient: Gradient(colors: [glow.topColor, glow.bottomColor,
                                        glow.topColor, glow.bottomColor,
                                        glow.topColor]),
            center: .center,
            angle: .degrees(gradientAngle)
        )
        // 알약 둘레로 새어 나오는 빛의 두께 — 두께·번짐 슬라이더에 부드럽게 반응한다.
        let halo = min(26, max(8, thickness * 0.42 + spread * 0.42))
        let blur = max(3.5, min(16, halo * 0.62))
        let shape = CompactNotchShape(bottomRadius: radius + halo * 0.7, roundTop: roundTop, topEarRadius: topEarRadius)
        if presence > 0.002 {
            ZStack(alignment: .top) {
                // 기본 스타일과 똑같은 부드러운 헤일로 — 화면 맨 위 엣지 비네트와 같은 색·에너지 곡선이라 한 덩어리 빛으로 이어진다.
                shape
                    .fill(gradient)
                    .frame(width: width + topEarRadius * 2 + halo * 1.4, height: height + halo)
                    .opacity(min(1.0, 0.70 * peak))
                    // v2.6.1 — v2.6.0의 `.linear`는 16비트 하프플로트 텍스처를 썼다 → 8비트 sRGB `.nonLinear`로.
                    .drawingGroup(opaque: false, colorMode: .nonLinear)
                    .blur(radius: blur)
                // v2.7.0 — 유성 체이스: 머리가 노치를 지나는 순간 그 자리만 흰빛으로 타오르는 이동 하이라이트.
                if comet, nearTop > 0.02 {
                    shape
                        .fill(
                            RadialGradient(
                                gradient: Gradient(stops: [
                                    .init(color: Color.white.opacity(min(1.0, 0.78 * peak * nearTop)), location: 0.0),
                                    .init(color: glow.topColor.opacity(min(1.0, 0.46 * peak * nearTop)), location: 0.42),
                                    .init(color: Color.clear, location: 1.0)
                                ]),
                                center: UnitPoint(x: 0.5 + headDX * 0.36, y: 0.5),
                                startRadius: 0,
                                endRadius: max(24, (width + halo * 1.4) * 0.42)
                            )
                        )
                        .frame(width: width + topEarRadius * 2 + halo * 1.4, height: height + halo)
                        .blur(radius: max(1.5, blur * 0.45))
                }
            }
            // v2.4.0: 위쪽으로는 절대 커지지 않는다 — 화면 맨 위(하드웨어 베젤 y = 0)에 flush로 고정되고
            // 왼쪽·오른쪽·아래쪽으로만 빛이 번진다. (예전에는 halo/2 만큼 아래로 밀려 알약 위에 틈이 생겼다)
            .frame(width: width + topEarRadius * 2 + halo * 3, height: height + halo * 2, alignment: .top)
            .allowsHitTesting(false)
        }
    }
}
