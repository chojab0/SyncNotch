import Foundation
import AppKit
import LocalAuthentication
import CoreGraphics

/// 잠금 화면 이벤트(분산 알림 + 세션 상태)를 감시하고
/// 잠금화면 노치 연출(잠금 → 다이나믹 아일랜드식 해제 → 접힘)과 미리보기를 관리한다.
@MainActor
final class LockScreenManager: ObservableObject {

    struct LockPresentation: Equatable {
        enum Stage: Equatable {
            case locked
            case unlocking
            /// 흰 체크 플래시 (v2.3.1: 0.34초 내내 또렷하게 보이고 빈 대기 없음)
            case flash
            /// v2.3.1: 해제 직후 — 날개를 모두 비운 맨 하드웨어 노치까지 매끄럽게(0.28초) 닫혀 쉬는 단계.
            /// 이 뒤에 presentation = nil이 되면서 노치 창이 데스크톱 space로 확실히 돌아오고,
            /// 살아 있는 라이브 액티비티(음악 아트·스펙트럼)가 스프링으로 다시 열린다.
            case postUnlockClosed
        }

        var stage: Stage
        var biometric: Bool
        var isPreview: Bool
        /// v2.6.3 — 미리보기 종류(실제 잠금이 아닌 연출 전용). 실제 잠금이면 nil.
        /// 미리보기 버튼이 지문/비밀번호/Face ID/듀얼 중 무엇을 보여 줄지 명시적으로 정한다
        /// (실험실 Face ID가 켜져 있어도 지문·비밀번호 미리보기가 가로채이지 않게).
        var previewKind: PreviewKind? = nil
    }

    /// v2.6.3 — 이번 잠금 해제를 **실제로 일으킨** 인증 방법.
    /// 웹캠 Face ID 파이프라인이 비밀번호를 주입해 해제한 것인지, macOS 지문/비밀번호로 풀린 것인지 구분한다.
    enum UnlockMethod: Equatable {
        case faceID
        case touchID
        case password
    }

    /// v2.6.3 — 설정의 잠금 화면 미리보기 종류.
    enum PreviewKind: Equatable {
        case touchID
        case password
        case faceID
        case dual

        /// 이 미리보기가 끝났을 때 보여 줄 해제 완료 연출의 주인공.
        var unlockMethod: UnlockMethod {
            switch self {
            case .touchID: return .touchID
            case .password: return .password
            case .faceID, .dual: return .faceID
            }
        }
    }

    @Published private(set) var isLocked = false
    @Published private(set) var displayAsleep = false
    @Published private(set) var presentation: LockPresentation?
    @Published private(set) var biometricAvailable = LockScreenManager.detectBiometric()

    // MARK: - v2.4.3 오답 흔들림 + 키 입력 → 비밀번호 전환

    /// 잠금 화면 인증 실패(지문 불일치·비밀번호 오답)가 감지된 순간의 시각.
    /// UI가 이 시각을 기준으로 0.90초 감쇠 사인 흔들림(dx)과 애플 레드 플래시를 그린다 (v2.4.4).
    @Published private(set) var authFailureDate: Date?
    /// 흔들림 + 레드 플래시가 진행 중인 동안 true (약 1.27초 뒤 스스로 false — TimelineView 정지).
    @Published private(set) var authFailureActive = false
    /// 잠금 중 키 입력이 감지되어 오른쪽 날개가 비밀번호 마스크 애니메이션으로 바뀐 상태.
    /// 잠금 해제 시, 또는 마지막 키 입력 뒤 약 6초가 지나면 false로 돌아온다 (v2.4.4: 12초 → 6초).
    @Published private(set) var typedWhileLocked = false
    /// v2.5.1 — 이번 오답 연출이 **지문 불일치(등록되지 않은 지문)** 때문인지 구분한다.
    /// macOS는 등록되지 않은 지문에 `APEventTouchIDNoMatch` 직후 같은 밀리초에 `INCORRECT password`를
    /// 함께 남기므로, 직전에 비밀번호를 입력해 `typedWhileLocked`가 켜져 있었더라도
    /// 지문 실패는 항상 지문 레드 흔들림으로 보여 줘야 한다(비밀번호 오답으로 오판 금지).
    @Published private(set) var authFailureWasTouchID = false
    /// v2.4.4 — 잠금 해제 순간 비밀번호 모드였는지 스냅샷. `.unlocking` · `.flash` 동안에도 true를 유지해
    /// 비밀번호로 해제했을 때 지문 완료 아이콘으로 잘못 바뀌지 않고 깔끔한 체크 해제 연출을 보여 준다.
    /// `.postUnlockClosed → nil`로 시퀀스가 끝날 때만 false로 리셋한다.
    @Published private(set) var lastUnlockWasPassword = false
    /// v2.4.4 — 해제 성공 연출이 시작된 시각 (`.unlocking` 시작). 알약 굵어짐(swell) 애니메이션의 기준.
    @Published private(set) var unlockStartedAt: Date?
    /// v2.6.3 — 이번 해제를 실제로 일으킨 방법. `.unlocking` · `.flash` 동안 유지되고 시퀀스가 끝나면 nil.
    /// 잠금 화면 오른쪽 날개가 "얼굴 인식 중 지문으로 풀었는데 얼굴 인식 성공"으로 잘못 뜨지 않도록
    /// 완료 연출(페이스 링·체크 / 지문 화이트 / 비밀번호 체크)을 이 값으로만 고른다.
    @Published private(set) var lastUnlockMethod: UnlockMethod?

