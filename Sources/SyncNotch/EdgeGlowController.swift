import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

/// 오디오에 반응하는 **엣지 라이트** (v2.2) — 화면 가장자리와 노치 알약 둘레를 따라 빛이 번진다.
/// - 화면 네 변: 부드럽게 번지는 둥근 사각형 테두리 글로우 + 천천히 회전하는 앵귤러 그라데이션 스윕
/// - 상단 중앙: SyncNotch 알약의 **실제 폭·높이·모서리 반경**을 그대로 감싸는 랩 엣지.
///   접힘 ↔ 펼침 ↔ HUD/연결/충전 모핑과 **같은 스프링**(NotchMotion)으로 함께 움직인다.
///   (다른 앱의 엣지 라이트와 달리 노치에 음악 표시가 있으면 그 크기에 맞춰 엣지가 따라 움직인다)
/// - 밝기와 스윕 회전 속도는 SpectrumEngine의 실시간 6밴드(서브베이스 + 전체 RMS)에 반응한다.
/// - 클릭 통과(ignoresMouseEvents) 창이라 다른 앱 조작을 막지 않고, 잠금 중·화면 잠자기 중에는 숨긴다.
@MainActor
final class EdgeGlowController: ObservableObject {

    @Published private(set) var isActive = false
    @Published private(set) var energy: Double = 0        // 0...1 평활된 오디오 에너지
    @Published private(set) var sweepDegrees: Double = 0  // 회전 스윕 각도(도)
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
    private var enabled = false
    private var suspended = false
    private var musicPlaying = false
    private var lastTick: CFTimeInterval = CACurrentMediaTime()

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
            Task { @MainActor [weak self] in self?.musicPlaying = (snap.state == .playing) }
        }.store(in: &cancellables)

        // 현재 설정값을 즉시 반영 (발행 시작값과 동기화)
        thickness = min(48, max(4, settings.edgeGlowThickness))
        intensity = min(1.5, max(0.2, settings.edgeGlowIntensity))
        blurRadius = min(48, max(6, settings.edgeGlowBlur))
        musicPlaying = (engine.snapshot.state == .playing)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.positionWindow()
                if self.enabled && !self.suspended { self.show() }
            }
        }
        refreshColors()
    }

    // MARK: - 표시 상태

    func setEnabled(_ enabled: Bool, suspended: Bool) {
        self.enabled = enabled
        self.suspended = suspended
        if enabled && !suspended {
            show()
            statusText = "켜짐 — 배경화면 위에서 화면 가장자리와 노치 둘레가 음악에 맞춰 빛나요"
        } else {
            hide()
            statusText = enabled ? "잠금 중에는 숨겨요" : "꺼짐"
        }
    }

    private func show() {
        if window == nil { window = makeWindow() }
        guard let w = window else { return }
        positionWindow()
        w.orderFrontRegardless()
        if !isActive { isActive = true }
    }

    private func hide() {
        window?.orderOut(nil)
        if isActive { isActive = false }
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
        // v2.3: 별도 앱 창처럼 보이지 않도록 **배경화면 레벨**(desktopWindow + 2)에 깐다.
        // 라이브 가사 바탕화면(desktopWindow + 1) 바로 위·일반 앱 창과 Dock 아래다.
        // (노치 알약 둘레의 랩 글로우는 NotchRootView 안에서 노치 패널 레벨로 따로 그린다)
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        w.level = NSWindow.Level(rawValue: desktop + 2)
        let host = NSHostingView(rootView: EdgeGlowView(controller: self))
        host.frame = NSRect(origin: .zero, size: screen.frame.size)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.setFrame(screen.frame, display: true)
        return w
    }

    // MARK: - 오디오 에너지 · 색

    private func consume(_ bars: [Double]) {
        guard enabled, !suspended else { return }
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
        if let o = screenObserver {
            NotificationCenter.default.removeObserver(o)
            screenObserver = nil
        }
        window?.orderOut(nil)
        window = nil
        cancellables.removeAll()
        isActive = false
    }
}

// MARK: - 엣지 라이트 뷰 (v2.3 — 배경화면 레벨 화면 네 변 글로우, Metal 가속)

/// 배경화면 위에서 화면 네 변을 따라 번지는 엣지 라이트.
/// - v2.3.1: SwiftUI `.blur(radius:)`를 전혀 쓰지 않는다 — 블러 필터는 Retina 전체 화면에서 매 프레임
///   수백만 픽셀을 다시 계산해 배경화면 프레임을 떨어뜨렸다. 대신 **두께가 다른 5겹 둥근 스트로크**를
///   겹쳐 소프트 블룸을 만들고, `.drawingGroup()`으로 Metal 텍스처 한 장에 합성한다.
///   프레임마다 바뀌는 것은 회전 각도뿐이라 GPU 부하가 거의 없다.
/// - 두께(thickness) · 강도(intensity) · 번짐(blurRadius) 슬라이더를 그대로 반영한다.
struct EdgeGlowView: View {
    @ObservedObject var controller: EdgeGlowController

