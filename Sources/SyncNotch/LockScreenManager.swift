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
            /// 흰 체크 플래시 + 해제 모핑
            case flash
            /// v2.3: 해제 직후 — 날개를 모두 비운 맨 하드웨어 노치로 잠깐(약 0.20초) 닫혀 쉬는 단계.
            /// 이 뒤에 presentation = nil이 되면서 살아 있는 라이브 액티비티(음악 아트·스펙트럼)가 스프링으로 다시 열린다.
            case postUnlockClosed
        }

        var stage: Stage
        var biometric: Bool
        var isPreview: Bool
    }

    @Published private(set) var isLocked = false
    @Published private(set) var displayAsleep = false
    @Published private(set) var presentation: LockPresentation?
    @Published private(set) var biometricAvailable = LockScreenManager.detectBiometric()

    /// 현재 설정(잠금 화면 모드·노치 표시)을 읽어 오는 클로저.
    var modeProvider: () -> LockScreenMode = { .notchUI }
    var visibleProvider: () -> Bool = { true }

    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var generation = 0
    private var started = false

    func refreshBiometric() {
        biometricAvailable = Self.detectBiometric()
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
        generation += 1
        let dnc = DistributedNotificationCenter.default()
        for token in distributedTokens { dnc.removeObserver(token) }
        distributedTokens.removeAll()
        let wc = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens { wc.removeObserver(token) }
        workspaceTokens.removeAll()
        started = false
    }

    // MARK: - 실제 잠금/해제

    private func handleScreenLocked() {
        isLocked = true
        generation += 1
        biometricAvailable = Self.detectBiometric()
        if modeProvider() == .notchUI && visibleProvider() {
            presentation = LockPresentation(stage: .locked, biometric: biometricAvailable, isPreview: false)
        } else {
            presentation = nil
        }
        AppLogger.shared.log("화면 잠김 감지 → \(presentation == nil ? "숨김" : "노치 UI")")
    }

    private func handleScreenUnlocked() {
        isLocked = false
        guard let current = presentation else { return }
        if current.isPreview {
            // 미리보기 도중 실제 해제 이벤트 → 미리보기 정리
            generation += 1
            presentation = nil
            return
        }
        guard current.stage == .locked else { return }
        beginUnlockSequence(biometric: current.biometric, isPreview: false)
        AppLogger.shared.log("화면 잠금 해제 감지 → 해제 애니메이션")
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
    }

    // MARK: - 미리보기

    func startPreview(biometric: Bool) {
        biometricAvailable = Self.detectBiometric()
        generation += 1
        let gen = generation
        presentation = LockPresentation(stage: .locked, biometric: biometric, isPreview: true)
        schedule(after: 2.5, generation: gen) { [weak self] in
            guard let self = self, let p = self.presentation, p.isPreview, p.stage == .locked else { return }
            self.beginUnlockSequence(biometric: p.biometric, isPreview: true)
        }
    }

    private func beginUnlockSequence(biometric: Bool, isPreview: Bool) {
        generation += 1
        let gen = generation
        presentation = LockPresentation(stage: .unlocking, biometric: biometric, isPreview: isPreview)
        // 흰색 잠금 해제 완료 연출(≈0.46초) 뒤, 흰 체크 플래시와 함께 알약이 컴팩트 노치로 이어진다.
        schedule(after: 0.46, generation: gen) { [weak self] in
            guard let self = self, var p = self.presentation else { return }
            p.stage = .flash
            self.presentation = p
        }
        // 해제 모핑 스프링(seamless: response 0.32 · damping 0.96)이 마지막 픽셀까지
        // 정착할 시간(0.60초)을 남겨 두고, 체크 플래시를 끝내고 **맨 노치로 완전히 닫는 단계**로 넘어간다.
        schedule(after: 0.46 + 0.60, generation: gen) { [weak self] in
            guard let self = self, var p = self.presentation else { return }
            p.stage = .postUnlockClosed
            self.presentation = p
        }
        // 맨 노치로 닫혀 쉬는 휴식 박자(0.20초) 뒤 presentation을 비워
        // 살아 있는 라이브 액티비티(음악 아트·스펙트럼, 앞으로 추가될 활동)가 스프링으로 다시 열린다.
        schedule(after: 0.46 + 0.60 + 0.20, generation: gen) { [weak self] in
            guard let self = self else { return }
            self.presentation = nil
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
}
