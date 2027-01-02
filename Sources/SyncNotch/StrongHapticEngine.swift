import Foundation
import AppKit
import QuartzCore

/// v2.6.0 — **짧고 또렷한 Apple풍 2~4ms 클릭 햅틱** ("이거 햅틱 너무 센데" · "이거 왜 햅틱 소리가 좀 이상한거 같지").
///
/// v2.5.4의 12–18ms 사인파 묶음(155–260Hz · 1.0 세기)은 모터가 ‘드르륵!’ 하고 길게 울리는 소리로 들렸다.
/// 이제 모든 두드림은 2~4ms **단발 임펄스**(톤 하나 · 저주파 혼합 없음)로 바꿔 ‘톡’ 하는 짧은 기계식 클릭만 남긴다.
/// - `hapticStrength` 기본값 1.0 → **0.45**, 슬라이더/저장 범위 **0.15…0.85** (트랙패드를 거칠게 흔들지 못하게).
/// - `NSHapticFeedbackManager.levelChange` 대신 더 또렷한 `.alignment`로 대체한다.
///
/// MultitouchSupport.framework(비공개)의 Force Touch 액추에이터를
/// `dlopen`/`dlsym`으로 동적 로드해(`MTActuatorCreateFromDeviceID` · `MTActuatorOpen` ·
/// `MTActuationCreateFromDictionary` · `MTActuatorActuate` · `MTActuatorClose`) macOS 기본
/// `NSHapticFeedbackManager`보다 또렷한 “톡” 클릭을 만든다.
/// 비공개 프레임워크를 링크하지 않으므로 빌드·서명 오류가 없다.
///
/// 안전 한계 — 어떤 경우에도 넘지 않는다:
///   · 모터 출력(level)은 0.0…0.85로 항상 클램프.
///   · 한 번의 구동은 **2–4ms** 단발 임펄스 — 짧은 클릭이라 모터가 과열되지 않는다.
///   · 연속 호출은 30ms 간격으로 제한하고, 호버 진입은 호출부(NotchController)의 0.18초 디바운스를 그대로 지킨다.
///   · 주파수는 저역 클릭 대역(120–320Hz) 안으로 클램프한다.
///   · 트랙패드가 없거나 액추에이터를 열지 못하거나 반환값이 0이 아니면 즉시
///     순정 `NSHapticFeedbackManager.alignment`로 자동 대체한다(크래시 없음).
///   · 앱 종료 시 `shutdown()`이 `MTActuatorClose`로 핸들을 바로 닫는다.
final class StrongHapticEngine {
    static let shared = StrongHapticEngine()

    enum ThumpKind {
        case hover       // 노치 호버 진입 — 0.85 × strength · 3ms 단발 클릭
        case scrubTick   // 진행 막대·타이머 눈금러 틱 — 0.70 × strength · 2ms 단발 클릭
        case forceClick  // 노치 세게 클릭(Force Click) — 1.0 × strength · 4ms 단발 클릭
    }

    // MARK: 안전 상수 (v2.6.0 — 상한 0.85 · 임펄스 2–4ms)
    static let maxLevel: Float = 0.85
    static let minStrength: Double = 0.15
    static let maxStrength: Double = 0.85
    static let defaultStrength: Double = 0.45
    static let minPulseMs: Double = 2.0
    static let maxPulseMs: Double = 4.0
    static let minHz: Double = 120.0
    static let maxHz: Double = 320.0
    /// 연속 구동 최소 간격(초) — 실수로 연타해도 모터를 쉬게 한다.
    static let minThumpInterval: TimeInterval = 0.028
    /// 액추에이터 열기 실패 후 다시 시도하기까지의 대기(초) — 트랙패드 핫플러그 대비.
    static let openRetryCooldown: TimeInterval = 5.0

    struct Pulse {
        let gain: Float          // strength에 곱하는 배율 (0…1)
        let durationMs: Double   // 구동 시간 (ms) — v2.6.0은 2…4ms 단발 임펄스만
        let hz: Double           // 주 진동수 (120–320Hz)
    }

