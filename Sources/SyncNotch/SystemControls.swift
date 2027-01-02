import Foundation
import AppKit
import CoreAudio
import AudioToolbox
import CoreGraphics
import QuartzCore

/// 기본 출력 장치 볼륨·음소거 (CoreAudio HAL, 별도 권한 불필요).
final class CoreAudioOutput {
    static let shared = CoreAudioOutput()
    private init() {}

    private func defaultOutputDevice() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : AudioDeviceID(kAudioObjectUnknown)
    }

    /// v2.6.1 — 현재 기본 출력 기기 ID. 에어팟 연결·기기 전환 직후의 볼륨 차이를 HUD로 오인하지 않도록 감지한다.
    func currentOutputDeviceID() -> AudioDeviceID { defaultOutputDevice() }

    private func virtualMainVolumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
    }

    func getVolume() -> Float? {
        let device = defaultOutputDevice()
        guard device != kAudioObjectUnknown else { return nil }

        var address = virtualMainVolumeAddress()
        if AudioObjectHasProperty(device, &address) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }

        var master = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(device, &master) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &master, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }

        var values: [Float32] = []
        for ch in [UInt32(1), UInt32(2)] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch)
            if AudioObjectHasProperty(device, &addr) {
                var volume: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &volume) == noErr {
                    values.append(volume)
                }
            }
        }
        if !values.isEmpty {
            return values.reduce(0, +) / Float(values.count)
        }
        return nil
    }

    func setVolume(_ value: Float) {
        let device = defaultOutputDevice()
        guard device != kAudioObjectUnknown else { return }
        let clamped = max(0, min(1, value))

        var address = virtualMainVolumeAddress()
        if AudioObjectHasProperty(device, &address) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue {
                var v = clamped
                if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr {
                    return
                }
            }
        }

        var master = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var v = clamped
        if AudioObjectHasProperty(device, &master) {
            if AudioObjectSetPropertyData(device, &master, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr {
                return
            }
        }

        for ch in [UInt32(1), UInt32(2)] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch)
            if AudioObjectHasProperty(device, &addr) {
                var cv = clamped
                _ = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &cv)
            }
        }
    }

    func isMuted() -> Bool {
        let device = defaultOutputDevice()
        guard device != kAudioObjectUnknown else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(device, &address) {
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        for ch in [UInt32(1), UInt32(2)] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch)
            if AudioObjectHasProperty(device, &addr) {
                var muted: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &muted) == noErr {
                    return muted != 0
                }
            }
        }
        return false
    }

    func setMuted(_ muted: Bool) {
        let device = defaultOutputDevice()
        guard device != kAudioObjectUnknown else { return }
        let value: UInt32 = muted ? 1 : 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var v = value
        if AudioObjectHasProperty(device, &address) {
            if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr {
                return
            }
        }
        for ch in [UInt32(1), UInt32(2)] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch)
            if AudioObjectHasProperty(device, &addr) {
                var cv = value
                _ = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &cv)
            }
        }
    }
}

/// 내장 디스플레이 밝기 (DisplayServices 비공개 프레임워크를 dlopen으로 동적 로드 — 링크 오류 없음).
final class DisplayBrightness {
    static let shared = DisplayBrightness()

    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private var getFn: GetBrightnessFn?
    private var setFn: SetBrightnessFn?

    private init() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_NOW) else { return }
        if let g = dlsym(handle, "DisplayServicesGetBrightness"),
           let s = dlsym(handle, "DisplayServicesSetBrightness") {
            getFn = unsafeBitCast(g, to: GetBrightnessFn.self)
            setFn = unsafeBitCast(s, to: SetBrightnessFn.self)
        }
    }

    private func targetDisplayID() -> CGDirectDisplayID {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return CGMainDisplayID() }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return CGMainDisplayID() }
        if let builtin = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) { return builtin }
        return CGMainDisplayID()
    }

    func getBrightness() -> Float? {
        guard let getFn = getFn else { return nil }
        var value: Float = 0
        guard getFn(targetDisplayID(), &value) == 0 else { return nil }
        return max(0, min(1, value))
    }

    @discardableResult
    func setBrightness(_ value: Float) -> Bool {
        guard let setFn = setFn else { return false }
        return setFn(targetDisplayID(), max(0, min(1, value))) == 0
    }
}

