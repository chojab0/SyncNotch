import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

/// 잠금화면 리퀴드 글래스 Now Playing 카드 컨트롤러 (v2.4.0 → v2.4.2 정품 Liquid Glass · 4행 카드).
/// - `locks.isLocked && settings.lockScreenNowPlayingEnabled && engine.hasTrack`일 때만
///   화면 아래 가운데에 카드를 띄운다(잠금 중에도 일시정지된 곡은 표시).
/// - 노치와 **같은** `NotchSkyLight` 잠금 화면 space(레벨 400)에 자기 창을 따로 붙이고,
///   잠금 해제 즉시 페이드아웃 → space 분리 → orderOut — 데스크톱에 남지 않는다.
/// - `startPreview()`는 실제로 잠그지 않고 약 3.2초간 카드만 보여 준다.
@MainActor
final class LockScreenNowPlayingController: ObservableObject {

    /// SwiftUI 카드가 등장/퇴장 애니메이션을 거는 상태.
    @Published private(set) var presented = false
    /// 미리보기 중인지 (실제 잠금이 아니어도 카드를 보여 준다).
    @Published private(set) var isPreview = false

    private weak var settings: SettingsStore?
    private weak var engine: PlayerEngine?
    private weak var locks: LockScreenManager?
    private weak var spectrum: SpectrumEngine?
    /// v2.4.2: 카드 안 음량 슬라이더가 시스템 CoreAudio 음량에 실시간 연결된다.
    private weak var system: SystemControls?

    private var panel: LockCardPanel?
    private var cancellables = Set<AnyCancellable>()
    private var workspaceTokens: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?

    private var previewWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var reassertWork: DispatchWorkItem?
    private var reassertAttempts = 0
    private var showGeneration = 0

    // 잠금 화면 SkyLight 위임 상태
    private var skyLightDelegated = false

