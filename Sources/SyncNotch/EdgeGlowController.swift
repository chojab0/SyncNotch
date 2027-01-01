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

    private weak var settings: SettingsStore?
    private weak var engine: PlayerEngine?
    private weak var notch: NotchController?
    private weak var spectrum: SpectrumEngine?
    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var screenObserver: NSObjectProtocol?
    private var enabled = false
    private var suspended = false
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
            statusText = "켜짐 — 화면 가장자리와 노치 둘레가 음악에 맞춰 빛나요"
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
        guard let screen = NotchGeometry.primaryScreen(), let notch = notch else { return nil }
        let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.isMovable = false
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
        // 노치 패널(statusWindow+1) 바로 아래 — 노치 알약은 또렷하게 위에 있고, 일반 앱 창·Dock 위로 빛이 보인다.
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)))
        let host = NSHostingView(rootView: EdgeGlowView(controller: self, notch: notch))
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
        let target = Self.energy(from: bars)
        let next = energy + (target - energy) * (target > energy ? 0.55 : 0.14)
        if abs(next - energy) > 0.0015 { energy = next }
        let angle = (sweepDegrees + dt * (14.0 + 205.0 * energy)).truncatingRemainder(dividingBy: 360.0)
        if abs(angle - sweepDegrees) > 0.02 { sweepDegrees = angle }
    }

    /// 6밴드에서 뽑은 에너지(0...1): 서브베이스·저음(킥)에 무게를 싣고 전체 RMS를 더한다.
    static func energy(from bars: [Double]) -> Double {
        guard bars.count >= 6 else { return 0 }
        let bass = bars[0] * 0.6 + bars[1] * 0.4
        let rms = sqrt(bars.reduce(0.0) { $0 + $1 * $1 } / Double(bars.count))
        return min(1.0, max(0.0, bass * 0.55 + rms * 0.65))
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

// MARK: - 엣지 라이트 뷰

/// 화면 가장자리 + 노치 알약 둘레를 따라 번지는 엣지 라이트 뷰.
struct EdgeGlowView: View {
    @ObservedObject var controller: EdgeGlowController
    @ObservedObject var notch: NotchController

    private struct PillGeometry: Equatable {
        var width: CGFloat
        var height: CGFloat
        var radius: CGFloat
        var topOffset: CGFloat
        var hasNotch: Bool
    }

    private func pillGeometry(_ m: NotchMetrics) -> PillGeometry {
        if notch.expanded {
            return PillGeometry(width: m.expandedWidth,
                                height: NotchGeometry.expandedShapeHeight(m, lyricExtra: notch.lyricExtraInPanel),
                                radius: m.hasNotch ? 32 : 26,
                                topOffset: m.topOffset,
                                hasNotch: m.hasNotch)
        }
        let width = NotchGeometry.auxPillWidth(m, aux: notch.aux)
        return PillGeometry(width: width,
                            height: m.notchHeight,
                            radius: m.hasNotch ? 12 : m.notchHeight / 2,
                            topOffset: m.topOffset,
                            hasNotch: m.hasNotch)
    }

    var body: some View {
        GeometryReader { geo in
            let m = notch.metrics
            let pill = pillGeometry(m)
            let brightness = 0.30 + 0.70 * controller.energy
            let gradient = AngularGradient(
                gradient: Gradient(colors: [controller.topColor, controller.bottomColor,
                                            controller.topColor, controller.bottomColor,
                                            controller.topColor]),
                center: .center,
                angle: .degrees(controller.sweepDegrees)
            )
            ZStack {
                // 1) 화면 네 변 둘레 글로우 (부드럽게 번지는 둥근 사각형 테두리)
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .stroke(gradient, lineWidth: 12)
                    .blur(radius: 22)
                    .padding(6)
                    .opacity(0.80 * brightness)

                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(gradient, lineWidth: 2.2)
                    .blur(radius: 3)
                    .padding(4)
                    .opacity(0.50 * brightness)

                // 2) 상단 중앙: 노치 알약을 감싸는 랩 엣지 — 알약 실제 크기·높이·모서리 반경을 그대로 따라간다.
                CompactNotchShape(bottomRadius: pill.radius + 5, roundTop: !pill.hasNotch)
                    .stroke(gradient, lineWidth: 11)
                    .frame(width: pill.width + 22, height: pill.height + 12)
                    .blur(radius: 15)
                    .position(x: geo.size.width / 2, y: pill.topOffset + pill.height / 2 + 1)
                    .opacity(0.85 * brightness)

                CompactNotchShape(bottomRadius: pill.radius + 2, roundTop: !pill.hasNotch)
                    .stroke(gradient, lineWidth: 2.4)
                    .blur(radius: 2.5)
                    .frame(width: pill.width + 8, height: pill.height + 4)
                    .position(x: geo.size.width / 2, y: pill.topOffset + pill.height / 2)
                    .opacity(0.70 * brightness)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(notch.expanded ? NotchMotion.expand : NotchMotion.collapse, value: pill)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
