import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

/// 다이나믹 아일랜드 패널 창을 관리한다.
/// - 접힘/펼침/보조 알약(HUD·연결·충전) 프레임 계산, 호버 감지, 바깥 클릭으로 닫기
/// - 잠금 화면 모드: 화면 잠금 중에는 비공개 SkyLight space(알림 센터 레벨 400)에 창을 붙여
///   실제 macOS 잠금 화면 위에 노치 UI가 보이게 하고, 해제 즉시 space에서 분리한다.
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
    /// 노치 알약에 잠깐 떠 있는 보조 상태 (음량·밝기 HUD / 기기 연결 / 충전).
    @Published private(set) var aux: PillAux?
    /// 보조 알약의 내용이 지금 보이는지 — HUD 전환 시 기존 내용을 먼저 쏙 접고 새 내용을 드러내기 위한 단계 상태.
    @Published private(set) var auxRevealed = true
    /// 접힌 날개의 작은 앨범 아트·스펙트럼을 펼침 직전에 잠깐 집어넣은 상태 (v2.3).
    @Published private(set) var wingContentHidden = false
    /// 펼칠 때만 3pt에서 0pt로 걷히는 초점 모션 블러 반경 (v2.3 — 접힘은 항상 0pt).
    @Published private(set) var expandBlur: CGFloat = 0
    /// v2.3.1: 잠금 해제에서 막 돌아와 컴팩트 노치가 다시 열리는 중 — 재등장 스프링을 expand로 쓴다.
    @Published private(set) var unlockReopenActive = false
    /// v2.4.4 — 마우스가 지금 노치 위에 있는지. 호버 진입 햅틱과
    /// 일시정지 중 호버 시에만 내용 보이기(NotchRootView)에 쓴다.
    @Published private(set) var isHovered = false
    /// v2.5.0 — 펼친 카드에서 지금 보고 있는 탭 (음악 ↔ 타이머).
    @Published private(set) var expandedTab: TimerExpandedTab = .music
    /// v2.4.4 — 호버 진입 햅틱 0.18초 디바운스.
    private var lastHoverEnterHapticAt: Date = .distantPast
    private static let hoverHapticCooldown: TimeInterval = 0.18

    private var panel: NotchPanel?
    private var settleWork: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var lastInsideExpanded: Date = .distantPast
    private var screenObserver: NSObjectProtocol?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var clickGlobalMonitor: Any?
    private var clickLocalMonitor: Any?
    /// v2.5.2 — 마우스 이동 감시(창 밖으로 나가는 즉시 클릭 통과로 전환).
    private var mouseMoveMonitor: Any?
    /// v2.4.3 — Force Click(압력 stage 1 → 2) 로컬 모니터와 직전 압력 단계
    private var forcePressureMonitor: Any?
    private var forcePressureStage = 0
    /// Force Click 동작이 '설정 열기'일 때 설정 창을 앞으로 부르는 클로저 (AppDelegate가 연결).
    var openSettingsHandler: (() -> Void)?
    private var cancellables = Set<AnyCancellable>()

    // 보조 알약 자동 접힘 · 접힘 애니메이션 후 창 크기 정리
    private var auxHideWork: DispatchWorkItem?
    private var auxRevealWork: DispatchWorkItem?
    private var auxSettleWork: DispatchWorkItem?

    // 펼침 시퀀스 (날개 집어넣기 → 펼침 → 큰 카드 날개 드러내기 → 초점 블러 걷기)
    private var expandWork: DispatchWorkItem?
    private var wingRevealWork: DispatchWorkItem?
    private var blurWork: DispatchWorkItem?
    /// 첫 등장을 기다리는 동안 도착한 최신 보조 알약 내용 (음량/밝기 연타 레이스 방지)
    private var pendingAux: PillAux?

    // 잠금 화면 SkyLight 위임 상태
    private var skyLightDelegated = false
    private var lockReassertWork: DispatchWorkItem?
    private var lockReassertAttempts = 0

    // v2.3.1: 잠금 해제 직후 창 복귀 재확인 (0.08s · 0.25s)
    private var postUnlockReassertWork: DispatchWorkItem?
    private var postUnlockReassertStep = 0
    private var postUnlockSession = 0
    private var unlockReopenResetWork: DispatchWorkItem?

    private var settings: SettingsStore?
    private var engine: PlayerEngine?
    private var system: SystemControls?
    private var locks: LockScreenManager?
    private var login: LaunchAtLoginManager?
    private var keyboardClean: KeyboardCleanController?
    private var spectrum: SpectrumEngine?
    /// v2.5.0 — 내장 타이머/스톱워치와 시계 앱 감시.
    private var timer: BuiltInTimerStore?
    private var clockApp: ClockAppMonitor?
    /// v2.5.0 — 지금 곡이 새로 재생되기 시작한 시각 (타이머와 "더 새로운 쪽" 비교용).
    private var musicActivityAt: Date = .distantPast
    private var lastMusicWasPlaying = false
    private var lastMusicTrackKey = ""
    /// 엣지 라이트가 켜져 있으면 노치 알약 바로 뒤에 랩 글로우를 그린다 (v2.3 — 노치 패널 레벨 유지).
    weak var edgeGlow: EdgeGlowController?

    var lyricBarVisible: Bool {
        guard let settings = settings, let engine = engine else { return false }
        return settings.showLyricBar && !engine.barText.isEmpty
    }

    // MARK: - 보조 알약 지오메트리 (v2.3.1 — HUD 스타일·% 표시 설정 반영)

    private var hudStyle: HUDStyle { settings?.hudStyle ?? .standard }
    private var hudShowPercent: Bool { settings?.hudShowPercent ?? true }

    private func auxPillWidth(_ aux: PillAux?) -> CGFloat {
        NotchGeometry.auxPillWidth(metrics, aux: aux, hudStyle: hudStyle, hudShowPercent: hudShowPercent)
    }

    private func auxWindowFrame(_ aux: PillAux?) -> CGRect {
        NotchGeometry.auxWindowFrame(metrics, aux: aux, hudStyle: hudStyle, hudShowPercent: hudShowPercent)
    }

    // MARK: - 설정

    func configure(settings: SettingsStore,
                   engine: PlayerEngine,
                   system: SystemControls,
                   locks: LockScreenManager,
                   login: LaunchAtLoginManager,
                   keyboardClean: KeyboardCleanController,
                   spectrum: SpectrumEngine,
                   timer: BuiltInTimerStore,
                   clockApp: ClockAppMonitor) {
        self.settings = settings
        self.engine = engine
        self.system = system
        self.locks = locks
        self.login = login
        self.keyboardClean = keyboardClean
        self.spectrum = spectrum
        self.timer = timer
        self.clockApp = clockApp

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
        let wc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            workspaceTokens.append(wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    // 잠금 상태가 wake 직후 잠깐 늦게 반영될 수 있어 조금 기다렸다가 다시 확인한다.
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    self?.recomputeMetrics()
                    self?.reassertLockVisibility()
                }
            })
        }
        // v2.3.3: Space를 바꿀 때마다 노치 창을 화면 맨 위(하드웨어 노치 자리)에 다시 고정한다.
        // (시스템이 창을 다른 위치로 미는 경우에도 바로 제자리로 돌아온다)
        workspaceTokens.append(wc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recomputeMetrics()
                try? await Task.sleep(nanoseconds: 90_000_000)
                self?.recomputeMetrics()
            }
        })
        refreshPresentation()
    }

    func shutdown() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        settleWork?.cancel()
        settleWork = nil
        auxHideWork?.cancel()
        auxHideWork = nil
        auxRevealWork?.cancel()
        auxRevealWork = nil
        auxSettleWork?.cancel()
        auxSettleWork = nil
        cancelExpandSequence()
        lockReassertWork?.cancel()
        lockReassertWork = nil
        cancelPostUnlockReassert()
        unlockReopenResetWork?.cancel()
        unlockReopenResetWork = nil
        if let m = clickGlobalMonitor { NSEvent.removeMonitor(m); clickGlobalMonitor = nil }
        if let m = clickLocalMonitor { NSEvent.removeMonitor(m); clickLocalMonitor = nil }
        if let m = mouseMoveMonitor { NSEvent.removeMonitor(m); mouseMoveMonitor = nil }
        if let m = forcePressureMonitor { NSEvent.removeMonitor(m); forcePressureMonitor = nil }
        forcePressureStage = 0
        if let o = screenObserver { NotificationCenter.default.removeObserver(o); screenObserver = nil }
        let wc = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens { wc.removeObserver(token) }
        workspaceTokens.removeAll()
        if let p = panel {
            undelegateLockSpace(p)
            p.orderOut(nil)
        }
    }

    private func setupPanel() {
        guard let settings = settings, let engine = engine, let system = system,
              let locks = locks, let login = login, let keyboardClean = keyboardClean, let spectrum = spectrum,
              let timer = timer, let clockApp = clockApp else { return }
        let p = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        // v2.5.2 — 기본은 클릭 통과. 마우스가 보이는 알약 위에 있을 때만 pollHover/마우스 이동 감시가 false로 바꾼다.
        p.ignoresMouseEvents = true
        p.animationBehavior = .none
        p.isExcludedFromWindowsMenu = true
        p.level = Self.normalLevel
        p.collectionBehavior = Self.behavior
        let root = NotchRootView(controller: self, settings: settings, engine: engine, locks: locks,
                                 system: system, login: login, keyboardClean: keyboardClean, spectrum: spectrum,
                                 timer: timer, clockApp: clockApp)
        let host = NSHostingView(rootView: root)
        p.contentView = host
        panel = p
    }

    private static var normalLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
    }

    /// 잠금 화면 위 최상위 공개 레벨(shield). 여기에 SkyLight space 위임을 더해 잠금 화면 위에 그린다.
    private static var lockLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
    }

    /// `.transient` — Mission Control(스페이스 개요)에서 선택 가능한 미니어처 창으로 나타나지 않는다.
    private static var behavior: NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
    }

    /// CoreGraphics 세션 서버가 알려 주는 "실제로 잠김" 상태 (분산 알림은 위조·누락 가능).
    static func isScreenActuallyLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let number = dict["CGSSessionScreenIsLocked"] as? NSNumber { return number.boolValue }
        if let flag = dict["CGSSessionScreenIsLocked"] as? Bool { return flag }
        return false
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
        settings.$hudEnabled.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if !on, let current = self.aux, case .hud = current { self.dismissAux() }
            }
        }.store(in: &cancellables)
        // v2.3.1: HUD 스타일(기본/인라인)·% 표시 설정 변경 → 떠 있는 HUD 프레임을 그대로 갱신
        settings.$hudStyle.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$hudShowPercent.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        settings.$deviceNoticeEnabled.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if !on, let current = self.aux, case .device = current { self.dismissAux() }
            }
        }.store(in: &cancellables)
        settings.$chargingNoticeEnabled.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if !on, let current = self.aux, case .charging = current { self.dismissAux() }
            }
        }.store(in: &cancellables)
        engine.$barText.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$isLocked.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$presentation.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        locks.$displayAsleep.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        // v2.5.0 — 내장 타이머/스톱워치 · 시계 앱 타이머/스톱워치 상태 → 알약 프레임·울림 카드 갱신
        if let timer = timer {
            timer.$phase.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
            timer.$isPreviewRinging.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
            timer.$stopwatchRunning.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
            timer.$stopwatchAccumulated.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
            timer.$lastActivityAt.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
            timer.$stopwatchLastActivityAt.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        }
        if let clockApp = clockApp {
            clockApp.$timer.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
            clockApp.$stopwatch.receive(on: RunLoop.main).sink { _ in refresh() }.store(in: &cancellables)
        }
        // v2.5.0 — 재생이 새로 시작(또는 곡이 바뀜)한 시각을 기억해 타이머와 "더 새로운 쪽"을 가린다.
        engine.$snapshot.receive(on: RunLoop.main).sink { [weak self] snap in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let playing = snap.state == .playing && snap.isActive
                if playing && (!self.lastMusicWasPlaying || snap.trackKey != self.lastMusicTrackKey) {
                    self.musicActivityAt = Date()
                }
                self.lastMusicWasPlaying = playing
                if playing { self.lastMusicTrackKey = snap.trackKey }
                self.refreshPresentation()
            }
        }.store(in: &cancellables)
    }

    // MARK: - v2.5.0 타이머 · 스톱워치 · 알람 상태

    /// 지금 알람(울림) 카드를 보여야 하는지 — 내장 타이머 종료 · 미리보기 · 시계 앱 타이머 울림.
    func isTimerRinging() -> Bool {
        if let timer = timer, timer.phase == .ringing || timer.isPreviewRinging { return true }
        if let clockApp = clockApp, let info = clockApp.timer, info.isFiring { return true }
        return false
    }

    func hasTimerActivity() -> Bool {
        timerActivityCandidate() != nil
    }

    private func timerActivityCandidate() -> (state: TimerCompactState, at: Date)? {
        var best: (state: TimerCompactState, at: Date)?
        func consider(_ kind: TimerCompactKind, _ source: TimerCompactSource, _ at: Date) {
            if let cur = best {
                if at > cur.at { best = (TimerCompactState(kind: kind, source: source), at) }
            } else {
                best = (TimerCompactState(kind: kind, source: source), at)
            }
        }
        if let timer = timer {
            if timer.phase == .running || timer.phase == .paused {
                consider(.timer, .builtIn, timer.lastActivityAt)
            }
            if timer.stopwatchActive {
                consider(.stopwatch, .builtIn, timer.stopwatchLastActivityAt)
            }
        }
        if let clockApp = clockApp {
            if let info = clockApp.timer, info.isActive, !info.isFiring {
                consider(.timer, .clockApp, info.lastModified ?? clockApp.detectedAt)
            }
            if let sw = clockApp.stopwatch, sw.isActive {
                consider(.stopwatch, .clockApp, clockApp.stopwatchActivityAt)
            }
        }
        return best
    }

    /// 컴팩트 노치에 지금 보여 줄 타이머/스톱워치 — 음악과 견줘 더 새로운 쪽을 고른다.
    /// 알람(울림) 중에는 nil (울림 카드가 항상 우선).
    func timerCompactState() -> TimerCompactState? {
        guard !isTimerRinging(), let candidate = timerActivityCandidate() else { return nil }
        if (engine?.isPlaying ?? false) && musicActivityAt > candidate.at { return nil }
        return candidate.state
    }

    /// 컴팩트 알약의 호버/클릭 히트 영역 — 타이머 알약은 폭이 더 넓다.
    private func compactHitRect() -> CGRect {
        if let state = timerCompactState() {
            let w = NotchGeometry.timerCompactWidth(metrics, kind: state.kind)
            return CGRect(x: metrics.screenFrame.midX - w / 2,
                          y: metrics.screenFrame.maxY - metrics.topOffset - metrics.notchHeight,
                          width: w, height: metrics.notchHeight)
        }
        return NotchGeometry.compactWindowFrame(metrics, lyricBarVisible: lyricBarVisible)
    }

    func selectExpandedTab(_ tab: TimerExpandedTab) {
        guard expanded else { return }
        if expandedTab != tab { expandedTab = tab }
    }

    func recomputeMetrics() {
        guard let screen = NotchGeometry.primaryScreen() else { return }
        metrics = NotchGeometry.metrics(for: screen)
        refreshPresentation()
    }

    // MARK: - 창 표시 상태

    func refreshPresentation() {
        guard let settings = settings, let locks = locks, let panel = panel else { return }
        defer { refreshMousePassthrough() }

        if !settings.showNotch || locks.displayAsleep {
            hidePanel()
            return
        }

        if locks.presentation != nil {
            // 잠금화면 노치 UI (실제 잠금 또는 미리보기 · 해제 애니메이션)
            // — 잠금 중에도 같은 알약·같은 NSWindow를 그대로 유지한다. 해제되면(.unlocking → .flash
            //   → .postUnlockClosed) 창을 새로 만들거나 프레임을 바꾸지 않고, 알약 내용이 컴팩트 노치로 모핑한다.
            let enteringLock = (windowMode != .lock)
            if enteringLock { cancelPostUnlockReassert() }
            if expanded {
                cancelExpandSequence()
                withAnimation(NotchMotion.collapse) { expanded = false }
                pinned = false
            }
            if wingContentHidden { wingContentHidden = false }
            expandBlur = 0
            lyricExtraInPanel = false
            clearAuxState()
            windowMode = .lock
            panel.alphaValue = 1.0
            panel.level = Self.lockLevel
            panel.collectionBehavior = Self.behavior
            applyFrame(NotchGeometry.lockWindowFrame(metrics), force: enteringLock)
            if enteringLock { panel.orderFrontRegardless() }
            if locks.isLocked {
                if Self.isScreenActuallyLocked() {
                    delegateLockSpace(panel)
                } else {
                    // 잠금 알림 직후에는 세션 서버 상태가 아직 false일 수 있어 잠시 뒤 다시 확인한다.
                    scheduleLockReassert()
                }
            } else {
                // v2.3.1: 실제 잠금이 풀린 뒤의 해제 애니메이션(.unlocking → .flash → .postUnlockClosed) 동안에는
                // **SkyLight space 위임을 그대로 유지한다**.
                // 여기서 곧바로 undelegate하면 창이 어느 space에도 속하지 못해 WindowServer가 숨겨 버리고,
                // 해제 연출(체크·맨 노치로 닫힘)과 이후 라이브 액티비티가 통째로 사라진다.
                // space 분리는 presentation이 nil이 되는 순간(아래 "잠금 space에서 복귀" 분기)에 단 한 번 한다.
                lockReassertWork?.cancel()
                lockReassertWork = nil
                lockReassertAttempts = 0
            }
            return
        }

        if locks.isLocked && settings.lockScreenMode == .hideForGlance {
            hidePanel()
            return
        }

        let wasLock = (windowMode == .lock)
        undelegateLockSpace(panel)
        lockReassertAttempts = 0

        let wasNormal = (windowMode == .normal)
        windowMode = .normal
        panel.level = Self.normalLevel
        panel.alphaValue = 1.0
        panel.collectionBehavior = Self.behavior
        let extra = lyricBarVisible
        lyricExtraInPanel = extra

        if wasLock {
            // v2.3.1 — 잠금 space에서 막 돌아온 순간.
            // 위임 해제 직후 창은 어느 space에도 속하지 않은 채로 남기 쉬워서(v2.3.0까지의 버그)
            // 해제 뒤 노치가 통째로 사라졌다. 창을 한 번 내렸다가 다시 올려(orderOut → orderFrontRegardless)
            // 현재 데스크톱 space에 확실히 재등록하고, 컴팩트 프레임을 바로 적용한 뒤
            // 0.08초 · 0.25초 뒤에도 다시 앞으로 올려 WindowServer가 창을 놓지 않게 한다.
            auxSettleWork?.cancel()
            auxSettleWork = nil
            if isTimerRinging() {
                applyFrame(NotchGeometry.timerRingingWindowFrame(metrics), force: true)
            } else if expanded {
                applyFrame(NotchGeometry.expandedWindowFrame(metrics, lyricExtra: extra), force: true)
            } else if let currentAux = aux {
                applyFrame(auxWindowFrame(currentAux), force: true)
            } else {
                applyFrame(NotchGeometry.compactPanelFrame(metrics, lyricBarVisible: extra), force: true)
            }
            panel.orderOut(nil)
            panel.orderFrontRegardless()
            markUnlockReopen()
            schedulePostUnlockReassert()
            AppLogger.shared.log("잠금 해제 완료 → 노치 창을 데스크톱 space로 복귀 (frame \(NSStringFromRect(panel.frame)))")
            return
        }

        if isTimerRinging() {
            // v2.5.0 — 알람(울림) 카드는 펼침보다 우선하며 항상 떠 있다.
            applyFrame(NotchGeometry.timerRingingWindowFrame(metrics), force: !wasNormal)
            panel.orderFrontRegardless()
        } else if expanded {
            applyFrame(NotchGeometry.expandedWindowFrame(metrics, lyricExtra: extra), force: true)
            panel.orderFrontRegardless()
        } else if let currentAux = aux {
            applyFrame(auxWindowFrame(currentAux), force: !wasNormal)
            panel.orderFrontRegardless()
        } else {
            // 보조 알약이 접히는 중(중간 창 유지 중)에는 창을 아직 줄이지 않는다 — 다 접힌 뒤 scheduleAuxSettle이 줄인다.
            if auxSettleWork == nil {
                applyFrame(NotchGeometry.compactPanelFrame(metrics, lyricBarVisible: extra), force: !wasNormal)
            }
            panel.orderFrontRegardless()
        }
    }

    private func hidePanel() {
        cancelExpandSequence()
        if expanded {
            expanded = false
            pinned = false
        }
        if wingContentHidden { wingContentHidden = false }
        expandBlur = 0
        clearAuxState()
        cancelPostUnlockReassert()
        if let p = panel { undelegateLockSpace(p) }
        lockReassertAttempts = 0
        windowMode = .hidden
        panel?.orderOut(nil)
    }

    /// v2.4.2 — 창 프레임 적용을 한 곳으로 모은다.
    /// - 창 윗변을 화면 맨 위(노치 윗면)에 오차 없이 못 박는다(`target.maxY == 화면 맨 위`).
    ///   기본 HUD(+hudExtraHeight)처럼 창 높이가 바뀌는 순간 창 윗변이 1pt라도 벌어지면
    ///   하드웨어 노치 위에 틈이 1~2프레임 보였다가 사라졌다.
    /// - `NSAnimationContext` duration 0 · 묵시적 애니메이션 끔 → AppKit이 창을 슬라이드하지 않고
    ///   같은 프레임에 SwiftUI 알약(윗면 고정)과 창 윗변을 함께 옮긴다.
    /// - 직후 호스팅 뷰를 바로 다시 배치해 새 창 높이에 맞춘 알약이 다음 프레임을 기다리지 않는다.
    private func applyFrame(_ frame: CGRect, force: Bool) {
        guard let panel = panel else { return }
        var target = frame
        let pinnedTop = metrics.screenFrame.maxY - metrics.topOffset
        target.origin.y = pinnedTop - target.height
        if target.maxY != pinnedTop {
            // 반올림 오차가 있어도 윗변을 정확히 pinnedTop에 맞춘다(target.maxY == pinnedTop).
            target.origin.y += pinnedTop - target.maxY
        }
        if !force && panel.frame.equalTo(target) { return }
        settleWork?.cancel()
        settleWork = nil
        applyPanelFrameImmediate(panel, target)
    }

    /// 창 프레임을 AppKit 애니메이션 없이 한 번에 적용한다 (v2.4.2 — 위쪽 틈 깜빡임 수정).
    private func applyPanelFrameImmediate(_ panel: NSPanel, _ target: CGRect) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            ctx.allowsImplicitAnimation = false
            panel.setFrame(target, display: true, animate: false)
        }
        // 새 창 크기에 맞춘 호스팅 뷰를 기다림 없이 곧바로 다시 배치·표시한다.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
    }

    // MARK: - 잠금 화면 SkyLight 위임

    private func delegateLockSpace(_ panel: NSPanel) {
        guard let sky = NotchSkyLight.shared else { return }
        sky.delegate(panel)
        if !skyLightDelegated {
            AppLogger.shared.log("잠금 화면 SkyLight space에 노치 창 연결 (window \(panel.windowNumber))")
        }
        skyLightDelegated = true
        lockReassertWork?.cancel()
        lockReassertWork = nil
        lockReassertAttempts = 0
    }

    private func undelegateLockSpace(_ panel: NSPanel) {
        lockReassertWork?.cancel()
        lockReassertWork = nil
        guard skyLightDelegated else { return }
        NotchSkyLight.shared?.undelegate(panel)
        skyLightDelegated = false
        AppLogger.shared.log("잠금 화면 SkyLight space에서 노치 창 분리")
    }

    private func scheduleLockReassert() {
        guard lockReassertWork == nil, lockReassertAttempts < 5 else { return }
        lockReassertAttempts += 1
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.lockReassertWork = nil
                self?.reassertLockVisibility()
            }
        }
        lockReassertWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    /// 잠금 상태가 확인되면 노치 창을 다시 맨 앞으로 올리고 SkyLight space에 붙인다.
    private func reassertLockVisibility() {
        guard windowMode == .lock, let panel = panel, let locks = locks else { return }
        guard locks.isLocked, locks.presentation != nil else { return }
        guard !locks.displayAsleep else { return }
        panel.level = Self.lockLevel
        panel.collectionBehavior = Self.behavior
        applyFrame(NotchGeometry.lockWindowFrame(metrics), force: true)
        panel.orderFrontRegardless()
        if Self.isScreenActuallyLocked() {
            delegateLockSpace(panel)
        } else {
            scheduleLockReassert()
        }
    }

    // MARK: - 잠금 해제 후 창 복귀 재확인 (v2.3.1)

    /// 잠금 해제에서 돌아온 직후, 컴팩트 노치가 expand 스프링으로 다시 열리도록 표시한다.
    private func markUnlockReopen() {
        unlockReopenActive = true
        unlockReopenResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.unlockReopenResetWork = nil
                self.unlockReopenActive = false
            }
        }
        unlockReopenResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// 해제 직후 WindowServer가 창을 다시 숨기지 않도록 0.08초 · 0.25초 두 번 더 앞으로 올려 확인한다.
    private func schedulePostUnlockReassert() {
        postUnlockReassertWork?.cancel()
        postUnlockReassertWork = nil
        postUnlockSession += 1
        postUnlockReassertStep = 0
        runPostUnlockReassert(session: postUnlockSession)
    }

    private func runPostUnlockReassert(session: Int) {
        let delays: [TimeInterval] = [0.08, 0.25]
        guard postUnlockReassertStep < delays.count else { return }
        let delay = delays[postUnlockReassertStep]
        postUnlockReassertStep += 1
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.postUnlockSession == session else { return }
                self.postUnlockReassertWork = nil
                self.reassertNormalVisibility()
                self.runPostUnlockReassert(session: session)
            }
        }
        postUnlockReassertWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelPostUnlockReassert() {
        postUnlockReassertWork?.cancel()
        postUnlockReassertWork = nil
        postUnlockSession += 1
        postUnlockReassertStep = 0
    }

    /// 정착 확인 — 창이 아직 화면에 없거나 가려졌으면 데스크톱 space에 다시 등록한다.
    private func reassertNormalVisibility() {
        guard windowMode == .normal, let panel = panel, let settings = settings, let locks = locks else { return }
        guard settings.showNotch, !locks.displayAsleep, locks.presentation == nil else { return }
        panel.alphaValue = 1.0
        panel.level = Self.normalLevel
        let onScreen = panel.isVisible && panel.occlusionState.contains(.visible)
        if !onScreen {
            panel.collectionBehavior = Self.behavior
            panel.orderOut(nil)
            panel.orderFrontRegardless()
            AppLogger.shared.log("해제 후 노치 창 재확인 → 다시 앞으로 (isVisible=\(panel.isVisible))")
        } else {
            panel.orderFrontRegardless()
        }
    }

    // MARK: - 펼치기 / 접기

    /// 진행 중인 펼침 시퀀스(지연 작업)를 모두 취소하고 날개·블러를 제자리로 돌린다.
    private func cancelExpandSequence() {
        expandWork?.cancel()
        expandWork = nil
        wingRevealWork?.cancel()
        wingRevealWork = nil
        blurWork?.cancel()
        blurWork = nil
    }

    func expand(pinned pin: Bool = false) {
        guard windowMode == .normal, panel != nil else { return }
        if expanded {
            if pin { self.pinned = true }
            return
        }
        // 이미 펼침 시퀀스(날개 집어넣기 0.075초)가 진행 중이면 중복 시작하지 않는다.
        if expandWork != nil {
            if pin { self.pinned = true }
            return
        }
        // v2.5.0 — 타이머/스톱워치가 지금 컴팩트에 떠 있으면 타이머 탭으로, 아니면 음악 탭으로 연다.
        expandedTab = timerCompactState() != nil ? .timer : .music
        if aux != nil {
            auxHideWork?.cancel()
            auxHideWork = nil
            auxRevealWork?.cancel()
            auxRevealWork = nil
            auxSettleWork?.cancel()
            auxSettleWork = nil
            aux = nil
        }
        if !auxRevealed { auxRevealed = true }
        settleWork?.cancel()
        settleWork = nil

        if pin { pinned = true }

        // v2.5.2 — 날개 집어넣기 · 지연 없음: 앨범 아트·스펙트럼은 펼침이 시작되는 그 순간부터
        // 알약 성장·제목·재생버·버튼과 **똑같은 하나의 expand 스프링**으로 접힌 자리 → 펼친 자리까지
        // 끊김 없이 미끄러져 간다(중간에 사라졌다가 늦게 나타나지 않는다).
        // 창을 펼친 영역으로 키우고 알약을 스프링으로 자라게 한다.
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.expandWork = nil
                guard self.windowMode == .normal, !self.expanded, let panel = self.panel else { return }
                let extra = self.lyricBarVisible
                self.lyricExtraInPanel = extra
                self.applyPanelFrameImmediate(panel, NotchGeometry.expandedWindowFrame(self.metrics, lyricExtra: extra))
                self.lastInsideExpanded = Date()
                // 펼침 첫 순간에만 3pt 모션 블러를 넣고, 0.14초 ease-out으로 0pt까지 걷어 초점이 맞는다.
                self.expandBlur = NotchMotion.expandBlurRadius
                // 앨범 아트·스펙트럼·제목·아티스트·재생바·컨트롤·카드 껍데기 모두 이 하나의 스프링을 같이 쓴다.
                withAnimation(NotchMotion.expand) {
                    self.expanded = true
                }
                panel.orderFrontRegardless()
                self.refreshMousePassthrough()
                let blur = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        self.blurWork = nil
                        guard self.expanded else { return }
                        withAnimation(NotchMotion.expandFocusBlur) {
                            self.expandBlur = 0
                        }
                    }
                }
                self.blurWork?.cancel()
                self.blurWork = blur
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: blur)
            }
        }
        expandWork = work
        DispatchQueue.main.async(execute: work)
    }

    func collapse() {
        // 펼침 대기 중에 접어 달라고 하면 펼치지 않고 그대로 둔다.
        if expandWork != nil {
            cancelExpandSequence()
            if !expanded {
                pinned = false
                return
            }
        }
        wingRevealWork?.cancel()
        wingRevealWork = nil
        blurWork?.cancel()
        blurWork = nil
        guard expanded else { return }
        settleWork?.cancel()
        pinned = false
        // 접힐 때의 블러는 항상 0pt — 흐릿한 잔상 없이 깔끔하게 닫힌다.
        expandBlur = 0
        let m = metrics
        let barVisible = lyricBarVisible
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, !self.expanded, self.windowMode == .normal, !self.isTimerRinging() else { return }
                if let currentAux = self.aux {
                    self.applyFrame(self.auxWindowFrame(currentAux), force: true)
                } else {
                    self.applyFrame(NotchGeometry.compactPanelFrame(m, lyricBarVisible: barVisible), force: true)
                }
                self.panel?.orderFrontRegardless()
                self.refreshMousePassthrough()
            }
        }
        settleWork = work
        // 접힘은 실제 하드웨어 노치보다 좁아지지 않도록 오버슈트 없는 스프링(response 0.32 · damping 0.96).
        // 창 크기는 스프링이 마지막 픽셀까지 완전히 정착한 뒤에 줄인다(여유 0.62초).
        withAnimation(NotchMotion.collapse) {
            expanded = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62, execute: work)
    }

    /// 메뉴/설정에서 노치 미리보기 등을 열 때: 잠금 상태가 아니면 펼쳐서 고정.
    func expandPinned() {
        guard windowMode == .normal else { return }
        expand(pinned: true)
    }

    // MARK: - 노치 보조 알약 (HUD · 기기 연결 · 충전)

    /// 보조 알약이 지금 떠도 되는지 (노치가 정상 표시 중이고 펼쳐지지 않았을 때).
    var auxAllowed: Bool {
        windowMode == .normal && !expanded && !(keyboardClean?.isActive ?? false) && !isTimerRinging()
    }

    var hudAllowed: Bool { auxAllowed }

    func showHUD(_ toast: HUDToast) {
        guard let settings = settings, settings.hudEnabled else { return }
        presentAux(.hud(toast), duration: Constants.hudDuration)
    }

    func showDeviceConnect(_ notice: DeviceConnectNotice) {
        guard let settings = settings, settings.deviceNoticeEnabled else { return }
        presentAux(.device(notice), duration: Constants.deviceNoticeDuration)
    }

    func showCharging(_ notice: ChargingNotice) {
        guard let settings = settings, settings.chargingNoticeEnabled else { return }
        presentAux(.charging(notice), duration: Constants.chargingNoticeDuration)
    }

    /// 충전 중 배터리 %가 바뀌면 떠 있는 충전 알약만 조용히 갱신한다.
    func updateCharging(_ notice: ChargingNotice) {
        guard case .charging = aux else { return }
        withAnimation(NotchMotion.expand) {
            aux = .charging(notice)
        }
    }

    private func presentAux(_ newAux: PillAux, duration: TimeInterval) {
        guard auxAllowed else { return }
        // 진행 중인 접힘 정착 작업은 새 내용이 도착했으니 취소한다.
        auxSettleWork?.cancel()
        auxSettleWork = nil

        // 1) 이미 보조 알약이 떠 있거나 첫 등장(reveal)을 기다리는 중이면:
        //    숨김 타이머만 연장하고 내용을 최신 값으로 바꾼다 (빠른 음량/밝기 연타에서도 끊김 없음).
        if aux != nil || auxRevealWork != nil {
            auxHideWork?.cancel()
            auxHideWork = nil
            pendingAux = newAux
            if let current = aux {
                let oldWidth = auxPillWidth(current)
                let newWidth = auxPillWidth(newAux)
                if auxRevealed {
                    if oldWidth != newWidth {
                        withAnimation(newWidth >= oldWidth ? NotchMotion.expand : NotchMotion.collapse) { aux = newAux }
                    } else {
                        // 폭이 같으면 알약을 흔들지 않고 내용만 조용히 교체 (음량 ↔ 밝기 전환)
                        withAnimation(NotchMotion.hudContentSwap) { aux = newAux }
                    }
                } else {
                    // 접히는 중에 새 값이 도착 → 바로 최신 내용으로 되살린다.
                    aux = newAux
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, self.aux != nil, self.windowMode == .normal, !self.expanded else { return }
                        withAnimation(NotchMotion.expand) { self.auxRevealed = true }
                    }
                }
                if let panel = panel, windowMode == .normal, !expanded {
                    applyFrame(auxWindowFrame(newAux), force: false)
                    panel.orderFrontRegardless()
                }
            }
            scheduleAuxHide(after: duration)
            return
        }

        // 2) 새로 등장: 먼저 접힌 날개의 작은 앨범 아트·스펙트럼을 쏙 집어넣는다 (겹침·고스팅 없음).
        auxHideWork?.cancel()
        auxHideWork = nil
        pendingAux = newAux
        withAnimation(NotchMotion.wingRecede) { auxRevealed = false }

        // 3) 그 다음 알약을 넓히며 새 HUD/알림 내용을 드러낸다.
        let reveal = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.auxRevealWork = nil
                guard self.windowMode == .normal, !self.expanded else {
                    self.pendingAux = nil
                    if !self.auxRevealed { self.auxRevealed = true }
                    return
                }
                let target = self.pendingAux ?? newAux
                self.pendingAux = nil
                if self.aux == nil {
                    withAnimation(NotchMotion.expand) {
                        self.aux = target
                    }
                    if let panel = self.panel {
                        self.applyFrame(self.auxWindowFrame(target), force: false)
                        panel.orderFrontRegardless()
                    }
                    // 새 내용 뷰가 opacity 0 상태로 먼저 붙은 뒤 다음 틱에 부드럽게 드러나게 한다.
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, self.aux != nil else { return }
                        withAnimation(NotchMotion.expand) { self.auxRevealed = true }
                    }
                } else {
                    // 그 사이 다른 경로로 이미 떠 있으면 내용만 갱신
                    withAnimation(NotchMotion.hudContentSwap) { self.aux = target }
                    if let panel = self.panel {
                        self.applyFrame(self.auxWindowFrame(target), force: false)
                        panel.orderFrontRegardless()
                    }
                    self.auxRevealed = true
                }
                self.scheduleAuxHide(after: duration)
            }
        }
        auxRevealWork = reveal
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: reveal)
    }

    private func scheduleAuxHide(after delay: TimeInterval) {
        auxHideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.dismissAux()
            }
        }
        auxHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func dismissAux() {
        guard aux != nil else { return }
        auxHideWork?.cancel()
        auxHideWork = nil
        auxRevealWork?.cancel()
        auxRevealWork = nil
        auxSettleWork?.cancel()
        auxSettleWork = nil

        let dismissedAux = aux
        let barVisible = lyricBarVisible
        pendingAux = nil

        // 1단계: 보조 HUD 내용을 먼저 접어 넣는다 (접힘 스프링).
        withAnimation(NotchMotion.collapse) { auxRevealed = false }
        guard windowMode == .normal, !expanded, let panel = panel else { return }

        // 2단계: 그 다음 알약을 원래 노치 폭으로 접으면서 접힌 음악 내용을 다시 드러낸다.
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.auxSettleWork = nil
                guard self.windowMode == .normal, !self.expanded, !self.isTimerRinging() else {
                    if !self.auxRevealed { self.auxRevealed = true }
                    if self.isTimerRinging() && self.aux != nil { self.aux = nil }
                    return
                }
                withAnimation(NotchMotion.collapse) {
                    self.aux = nil
                }
                // 알약이 줄어드는 동안에도 가사 알약·HUD 높이가 잘리지 않도록, 세로는 최종 높이 이상의 중간 창을 쓴다.
                let finalFrame = NotchGeometry.compactPanelFrame(self.metrics, lyricBarVisible: barVisible)
                let dismissedFrame = self.auxWindowFrame(dismissedAux)
                let interimWidth = max(dismissedFrame.width, finalFrame.width)
                let interimHeight = max(dismissedFrame.height, finalFrame.height)
                let interim = CGRect(x: finalFrame.midX - interimWidth / 2,
                                     y: finalFrame.maxY - interimHeight,
                                     width: interimWidth,
                                     height: interimHeight)
                self.applyFrame(interim, force: true)
                panel.orderFrontRegardless()
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.aux == nil, !self.expanded else { return }
                    withAnimation(NotchMotion.expand) { self.auxRevealed = true }
                }
                self.scheduleAuxSettle(after: 0.62)
            }
        }
        auxSettleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: work)
    }

    /// 보조 알약이 완전히 접힌 뒤(스프링 정착 + 여유)에 NSWindow를 최종 컴팩트 프레임으로 줄인다.
    private func scheduleAuxSettle(after delay: TimeInterval) {
        auxSettleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.aux == nil, self.windowMode == .normal, !self.expanded, !self.isTimerRinging() else { return }
                self.auxSettleWork = nil
                self.applyFrame(NotchGeometry.compactPanelFrame(self.metrics, lyricBarVisible: self.lyricBarVisible), force: true)
                self.panel?.orderFrontRegardless()
            }
        }
        auxSettleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func clearAuxState() {
        auxHideWork?.cancel()
        auxHideWork = nil
        auxRevealWork?.cancel()
        auxRevealWork = nil
        auxSettleWork?.cancel()
        auxSettleWork = nil
        pendingAux = nil
        if aux != nil { aux = nil }
        if !auxRevealed { auxRevealed = true }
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
        guard settings != nil else { return }
        // v2.5.2 — 마우스가 보이는 노치 밖에 있으면 창을 클릭 통과로 되돌린다(메뉴 막대 클릭 보호).
        refreshMousePassthrough()
        guard let settings = settings, let keyboardClean = keyboardClean else { return }
        let now = Date()
        guard windowMode == .normal, settings.showNotch, !keyboardClean.isActive, aux == nil, !isTimerRinging() else {
            setHovered(false, at: now)
            refreshMousePassthrough()
            return
        }
        let mouse = NSEvent.mouseLocation

        if expanded {
            let rect = NotchGeometry.expandedShapeRect(metrics, lyricExtra: lyricExtraInPanel).insetBy(dx: -4, dy: -4)
            let inside = rect.contains(mouse) || ForceTouchMonitor.shared.scrubBarActive
            if inside {
                // v2.4.3 — 진행 막대를 미세 탐색하느라 마우스가 카드 밖으로 나가도 스크럽이 끝날 때까지 접지 않는다.
                lastInsideExpanded = now
            } else if !pinned && now.timeIntervalSince(lastInsideExpanded) > 0.32 {
                collapse()
            }
            setHovered(inside, at: now)
        } else {
            let rect = compactHitRect()
            let inside = rect.contains(mouse)
            if inside {
                if settings.expandOnHover {
                    expand(pinned: false)
                }
                lastInsideExpanded = now
            }
            setHovered(inside, at: now)
        }
        refreshMousePassthrough()
    }

    // MARK: - v2.5.2 메뉴 막대 클릭 통과 (투명 여백은 클릭을 가로채지 않는다)

    /// 지금 화면에 **실제로 보이는 검은 노치**의 화면 좌표 영역 (NSPanel의 투명 여백·그림자 여유·이음새 바깥 제외).
    private func visiblePillRect() -> CGRect {
        let m = metrics
        let top = m.screenFrame.maxY - m.topOffset
        func centered(_ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: m.screenFrame.midX - w / 2, y: top - h, width: w, height: h)
        }
        switch windowMode {
        case .hidden:
            return .null
        case .lock:
            return centered(m.compactWidth, m.notchHeight)
        case .normal:
            if isTimerRinging() {
                return NotchGeometry.timerRingingShapeRect(m)
            }
            if expanded {
                return NotchGeometry.expandedShapeRect(m, lyricExtra: lyricExtraInPanel)
            }
            if let currentAux = aux {
                let w = auxPillWidth(currentAux)
                let h = NotchGeometry.auxPillHeight(m, aux: currentAux, hudStyle: hudStyle)
                return centered(w, h)
            }
            if let state = timerCompactState() {
                let w = NotchGeometry.timerCompactWidth(m, kind: state.kind)
                return centered(w, m.notchHeight)
            }
            // 컴팩트: 유휴(맨 하드웨어 실루엣)에는 하드웨어 노치 폭 그대로, 재생·호버·타이머 중에는 좌우 날개까지 보인다.
            let bare = !(engine?.isPlaying ?? false) && !isHovered && !hasTimerActivity()
            return centered(bare ? m.notchWidth : m.compactWidth, m.notchHeight)
        }
    }

    /// 마우스가 보이는 노치 밖에 있으면 `ignoresMouseEvents = true` — 창의 투명 여백(좌우 40pt · 그림자 여유 · 이음새)이
    /// 메뉴 막대 아이템 클릭을 가로채지 않고 그대로 통과시킨다. 보이는 알약 위에 있을 때만 클릭·호버·포스터치를 받는다.
    /// (누르거나 드래그하는 중에는 상태를 바꾸지 않는다 — 진행 막대 스크럽이 끊기지 않게)
    private func refreshMousePassthrough() {
        guard let panel = panel else { return }
        if NSEvent.pressedMouseButtons != 0 { return }
        let shouldIgnore: Bool
        if windowMode == .hidden {
            shouldIgnore = true
        } else {
            let rect = visiblePillRect()
            let inside = rect.isNull ? false
                : (rect.contains(NSEvent.mouseLocation) || ForceTouchMonitor.shared.scrubBarActive)
            shouldIgnore = !inside
        }
        if panel.ignoresMouseEvents != shouldIgnore {
            panel.ignoresMouseEvents = shouldIgnore
        }
    }

    /// v2.4.4 — 마우스가 노치 위로 "새로" 들어온 순간(false→true) `.normal` 모드에서만
    /// 0.18초 디바운스로 `NSHapticFeedbackManager` `.levelChange` 틱을 한 번 올린다 (v2.5.2 — .alignment보다 또렷하고 묵직한 포스터치).
    /// 가장자리에서 살짝 들락날락해도 0.18초 안에는 다시 울리지 않는다.
    private func setHovered(_ inside: Bool, at now: Date) {
        guard isHovered != inside else { return }
        isHovered = inside
        guard inside, windowMode == .normal else { return }
        guard now.timeIntervalSince(lastHoverEnterHapticAt) >= Self.hoverHapticCooldown else { return }
        lastHoverEnterHapticAt = now
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    private func startClickMonitors() {
        clickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleOutsideClick()
            }
        }
        clickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .mouseMoved]) { [weak self] event in
            let type = event.type
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                switch type {
                case .leftMouseDown:
                    self.handleLocalClick()
                case .leftMouseUp:
                    // 버튼을 놓으면 압력 단계 초기화 — 다음 세게 클릭이 다시 1 → 2로 올라온다.
                    self.forcePressureStage = 0
                case .mouseMoved:
                    // v2.5.2 — 우리 앱이 활성일 때도 마우스 이동 즉시 클릭 통과 상태를 갱신한다.
                    self.refreshMousePassthrough()
                default:
                    break
                }
            }
            return event
        }
        // v2.5.2 — 마우스가 보이는 노치 밖으로 나가면 80ms 폴링을 기다리지 않고 즉시 창을 클릭 통과로 되돌린다.
        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshMousePassthrough()
            }
        }
        // v2.4.3 — 노치를 세게 클릭(Force Click)했을 때 선택한 동작 실행.
        forcePressureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.pressure]) { [weak self] event in
            let stage = event.stage
            Task { @MainActor [weak self] in
                self?.handlePressureEvent(stage: stage)
            }
            return event
        }
    }

    // MARK: - v2.4.3 노치 세게 클릭 (Force Click)

    /// 압력 `stage`가 1 → 2로 넘어가는 순간 한 번만 반응한다(같은 누름에서 stage 2 이벤트가 반복돼도 무시).
    private func handlePressureEvent(stage: Int) {
        let previous = forcePressureStage
        forcePressureStage = stage
        guard stage == 2, previous == 1 else { return }
        // 펼친 노치·잠금 카드의 진행 막대에서 세게 누른 것은 미세 탐색(0.25×) 전용 — 전역 동작을 실행하지 않는다.
        guard !ForceTouchMonitor.shared.scrubBarActive else { return }
        guard windowMode == .normal, let settings = settings, settings.showNotch else { return }
        guard !isTimerRinging() else { return }
        let mouse = NSEvent.mouseLocation
        guard isInsideNotchPill(mouse) else { return }
        let action = settings.notchForceClickAction
        guard action != .none else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        performForceClickAction(action)
        AppLogger.shared.log("노치 세게 클릭(stage 1→2) → \(action.label)")
    }

    /// 지금 마우스가 노치 알약(또는 펼친 카드) 안에 있는지.
    private func isInsideNotchPill(_ mouse: NSPoint) -> Bool {
        guard windowMode == .normal, let settings = settings, settings.showNotch else { return false }
        if expanded {
            return NotchGeometry.expandedShapeRect(metrics, lyricExtra: lyricExtraInPanel)
                .insetBy(dx: -2, dy: -2)
                .contains(mouse)
        }
        if let currentAux = aux {
            let w = auxPillWidth(currentAux)
            let h = NotchGeometry.auxPillHeight(metrics, aux: currentAux, hudStyle: hudStyle)
            let rect = CGRect(x: metrics.screenFrame.midX - w / 2,
                              y: metrics.screenFrame.maxY - metrics.topOffset - h,
                              width: w, height: h)
            return rect.contains(mouse)
        }
        return NotchGeometry.compactShapeRect(metrics).contains(mouse)
    }

    private func performForceClickAction(_ action: NotchForceClickAction) {
        switch action {
        case .none:
            break
        case .playPause:
            engine?.togglePlayPause()
        case .nextTrack:
            engine?.nextTrack()
        case .previousTrack:
            engine?.previousTrack()
        case .toggleFavorite:
            engine?.toggleLoved()
        case .toggleLiveLyricsWallpaper:
            settings?.liveLyricsWallpaper.toggle()
        case .openSettings:
            openSettingsHandler?()
        }
    }

    private func handleOutsideClick() {
        guard expanded, !isTimerRinging() else { return }
        collapse()
    }

    private func handleLocalClick() {
        guard windowMode == .normal, aux == nil, !isTimerRinging() else { return }
        let mouse = NSEvent.mouseLocation
        if !expanded {
            let rect = compactHitRect()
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
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// v2.3.3: macOS 기본 창 제약(`constrainFrameRect`)을 막는다.
    /// 기본 AppKit 동작은 화면 위쪽·메뉴 바 영역을 침범한 창을 아래로 밀어내는데, 그 결과
    /// Space 전환·잠금 해제·디스플레이 깨어남·리사이즈 때 하드웨어 노치 창이 메뉴 바 아래로
    /// 점프하거나 화면 밖으로 밀려 “노치가 사라지거나 다른 곳으로 이동”했다.
    /// 노치 패널은 항상 `screen.frame.maxY`에 꼭 붙어 있어야 하므로 제약을 그대로 통과시킨다.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}
