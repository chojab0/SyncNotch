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

    /// v2.6.0 — 컴팩트 날개 내용의 2단계 전환 안무 상태.
    /// - `visible`: 평상시 보임
    /// - `tucking`: 펼치기 1단계 — 가운데로 오므라들며 사라지는 중 (~0.11s)
    /// - `hidden`: 펼침 또는 접기 1단계 — 알약이 카드로/하드웨어 노치로 닫히는 동안 날개 내용 없음
    /// - `revealing`: 접기 2단계 — 닫힌 카드에서 날개 내용이 바깥으로 미끄러져 나오는 중 (~0.12s)
    enum CompactWingPhase: Equatable {
        case visible
        case tucking
        case hidden
        case revealing
    }

    enum WindowMode: Equatable {
        case hidden
        case normal
        case lock
    }

    @Published private(set) var metrics: NotchMetrics = NotchMetrics()
    @Published private(set) var expanded = false {
        didSet {
            // v2.6.4 — 펼친 동안에만 호버 감시 타이머를 돌리고, 접히면 즉시 멈춘다.
            if oldValue != expanded { syncHoverTimer() }
        }
    }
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
    /// v2.6.0 — 컴팩트 날개 내용의 2단계 안무 상태 (펼치기: 안쪽으로 사라짐 → 카드 / 접기: 카드 닫힘 → 날개 복귀).
    @Published private(set) var compactWingPhase: CompactWingPhase = .visible
    /// v2.6.0 — 접힘 1단계(펼친 카드가 notchWidth까지 닫히는 중)인 동안 true.
    /// 펼친 카드 내용이 알약 마스크 안에 남아 카드와 함께 안쪽으로 닫힌다.
    @Published private(set) var isCollapsing = false
    /// v2.4.4 — 호버 진입 햅틱 0.18초 디바운스.
    private var lastHoverEnterHapticAt: Date = .distantPast
    private static let hoverHapticCooldown: TimeInterval = 0.18

    private var panel: NotchPanel?
    private var settleWork: DispatchWorkItem?
    private var hoverTimer: Timer?
    /// v2.6.7 — 호버 펼침 유예(0.18초). 메뉴 막대를 스치기만 해도 노치가 열리던 문제 수정.
    private var hoverExpandWork: DispatchWorkItem?
    private var hoverExpandToken = 0
    private static let hoverExpandDelay: TimeInterval = 0.18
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

    // 펼침 시퀀스 (v2.6.0: 1단계 날개 오므라들기 → 2단계 카드 피어남 → 초점 블러 걷기)
    private var expandWork: DispatchWorkItem?
    private var tuckWork: DispatchWorkItem?
    private var wingRevealWork: DispatchWorkItem?
    private var blurWork: DispatchWorkItem?
    // 접힘 시퀀스 (v2.6.0: 1단계 카드가 notchWidth까지 닫힘 → 0.26s 뒤 2단계 날개 바깥으로)
    private var collapseWingWork: DispatchWorkItem?
    private var wingRevealSettleWork: DispatchWorkItem?
    /// v2.6.0 — 타이머 눈금자 등 안쪽 드래그가 진행 중이면 true — 드래그 중에는 마우스가 노치 밖으로 나가도 접지 않는다.
    private var dragGuardActive = false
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
    /// v2.6.0 — 실험실 Face ID (Beta) — 잠금 화면 연출에 전달한다.
    private var faceID: FaceIDManager?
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

    /// v2.5.3 — 모든 모드(잠금·컴팩트·유휴·HUD 기본/인라인·기기 연결·충전·타이머·펼침·알람)가
    /// 나눠 쓰는 단 하나의 고정 패널 프레임. 전환 중 창의 origin·size가 변하지 않아
    /// WindowServer 합성 지연으로 생기던 윗틈·들뜸("자꾸 들뜨는데 / 노치")이 원천적으로 사라진다.
    private var fixedPanelFrame: CGRect {
        NotchGeometry.fixedPanelFrame(metrics)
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
                   clockApp: ClockAppMonitor,
                   faceID: FaceIDManager? = nil) {
        self.settings = settings
        self.engine = engine
        self.system = system
        self.locks = locks
        self.login = login
        self.keyboardClean = keyboardClean
        self.spectrum = spectrum
        self.timer = timer
        self.clockApp = clockApp
        self.faceID = faceID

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
                // v2.6.0 — 데스크톱(Space) 이동 때 노치가 옆 Space로 튀어나와 되돌아오는 현상("가끔씩 데스크톱 이동할때 syncnotch가 튀어나와서 다시 돌아가져") 방지:
                // 모든 Space에 고정되는 동작(.canJoinAllSpaces + .stationary, .moveToActiveSpace 없음)을
                // 전환 직후와 90ms 뒤 두 번 다시 못 박고 같은 프레임으로 즉시 재고정한다.
                self?.reassertSpacePinnedBehavior()
                try? await Task.sleep(nanoseconds: 90_000_000)
                self?.recomputeMetrics()
                self?.reassertSpacePinnedBehavior()
            }
        })
        refreshPresentation()
    }

    func shutdown() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        cancelHoverExpand()
        settleWork?.cancel()
        settleWork = nil
        auxHideWork?.cancel()
        auxHideWork = nil
        auxRevealWork?.cancel()
        auxRevealWork = nil
        auxSettleWork?.cancel()
        auxSettleWork = nil
        cancelExpandSequence()
        cancelCollapseSequence()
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
                                 timer: timer, clockApp: clockApp, faceID: faceID ?? FaceIDManager.shared)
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
    /// v2.4.0 — 노치 패널·잠금 UI 모두 같은 동작: 모든 Space에 고정(.canJoinAllSpaces · .stationary),
    /// 전체 화면 위 보조(.fullScreenAuxiliary), 앱 전환 순환 제외(.ignoresCycle), Mission Control 미니어처 제외(.transient).
    /// v2.6.0 — `.moveToActiveSpace`는 절대 넣지 않는다 (Space 이동 때 노치가 따라 튀어나왔다 돌아가는 원인).
    private static var behavior: NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle, .transient]
    }

    /// v2.6.0 — macOS Space(데스크톱) 전환 때 노치 창이 슬라이드해 나갔다 되돌아오지 않도록
    /// 모든 Space 고정 동작을 다시 못 박는다: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle, .transient].
    /// `.moveToActiveSpace`는 절대 넣지 않는다 — 넣으면 Space를 넘길 때 창이 따라 이동하며 '튀어나와 돌아가는' 현상이 생긴다.
    private func reassertSpacePinnedBehavior() {
        guard let panel = panel, windowMode != .hidden, !locksDisplayAsleep() else { return }
        if panel.collectionBehavior != Self.behavior {
            panel.collectionBehavior = Self.behavior
        }
        // v2.6.3 — 스페이스(데스크톱)를 바꿀 때마다 `panel.orderFrontRegardless()`로 창을 다시 앞으로 끌어오면
        // WindowServer가 SyncNotch가 있는 스페이스로 따라오며 사용자의 데스크톱 전환을 가로챘다
        // ("자꾸 데스크톱 화면 변경하면 자꾸 syncnotch로 넘어와져").
        // · 창 순서·포커스는 절대 건드리지 않는다(orderFrontRegardless 삭제).
        // · 프레임이 실제로 어긋났을 때만 조용히 제자리로 되돌린다.
        if windowMode == .normal, panel.frame != fixedPanelFrame {
            applyFrame(fixedPanelFrame, force: true)
        }
    }

    private func locksDisplayAsleep() -> Bool {
        locks?.displayAsleep ?? false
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
        // v2.5.5 — 한/영 입력 소스 표시를 끄면 떠 있던 입력 소스 알약도 바로 접는다.
        settings.$showInputSourceIndicator.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if !on, let current = self.aux, case .inputSource = current { self.dismissAux() }
            }
        }.store(in: &cancellables)
        // v2.6.5 — 집중 모드 알림을 끄면 떠 있던 집중 모드 알약도 바로 접는다.
        settings.$focusModeNoticeEnabled.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if !on, let current = self.aux, case .focus = current { self.dismissAux() }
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

    /// 컴팩트 알약의 호버/클릭 히트 영역 — v2.6.7부터는 화면에 **실제로 보이는 검은 알약**과 정확히 같은 영역만 쓴다.
    /// (예전에는 `compactWindowFrame`을 써서 유휴 때 알약 양옆 40pt의 투명 여백·가사 알약 높이까지 히트 영역에 들어가,
    ///  바로 옆 메뉴 막대 아이콘(Morphlet 등)을 스치기만 해도 노치가 열렸다.)
    private func compactHitRect() -> CGRect {
        visiblePillRect()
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
            cancelHoverExpand()
            let enteringLock = (windowMode != .lock)
            if enteringLock { cancelPostUnlockReassert() }
            if expanded {
                withAnimation(NotchMotion.collapse) { expanded = false }
                pinned = false
            }
            resetChoreography()
            lyricExtraInPanel = false
            clearAuxState()
            windowMode = .lock
            panel.alphaValue = 1.0
            panel.level = Self.lockLevel
            panel.collectionBehavior = Self.behavior
            applyFrame(fixedPanelFrame, force: enteringLock)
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
            // v2.5.3 — 잠금 화면에서 돌아와도 창 프레임은 그대로 고정(리사이즈 없음 → 윗틈 없음).
            applyFrame(fixedPanelFrame, force: true)
            panel.orderOut(nil)
            panel.orderFrontRegardless()
            markUnlockReopen()
            schedulePostUnlockReassert()
            AppLogger.shared.log("잠금 해제 완료 → 노치 창을 데스크톱 space로 복귀 (frame \(NSStringFromRect(panel.frame)))")
            return
        }

        // v2.5.3 — 알람·펼침·보조 알약·컴팩트 어느 상태든 창은 이 고정 프레임 하나를 그대로 쓴다.
        // (창 자체를 리사이즈하지 않으니 WindowServer 합성 지연으로 인한 윗틈·들뜸이 생길 수 없다)
        applyFrame(fixedPanelFrame, force: !wasNormal)
        panel.orderFrontRegardless()
    }

    private func hidePanel() {
        cancelHoverExpand()
        if expanded {
            expanded = false
        }
        pinned = false
        resetChoreography()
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
        applyFrame(fixedPanelFrame, force: true)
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

    // MARK: - 펼치기 / 접기 (v2.6.0 — 2단계 연속 안무)

    /// 진행 중인 펼침 시퀀스(날개 오므라들기 대기 포함)를 모두 취소하고 날개·블러를 제자리로 돌린다.
    private func cancelExpandSequence() {
        tuckWork?.cancel()
        tuckWork = nil
        expandWork?.cancel()
        expandWork = nil
        wingRevealWork?.cancel()
        wingRevealWork = nil
        blurWork?.cancel()
        blurWork = nil
    }

    /// v2.6.0 — 접기 2단계(날개 다시 나타나기) 예약 취소.
    private func cancelCollapseSequence() {
        collapseWingWork?.cancel()
        collapseWingWork = nil
        wingRevealSettleWork?.cancel()
        wingRevealSettleWork = nil
    }

    /// v2.6.0 — 펼침/접힘 안무 상태를 즉시 초기 상태로 되돌린다 (숨김 · 잠금 진입 등).
    private func resetChoreography() {
        cancelExpandSequence()
        cancelCollapseSequence()
        isCollapsing = false
        compactWingPhase = .visible
        expandBlur = 0
    }

    /// v2.6.0 — 타이머 눈금자 등 안쪽 드래그 시작/끝. 드래그 중에는 마우스가 알약 밖으로 나가도 접지 않는다.
    func setDragGuard(_ active: Bool) {
        dragGuardActive = active
        lastInsideExpanded = Date()
    }

    /// v2.6.0 — 컴팩트 날개 내용이 바깥으로 미끄러져 나오게 한다 (0.12s 스프링 → 끝나면 `.visible`).
    private func revealCompactWings() {
        guard compactWingPhase != .visible else { return }
        if compactWingPhase == .hidden || compactWingPhase == .tucking {
            withAnimation(NotchMotion.wingReveal) { compactWingPhase = .revealing }
        } else if compactWingPhase == .revealing {
            // 이미 스프링이 도는 중이면 정착 확인 작업만 다시 예약한다.
        }
        wingRevealSettleWork?.cancel()
        let done = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.wingRevealSettleWork = nil
                guard self.compactWingPhase == .revealing, !self.expanded else { return }
                self.compactWingPhase = .visible
            }
        }
        wingRevealSettleWork = done
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchMotion.wingRevealSettleDelay, execute: done)
    }

    func expand(pinned pin: Bool = false) {
        guard windowMode == .normal, panel != nil else { return }
        // v2.6.7 — 클릭·호버 유예 어느 쪽으로 펼치든 예약된 호버 펼침은 더 이상 필요 없다.
        cancelHoverExpand()
        if expanded {
            if pin { self.pinned = true }
            return
        }
        // 이미 펼침 안무(1단계 날개 오므라들기 0.11초)가 진행 중이면 중복 시작하지 않는다.
        if tuckWork != nil || expandWork != nil {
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
        // 접힘 2단계(날개 복귀)가 예약돼 있었다면 취소하고 곧바로 펼침 안무로 이어 간다.
        cancelCollapseSequence()
        isCollapsing = false

        if pin { pinned = true }

        // 1단계 — 컴팩트 날개 내용(아트·스펙트럼 또는 타이머 링·시간)이 가운데로 오므라들며 사라진다 (~0.11s).
        // 이 동작이 끝난 뒤에야 펼친 카드가 바깥으로 피어난다 ("노치가 안쪽으로 사라짐 >> 펼쳐짐").
        withAnimation(NotchMotion.wingTuck) { compactWingPhase = .tucking }

        let tuck = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.tuckWork = nil
                guard self.windowMode == .normal, !self.expanded, let panel = self.panel else { return }
                // 호버로 펼치는 중인데 그 사이 마우스가 알약 밖으로 나갔으면 펼치지 않고 날개만 되돌린다.
                if !self.pinned {
                    let inside = NotchGeometry.expandedShapeRect(self.metrics, lyricExtra: self.lyricBarVisible)
                        .insetBy(dx: -4, dy: -4)
                        .contains(NSEvent.mouseLocation)
                    if !inside {
                        self.revealCompactWings()
                        return
                    }
                }
                // 2단계 — 펼친 카드가 바깥으로 피어난다 (expand 스프링 + 7.5pt → 0pt 초점 모션 블러).
                let extra = self.lyricBarVisible
                self.lyricExtraInPanel = extra
                // v2.5.3 — 창은 이미 고정 프레임(펼친 카드를 담을 만큼 넉넉)이라 리사이즈하지 않는다.
                self.lastInsideExpanded = Date()
                // v2.5.4 — 펼침 시작과 같은 순간에 7.5pt 모션 블러를 즉시 넣고, 아래 blur 작업이 0.28초 ease-out으로 0pt까지 걷는다.
                self.expandBlur = NotchMotion.expandBlurRadius
                self.compactWingPhase = .hidden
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
        tuckWork = tuck
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchMotion.wingTuckDuration, execute: tuck)
    }

    func collapse() {
        // v2.6.7 — 접는 동안·접힌 직후에 예약된 호버 펼침이 남아 있으면 곧바로 다시 열리므로 취소한다.
        cancelHoverExpand()
        // 펼침 1단계(날개 오므라들기) 중에 접어 달라고 하면 아직 펼치지 않고 날개를 제자리로 돌린다.
        if tuckWork != nil {
            tuckWork?.cancel()
            tuckWork = nil
            if !expanded {
                pinned = false
                revealCompactWings()
                return
            }
        }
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
        cancelCollapseSequence()

        // 1단계 — 펼친 카드가 notchWidth까지 안쪽으로 닫힌다 (NotchMotion.collapse).
        // 접히는 동안 카드 내용은 알약 마스크 안에 그대로 남아 카드와 함께 안쪽으로 닫힌다 ("노치가 없어짐").
        isCollapsing = true
        compactWingPhase = .hidden
        withAnimation(NotchMotion.collapse) {
            expanded = false
        }

        let settle = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, !self.expanded, self.windowMode == .normal, !self.isTimerRinging() else { return }
                self.settleWork = nil
                // v2.5.3 — 창 프레임은 고정(리사이즈 없음). 알약만 SwiftUI 스프링으로 접힌다.
                self.applyFrame(self.fixedPanelFrame, force: false)
                self.panel?.orderFrontRegardless()
                self.refreshMousePassthrough()
            }
        }
        settleWork = settle
        // 접힘 스프링이 완전히 정착한 뒤(여유 0.62초) 창 앞으로 올리기·클릭 통과를 한 번 더 확인한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62, execute: settle)

        // 2단계 — 카드가 notchWidth까지 닫힌 뒤(~0.26초) 컴팩트 날개 내용이 바깥으로 미끄러져 나온다 ("노치가 표시됨").
        let reveal = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.collapseWingWork = nil
                guard self.windowMode == .normal, !self.expanded, !self.isTimerRinging() else { return }
                self.isCollapsing = false
                self.revealCompactWings()
            }
        }
        collapseWingWork = reveal
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchMotion.collapseSettleDelay, execute: reveal)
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
        // v2.6.1 — 알림 충돌 방지("에어팟이랑 소리랑 겹치는", "밝기랑 충전이랑 겹치는"):
        // 1) 지금 기기 연결·충전 알림이 떠 있으면 자동 음량/밝기 HUD가 그것을 절대 덮지 않는다.
        if isPriorityAux(aux) { return }
        // 2) 기기 연결·충전 알림이 뜬 직후 2.5초 동안은 자동 음량/밝기 HUD를 띄우지 않는다.
        if ProcessInfo.processInfo.systemUptime - lastPriorityNoticeAt < Self.priorityNoticeSuppressWindow { return }
        // v2.6.1 — 초고속 HUD 경로("상태바가 좀 느리게 작동"): HUD 알약이 이미 드러나 있으면
        // 대기열·딜레이·암시적 애니메이션 없이 같은 런루프에서 바로 최신 값으로 갈아끼운다.
        // 막대 채움은 HudNotchView의 스프링(response 0.14 · damping 0.90)이 `toast.level`을 직접 따라간다.
        if case .hud = aux, auxRevealed, auxRevealWork == nil, windowMode == .normal, !expanded, !isTimerRinging() {
            auxHideWork?.cancel()
            auxHideWork = nil
            pendingAux = .hud(toast)
            aux = .hud(toast)
            scheduleAuxHide(after: Constants.hudDuration)
            return
        }
        presentAux(.hud(toast), duration: Constants.hudDuration)
    }

    /// v2.6.1 — 기기 연결·충전 알림에 우선순위를 주는 충돌 방지 규칙.
    private static let priorityNoticeSuppressWindow: TimeInterval = 2.5
    /// 마지막으로 기기 연결(.device) 또는 충전(.charging) 알림이 울린 시각(systemUptime 기준).
    private var lastPriorityNoticeAt: TimeInterval = 0

    /// 지금 떠 있는 보조 알약이 기기 연결·충전·집중 모드처럼 자동 HUD보다 우선하는 알림인지.
    private func isPriorityAux(_ aux: PillAux?) -> Bool {
        switch aux {
        case .device, .charging, .focus: return true
        default: return false
        }
    }

    func showDeviceConnect(_ notice: DeviceConnectNotice) {
        guard let settings = settings, settings.deviceNoticeEnabled else { return }
        notePriorityNotice()
        presentAux(.device(notice), duration: Constants.deviceNoticeDuration)
    }

    func showCharging(_ notice: ChargingNotice) {
        guard let settings = settings, settings.chargingNoticeEnabled else { return }
        notePriorityNotice()
        presentAux(.charging(notice), duration: Constants.chargingNoticeDuration)
    }

    /// v2.6.1 — 기기 연결·충전 알림이 울린 시각을 기록하고, 그 뒤 2.5초 동안 따라오는 자동 음량/밝기 HUD를 막는다.
    private func notePriorityNotice() {
        lastPriorityNoticeAt = ProcessInfo.processInfo.systemUptime
    }

    /// v2.5.5 — 키보드 입력 소스(한/영) 전환 표시: 노치 높이 그대로 약 1.1초.
    func showInputSource(label: String) {
        guard let settings = settings, settings.showInputSourceIndicator else { return }
        presentAux(.inputSource(label: label), duration: Constants.inputSourceNoticeDuration)
    }

    /// v2.6.5 — 집중 모드(Focus) 켜짐/꺼짐 알림: 왼쪽 집중 모드 아이콘(집중 모드 색) + 오른쪽 "켜짐"/"꺼짐", 약 2.2초.
    func showFocusMode(_ notice: FocusModeNotice) {
        guard let settings = settings, settings.focusModeNoticeEnabled else { return }
        notePriorityNotice()
        presentAux(.focus(notice), duration: Constants.focusModeNoticeDuration)
    }

    /// 설정의 집중 모드 미리보기 — 방해금지 기본 모드로 켜짐/꺼짐 알약을 한 번 보여 준다.
    func showFocusModePreview(isOn: Bool) {
        let sample = FocusModeNotice(modeName: "방해금지", symbol: "moon.fill", tint: .doNotDisturb, isOn: isOn)
        presentAux(.focus(sample), duration: Constants.focusModeNoticeDuration)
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
        // v2.6.1 — 자동 음량/밝기 HUD는 떠 있는 기기 연결·충전 알림을 절대 덮지 않는다(어떤 경로로 들어와도).
        if case .hud = newAux, isPriorityAux(aux) { return }
        // v2.6.7 — 보조 알약(HUD·기기 연결·충전)이 뜨면 예약된 호버 펼침은 취소한다.
        cancelHoverExpand()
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
                    applyFrame(fixedPanelFrame, force: false)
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
                        self.applyFrame(self.fixedPanelFrame, force: false)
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
                        self.applyFrame(self.fixedPanelFrame, force: false)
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
                // v2.5.3 — 창은 고정 프레임 하나라 중간 창·정착 리사이즈가 필요 없다(리사이즈 없음 → 윗틈 없음).
                panel.orderFrontRegardless()
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.aux == nil, !self.expanded else { return }
                    withAnimation(NotchMotion.expand) { self.auxRevealed = true }
                }
            }
        }
        auxSettleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: work)
    }

    private func clearAuxState() {
        cancelHoverExpand()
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
        // v2.6.4 — 12.5Hz 상시 폴링 타이머 제거:
        // · 마우스가 움직일 때만(전역·로컬 mouseMoved 모니터) pollHover()를 불러 유휴 깨움 0회.
        // · 펼친 카드처럼 "마우스가 멈춰 있어도 시간이 지나면 접혀야 하는" 동안에만 0.12초 타이머를 돌린다.
        pollHover()
        syncHoverTimer()
    }

    private func syncHoverTimer() {
        if expanded {
            guard hoverTimer == nil else { return }
            let t = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.pollHover()
                }
            }
            t.tolerance = 0.02
            RunLoop.main.add(t, forMode: .common)
            hoverTimer = t
        } else if hoverTimer != nil {
            hoverTimer?.invalidate()
            hoverTimer = nil
        }
    }

    private func pollHover() {
        guard settings != nil else { return }
        defer { syncHoverTimer() }
        // v2.5.2 — 마우스가 보이는 노치 밖에 있으면 창을 클릭 통과로 되돌린다(메뉴 막대 클릭 보호).
        refreshMousePassthrough()
        guard let settings = settings, let keyboardClean = keyboardClean else { return }
        let now = Date()
        guard windowMode == .normal, settings.showNotch, !keyboardClean.isActive, aux == nil, !isTimerRinging() else {
            cancelHoverExpand()
            setHovered(false, at: now)
            refreshMousePassthrough()
            return
        }
        let mouse = NSEvent.mouseLocation

        if expanded {
            let rect = NotchGeometry.expandedShapeRect(metrics, lyricExtra: lyricExtraInPanel).insetBy(dx: -4, dy: -4)
            let inside = rect.contains(mouse) || ForceTouchMonitor.shared.scrubBarActive
            // v2.6.0 — 타이머 눈금자를 조절하다가 마우스가 다른 곳으로 이동하면 노치가 꺼지던 문제 수정.
            // 마우스 버튼을 누르고 있는 동안(또는 타이머 눈금자 드래그 플래그가 켜진 동안)에는
            // 마우스가 카드 밖으로 나가도 접지 않는다. 버튼을 놓으면(플래그 해제) 평소 0.32초 지연대로 닫힌다.
            if dragGuardActive && NSEvent.pressedMouseButtons == 0 { dragGuardActive = false }
            let holdingPointer = dragGuardActive || NSEvent.pressedMouseButtons != 0
            if inside || holdingPointer {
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
                lastInsideExpanded = now
                // v2.6.7 — 호버로는 0.18초 이상 머문 뒤에만 펼친다(메뉴 막대를 스치고 지나갈 때 바로 열리지 않게).
                if settings.expandOnHover {
                    scheduleHoverExpandIfNeeded()
                } else {
                    cancelHoverExpand()
                }
            } else {
                // v2.6.7 — 커서가 보이는 알약 밖으로 나가는 즉시 예약된 호버 펼침을 취소한다.
                cancelHoverExpand()
            }
            setHovered(inside, at: now)
        }
        refreshMousePassthrough()
    }

    // MARK: - v2.6.7 호버 펼침 유예 (0.18초)

    private func scheduleHoverExpandIfNeeded() {
        guard hoverExpandWork == nil else { return }
        hoverExpandToken &+= 1
        let token = hoverExpandToken
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.hoverExpandToken == token else { return }
                self.hoverExpandWork = nil
                self.fireHoverExpandIfStillValid()
            }
        }
        hoverExpandWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverExpandDelay, execute: work)
    }

    private func cancelHoverExpand() {
        hoverExpandWork?.cancel()
        hoverExpandWork = nil
        hoverExpandToken &+= 1
    }

    /// 유예가 끝난 순간에도 여전히 접힌 일반 모드에서 보이는 알약 위에 커서가 있을 때만 펼친다.
    private func fireHoverExpandIfStillValid() {
        guard let settings = settings else { return }
        guard windowMode == .normal, !expanded, !isCollapsing, aux == nil, !isTimerRinging() else { return }
        guard settings.showNotch, settings.expandOnHover, !(keyboardClean?.isActive ?? false) else { return }
        guard compactHitRect().contains(NSEvent.mouseLocation) else { return }
        expand(pinned: false)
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
            // v2.6.0 — 접힘 1단계(카드가 notchWidth까지 닫히는 중)에는 하드웨어 노치 폭 그대로만 보인다.
            // v2.6.7 — 접히는 중(isCollapsing)도 렌더링은 날개를 닫으므로 히트 영역도 노치 폭만 쓴다.
            if compactWingPhase == .hidden || isCollapsing {
                return centered(m.notchWidth, m.notchHeight)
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
    /// 0.18초 디바운스로 강한 트랙패드 햅틱(호버 = 0.85 × strength · 12ms)을 한 번 올린다 (v2.5.4).
    /// 강한 햅틱이 꺼져 있거나 Force Touch 액추에이터를 못 열면 순정 `.levelChange`로 자동 대체한다.
    /// 가장자리에서 살짝 들락날락해도 0.18초 안에는 다시 울리지 않는다.
    private func setHovered(_ inside: Bool, at now: Date) {
        guard isHovered != inside else { return }
        isHovered = inside
        guard inside, windowMode == .normal else { return }
        guard now.timeIntervalSince(lastHoverEnterHapticAt) >= Self.hoverHapticCooldown else { return }
        lastHoverEnterHapticAt = now
        StrongHapticEngine.shared.thump(kind: .hover)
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
                    // v2.6.4 — 마우스 이동 이벤트가 상시 폴링을 대신한다(호버 진입·통과 상태 즉시 갱신).
                    self.pollHover()
                default:
                    break
                }
            }
            return event
        }
        // v2.5.2 — 마우스가 보이는 노치 밖으로 나가면 80ms 폴링을 기다리지 않고 즉시 창을 클릭 통과로 되돌린다.
        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                // v2.6.4 — 전역 마우스 이동에서도 호버 판정과 클릭 통과를 함께 갱신한다(상시 타이머 없음).
                self?.pollHover()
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
        // v2.5.4 — 강한 트랙패드 햅틱(포스 클릭 = 1.0 × strength · 18ms), 실패 시 순정 .levelChange로 자동 대체.
        StrongHapticEngine.shared.thump(kind: .forceClick)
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