/// 음량·밝기 레벨에 맞는 SF Symbol 이름 (노치 HUD · 설정 슬라이더 공용).
enum SystemSymbol {
    /// 0(음소거) → speaker.slash.fill, 낮음 → wave.1, 중간 → wave.2, 높음 → wave.3
    static func volume(volume: Double, isMuted: Bool) -> String {
        let level = max(0, min(100, volume)) / 100.0
        if isMuted || level <= 0.005 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    /// 50% 미만 → sun.min.fill, 이상 → sun.max.fill
    static func brightness(_ value: Double) -> String {
        let level = max(0, min(100, value)) / 100.0
        return level < 0.5 ? "sun.min.fill" : "sun.max.fill"
    }
}

/// 시스템 음량·밝기 상태 + 노치 HUD 토스트 발행.
///
/// v2.6.4 — CPU·깨움 초경량화:
/// - **20Hz 폴링 타이머 제거**: 볼륨·음소거·기본 출력 기기는 CoreAudio HAL **프로퍼티 리스너**
///   (`AudioObjectAddPropertyListenerBlock`)로 바뀔 때만 즉시 반응한다(유휴 깨움 0회).
///   기본 출력 기기가 바뀌면(에어팟 연결·스피커 전환 등) 새 기기에 리스너를 다시 붙이고
///   볼륨·음소거 기준값을 **조용히** 맞춰 가짜 HUD가 뜨지 않는다.
/// - **밝기**: DisplayServices에 리스너가 없으므로 0.5초 저전력 확인(2Hz)만 돌리고,
///   밝기/미디어 키(NX_SYSDEFINED)가 방금 눌렸을 때만 1.5초 동안 0.12초 버스트(≈8Hz)로 HUD를 따라간다.
@MainActor
final class SystemControls: ObservableObject {
    @Published private(set) var volume: Double = 50
    @Published private(set) var isMuted: Bool = false
    @Published private(set) var brightness: Double = 50
    @Published private(set) var brightnessAvailable: Bool = false
    @Published var hudToast: HUDToast?

    private let audio = CoreAudioOutput.shared
    private let display = DisplayBrightness.shared

    // v2.6.4 — 폴링 대신 리스너 + 저전력 밝기 타이머
    private var slowTimer: Timer?          // 0.5초 — 밝기 저전력 확인
    private var burstTimer: Timer?         // 0.12초 — 밝기/미디어 키 직후 1.5초만
    private var burstDeadline: CFTimeInterval = 0
    private let listenerQueue = DispatchQueue(label: "com.chojab.syncnotch.systemcontrols")
    private var defaultDeviceBlock: AudioObjectPropertyListenerBlock?
    private var deviceBlocks: [DeviceBlock] = []
    private var listeningDevice: AudioDeviceID = kAudioObjectUnknown

    private struct DeviceBlock {
        var address: AudioObjectPropertyAddress
        var block: AudioObjectPropertyListenerBlock
    }

    private var lastVolume: Double = -1
    private var lastMute = false
    private var lastBrightness: Double = -1
    private var userInteracting = false
    private var didInitialSample = false
    /// v2.6.1 — 마지막으로 본 기본 출력 기기 ID(기기 전환 감지 → 볼륨 기준값 조용히 재설정).
    private var lastOutputDeviceID: AudioDeviceID = kAudioObjectUnknown

    /// HUD를 띄워도 되는지(노치 표시·HUD 토글) 외부에서 결정.
    var hudAllowedProvider: () -> Bool = { true }

    func start() {
        refreshValues()
        didInitialSample = true
        installDefaultDeviceListener()
        installDeviceListeners(for: audio.currentOutputDeviceID())
        startSlowTimer()
    }

    func stop() {
        slowTimer?.invalidate()
        slowTimer = nil
        burstTimer?.invalidate()
        burstTimer = nil
        removeDeviceListeners()
        removeDefaultDeviceListener()
    }