    /// 현재 설정(잠금 화면 모드·노치 표시)을 읽어 오는 클로저.
    var modeProvider: () -> LockScreenMode = { .notchUI }
    var visibleProvider: () -> Bool = { true }
    /// '오답 흔들림 사용' 설정 (v2.4.3 — 기본 true).
    var shakeEnabledProvider: () -> Bool = { true }
    /// '키 입력 시 비밀번호 애니메이션으로 전환' 설정 (v2.4.3 — 기본 true).
    var autoSwitchProvider: () -> Bool = { true }
    /// v2.6.3 — 지문·비밀번호 등 **외부** 요인으로 화면이 풀린 순간 즉시 불린다(Face ID 스캔 즉시 취소용).
    var externalUnlockHandler: (() -> Void)?
    /// v2.6.3 — FaceIDManager가 얼굴 일치 후 저장된 비밀번호 주입을 시작한 시각.
    /// 이 시간 창 안에 화면이 풀리면 ".faceID로 해제"로 인정한다.
    private var faceIDTriggeredAt: Date?
    /// v2.6.3 — 얼굴 일치 → 비밀번호 주입 후 macOS가 실제로 화면을 풀 때까지 기다려 주는 시간(초).
    static let faceIDAttributionWindow: TimeInterval = 4.0

    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var generation = 0
    private var started = false
    /// v2.7.4 — macOS 스크린 보호기(화면 보호기)가 지금 떠 있는지.
    /// '스크린 보호기 시작 후 암호 요구'가 꺼져 있으면(또는 지연 시간 전이면) 그동안 잠금 노치(Touch ID·비밀번호)를 띄우지 않는다.
    private var isScreensaverActive = false
    private var screensaverStartAt: Date?
    private var screensaverRevealWork: DispatchWorkItem?