    static func pulse(for kind: ThumpKind) -> Pulse {
        switch kind {
        case .hover:      return Pulse(gain: 0.85, durationMs: 3.0, hz: 220.0)
        case .scrubTick:  return Pulse(gain: 0.70, durationMs: 2.0, hz: 280.0)
        case .forceClick: return Pulse(gain: 1.00, durationMs: 4.0, hz: 160.0)
        }
    }

    /// strength(0.15…0.85)와 배율을 곱한 최종 모터 출력. 항상 0…maxLevel 안으로 클램프한다.
    static func clampedLevel(gain: Float, strength: Double) -> Float {
        let safeStrength = min(maxStrength, max(0.0, strength))
        let raw = Double(max(0.0, gain)) * safeStrength
        return Float(min(Double(maxLevel), max(0.0, raw)))
    }

    // MARK: MultitouchSupport 심볼 (없으면 nil)
    private typealias CreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias GetIDFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias IsBuiltInFn = @convention(c) (UnsafeMutableRawPointer) -> Bool
    private typealias ActuatorCreateFn = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias ActuatorOpenFn = @convention(c) (CFTypeRef) -> Int32
    private typealias ActuatorCloseFn = @convention(c) (CFTypeRef) -> Int32
    private typealias ActuationCreateFn = @convention(c) (CFDictionary, Int32) -> UnsafeMutableRawPointer?
    private typealias ActuationActuateFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, UInt32, Float, Float) -> Int32

    private let mtHandle: UnsafeMutableRawPointer?
    private let createList: CreateListFn?
    private let getDeviceID: GetIDFn?
    private let isBuiltIn: IsBuiltInFn?
    private let actuatorCreate: ActuatorCreateFn?
    private let actuatorOpen: ActuatorOpenFn?
    private let actuatorClose: ActuatorCloseFn?
    private let actuationCreate: ActuationCreateFn?
    private let actuationActuate: ActuationActuateFn?

    private var motor: CFTypeRef?
    private var motorPointer: UnsafeMutableRawPointer?
    private var openAttempted = false
    private var lastOpenAttemptAt: TimeInterval = -.infinity
    private var actuatorAvailable = false
    private var lastFailure = ""

    // MARK: 설정·상태
    private var enabled = true
    private var strength: Double = 1.0
    private var lastThumpAt: TimeInterval = -.infinity
    private var totalActuations = 0
    private var loggedFirstSuccess = false

    // MARK: - 초기화

    private init() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        let handle = dlopen(path, RTLD_NOW)
        mtHandle = handle
        createList = StrongHapticEngine.symbol(handle, "MTDeviceCreateList", CreateListFn.self)
        getDeviceID = StrongHapticEngine.symbol(handle, "MTDeviceGetDeviceID", GetIDFn.self)
        isBuiltIn = StrongHapticEngine.symbol(handle, "MTDeviceIsBuiltIn", IsBuiltInFn.self)
        actuatorCreate = StrongHapticEngine.symbol(handle, "MTActuatorCreateFromDeviceID", ActuatorCreateFn.self)
        actuatorOpen = StrongHapticEngine.symbol(handle, "MTActuatorOpen", ActuatorOpenFn.self)
        actuatorClose = StrongHapticEngine.symbol(handle, "MTActuatorClose", ActuatorCloseFn.self)
        actuationCreate = StrongHapticEngine.symbol(handle, "MTActuationCreateFromDictionary", ActuationCreateFn.self)
        actuationActuate = StrongHapticEngine.symbol(handle, "MTActuationActuate", ActuationActuateFn.self)
        AppLogger.shared.log("StrongHapticEngine: MultitouchSupport \(handle != nil ? "로드됨" : "로드 실패") — 심볼 [\(StrongHapticEngine.symbolNames(mtHandle: handle))]")
    }

    deinit {
        closeActuator(resetAttempts: true)
    }

    private static func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, _ type: T.Type) -> T? {
        guard let handle = handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    private static func symbolNames(mtHandle handle: UnsafeMutableRawPointer?) -> String {
        guard let handle = handle else { return "" }
        let names = [
            "MTDeviceCreateList", "MTDeviceGetDeviceID", "MTDeviceIsBuiltIn",
            "MTActuatorCreateFromDeviceID", "MTActuatorOpen", "MTActuatorClose",
            "MTActuationCreateFromDictionary", "MTActuationActuate"
        ]
        return names.filter { dlsym(handle, $0) != nil }.joined(separator: ",")
    }

    // MARK: - 설정

    /// 설정 → 일반의 `strongHapticsEnabled` · `hapticStrength`를 그대로 반영한다.
    /// 세기는 0.15…0.85 밖으로 나가지 않는다(안전 상한 0.85).
    func configure(enabled: Bool, strength: Double) {
        self.enabled = enabled
        self.strength = min(StrongHapticEngine.maxStrength, max(StrongHapticEngine.minStrength, strength))
    }

    var isActuatorAvailable: Bool { actuatorAvailable }
    var isEnabled: Bool { enabled }
    var currentStrength: Double { strength }

    // MARK: - 두드리기

    /// 짧은 트랙패드 클릭을 한 번 울린다.
    /// - 강한 햅틱이 꺼져 있거나, 트랙패드 액추에이터를 열지 못하거나, 구동 반환값이 0이 아니면
    ///   순정 `NSHapticFeedbackManager.levelChange`로 자동 대체한다.
    func thump(kind: ThumpKind) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.thump(kind: kind) }
            return
        }
        let now = CACurrentMediaTime()
        guard now - lastThumpAt >= StrongHapticEngine.minThumpInterval else { return }
        lastThumpAt = now

        guard enabled else {
            fallbackSystemFeedback()
            return
        }
        let p = StrongHapticEngine.pulse(for: kind)
        let level = StrongHapticEngine.clampedLevel(gain: p.gain, strength: strength)
        guard level > 0.01 else {
            fallbackSystemFeedback()
            return
        }
        if openActuatorIfNeeded(), playActuation(hz: p.hz, ms: p.durationMs, level: level) {
            totalActuations += 1
            if !loggedFirstSuccess {
                loggedFirstSuccess = true
                AppLogger.shared.log("StrongHapticEngine: 첫 강한 햅틱 성공 — level=\(String(format: "%.2f", level)) dur=\(String(format: "%.0f", p.durationMs))ms")
            }
            return
        }
        fallbackSystemFeedback()
    }

    /// 순정 공개 API 촉각 — 비공개 액추에이터를 못 쓸 때의 안전한 대체 (v2.6.0: 더 또렷한 `.alignment`).
    private func fallbackSystemFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: - Force Touch 액추에이터 열기 / 닫기

    private func openActuatorIfNeeded() -> Bool {
        if actuatorAvailable && motor != nil { return true }
        let now = CACurrentMediaTime()
        if openAttempted && now - lastOpenAttemptAt < StrongHapticEngine.openRetryCooldown { return false }
        openAttempted = true
        lastOpenAttemptAt = now

        guard let createList = createList,
              let getDeviceID = getDeviceID,
              let actuatorCreate = actuatorCreate,
              let actuatorOpen = actuatorOpen,
              actuationCreate != nil, actuationActuate != nil else {
            lastFailure = "MultitouchSupport 심볼을 찾지 못함"
            actuatorAvailable = false
            AppLogger.shared.log("StrongHapticEngine: \(lastFailure) — 순정 촉각으로 대체")
            return false
        }
        guard let list = createList()?.takeRetainedValue(), CFArrayGetCount(list) > 0 else {
            lastFailure = "트랙패드를 찾지 못함"
            actuatorAvailable = false
            AppLogger.shared.log("StrongHapticEngine: \(lastFailure) — 순정 촉각으로 대체")
            return false
        }

        var devices: [(id: UInt64, builtIn: Bool)] = []
        let count = CFArrayGetCount(list)
        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            var devId: UInt64 = 0
            if getDeviceID(dev, &devId) == 0 {
                let builtInDevice = isBuiltIn?(dev) ?? false
                devices.append((id: devId, builtIn: builtInDevice))
            }
        }
        // 내장 트랙패드를 먼저 시도한다 (Magic Trackpad가 함께 있어도 노트북 트랙패드부터).
        devices.sort { $0.builtIn && !$1.builtIn }

        for device in devices {
            if let ref = actuatorCreate(device.id)?.takeRetainedValue(), actuatorOpen(ref) == 0 {
                motor = ref
                motorPointer = Unmanaged.passUnretained(ref as AnyObject).toOpaque()
                actuatorAvailable = true
                lastFailure = ""
                AppLogger.shared.log("StrongHapticEngine: Force Touch 액추에이터 열기 성공 deviceID=\(device.id) builtIn=\(device.builtIn)")
                return true
            }
        }
        lastFailure = "이 트랙패드에서 액추에이터를 열지 못함(Force Touch 트랙패드가 아닐 수 있음)"
        actuatorAvailable = false
        AppLogger.shared.log("StrongHapticEngine: \(lastFailure) — 순정 촉각으로 대체")
        return false
    }

    /// 핸들을 닫는다. `resetAttempts`가 참이면 다음 thump에서 새로 열어 본다.
    private func closeActuator(resetAttempts: Bool) {
        if let m = motor, let close = actuatorClose {
            _ = close(m)
            AppLogger.shared.log("StrongHapticEngine: 액추에이터 핸들 닫음 (누적 \(totalActuations)회)")
        }
        motor = nil
        motorPointer = nil
        actuatorAvailable = false
        if resetAttempts {
            openAttempted = false
            lastOpenAttemptAt = -.infinity
        }
    }

    /// 앱 종료 시 호출 — `MTActuatorClose`로 핸들을 바로 닫는다.
    func shutdown() {
        guard motor != nil || openAttempted else { return }
        closeActuator(resetAttempts: true)
    }

    // MARK: - 구동

    /// 액추에이터에 **2~4ms 단발 임펄스**를 `level`로 재생한다. (모든 값은 여기서 한 번 더 안전 클램프)
    ///
    /// v2.6.0 — 예전의 두 톤(주파수 + 0.5× 배음) 사인 묶음을 버리고 저역 단일 톤 하나만 2–4ms 동안 울린다.
    /// 배음·긴 구동 시간이 ‘드르륵’ 소리의 원인이었다. 짧은 단일 임펄스는 트랙패드를 ‘톡’ 두드린 듯한
    /// 기계식 클릭으로만 느껴진다. (내장 Apple actuation ID 1/2/3 직접 호출은 인자 규약(포인터/정수)을
    /// 실기기로 검증할 수 없어 채택하지 않았다 — 잘못 부르면 매 호버에 크래시할 수 있다.)
    private func playActuation(hz: Double, ms: Double, level: Float) -> Bool {
        guard let actuationCreate = actuationCreate,
              let actuationActuate = actuationActuate,
              let motorPointer = motorPointer else { return false }

        let safeLevel = min(StrongHapticEngine.maxLevel, max(0.0, level))
        let safeMs = min(StrongHapticEngine.maxPulseMs, max(StrongHapticEngine.minPulseMs, ms))
        let primaryHz = min(StrongHapticEngine.maxHz, max(StrongHapticEngine.minHz, hz))
        // 단발 임펄스 — 톤 하나(진폭 1.0), 배음·두 번째 톤 없음.
        let toneDicts: [[String: Any]] = [[
            "Type": "Sine",
            "Amplitude": 1.0,
            "DurationMS": safeMs,
            "DelayMS": 0.0,
            "FrequencykHz": primaryHz / 1000.0
        ]]
        let shape: [String: Any] = [
            "BaseWaveform": ["Type": "Gaussian", "Amplitude": 0.0, "DurationMS": safeMs],
            "Tones": toneDicts
        ]
        guard let act = actuationCreate(shape as CFDictionary, 0) else {
            AppLogger.shared.log("StrongHapticEngine: MTActuationCreateFromDictionary 실패 — 순정 촉각으로 대체")
            return false
        }
        let rc = actuationActuate(act, motorPointer, 0, safeLevel, 0)
        Unmanaged<AnyObject>.fromOpaque(act).release()
        if rc != 0 {
            AppLogger.shared.log("StrongHapticEngine: MTActuationActuate 실패 rc=\(rc) — 순정 촉각으로 대체")
            // 반환값이 0이 아니면 이 핸들로는 더 구동하지 않고 닫아 둔다(5초 뒤 재시도).
            closeActuator(resetAttempts: false)
            return false
        }
        return true
    }
}