    func refreshValues() {
        let v = Double(audio.getVolume() ?? 0) * 100.0
        let m = audio.isMuted()
        volume = v
        isMuted = m
        lastVolume = v
        lastMute = m
        let device = audio.currentOutputDeviceID()
        if device != lastOutputDeviceID {
            lastOutputDeviceID = device
            installDeviceListeners(for: device)
        }
        if let b = display.getBrightness() {
            brightnessAvailable = true
            brightness = Double(b) * 100.0
            lastBrightness = brightness
        } else {
            brightnessAvailable = false
        }
    }

    // MARK: - v2.6.4 CoreAudio 프로퍼티 리스너 (볼륨·음소거·기본 출력 기기)

    private func installDefaultDeviceListener() {
        guard defaultDeviceBlock == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.handleDefaultOutputDeviceChanged() }
        }
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, listenerQueue, block)
        if status == noErr { defaultDeviceBlock = block }
    }

    private func removeDefaultDeviceListener() {
        guard let block = defaultDeviceBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, listenerQueue, block)
        defaultDeviceBlock = nil
    }

    /// 지금 기본 출력 기기에 볼륨·음소거 리스너를 붙인다(기기가 실제로 가진 프로퍼티만).
    private func installDeviceListeners(for device: AudioDeviceID) {
        guard device != kAudioObjectUnknown, device != listeningDevice else { return }
        removeDeviceListeners()
        listeningDevice = device
        let selectors: [(AudioObjectPropertySelector, UInt32)] = [
            (kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyMute, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, 1),
            (kAudioDevicePropertyVolumeScalar, 2),
            (kAudioDevicePropertyMute, 1),
            (kAudioDevicePropertyMute, 2)
        ]
        for (selector, element) in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element)
            guard AudioObjectHasProperty(device, &address) else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.handleDeviceVolumeChanged() }
            }
            let status = AudioObjectAddPropertyListenerBlock(device, &address, listenerQueue, block)
            if status == noErr { deviceBlocks.append(DeviceBlock(address: address, block: block)) }
        }
    }

    private func removeDeviceListeners() {
        guard listeningDevice != kAudioObjectUnknown else {
            deviceBlocks.removeAll()
            return
        }
        for item in deviceBlocks {
            var address = item.address
            AudioObjectRemovePropertyListenerBlock(listeningDevice, &address, listenerQueue, item.block)
        }
        deviceBlocks.removeAll()
        listeningDevice = kAudioObjectUnknown
    }

    /// 기본 출력 기기 전환(에어팟 연결·스피커 전환 등): 새 기기에 리스너를 다시 붙이고
    /// 볼륨·음소거 차이는 사용자가 방금 바꾼 게 아니므로 HUD 없이 기준값만 조용히 맞춘다.
    private func handleDefaultOutputDeviceChanged() {
        let device = audio.currentOutputDeviceID()
        installDeviceListeners(for: device)
        let v = Double(audio.getVolume() ?? 0) * 100.0
        let m = audio.isMuted()
        if abs(v - volume) > 0.05 { volume = v }
        if m != isMuted { isMuted = m }
        lastVolume = v
        lastMute = m
        lastOutputDeviceID = device
    }

    /// 볼륨·음소거 프로퍼티가 실제로 바뀐 순간 — 즉시 읽어 반영하고, 사용자가 방금 바꾼 게 맞으면 HUD를 띄운다.
    private func handleDeviceVolumeChanged() {
        let v = Double(audio.getVolume() ?? 0) * 100.0
        let m = audio.isMuted()
        if abs(v - volume) > 0.05 { volume = v }
        if m != isMuted { isMuted = m }
        guard didInitialSample, !userInteracting else {
            lastVolume = v
            lastMute = m
            return
        }
        let device = audio.currentOutputDeviceID()
        if device != lastOutputDeviceID {
            lastOutputDeviceID = device
            installDeviceListeners(for: device)
            lastVolume = v
            lastMute = m
            return
        }
        guard hudAllowedProvider() else {
            lastVolume = v
            lastMute = m
            return
        }
        if abs(v - lastVolume) >= 1.0 {
            hudToast = HUDToast(kind: m ? .muted : .volume, value: v)
        } else if m != lastMute {
            hudToast = HUDToast(kind: m ? .muted : .volume, value: v)
        }
        lastVolume = v
        lastMute = m
    }

    // MARK: - v2.6.4 밝기 (0.5초 저전력 + 키 입력 1.5초 버스트)

    private func startSlowTimer() {
        slowTimer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.slowTick() }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        slowTimer = t
    }

    private func slowTick() {
        sampleBrightness(fromBurst: false)
        // 밝기·미디어 키(NX_SYSDEFINED)가 방금 눌렸으면 1.5초 동안만 0.12초 버스트로 HUD를 즉시 따라간다.
        if Self.recentSystemKey(within: 1.5) { startBurst() }
    }

    private func startBurst() {
        let deadline = CACurrentMediaTime() + 1.5
        if deadline > burstDeadline { burstDeadline = deadline }
        guard burstTimer == nil else { return }
        let t = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.burstTick() }
        }
        t.tolerance = 0.02
        RunLoop.main.add(t, forMode: .common)
        burstTimer = t
    }

    private func burstTick() {
        sampleBrightness(fromBurst: true)
        if CACurrentMediaTime() >= burstDeadline {
            burstTimer?.invalidate()
            burstTimer = nil
        }
    }

    private func sampleBrightness(fromBurst: Bool) {
        let bOpt = display.getBrightness()
        if let bOpt = bOpt {
            let b = Double(bOpt) * 100.0
            if !brightnessAvailable { brightnessAvailable = true }
            if abs(b - brightness) > 0.05 { brightness = b }
            guard didInitialSample, !userInteracting, hudAllowedProvider() else {
                lastBrightness = b
                return
            }
            let delta = b - lastBrightness
            // 주변광 자동 밝기의 미세한 드리프트는 HUD를 띄우지 않는다:
            // 0.5초 확인에서는 2.5% 이상의 진짜 계단(밝기 키·슬라이더)만, 키 버스트 중에는 1% 이상 변화도 보여 준다.
            let isRealStep = abs(delta) >= 2.5 || (fromBurst && abs(delta) >= 1.0)
            if abs(delta) >= 1.0 && isRealStep {
                hudToast = HUDToast(kind: .brightness, value: b)
            }
            lastBrightness = b
        } else if brightnessAvailable {
            brightnessAvailable = false
        }
    }

    /// 최근 `seconds` 초 안에 시스템 정의 미디어/밝기 키(NX_SYSDEFINED = 14)가 눌렸는지.
    /// 무엇을 눌렀는지는 전혀 읽지 않고 "언제 눌렸는지"만 확인한다(추가 권한 불필요).
    private static func recentSystemKey(within seconds: CFTimeInterval) -> Bool {
        guard let sysType = CGEventType(rawValue: 14) else { return false }
        let since = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: sysType)
        return since >= 0 && since <= seconds
    }

    func setVolume(_ value: Double) {
        let clamped = min(100, max(0, value))
        volume = clamped
        lastVolume = clamped
        if isMuted && clamped > 0 {
            audio.setMuted(false)
            isMuted = false
            lastMute = false
        }
        audio.setVolume(Float(clamped / 100.0))
    }

    func toggleMute() {
        let target = !isMuted
        audio.setMuted(target)
        isMuted = target
        lastMute = target
        if hudAllowedProvider() && !userInteracting {
            hudToast = HUDToast(kind: target ? .muted : .volume, value: volume)
        }
    }

    func setBrightness(_ value: Double) {
        let clamped = min(100, max(0, value))
        brightness = clamped
        lastBrightness = clamped
        display.setBrightness(Float(clamped / 100.0))
    }

    func setUserInteracting(_ active: Bool) {
        userInteracting = active
        if !active { refreshValues() }
    }

    func previewHUD(_ kind: HUDKind, value: Double) {
        hudToast = HUDToast(kind: kind, value: value)
    }
}