    // v2.4.3 — 잠금 중에만 살아 있는 감시 상태
    private var lastAuthFailureAt: Date?
    /// v2.5.1 — 마지막 `APEventTouchIDNoMatch` 시각. 같은 지문 이벤트가 남기는
    /// `INCORRECT password` 에코(0.85초 안)를 무시하는 창의 기준.
    private var lastTouchIDNoMatchAt: Date?
    /// v2.5.3 — `INCORRECT password` 로그가 도착하면 곧바로 발동하지 않고 이 작업을 0.18초 뒤에 예약한다.
    /// `log stream` stdout 버퍼링 때문에 같은 순간의 `APEventTouchIDNoMatch`가 이 줄보다 늦게 도착할 수 있어,
    /// 그 사이에 지문 불일치가 오면 이 작업을 취소해 비밀번호 오답으로 오판하지 않는다.
    private var pendingPasswordFailureWork: DispatchWorkItem?
    /// v2.5.3 — 잠금이 시작된 직후 이 시간(초) 안에 도착하는 인증 실패 로그는 지문·비밀번호 모두 통째로 무시한다.
    /// (잠그는 순간의 Touch ID 전원 버튼·이전 로그 버퍼가 남기는 가짜 실패 줄이 빨간 흔들림을 띄우지 않게)
    /// v2.5.5 — 1.5 → 3.0초. Touch ID 전원 버튼으로 잠글 때 `biometrickitd`가 잠금 알림 뒤 0.5~2.5초에
    /// 걸쳐 실제 `APEventTouchIDNoMatch`를 남기므로, 그 소리를 다 삼킬 때까지 유예를 넓혔다.
    static let postLockGracePeriod: TimeInterval = 3.0
    /// v2.5.5 — 로그 줄에 찍힌 시각이 `잠금 시작 + 이 값(초)`보다 이르면 버퍼에서 뒤늦게 도착한
    /// 잠금 전/전환기 로그로 보고 무시한다.
    static let postLockLogTimestampGrace: TimeInterval = 1.0
    /// v2.5.5 — `/usr/bin/log stream`은 잠금 알림 뒤 이만큼(초) 기다렸다가 시작한다.
    /// macOS가 잠금 버튼의 지문 터치를 다 처리한 뒤에 듣기 시작해야 가짜 실패를 아예 보지 않는다.
    static let authLogStartDelay: TimeInterval = 1.8
    /// v2.5.3 — `INCORRECT password` 를 실제 비밀번호 오답으로 발동하기 전에 기다리는 유예(초).
    static let passwordFailureGrace: TimeInterval = 0.18
    private var authFailureResetWork: DispatchWorkItem?
    /// v2.5.5 — 잠금 직후 1.8초 지연으로 예약한 `log stream` 시작 작업 (해제 즉시 취소).
    private var authLogStartWork: DispatchWorkItem?
    /// v2.5.5 — `log stream --style compact` 줄 앞의 타임스탬프(`2027-01-02 01:23:45.678901+0900`) 파서.
    private static let logTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZZZ"
        return formatter
    }()
    private var authLogProcess: Process?
    private var authLogPipe: Pipe?
    private var typingTimer: Timer?
    private var lockBeganAt: Date?
    private var typingActiveUntil: Date?

    func refreshBiometric() {
        biometricAvailable = Self.detectBiometric()
    }

    /// v2.6.3 — FaceIDManager가 "우리 웹캠 얼굴 파이프라인이 방금 비밀번호를 주입했다"고 알려 준다.
    /// 이 직후 `com.apple.screenIsUnlocked`가 오면 해제 방법을 `.faceID`로 확정한다.
    func noteFaceIDUnlockTriggered() {
        faceIDTriggeredAt = Date()
    }

    static func detectBiometric() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    func start() {
        guard !started else { return }
        started = true
        biometricAvailable = Self.detectBiometric()

        let dnc = DistributedNotificationCenter.default()
        distributedTokens.append(dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleScreenLocked() }
        })
        distributedTokens.append(dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleScreenUnlocked() }
        })
        // v2.7.4 — 스크린 보호기 시작/종료 감시: '암호 요구'가 꺼져 있으면 보호기 중 잠금 노치를 띄우지 않는다.
        distributedTokens.append(dnc.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleScreensaver(active: true) }
        })
        distributedTokens.append(dnc.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleScreensaver(active: false) }
        })

        let wc = NSWorkspace.shared.notificationCenter
        workspaceTokens.append(wc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.displayAsleep = true }
        })
        workspaceTokens.append(wc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.displayAsleep = false
                self?.scheduleReconcile()
            }
        })
        // 잠자기/화면 꺼짐 사이에 잠금 알림이 누락될 수 있어 wake 후 실제 세션 상태로 다시 맞춘다.
        workspaceTokens.append(wc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.displayAsleep = false
                self?.scheduleReconcile()
            }
        })

        // 앱이 잠금 상태에서 시작된 경우
        if Self.screenIsActuallyLocked() {
            handleScreenLocked()
        } else {
            scheduleReconcile()
        }
    }

    /// CoreGraphics 세션 서버 기준의 “실제 잠금” 상태 (분산 알림은 위조·누락 가능).
    nonisolated static func screenIsActuallyLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let number = dict["CGSSessionScreenIsLocked"] as? NSNumber { return number.boolValue }
        if let flag = dict["CGSSessionScreenIsLocked"] as? Bool { return flag }
        return false
    }

    private var reconcileWork: DispatchWorkItem?

    private func scheduleReconcile() {
        reconcileWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.reconcileWithSystem() }
        }
        reconcileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    /// 알림이 놓쳤거나 순서가 어긋났을 때 실제 잠금 상태에 맞춰 isLocked/presentation을 맞춘다.
    private func reconcileWithSystem() {
        let actuallyLocked = Self.screenIsActuallyLocked()
        if actuallyLocked && !isLocked {
            handleScreenLocked()
            AppLogger.shared.log("잠금 상태 재확인 → 실제 잠금 감지")
        } else if !actuallyLocked && isLocked {
            handleScreenUnlocked()
            AppLogger.shared.log("잠금 상태 재확인 → 실제 해제 감지")
        }
    }

    func stop() {
        reconcileWork?.cancel()
        reconcileWork = nil
        screensaverRevealWork?.cancel()
        screensaverRevealWork = nil
        isScreensaverActive = false
        screensaverStartAt = nil
        generation += 1
        stopLockedWatchers()
        authFailureResetWork?.cancel()
        authFailureResetWork = nil
        authFailureActive = false
        authFailureDate = nil
        authFailureWasTouchID = false
        lastTouchIDNoMatchAt = nil
        lastUnlockWasPassword = false
        lastUnlockMethod = nil
        faceIDTriggeredAt = nil
        unlockStartedAt = nil
        let dnc = DistributedNotificationCenter.default()
        for token in distributedTokens { dnc.removeObserver(token) }
        distributedTokens.removeAll()
        let wc = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens { wc.removeObserver(token) }
        workspaceTokens.removeAll()
        started = false
    }

    // MARK: - 실제 잠금/해제

    /// v2.7.4 — `com.apple.screensaver` 환경설정에서 '스크린 보호기 시작 후 암호 요구'까지 남은 조건.
    /// - `askForPassword` 0(또는 없음) → 요구 안 함 → 보호기 중에는 잠금 UI 금지(true).
    /// - `askForPassword` 1 → `askForPasswordDelay`초가 지나야 잠금 UI 허용.
    private func screensaverBlocksLockUI() -> Bool {
        guard isScreensaverActive else { return false }
        let prefs = UserDefaults(suiteName: "com.apple.screensaver")
        let ask = (prefs?.object(forKey: "askForPassword") as? NSNumber)?.intValue ?? 0
        if ask == 0 { return true }
        let delay = max(0.0, (prefs?.object(forKey: "askForPasswordDelay") as? NSNumber)?.doubleValue ?? 0.0)
        if delay <= 0 { return false }
        let elapsed = screensaverStartAt.map { Date().timeIntervalSince($0) } ?? delay
        return elapsed < delay
    }

    /// v2.7.4 — 스크린 보호기 시작/종료. 시작 때는 조건(암호 요구·지연)을 확인하고, 종료 때는 실제 잠금 상태로 다시 맞춘다.
    private func handleScreensaver(active: Bool) {
        screensaverRevealWork?.cancel()
        screensaverRevealWork = nil
        if active {
            isScreensaverActive = true
            screensaverStartAt = Date()
            AppLogger.shared.log("스크린 보호기 시작 — 암호 요구 확인")
            let prefs = UserDefaults(suiteName: "com.apple.screensaver")
            let ask = (prefs?.object(forKey: "askForPassword") as? NSNumber)?.intValue ?? 0
            let delay = max(0.0, (prefs?.object(forKey: "askForPasswordDelay") as? NSNumber)?.doubleValue ?? 0.0)
            if ask != 0 {
                if delay <= 0.05 {
                    reconcileWithSystem()
                } else {
                    // 지연이 끝나는 순간 실제 잠금 상태를 다시 확인한다(그때까지는 잠금 UI를 띄우지 않는다).
                    let work = DispatchWorkItem { [weak self] in
                        Task { @MainActor [weak self] in self?.reconcileWithSystem() }
                    }
                    screensaverRevealWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.35, execute: work)
                }
            } else if isLocked && !Self.screenIsActuallyLocked() {
                // 암호 요구가 꺼져 있는데 보호기 때문에 잠금 UI가 떠 있었다면 즉시 내린다.
                handleScreenUnlocked()
            }
        } else {
            isScreensaverActive = false
            screensaverStartAt = nil
            AppLogger.shared.log("스크린 보호기 종료 — 실제 잠금 상태로 재확인")
            reconcileWithSystem()
        }
    }

    private func handleScreenLocked() {
        // v2.7.4 — 스크린 보호기 중 '암호 요구'가 아직 충족되지 않았으면 잠금 노치를 띄우지 않는다.
        // (Cmd+Ctrl+Q·전원 버튼 잠금처럼 보호기가 아닐 때의 잠금은 그대로 동작한다.)
        if screensaverBlocksLockUI() {
            AppLogger.shared.log("스크린 보호기 중(암호 요구 전) → 잠금 노치 표시 보류")
            return
        }
        isLocked = true
        generation += 1
        // v2.4.4 — 새 잠금은 항상 새 시퀀스: 이전 해제의 비밀번호 스냅샷·해제 시각을 초기화한다.
        lastUnlockWasPassword = false
        lastUnlockMethod = nil
        faceIDTriggeredAt = nil
        unlockStartedAt = nil
        biometricAvailable = Self.detectBiometric()
        if modeProvider() == .notchUI && visibleProvider() {
            presentation = LockPresentation(stage: .locked, biometric: biometricAvailable, isPreview: false)
        } else {
            presentation = nil
        }
        lockBeganAt = Date()
        // v2.5.3 — 새 잠금은 항상 새 시퀀스: 이전 잠금/해제의 실패 기준 시각과 대기 중인 비밀번호 오답을 비운다.
        lastTouchIDNoMatchAt = nil
        lastAuthFailureAt = nil
        authFailureResetWork?.cancel()
        authFailureResetWork = nil
        authFailureActive = false
        authFailureWasTouchID = false
        authFailureDate = nil
        cancelPendingPasswordFailure()
        startLockedWatchers()
        AppLogger.shared.log("화면 잠김 감지 → \(presentation == nil ? "숨김" : "노치 UI")")
    }

    private func handleScreenUnlocked() {
        isLocked = false
        // v2.4.4 — `stopLockedWatchers()`가 `typedWhileLocked`를 지우기 전에 해제 순간의 입력 모드를 스냅샷.
        let unlockedByPassword = typedWhileLocked
        stopLockedWatchers()
        guard let current = presentation else {
            lastUnlockWasPassword = false
            lastUnlockMethod = nil
            faceIDTriggeredAt = nil
            return
        }
        if current.isPreview {
            // 미리보기 도중 실제 해제 이벤트 → 미리보기 정리
            generation += 1
            presentation = nil
            lastUnlockWasPassword = false
            lastUnlockMethod = nil
            faceIDTriggeredAt = nil
            return
        }
        guard current.stage == .locked else { return }
        // v2.6.3 — 이 해제를 실제로 일으킨 인증 방법을 확정한다.
        // ① 방금 우리 웹캠 Face ID가 얼굴 일치 후 비밀번호를 주입했으면 `.faceID`.
        // ② 아니면 비밀번호 입력(또는 Touch ID 없는 기기)이면 `.password`, 그 밖에는 `.touchID`.
        //    (얼굴 인식 중에 지문으로 풀어도 절대 .faceID가 되지 않는다)
        let now = Date()
        let faceIDTriggered = faceIDTriggeredAt.map { now.timeIntervalSince($0) <= Self.faceIDAttributionWindow } ?? false
        faceIDTriggeredAt = nil
        let method: UnlockMethod
        if faceIDTriggered {
            method = .faceID
        } else if unlockedByPassword || !current.biometric {
            method = .password
        } else {
            method = .touchID
        }
        lastUnlockMethod = method
        // v2.4.4 — 비밀번호로 해제했으면 `.unlocking` · `.flash` 동안 이 스냅샷을 유지한다.
        // v2.6.3 — Face ID 주입 키 입력이 typedWhileLocked를 켜도 해제 방법은 `.faceID`로 유지한다.
        lastUnlockWasPassword = (method == .password)
        // 웹캠 얼굴 스캔이 아직 돌고 있어도 지문·비밀번호로 풀렸으면 즉시 취소한다.
        if method != .faceID {
            externalUnlockHandler?()
        }
        beginUnlockSequence(biometric: current.biometric, isPreview: false)
        AppLogger.shared.log("화면 잠금 해제 감지 → 해제 애니메이션 (\(method))")
    }

    /// 설정 변경 시(잠금 중 모드 변경 등) 호출.
    func syncWithMode() {
        guard isLocked else { return }
        if modeProvider() == .notchUI && visibleProvider() {
            if presentation == nil {
                generation += 1
                presentation = LockPresentation(stage: .locked, biometric: biometricAvailable, isPreview: false)
            }
        } else if presentation?.isPreview != true {
            generation += 1
            presentation = nil
        }
        startLockedWatchers()
    }

    // MARK: - 미리보기

    /// v2.6.3 — 예전 호출부 호환: `true`는 Touch ID 미리보기, `false`는 비밀번호 미리보기.
    func startPreview(biometric: Bool) {
        startPreview(kind: biometric ? .touchID : .password)
    }

    /// v2.6.3 — 미리보기 종류를 명시적으로 고른다(지문 · 비밀번호 · Face ID · 듀얼).
    /// 미리보기 동안에는 실험실 Face ID가 켜져 있어도 이 종류만 보여 준다.
    func startPreview(kind: PreviewKind) {
        biometricAvailable = Self.detectBiometric()
        generation += 1
        lastUnlockWasPassword = false
        lastUnlockMethod = nil
        faceIDTriggeredAt = nil
        unlockStartedAt = nil
        let previewBiometric: Bool
        switch kind {
        case .touchID, .dual: previewBiometric = true
        case .password: previewBiometric = false
        case .faceID: previewBiometric = Self.detectBiometric()
        }
        let gen = generation
        presentation = LockPresentation(stage: .locked, biometric: previewBiometric, isPreview: true, previewKind: kind)
        schedule(after: 2.5, generation: gen) { [weak self] in
            guard let self = self, let p = self.presentation, p.isPreview, p.stage == .locked else { return }
            // 미리보기 해제 완료는 선택한 미리보기 종류에 맞는 연출로만 보여 준다.
            self.lastUnlockMethod = p.previewKind?.unlockMethod ?? (p.biometric ? .touchID : .password)
            self.lastUnlockWasPassword = (self.lastUnlockMethod == .password)
            self.beginUnlockSequence(biometric: p.biometric, isPreview: true, previewKind: p.previewKind)
        }
    }

    /// v2.3.1 — 끊김 없는 해제 리듬 (빈 대기 없음):
    /// - `.unlocking` 0.42초: 자물쇠가 열리고 Touch ID / 비밀번호가 순백으로 완료
    /// - `.flash` 0.34초: 흰 체크가 내내 또렷하게 보인다 (예전처럼 0.16초에 꺼져 0.44초를 비우지 않는다)
    /// - `.postUnlockClosed` 0.28초: 알약이 맨 하드웨어 노치(`m.notchWidth`)까지 매끄럽게 닫힌다
    /// - `nil`: 노치 창이 데스크톱 space로 확실히 돌아와(`orderFrontRegardless` + 정착 재확인)
    ///   라이브 액티비티(음악 아트·스펙트럼)가 스프링으로 다시 열린다.
    private func beginUnlockSequence(biometric: Bool, isPreview: Bool, previewKind: PreviewKind? = nil) {
        generation += 1
        let gen = generation
        // v2.6.3 — 미리보기 종류를 해제 시퀀스 내내 유지한다(완료 연출이 미리보기 종류를 계속 알아야 함).
        presentation = LockPresentation(stage: .unlocking, biometric: biometric, isPreview: isPreview, previewKind: previewKind)
        // v2.4.4 — 알약 굵어짐(swell) 애니메이션의 시작 시각.
        unlockStartedAt = Date()
        let unlockingDuration: TimeInterval = 0.42
        let flashDuration: TimeInterval = 0.34
        let closedDuration: TimeInterval = 0.28
        schedule(after: unlockingDuration, generation: gen) { [weak self] in
            guard let self = self, var p = self.presentation else { return }
            p.stage = .flash
            self.presentation = p
        }
        schedule(after: unlockingDuration + flashDuration, generation: gen) { [weak self] in
            guard let self = self, var p = self.presentation else { return }
            p.stage = .postUnlockClosed
            self.presentation = p
        }
        schedule(after: unlockingDuration + flashDuration + closedDuration, generation: gen) { [weak self] in
            guard let self = self else { return }
            self.presentation = nil
            // v2.4.4 — `.postUnlockClosed → nil`로 시퀀스가 끝난 뒤에만 스냅샷·해제 시각을 리셋한다.
            self.lastUnlockWasPassword = false
            self.lastUnlockMethod = nil
            self.unlockStartedAt = nil
        }
    }

    private func schedule(after delay: TimeInterval, generation gen: Int, _ block: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            Task { @MainActor in
                guard let self = self, self.generation == gen else { return }
                block()
            }
        }
    }

    // MARK: - v2.4.3 오답 흔들림 (지문 불일치 · 비밀번호 오답)

    /// 설정 변경 시 호출 — 잠금 중이면 감시 프로세스·키 입력 폴링을 새 설정에 맞게 다시 구성한다.
    func authSettingsChanged() {
        guard isLocked else { return }
        startLockedWatchers()
    }

    /// '오답 흔들림 미리보기' — 지금 보이는 잠금 연출(없으면 미리보기를 먼저 띄움)에서
    /// 흔들림 + 애플 레드 플래시를 한 번 재생한다.
    func previewAuthFailure() {
        // v2.5.1 — 미리보기는 실제 지문 실패가 아니므로 지문 강제 표시 플래그를 끈다(기존 동작 유지).
        authFailureWasTouchID = false
        if let p = presentation, p.stage == .locked {
            triggerAuthFailure(force: true)
            return
        }
        startPreview(biometric: biometricAvailable)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.presentation?.stage == .locked else { return }
                self.authFailureWasTouchID = false
                self.triggerAuthFailure(force: true)
            }
        }
    }

    /// 오답 흔들림 + 레드 플래시를 시작한다. `force`가 아니면 0.45초 안의 중복 감지는 무시한다
    /// (틀린 지문 하나가 로그 여러 줄로 여러 번 번쩍이지 않게).
    private func triggerAuthFailure(force: Bool) {
        let now = Date()
        if !force, let last = lastAuthFailureAt, now.timeIntervalSince(last) < 0.45 { return }
        lastAuthFailureAt = now
        authFailureDate = now
        authFailureActive = true
        authFailureResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.authFailureActive = false }
        }
        authFailureResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LockScreenAuthFeedback.totalDuration + 0.05, execute: work)
        AppLogger.shared.log("잠금 화면 인증 실패 → 오답 흔들림 + 레드 플래시")
    }

    /// v2.5.5 — `log stream --style compact` 줄 앞의 타임스탬프를 Date로 파싱한다(파싱 실패하면 nil).
    private static func parseLogLineDate(_ line: String) -> Date? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let stamp = String(parts[0]) + " " + String(parts[1])
        return logTimestampFormatter.date(from: stamp)
    }

    private func handleAuthFailureLogLine(isTouchIDNoMatch: Bool, rawLine: String) {
        guard isLocked, shakeEnabledProvider() else { return }
        let now = Date()
        // v2.5.3 — 잠금 시작 직후 유예: 잠그는 순간 만들어졌거나 버퍼에서 뒤늦게 도착한
        // 실패 줄(지문 불일치·INCORRECT password 모두)은 아무 상태도 건드리지 않고 무시한다.
        // ("잠구고 나니깐 처음에 아무것도 안했는데 지문 틀렸다고 뜸")
        // v2.5.5 — 유예를 3.0초로 넓히고, 로그 줄에 찍힌 시각이 `잠금 시작 + 1.0초`보다 이르면
        // (잠금 버튼의 지문 터치·잠금 전/전환기 로그가 버퍼에서 늦게 도착한 것) 역시 무시한다.
        if let began = lockBeganAt {
            if now.timeIntervalSince(began) < Self.postLockGracePeriod { return }
            if let logDate = Self.parseLogLineDate(rawLine),
               logDate < began.addingTimeInterval(Self.postLockLogTimestampGrace) { return }
        }
        if isTouchIDNoMatch {
            // v2.5.3 — 버퍼링 때문에 `INCORRECT password`가 먼저 도착해 대기 중이던 비밀번호 오답 발동을
            // 즉시 취소한다 → 지문 불일치는 항상 지문 레드 흔들림으로 이어진다.
            cancelPendingPasswordFailure()
            // v2.5.1 — 등록되지 않은 지문. macOS가 같은 순간에 남기는 `INCORRECT password` 에코를
            // 무시할 수 있도록 시각을 먼저 기록한다.
            lastTouchIDNoMatchAt = now
            // v2.4.4 — Touch ID 불일치가 나면 비밀번호 모드로 떠 있더라도 즉시 지문 아이콘으로 되돌린다
            // (빨갛게 번쩍이며 흔들리는 지문이 바로 보이도록).
            typingActiveUntil = nil
            if typedWhileLocked { typedWhileLocked = false }
            // v2.5.1 — 오답 연출이 지문 실패임을 표시한 뒤 발동한다.
            authFailureWasTouchID = true
            // v2.5.3 — 비밀번호 오답 흔들림이 이미 시작됐더라도(< 0.85s) 지문 흔들림으로 실시간 교정된다.
            guard let p = presentation, p.stage == .locked else { return }
            triggerAuthFailure(force: false)
        } else {
            // v2.5.1 — 지문 불일치 직후(0.85초 안) 따라오는 같은 이벤트의 `INCORRECT password` 에코는
            // 비밀번호 오답으로 오판하지 않고 통째로 무시한다(비밀번호 모드 전환·중복 발동 금지).
            if let noMatchAt = lastTouchIDNoMatchAt, now.timeIntervalSince(noMatchAt) < 0.85 {
                return
            }
            // v2.5.3 — `INCORRECT password`는 곧바로 발동하지 않는다. 0.18초 기다리는 동안
            // 같은 순간의 `APEventTouchIDNoMatch`가 도착하면 위 지문 분기가 이 예약을 취소한다.
            guard pendingPasswordFailureWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in self?.firePendingPasswordFailure() }
            }
            pendingPasswordFailureWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.passwordFailureGrace, execute: work)
        }
    }

    /// v2.5.3 — 유예(0.18초)가 끝난 `INCORRECT password`를 진짜 비밀번호 오답으로 발동한다.
    /// 그 사이 지문 불일치가 도착했거나 잠금 시작 직후 유예 안이면 아무것도 하지 않는다.
    private func firePendingPasswordFailure() {
        pendingPasswordFailureWork = nil
        guard isLocked, shakeEnabledProvider() else { return }
        let now = Date()
        if let began = lockBeganAt, now.timeIntervalSince(began) < Self.postLockGracePeriod { return }
        if let noMatchAt = lastTouchIDNoMatchAt, now.timeIntervalSince(noMatchAt) < 0.85 { return }
        // 진짜 비밀번호 오답 — 비밀번호 모드로 전환하고 비밀번호 레드 흔들림으로 발동한다.
        authFailureWasTouchID = false
        if !typedWhileLocked { typedWhileLocked = true }
        guard let p = presentation, p.stage == .locked else { return }
        triggerAuthFailure(force: false)
    }

    private func cancelPendingPasswordFailure() {
        pendingPasswordFailureWork?.cancel()
        pendingPasswordFailureWork = nil
    }

    // MARK: - v2.4.3 잠금 중 감시 (잠금 해제 즉시 종료 → 0% 배터리)

    private var showsLockNotch: Bool {
        modeProvider() == .notchUI && visibleProvider()
    }

    private func startLockedWatchers() {
        stopAuthLogStream()
        if isLocked, shakeEnabledProvider(), showsLockNotch {
            // v2.5.5 — 잠금 알림 직후 1.8초 기다렸다가 `log stream`을 시작한다. macOS가 잠금 버튼의
            // Touch ID 터치를 다 처리한 뒤에 듣기 시작하므로 잠그는 동작이 가짜 실패를 만들 수 없다.
            scheduleAuthLogStreamStart()
        }
        stopTypingPoll()
        if isLocked, autoSwitchProvider(), showsLockNotch {
            startTypingPoll()
        } else {
            typingActiveUntil = nil
            typedWhileLocked = false
        }
    }

    /// v2.5.5 — 잠금 시작 1.8초 뒤에 `log stream` 감시를 시작하도록 예약한다. 해제·재잠금·종료 시 즉시 취소.
    private func scheduleAuthLogStreamStart() {
        authLogStartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.authLogStartWork = nil
                guard self.isLocked, self.shakeEnabledProvider(), self.showsLockNotch else { return }
                self.startAuthLogStream()
            }
        }
        authLogStartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.authLogStartDelay, execute: work)
    }

    private func stopLockedWatchers() {
        stopAuthLogStream()
        stopTypingPoll()
        cancelPendingPasswordFailure()
        typingActiveUntil = nil
        lockBeganAt = nil
        typedWhileLocked = false
        lastAuthFailureAt = nil
        lastTouchIDNoMatchAt = nil
        authFailureWasTouchID = false
    }

    /// 잠금 중에만 `/usr/bin/log stream`으로 Touch ID 불일치(`APEventTouchIDNoMatch`)와
    /// 잘못된 비밀번호(`INCORRECT password`) 로그를 지켜본다. macOS가 막거나 아예 안 보내도
    /// 조용히 넘어간다(크래시 없음). 잠금 해제 즉시 `terminate()`로 끈다.
    private func startAuthLogStream() {
        if let p = authLogProcess, p.isRunning { return }
        stopAuthLogStream()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "stream", "--style", "compact",
            "--predicate",
            "eventMessage CONTAINS[c] \"APEventTouchIDNoMatch\" OR eventMessage CONTAINS[c] \"INCORRECT password\""
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        var buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                guard let line = String(data: lineData, encoding: .utf8) else { continue }
                let lower = line.lowercased()
                let isTouchIDNoMatch = lower.contains("apeventtouchidnomatch")
                if isTouchIDNoMatch || lower.contains("incorrect password") {
                    Task { @MainActor [weak self] in
                        self?.handleAuthFailureLogLine(isTouchIDNoMatch: isTouchIDNoMatch, rawLine: line)
                    }
                }
            }
        }
        do {
            try process.run()
            authLogProcess = process
            authLogPipe = pipe
            AppLogger.shared.log("잠금 화면 인증 실패 감시 시작 (log stream)")
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            authLogProcess = nil
            authLogPipe = nil
            AppLogger.shared.log("인증 실패 감시를 시작하지 못했어요: \(error.localizedDescription)")
        }
    }

    private func stopAuthLogStream() {
        authLogStartWork?.cancel()
        authLogStartWork = nil
        authLogPipe?.fileHandleForReading.readabilityHandler = nil
        if let p = authLogProcess, p.isRunning {
            p.terminate()
        }
        authLogProcess = nil
        authLogPipe = nil
    }

    /// 잠금 중에만 0.25초 간격으로 "마지막 키 입력이 언제였는지"만 확인한다 —
    /// 무슨 키를 눌렀는지(키 값)는 전혀 읽지 않는다: `CGEventSource.secondsSinceLastEventType(.keyDown)`.
    private func startTypingPoll() {
        stopTypingPoll()
        if lockBeganAt == nil { lockBeganAt = Date() }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pollTyping() }
        }
        RunLoop.main.add(timer, forMode: .common)
        typingTimer = timer
    }

    private func stopTypingPoll() {
        typingTimer?.invalidate()
        typingTimer = nil
    }

    private func pollTyping() {
        guard isLocked, autoSwitchProvider() else {
            stopTypingPoll()
            typingActiveUntil = nil
            typedWhileLocked = false
            return
        }
        let now = Date()
        let sinceLastKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        let lockedFor = now.timeIntervalSince(lockBeganAt ?? now)
        // 잠금이 시작된 뒤에 누른 키만 인정한다(잠그기 직전에 누른 키가 1초 안에 남아 있어도 무시).
        let keyFresh = sinceLastKey.isFinite
            && sinceLastKey >= 0
            && sinceLastKey <= 1.0
            && sinceLastKey <= lockedFor + 0.35
        if keyFresh {
            // v2.4.4 — 유휴 타임아웃 12초 → 6초: 지문으로 돌아가는 반응이 더 빠르다.
            typingActiveUntil = now.addingTimeInterval(6.0)
            // v2.5.1 — 지문 실패 레드 흔들림이 진행 중일 때는 방금 전 비밀번호 입력의 잔향으로
            // 곧바로 비밀번호 모드에 덮이지 않게 한다.
            if !typedWhileLocked && !(authFailureActive && authFailureWasTouchID) {
                typedWhileLocked = true
            }
        } else if let until = typingActiveUntil, now >= until {
            typingActiveUntil = nil
            typedWhileLocked = false
        }
    }
}
