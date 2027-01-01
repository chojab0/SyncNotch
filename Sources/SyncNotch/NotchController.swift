import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

/// 다이나믹 아일랜드 패널 창을 관리한다.
/// - 접힘/펼침 프레임 계산, 호버 감지, 바깥 클릭으로 닫기
/// - 잠금 화면 모드(높은 창 레벨), Glance 양보 숨김, 화면 잠자기 숨김
@MainActor
final class NotchController: ObservableObject {

    enum WindowMode: Equatable {
        case hidden
        case normal
        case lock
    }

    @Published private(set) var metrics: NotchMetrics = NotchMetrics()
    @Published private(set) var expanded = false
    @Published private(set) var pinned = false
    @Published private(set) var windowMode: WindowMode = .hidden
    @Published private(set) var lyricExtraInPanel = false

    private var panel: NotchPanel?
    private var settleWork: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var lastInsideExpanded: Date = .distantPast
    private var screenObserver: NSObjectProtocol?
    private var clickGlobalMonitor: Any?
    private var clickLocalMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    private var settings: SettingsStore?
    private var engine: PlayerEngine?
    private var system: SystemControls?
    private var locks: LockScreenManager?
    private var login: LaunchAtLoginManager?
    private var keyboardClean: KeyboardCleanController?
    private var spectrum: SpectrumEngine?

    var lyricBarVisible: Bool {
        guard let settings = settings, let engine = engine else { return false }
        return settings.showLyricBar && !engine.barText.isEmpty
    }

    // MARK: - 설정