    var body: some View {
        GeometryReader { geo in
            let thickness = CGFloat(controller.thickness)
            let intensity = CGFloat(controller.intensity)
            let spread = CGFloat(controller.blurRadius)
            let energy = controller.energy
            // 기본 밝기를 높이고(0.52) 저음 펄스에 크게 반응(0.68)하도록 — 일반 음량에서도 쨍하게 보인다.
            let peak = min(1.0, max(0.0, (0.52 + 0.68 * energy) * intensity))
            let gradient = AngularGradient(
                gradient: Gradient(colors: [controller.topColor, controller.bottomColor,
                                            controller.topColor, controller.bottomColor,
                                            controller.topColor]),
                center: .center,
                angle: .degrees(controller.sweepDegrees)
            )
            ZStack {
                // 바깥 → 안쪽으로 폭이 줄고 불투명도가 올라가는 5겹 스트로크 (필터 없는 소프트 블룸)
                glowStroke(gradient: gradient, radius: 38, lineWidth: thickness + spread * 1.55, opacity: 0.10 * peak)
                glowStroke(gradient: gradient, radius: 36, lineWidth: thickness + spread * 1.05, opacity: 0.16 * peak)
                glowStroke(gradient: gradient, radius: 32, lineWidth: thickness + spread * 0.62, opacity: 0.26 * peak)
                glowStroke(gradient: gradient, radius: 28, lineWidth: thickness * 0.82 + spread * 0.24, opacity: 0.48 * peak)
                glowStroke(gradient: gradient, radius: 24, lineWidth: max(2.6, thickness * 0.22), opacity: 0.96 * peak)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // SwiftUI 블러 대신 Metal 텍스처로 합성해 GPU가 60fps로 부드럽게 그린다.
            .drawingGroup(opaque: false, colorMode: .linear)
            .animation(.easeOut(duration: 0.12), value: thickness)
            .animation(.easeOut(duration: 0.12), value: spread)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func glowStroke(gradient: AngularGradient, radius: CGFloat, lineWidth: CGFloat, opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(gradient, lineWidth: lineWidth)
            .padding(4)
            .opacity(min(1.0, max(0.0, opacity)))
    }
}

// MARK: - 노치 알약 둘레 랩 글로우 (노치 패널 레벨 — 앱이 전체 화면이어도 노치 림이 살아 있다)

/// 노치 패널(NotchRootView) 안에서 검은 알약 바로 뒤에 그리는 엣지 랩 글로우.
/// - 엣지 라이트가 켜져 있을 때만 보이고, 알약의 실제 폭·높이·모서리 반경을 스프링과 함께 따라간다.
/// - 같은 두께·강도·번짐 설정과 앨범 팔레트·오디오 에너지를 그대로 공유한다.
/// - 블러 필터 없이 여러 겹 스트로크로 번짐을 만든다 (작은 영역이라도 매 프레임 부담 없음).
struct NotchWrapGlow: View {
    @ObservedObject var glow: EdgeGlowController
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    let roundTop: Bool

    var body: some View {
        let thickness = CGFloat(glow.thickness)
        let intensity = CGFloat(glow.intensity)
        let spread = CGFloat(glow.blurRadius)
        let peak = min(1.0, max(0.0, (0.55 + 0.68 * glow.energy) * intensity))
        let gradient = AngularGradient(
            gradient: Gradient(colors: [glow.topColor, glow.bottomColor,
                                        glow.topColor, glow.bottomColor,
                                        glow.topColor]),
            center: .center,
            angle: .degrees(glow.sweepDegrees)
        )
        let bloomWidth = min(24, max(8, thickness * 0.85))
        ZStack {
            CompactNotchShape(bottomRadius: radius + 6, roundTop: roundTop)
                .stroke(gradient, lineWidth: bloomWidth + min(14, spread * 0.5))
                .frame(width: width + 20, height: height + 14)
                .opacity(min(1.0, 0.22 * peak))

            CompactNotchShape(bottomRadius: radius + 4, roundTop: roundTop)
                .stroke(gradient, lineWidth: bloomWidth)
                .frame(width: width + 12, height: height + 8)
                .opacity(min(1.0, 0.52 * peak))

            CompactNotchShape(bottomRadius: radius + 2, roundTop: roundTop)
                .stroke(gradient, lineWidth: 3)
                .frame(width: width + 6, height: height + 3)
                .opacity(min(1.0, 0.96 * peak))
        }
        .frame(width: width + 20 + 8, height: height + 14 + 4)
        .drawingGroup(opaque: false, colorMode: .linear)
        .allowsHitTesting(false)
    }
}
