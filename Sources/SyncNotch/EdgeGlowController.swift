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
    /// v2.4.0 — 엣지 창 가려짐(occlusion) 감시·상태.
    private var occlusionToken: NSObjectProtocol?
    private var occluded = false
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
            statusText = "켜짐 — 배경화면 위(앱 창 뒤)에서 화면 가장자리가 음악에 맞춰 빛나요"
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
        // 창이 막 올라오면 occlusionState가 아직 안 갱신될 수 있어 잠시 뒤 한 번 더 확인한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            Task { @MainActor [weak self] in self?.refreshOcclusion() }
        }
    }

    private func hide() {
        window?.orderOut(nil)
        if isActive { isActive = false }
        refreshOcclusion()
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
        guard enabled, !suspended, !occluded else { return }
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
            // 기본 밝기를 높이고(0.52) 저음 펄스에 크게 반응(0.68)하도록 — 일반 음량에서도 빛이 살아 있다.
            let peak = min(1.0, max(0.0, (0.52 + 0.68 * energy) * intensity))
            // 빛이 화면 안쪽으로 스며드는 깊이 — 두께·번짐 슬라이더를 그대로 반영한다.
            let depth = max(24, thickness * 2.2 + spread * 2.0)
            let sweep = controller.sweepDegrees
            let top = swept(controller.topColor, controller.bottomColor, degrees: sweep)
            let bottom = swept(controller.bottomColor, controller.topColor, degrees: sweep + 150)
            let left = swept(controller.topColor, controller.bottomColor, degrees: sweep + 75)
            let right = swept(controller.bottomColor, controller.topColor, degrees: sweep + 225)
            let bandAlpha = min(1.0, 0.56 * peak)
            let cornerAlpha = min(1.0, 0.30 * peak)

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
            }
            .frame(width: w, height: h)
            // SwiftUI 블러 대신 Metal 텍스처로 합성해 GPU가 60fps로 부드럽게 그린다.
            .drawingGroup(opaque: false, colorMode: .linear)
            .animation(.easeOut(duration: 0.12), value: thickness)
            .animation(.easeOut(duration: 0.12), value: spread)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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
        // 알약 둘레로 새어 나오는 빛의 두께 — 두께·번짐 슬라이더에 부드럽게 반응한다.
        let halo = min(26, max(8, thickness * 0.42 + spread * 0.42))
        let blur = max(3.5, min(16, halo * 0.62))
        CompactNotchShape(bottomRadius: radius + halo * 0.7, roundTop: roundTop)
            .fill(gradient)
            .frame(width: width + halo * 1.4, height: height + halo)
            .opacity(min(1.0, 0.70 * peak))
            .drawingGroup(opaque: false, colorMode: .linear)
            .blur(radius: blur)
            // v2.4.0: 위쪽으로는 절대 커지지 않는다 — 화면 맨 위(하드웨어 베젤 y = 0)에 flush로 고정되고
            // 왼쪽·오른쪽·아래쪽으로만 빛이 번진다. (예전에는 halo/2 만큼 아래로 밀려 알약 위에 틈이 생겼다)
            .frame(width: width + halo * 3, height: height + halo * 2, alignment: .top)
            .allowsHitTesting(false)
    }
}