    func configure(settings: SettingsStore,
                   engine: PlayerEngine,
                   system: SystemControls,
                   locks: LockScreenManager,
                   login: LaunchAtLoginManager,
                   keyboardClean: KeyboardCleanController,
                   spectrum: SpectrumEngine) {
        self.settings = settings
        self.engine = engine
        self.system = system
        self.locks = locks
        self.login = login
        self.keyboardClean = keyboardClean
        self.spectrum = spectrum

        recomputeMetrics()
        setupPanel()
        bind()
        startHoverMonitor()
        startClickMonitors()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recomputeMetrics()
            }
        }
        refreshPresentation()
    }

    func shutdown() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        if let m = clickGlobalMonitor { NSEvent.removeMonitor(m); clickGlobalMonitor = nil }
        if let m = clickLocalMonitor { NSEvent.removeMonitor(m); clickLocalMonitor = nil }
        if let o = screenObserver { NotificationCenter.default.removeObserver(o); screenObserver = nil }
        panel?.orderOut(nil)
    }

    private func setupPanel() {
        guard let settings = settings, let engine = engine, let system = system,
              let locks = locks, let login = login, let keyboardClean = keyboardClean, let spectrum = spectrum else { return }
        let p = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = false
        p.level = Self.normalLevel
        p.collectionBehavior = Self.behavior
        let root = NotchRootView(controller: self, settings: settings, engine: engine, locks: locks,
                                 system: system, login: login, keyboardClean: keyboardClean, spectrum: spectrum)
        let host = NSHostingView(rootView: root)
        p.contentView = host
        panel = p
    }

    private static var normalLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
    }

    private static var lockLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
    }

    private static var behavior: NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    // MARK: - 상태 구독

    private func bind() {
        guard let settings = settings, let engine = engine, let locks = locks else { return }
        let refresh: () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.refreshPresentation() }
        }
        settings.$showNotch.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$showLyricBar.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$lockScreenMode.receive(on: RunLoop.main).sink { _ in
            Task { @MainActor [weak self] in
                self?.locks?.syncWithMode()
                self?.refreshPresentation()
            }
        }.store(in: &cancellables)
        engine.$barText.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$isLocked.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$presentation.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$displayAsleep.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
    }

    func recomputeMetrics() {
        guard let screen = NotchGeometry.primaryScreen() else { return }
        metrics = NotchGeometry.metrics(for: screen)
        refreshPresentation()
    }

    // MARK: - 창 표시 상태

    func refreshPresentation() {
        guard let settings = settings, let locks = locks, let panel = panel else { return }

        if !settings.showNotch || locks.displayAsleep {
            hidePanel()
            return
        }

        if locks.presentation != nil {
            // 잠금화면 노치 UI (실제 잠금 또는 미리보기)
            if expanded {
                expanded = false
                pinned = false
            }
            lyricExtraInPanel = false
            windowMode = .lock
            panel.level = Self.lockLevel
            panel.collectionBehavior = Self.behavior
            applyFrame(NotchGeometry.lockWindowFrame(metrics), force: true)
            panel.orderFrontRegardless()
            return
        }

        if locks.isLocked && settings.lockScreenMode == .hideForGlance {
            hidePanel()
            return
        }

        let wasNormal = (windowMode == .normal)
        windowMode = .normal
        panel.level = Self.normalLevel
        panel.collectionBehavior = Self.behavior
        let extra = lyricBarVisible
        lyricExtraInPanel = extra

        if expanded {
            applyFrame(NotchGeometry.expandedWindowFrame(metrics, lyricExtra: extra), force: true)
            panel.orderFrontRegardless()
        } else {
            applyFrame(NotchGeometry.compactWindowFrame(metrics, lyricBarVisible: extra), force: !wasNormal)
            panel.orderFrontRegardless()
        }
    }

    private func hidePanel() {
        if expanded {
            expanded = false
            pinned = false
        }
        windowMode = .hidden
        panel?.orderOut(nil)
    }

    private func applyFrame(_ frame: CGRect, force: Bool) {
        guard let panel = panel else { return }
        if !force && panel.frame.equalTo(frame) { return }
        settleWork?.cancel()
        settleWork = nil
        panel.setFrame(frame, display: true)
    }

    // MARK: - 펼치기 / 접기

    func expand(pinned pin: Bool = false) {
        guard windowMode == .normal, let panel = panel else { return }
        if expanded {
            if pin { self.pinned = true }
            return
        }
        settleWork?.cancel()
        settleWork = nil
        let extra = lyricBarVisible
        lyricExtraInPanel = extra
        // 창을 먼저 펼친 영역(+그림자 여백)으로 키우고, 검은 모양은 스프링 애니메이션으로 자라게 한다.
        panel.setFrame(NotchGeometry.expandedWindowFrame(metrics, lyricExtra: extra), display: true)
        pinned = pin
        lastInsideExpanded = Date()
        withAnimation(.spring(response: 0.44, dampingFraction: 0.78)) {
            expanded = true
        }
        panel.orderFrontRegardless()
    }

    func collapse() {
        guard expanded else { return }
        settleWork?.cancel()
        pinned = false
        let m = metrics
        let barVisible = lyricBarVisible
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, !self.expanded, self.windowMode == .normal else { return }
                self.applyFrame(NotchGeometry.compactWindowFrame(m, lyricBarVisible: barVisible), force: true)
                self.panel?.orderFrontRegardless()
            }
        }
        settleWork = work
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            expanded = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)
    }

    /// 메뉴/설정에서 노치 미리보기 등을 열 때: 잠금 상태가 아니면 펼쳐서 고정.
    func expandPinned() {
        guard windowMode == .normal else { return }
        expand(pinned: true)
    }

    // MARK: - 호버 / 클릭 감시

    private func startHoverMonitor() {
        let t = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollHover()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
    }

    private func pollHover() {
        guard let settings = settings, let keyboardClean = keyboardClean else { return }
        guard windowMode == .normal, settings.showNotch, !keyboardClean.isActive else { return }
        let mouse = NSEvent.mouseLocation
        let now = Date()

        if expanded {
            let rect = NotchGeometry.expandedShapeRect(metrics, lyricExtra: lyricExtraInPanel).insetBy(dx: -4, dy: -4)
            if rect.contains(mouse) {
                lastInsideExpanded = now
            } else if !pinned && now.timeIntervalSince(lastInsideExpanded) > 0.32 {
                collapse()
            }
        } else {
            let rect = NotchGeometry.compactWindowFrame(metrics, lyricBarVisible: lyricBarVisible)
            if rect.contains(mouse) {
                if settings.expandOnHover {
                    expand(pinned: false)
                }
                lastInsideExpanded = now
            }
        }
    }

    private func startClickMonitors() {
        clickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleOutsideClick()
            }
        }
        clickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleLocalClick()
            }
            return event
        }
    }

    private func handleOutsideClick() {
        guard expanded else { return }
        collapse()
    }

    private func handleLocalClick() {
        guard windowMode == .normal else { return }
        let mouse = NSEvent.mouseLocation
        if !expanded {
            let rect = NotchGeometry.compactWindowFrame(metrics, lyricBarVisible: lyricBarVisible)
            if rect.contains(mouse) {
                expand(pinned: false)
            }
        } else if pinned {
            let rect = NotchGeometry.expandedShapeRect(metrics, lyricExtra: lyricExtraInPanel)
            if !rect.contains(mouse) {
                collapse()
            }
        }
    }

    /// HUD가 지금 떠도 되는지 (노치가 정상 표시 중이고 펼쳐지지 않았을 때).
    var hudAllowed: Bool {
        windowMode == .normal && !expanded && !(keyboardClean?.isActive ?? false)
    }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