    /// 잠금 화면 위 최상위 레벨 — 노치 패널과 같은 `CGShieldingWindowLevel() + 1`.
    private static var lockLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
    }

    private static var behavior: NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
    }

    // MARK: - 설정

    func configure(settings: SettingsStore, engine: PlayerEngine, locks: LockScreenManager, spectrum: SpectrumEngine, system: SystemControls) {
        guard self.settings == nil else { return }
        self.settings = settings
        self.engine = engine
        self.locks = locks
        self.spectrum = spectrum
        self.system = system

        let refresh: () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.evaluate() }
        }
        settings.$lockScreenNowPlayingEnabled.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$lockScreenNowPlayingShowLyrics.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        engine.$snapshot.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$isLocked.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$displayAsleep.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.repositionWindow() }
        }

        let wc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            workspaceTokens.append(wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    // 잠금 상태가 wake 직후 잠깐 늦게 반영될 수 있어 조금 기다렸다가 다시 확인한다.
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    self?.evaluate()
                }
            })
        }
    }

    func shutdown() {
        previewWork?.cancel()
        previewWork = nil
        hideWork?.cancel()
        hideWork = nil
        reassertWork?.cancel()
        reassertWork = nil
        if let o = screenObserver {
            NotificationCenter.default.removeObserver(o)
            screenObserver = nil
        }
        let wc = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens { wc.removeObserver(token) }
        workspaceTokens.removeAll()
        if let p = panel {
            undelegateLockSpace(p)
            p.orderOut(nil)
        }
        panel = nil
        cancellables.removeAll()
    }

    // MARK: - 미리보기

    /// 실제로 맥을 잠그지 않고 카드만 약 3.2초간 보여 준다.
    func startPreview() {
        isPreview = true
        previewWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.previewWork = nil
                self?.isPreview = false
                self?.evaluate()
            }
        }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: work)
        AppLogger.shared.log("잠금화면 재생 카드 미리보기")
        evaluate()
    }

    // MARK: - 표시 여부 판정

    private func shouldShowNow() -> Bool {
        if isPreview { return true }
        guard let settings = settings, let engine = engine, let locks = locks else { return false }
        return locks.isLocked && !locks.displayAsleep
            && settings.lockScreenNowPlayingEnabled && engine.hasTrack
    }

    private func evaluate() {
        if shouldShowNow() {
            show()
        } else if presented {
            hide()
        } else if hideWork == nil, panel?.isVisible == true {
            // 숨김 애니메이션 없이 남아 있는 창이 있으면 정리(안전장치).
            finishHide()
        }
    }

    // MARK: - 표시 / 숨김

    private func show() {
        hideWork?.cancel()
        hideWork = nil
        guard let screen = NotchGeometry.primaryScreen() else { return }
        if panel == nil { createPanel() }
        guard let panel = panel else { return }

        let frame = LockCardLayout.windowFrame(screenFrame: screen.frame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if panel.level != Self.lockLevel { panel.level = Self.lockLevel }
        if panel.collectionBehavior != Self.behavior { panel.collectionBehavior = Self.behavior }
        if !panel.isVisible { panel.orderFrontRegardless() }

        if !presented {
            showGeneration += 1
            let gen = showGeneration
            // 첫 레이아웃이 opacity 0 · scale 0.92로 그려진 다음 틱에 스프링으로 열어야 등장 애니메이션이 산다.
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.showGeneration == gen, self.panel != nil else { return }
                guard self.shouldShowNow() else { return }
                self.presented = true
                AppLogger.shared.log(self.isPreview ? "잠금화면 재생 카드 표시 (미리보기)" : "잠금화면 재생 카드 표시")
            }
        }
        updateLockSpaceAttachment()
    }

    private func hide() {
        reassertWork?.cancel()
        reassertWork = nil
        reassertAttempts = 0
        guard presented else {
            if hideWork == nil { scheduleFinishHide() }
            return
        }
        showGeneration += 1
        presented = false
        scheduleFinishHide()
    }

    private func scheduleFinishHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.hideWork = nil
                self?.finishHide()
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: work)
    }

    /// 페이드아웃이 끝난 뒤 창을 내리고 잠금 화면 space에서 분리한다 — 데스크톱에 남지 않는다.
    private func finishHide() {
        guard !presented else { return }
        if shouldShowNow() {
            show()
            return
        }
        guard let panel = panel else { return }
        undelegateLockSpace(panel)
        if panel.isVisible { panel.orderOut(nil) }
        panel.contentView = nil
        // 숨은 동안에는 호스팅 뷰를 붙들지 않아 엔진·스펙트럼 발행을 구독하지 않는다(배경 렌더링 비용 0).
        self.panel = nil
        AppLogger.shared.log("잠금화면 재생 카드 숨김")
    }

    private func createPanel() {
        guard let settings = settings, let engine = engine, let spectrum = spectrum, let system = system else { return }
        let p = LockCardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        // 창 그림자는 AppKit이 카드의 둥근 알파 모양을 따라 그린다.
        p.hasShadow = true
        p.ignoresMouseEvents = false
        p.acceptsMouseMovedEvents = false
        p.isMovableByWindowBackground = false
        p.animationBehavior = .none
        p.isExcludedFromWindowsMenu = true
        p.level = Self.lockLevel
        p.collectionBehavior = Self.behavior
        let root = LockScreenNowPlayingView(controller: self, settings: settings, engine: engine, spectrum: spectrum, system: system)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: NSSize(width: LockCardLayout.windowWidth, height: LockCardLayout.windowHeight))
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        panel = p
    }

    private func repositionWindow() {
        guard let panel = panel, let screen = NotchGeometry.primaryScreen() else { return }
        let frame = LockCardLayout.windowFrame(screenFrame: screen.frame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    // MARK: - 잠금 화면 SkyLight space (노치와 같은 space · 레벨 400)

    private func updateLockSpaceAttachment() {
        guard let panel = panel else { return }
        guard let locks = locks, locks.isLocked, !locks.displayAsleep else {
            if skyLightDelegated { undelegateLockSpace(panel) }
            return
        }
        if LockScreenManager.screenIsActuallyLocked() {
            if !skyLightDelegated { delegateLockSpace(panel) }
        } else if !skyLightDelegated {
            // 잠금 알림 직후에는 세션 서버 상태가 아직 false일 수 있어 잠시 뒤 다시 확인한다.
            scheduleLockReassert()
        }
    }

    private func delegateLockSpace(_ panel: LockCardPanel) {
        guard let sky = NotchSkyLight.shared else { return }
        sky.delegate(panel)
        if !skyLightDelegated {
            AppLogger.shared.log("잠금 화면 SkyLight space에 재생 카드 연결 (window \(panel.windowNumber))")
        }
        skyLightDelegated = true
        reassertWork?.cancel()
        reassertWork = nil
        reassertAttempts = 0
    }

    private func undelegateLockSpace(_ panel: LockCardPanel) {
        reassertWork?.cancel()
        reassertWork = nil
        reassertAttempts = 0
        guard skyLightDelegated else { return }
        NotchSkyLight.shared?.undelegate(panel)
        skyLightDelegated = false
        AppLogger.shared.log("잠금 화면 SkyLight space에서 재생 카드 분리")
    }

    private func scheduleLockReassert() {
        guard reassertWork == nil, reassertAttempts < 6 else { return }
        reassertAttempts += 1
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.reassertWork = nil
                self?.reassertLockVisibility()
            }
        }
        reassertWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    private func reassertLockVisibility() {
        guard let panel = panel, presented else { return }
        guard let settings = settings, let engine = engine, let locks = locks else { return }
        guard locks.isLocked, !locks.displayAsleep, settings.lockScreenNowPlayingEnabled, engine.hasTrack else { return }
        repositionWindow()
        panel.level = Self.lockLevel
        panel.collectionBehavior = Self.behavior
        panel.orderFrontRegardless()
        if LockScreenManager.screenIsActuallyLocked() {
            delegateLockSpace(panel)
        } else {
            scheduleLockReassert()
        }
    }
}

/// 잠금화면 재생 카드 전용 창 — 하드웨어 노치 패널과 같은 규칙(제약 무시 · 비활성 패널 클릭 허용).
final class LockCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// macOS 기본 창 제약(화면 가장자리로 밀어내기)을 막아 화면 아래 가운데 제자리에만 머문다.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}
