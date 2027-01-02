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
    /// v2.4.2: 카드 안 앨범 표지를 누르면 잠금화면 전체를 앨범 배경으로 펼친 상태.
    @Published private(set) var isFullArtExpanded = false

    private weak var settings: SettingsStore?
    private weak var engine: PlayerEngine?
    private weak var locks: LockScreenManager?
    private weak var spectrum: SpectrumEngine?
    /// v2.4.2: 카드 안 음량 슬라이더가 시스템 CoreAudio 음량에 실시간 연결된다.
    private weak var system: SystemControls?

    private var panel: LockCardPanel?
    /// v2.4.2: 전체 앨범 배경 창 — 카드 창 바로 아래(같은 레벨, 카드보다 뒤)에 깔린다.
    private var backdropPanel: FullArtBackdropPanel?
    private var backdropSkyLightDelegated = false
    /// v2.6.1 — 전체 앨범 배경(왼쪽 큰 앨범 + 오른쪽 싱크 가사) 화면 모델과 구독.
    private var fullArtModel: FullArtLockModel?
    private var fullArtCancellables = Set<AnyCancellable>()
    /// v2.6.1 — 전체 앨범 배경 중 Esc 키로 바로 접기 (앱이 키를 받을 때만 동작하는 로컬 모니터).
    private var fullArtEscMonitor: Any?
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
        // v2.4.2: 카드 위치(왼쪽/가운데/오른쪽 아래) · 아래 여유 변경 → 미리보기 중에도 즉시 이동.
        settings.$lockScreenCardPosition.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$lockScreenCardBottomOffset.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        // v2.6.1 — 미리보기 드래그로 정한 사용자 지정 위치(가로·세로) + 사용 여부.
        settings.$lockCardPosX.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$lockCardPosY.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$useCustomLockCardPosition.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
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
        // v2.4.2: 전체 앨범 배경도 함께 정리한다.
        removeFullArtEscMonitor()
        fullArtCancellables.removeAll()
        fullArtModel = nil
        isFullArtExpanded = false
        if let backdrop = backdropPanel {
            if backdropSkyLightDelegated {
                NotchSkyLight.shared?.undelegate(backdrop)
                backdropSkyLightDelegated = false
            }
            backdrop.orderOut(nil)
            backdrop.contentView = nil
            backdropPanel = nil
        }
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

        let frame = currentWindowFrame(screenFrame: screen.frame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if panel.level != Self.lockLevel { panel.level = Self.lockLevel }
        if panel.collectionBehavior != Self.behavior { panel.collectionBehavior = Self.behavior }
        // v2.6.1 — 전체 앨범 배경이 펼쳐져 있는 동안에는 하단 카드 창을 함부로 올리지 않는다
        // (앨범·가사·컨트롤은 배경 창 왼쪽 열이 담당, 노치 알약은 배경보다 위에 유지).
        if isFullArtExpanded {
            if panel.isVisible { panel.orderOut(nil) }
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        // v2.4.2: 전체 앨범 배경이 깔려 있으면 카드 창이 항상 그 위에 있게 한다.
        if let backdrop = backdropPanel {
            backdrop.setFrame(screen.frame, display: true)
            if isFullArtExpanded {
                raiseNotchAboveBackdrop(backdrop)
            } else {
                panel.order(.above, relativeTo: backdrop.windowNumber)
            }
        }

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
        // v2.4.2: 잠금 해제 · 카드 숨김 순간 전체 앨범 배경을 깔끔하게 접고 space에서 분리한다.
        collapseFullArt()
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
        collapseFullArt()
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
        let root = LockScreenNowPlayingView(controller: self, settings: settings, engine: engine, spectrum: spectrum, system: system, clock: engine.clock)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: NSSize(width: LockCardLayout.windowWidth, height: LockCardLayout.windowHeight))
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        panel = p
    }

    private func repositionWindow() {
        guard let panel = panel, let screen = NotchGeometry.primaryScreen() else { return }
        let frame = currentWindowFrame(screenFrame: screen.frame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if let backdrop = backdropPanel {
            if backdrop.frame != screen.frame {
                backdrop.setFrame(screen.frame, display: true)
            }
            // v2.6.1 — 전체 앨범 배경 중에는 노치 알약을 항상 배경 위에 둔다.
            if isFullArtExpanded { raiseNotchAboveBackdrop(backdrop) }
        }
    }

    /// v2.4.2: 설정(가로 위치 · 아래 여유)을 반영한 현재 카드 창 프레임.
    /// v2.6.1 — 사용자 지정 위치(`useCustomLockCardPosition`)가 켜져 있으면 드래그로 정한 정규화 좌표를 쓴다.
    private func currentWindowFrame(screenFrame: CGRect) -> CGRect {
        if let s = settings, s.useCustomLockCardPosition {
            return LockCardLayout.customWindowFrame(screenFrame: screenFrame,
                                                    posX: s.lockCardPosX,
                                                    posY: s.lockCardPosY)
        }
        return LockCardLayout.windowFrame(
            screenFrame: screenFrame,
            position: settings?.lockScreenCardPosition ?? .center,
            bottomOffset: CGFloat(settings?.lockScreenCardBottomOffset ?? Double(LockCardLayout.bottomMargin))
        )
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
            if let backdrop = backdropPanel { delegateBackdropLockSpace(backdrop) }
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
        // v2.7.0 — 이 창 순서 재확인은 **실제로 화면이 잠겨 있을 때만** 한다. 잠금 상태가 아닌데
        // orderFrontRegardless로 창을 끌어올리면 Space 전환·포커스가 SyncNotch 쪽으로 튄다.
        guard LockScreenManager.screenIsActuallyLocked() else { return }
        repositionWindow()
        panel.level = Self.lockLevel
        panel.collectionBehavior = Self.behavior
        if let backdrop = backdropPanel {
            backdrop.level = Self.lockLevel
            backdrop.collectionBehavior = Self.behavior
            // v2.7.0 — 이미 보이는 창은 절대 다시 orderFrontRegardless하지 않는다(Space 이동 가로채기 방지).
            if !backdrop.isVisible { backdrop.orderFrontRegardless() }
            // v2.6.1 — 전체 앨범 배경 중에는 노치 알약을 배경 위에 올려 둔다(앨범·가사만 보이고 노치는 그대로).
            if isFullArtExpanded {
                raiseNotchAboveBackdrop(backdrop)
            }
        }
        if !isFullArtExpanded {
            if !panel.isVisible { panel.orderFrontRegardless() }
            if let backdrop = backdropPanel { panel.order(.above, relativeTo: backdrop.windowNumber) }
        }
        if LockScreenManager.screenIsActuallyLocked() {
            delegateLockSpace(panel)
            if let backdrop = backdropPanel { delegateBackdropLockSpace(backdrop) }
        } else {
            scheduleLockReassert()
        }
    }

    // MARK: - 전체 앨범 배경 (v2.4.2 — 카드 안 앨범 표지를 누르면 잠금화면 전체가 앨범 배경으로)

    /// 카드 안 앨범 표지를 누르면 잠금화면 전체를 현재 앨범 배경으로 펼치거나 접는다.
    func toggleFullArt() {
        setFullArtExpanded(!isFullArtExpanded)
    }

    /// 전체 앨범 배경 펼침/접힘 — 배경 창을 카드 창 바로 아래에 깔거나 거둔다.
    func setFullArtExpanded(_ expanded: Bool) {
        guard expanded != isFullArtExpanded else { return }
        guard expanded else {
            isFullArtExpanded = false
            hideFullArtBackdrop()
            return
        }
        // 카드가 실제로 떠 있을 때만 펼친다.
        guard presented, shouldShowNow() else { return }
        isFullArtExpanded = true
        showFullArtBackdrop()
    }

    /// 잠금 해제 · 카드 숨김 때 전체 앨범 배경을 조용히 접고 space에서 분리한다.
    private func collapseFullArt() {
        guard isFullArtExpanded || backdropPanel != nil else { return }
        isFullArtExpanded = false
        hideFullArtBackdrop()
    }

    private func showFullArtBackdrop() {
        guard let screen = NotchGeometry.primaryScreen(), let engine = engine else {
            isFullArtExpanded = false
            return
        }
        let frame = screen.frame
        // v2.6.1 — 화면 모델을 만들고 PlayerEngine(스냅샷·표지·가사·현재 줄·재생 위치)을 구독한다.
        let model: FullArtLockModel
        if let existing = fullArtModel {
            model = existing
        } else {
            let created = FullArtLockModel()
            fullArtModel = created
            model = created
        }
        applyFullArtSnapshot(model)
        bindFullArtModel(model)
        if backdropPanel == nil {
            let p = FullArtBackdropPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = false
            p.acceptsMouseMovedEvents = false
            p.isMovableByWindowBackground = false
            p.animationBehavior = .none
            p.isExcludedFromWindowsMenu = true
            p.level = Self.lockLevel
            p.collectionBehavior = Self.behavior
            // v2.6.1 — 왼쪽 큰 앨범 + 오른쪽 실시간 싱크 가사 (Apple Music 풀스크린 잠금 레이아웃).
            let root = LockFullArtBackdropView(controller: self, model: model, engine: engine, screenSize: frame.size)
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(origin: .zero, size: frame.size)
            host.autoresizingMask = [.width, .height]
            p.contentView = host
            backdropPanel = p
        }
        guard let backdrop = backdropPanel else { return }
        if backdrop.frame != frame { backdrop.setFrame(frame, display: true) }
        backdrop.alphaValue = 0
        backdrop.level = Self.lockLevel
        backdrop.collectionBehavior = Self.behavior
        // v2.7.0 — 숨어 있을 때만 올린다(이미 보이면 다시 orderFrontRegardless하지 않음).
        if !backdrop.isVisible { backdrop.orderFrontRegardless() }
        // v2.6.1 — 전체 배경이 펼쳐진 동안에는 하단 카드 창을 내리고(내용은 왼쪽 열이 대신한다),
        // 잠금 화면 노치 알약은 배경 위에 그대로 남긴다.
        hideCardForFullArt()
        raiseNotchAboveBackdrop(backdrop)
        installFullArtEscMonitor()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            backdrop.animator().alphaValue = 1
        }, completionHandler: nil)
        if let locks = locks, locks.isLocked, !locks.displayAsleep, LockScreenManager.screenIsActuallyLocked() {
            delegateBackdropLockSpace(backdrop)
        }
        AppLogger.shared.log("잠금화면 전체 앨범 배경 펼침 — 왼쪽 앨범 + 오른쪽 싱크 가사 (window \(backdrop.windowNumber))")
    }

    private func hideFullArtBackdrop() {
        removeFullArtEscMonitor()
        fullArtCancellables.removeAll()
        // v2.6.5 — 전체 배경을 접으면 간주 펼침 상태도 초기화한다(다시 열 때 onAppear가 현재 위치로 맞춘다).
        if let m = fullArtModel, m.interlude.openIndex != nil { m.interlude.openIndex = nil }
        // v2.6.8 — '구간에만 표시' 배경 보컬 자리 표시도 초기화한다.
        fullArtModel?.backingVocal.clear()
        guard let backdrop = backdropPanel else { return }
        backdropPanel = nil
        backdropSkyLightDelegated = false
        // v2.6.1 — 하단 재생 카드를 다시 올린다(잠금 중이면 같은 SkyLight space에 다시 붙인다).
        restoreCardAfterFullArt(aboveBackdrop: backdrop)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            backdrop.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                NotchSkyLight.shared?.undelegate(backdrop)
                backdrop.orderOut(nil)
                backdrop.contentView = nil
            }
        })
        // 페이드아웃이 끝나는 동안에도 노치 알약은 배경 위에 있게 한다.
        raiseNotchAboveBackdrop(backdrop)
        AppLogger.shared.log("잠금화면 전체 앨범 배경 접힘")
    }

    // MARK: - v2.6.1 전체 앨범 배경 — 창 순서 · 카드 숨김/복원 · Esc

    /// 전체 배경 중에는 하단 카드 창을 내린다(잠금 카드의 "presented" 상태는 그대로 유지).
    private func hideCardForFullArt() {
        guard let panel = panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// 전체 배경을 접은 직후 하단 카드를 다시 올린다.
    private func restoreCardAfterFullArt(aboveBackdrop backdrop: NSWindow?) {
        guard presented, let panel = panel else { return }
        panel.level = Self.lockLevel
        panel.collectionBehavior = Self.behavior
        panel.alphaValue = 1
        // v2.7.0 — 숨어 있을 때만 올린다(이미 보이면 순서를 건드리지 않음).
        if !panel.isVisible { panel.orderFrontRegardless() }
        if let backdrop = backdrop { panel.order(.above, relativeTo: backdrop.windowNumber) }
        if let locks = locks, locks.isLocked, !locks.displayAsleep, LockScreenManager.screenIsActuallyLocked() {
            delegateLockSpace(panel)
        }
    }

    /// 잠금 화면 노치 알약(NotchPanel)을 전체 배경 창 바로 위로 올린다 — 같은 레벨에서 순서만 노치가 위.
    /// 잠금 해제·비밀번호 입력은 원래 노치·시스템 잠금 화면이 그대로 처리한다.
    private func raiseNotchAboveBackdrop(_ backdrop: NSWindow) {
        guard backdrop.windowNumber > 0,
              let notch = NSApp.windows.first(where: { $0 is NotchPanel }), notch.isVisible else { return }
        notch.order(.above, relativeTo: backdrop.windowNumber)
    }

    private func installFullArtEscMonitor() {
        guard fullArtEscMonitor == nil else { return }
        fullArtEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }   // Esc
            Task { @MainActor [weak self] in self?.setFullArtExpanded(false) }
            return nil
        }
    }

    private func removeFullArtEscMonitor() {
        if let m = fullArtEscMonitor {
            NSEvent.removeMonitor(m)
            fullArtEscMonitor = nil
        }
    }

    // MARK: - v2.6.1 전체 앨범 배경 — 화면 모델 동기화

    private func applyFullArtSnapshot(_ model: FullArtLockModel) {
        guard let engine = engine else { return }
        if model.title != engine.displayTitle { model.title = engine.displayTitle }
        if model.artist != engine.displayArtist { model.artist = engine.displayArtist }
        // v2.6.3 — 움직이는 앨범 표지(editorialVideo) 조회용 앨범명 · 설정 값
        let album = engine.hasTrack ? engine.snapshot.album : ""
        if model.album != album { model.album = album }
        let animatedOn = settings?.animatedArtworkEnabled ?? true
        if model.animatedArtworkEnabled != animatedOn { model.animatedArtworkEnabled = animatedOn }
        // v2.6.5 — 배경 보컬 표시 방식(항상 표시 ↔ 구간에만 표시)
        let vocalMode = settings?.backingVocalDisplayMode ?? .always
        if model.backingVocalMode != vocalMode { model.backingVocalMode = vocalMode }
        if model.hasTrack != engine.hasTrack { model.hasTrack = engine.hasTrack }
        if model.isPlaying != engine.isPlaying { model.isPlaying = engine.isPlaying }
        if model.isLoved != engine.isLoved { model.isLoved = engine.isLoved }
        if model.artwork !== engine.artwork { model.artwork = engine.artwork }
        if model.isLoadingLyrics != engine.lyricsLoading { model.isLoadingLyrics = engine.lyricsLoading }
        let cleaned = engine.lyrics.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if model.lines != cleaned { model.lines = cleaned }
        if model.activeIndex != engine.currentLineIndex { model.activeIndex = engine.currentLineIndex }
        if model.palette != engine.albumPalette { model.palette = engine.albumPalette }
        let key = engine.snapshot.isActive ? engine.snapshot.trackKey : ""
        if model.trackKey != key {
            model.trackKey = key
            // v2.6.5 — 곡이 바뀌면 이전 곡의 간주 펼침 상태를 지운다.
            if model.interlude.openIndex != nil { model.interlude.openIndex = nil }
            // v2.6.8 — '구간에만 표시' 배경 보컬 자리 표시도 지운다.
            model.backingVocal.clear()
        }
        applyFullArtProgress(model, position: engine.position, duration: engine.snapshot.duration)
        if abs(model.playhead.position - engine.lyricPosition) > 0.0001 {
            model.playhead.position = engine.lyricPosition
        }
    }

    private func applyFullArtProgress(_ model: FullArtLockModel, position: Double, duration: Double) {
        let dur = max(0, duration)
        let frac: CGFloat = dur > 0 ? CGFloat(min(max(position / dur, 0), 1)) : 0
        if abs(model.progress.fraction - frac) > 0.0005 { model.progress.fraction = frac }
        if abs(model.progress.elapsed - position) > 0.01 { model.progress.elapsed = position }
        if model.progress.duration != dur { model.progress.duration = dur }
    }

    private func bindFullArtModel(_ model: FullArtLockModel) {
        fullArtCancellables.removeAll()
        guard let engine = engine else { return }
        let refresh: () -> Void = { [weak self, weak model] in
            Task { @MainActor in
                guard let self = self, let model = model else { return }
                self.applyFullArtSnapshot(model)
            }
        }
        engine.$snapshot.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &fullArtCancellables)
        engine.$artwork.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &fullArtCancellables)
        engine.$lyrics.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &fullArtCancellables)
        engine.$lyricsLoading.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &fullArtCancellables)
        engine.$currentLineIndex.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &fullArtCancellables)
        // 20fps 진행 위치는 진행 막대 모델에만, 카라오케 재생 헤드는 활성 가사 줄에만 흘려보낸다.
        engine.clock.$position.receive(on: RunLoop.main).sink { [weak self, weak model] pos in
            Task { @MainActor in
                guard let self = self, let model = model, let engine = self.engine else { return }
                self.applyFullArtProgress(model, position: pos, duration: engine.snapshot.duration)
            }
        }.store(in: &fullArtCancellables)
        engine.clock.$lyricPosition.receive(on: RunLoop.main).sink { [weak model] pos in
            Task { @MainActor in
                guard let model = model else { return }
                if abs(model.playhead.position - pos) > 0.0001 { model.playhead.position = pos }
            }
        }.store(in: &fullArtCancellables)
        // v2.6.3 — 설정의 '움직이는 앨범 표지' 토글이 바로 전체 앨범 배경에도 반영되게 한다.
        settings?.$animatedArtworkEnabled.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &fullArtCancellables)
        // v2.6.5 — 배경 보컬 표시 방식 변경도 전체 앨범 배경 가사에 바로 반영
        settings?.$backingVocalDisplayMode.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &fullArtCancellables)
    }

    private func delegateBackdropLockSpace(_ backdrop: FullArtBackdropPanel) {
        guard !backdropSkyLightDelegated else { return }
        NotchSkyLight.shared?.delegate(backdrop)
        backdropSkyLightDelegated = true
    }
}

/// 잠금화면 전체 앨범 배경 전용 창 — 카드 창과 같은 레벨·같은 SkyLight space에 붙되 항상 카드보다 아래.
final class FullArtBackdropPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// macOS 기본 창 제약을 막아 화면 전체(screen.frame)에 정확히 머문다.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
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
