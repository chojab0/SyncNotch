import Foundation
import CoreAudio
import AudioToolbox

/// 기본 오디오 출력이 에어팟·블루투스 헤드폰/스피커 같은 외부 기기로 바뀌는 순간을
/// CoreAudio HAL 프로퍼티 리스너로 감지한다 (별도 권한 없음).
/// 기기 이름으로 SF Symbol을 골라 노치 알약에 연결 애니메이션을 띄우는 데 쓴다.
final class DeviceConnectionMonitor {
    static let shared = DeviceConnectionMonitor()

    /// 새 외부 오디오 기기가 기본 출력으로 잡힐 때 메인 스레드에서 호출된다.
    var onConnect: ((DeviceConnectNotice) -> Void)?

    private var listeners: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    private var lastOutputKey: String = ""
    private var started = false
    private let systemObject = AudioObjectID(kAudioObjectSystemObject)

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        if let current = currentOutputInfo() {
            lastOutputKey = current.key
        }
        addListener(selector: kAudioHardwarePropertyDefaultOutputDevice)
        addListener(selector: kAudioHardwarePropertyDevices)
    }

    func stop() {
        guard started else { return }
        started = false
        for item in listeners {
            var address = item.address
            _ = AudioObjectRemovePropertyListenerBlock(systemObject, &address, DispatchQueue.main, item.block)
        }
        listeners.removeAll()
    }

    private func addListener(selector: AudioObjectPropertySelector) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.handleChange()
            }
        }
        let status = AudioObjectAddPropertyListenerBlock(systemObject, &address, DispatchQueue.main, block)
        if status == noErr {
            listeners.append((address, block))
        }
    }

    private struct OutputInfo {
        var key: String
        var name: String
        var transport: UInt32
    }

    private func currentOutputInfo() -> OutputInfo? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &device) == noErr,
              device != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        let name = deviceName(device) ?? "오디오 기기"
        let transport = deviceTransport(device)
        return OutputInfo(key: "\(device)-\(name)", name: name, transport: transport)
    }

    private func deviceName(_ device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        let text = name as String
        return text.isEmpty ? nil : text
    }

    private func deviceTransport(_ device: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return 0 }
        return transport
    }

    private func handleChange() {
        guard let info = currentOutputInfo() else { return }
        if lastOutputKey.isEmpty {
            lastOutputKey = info.key
            return
        }
        guard info.key != lastOutputKey else { return }
        lastOutputKey = info.key
        guard shouldAnnounce(info) else { return }
        let notice = DeviceConnectNotice(deviceName: info.name,
                                         symbol: Self.symbol(for: info.name, transport: info.transport))
        onConnect?(notice)
    }

    private func shouldAnnounce(_ info: OutputInfo) -> Bool {
        // 내장 스피커·HDMI/DisplayPort 디스플레이·가상/집계 장치는 연결 알림에서 제외.
        if info.transport == kAudioDeviceTransportTypeBuiltIn { return false }
        if info.transport == kAudioDeviceTransportTypeHDMI { return false }
        if info.transport == kAudioDeviceTransportTypeDisplayPort { return false }
        if info.transport == kAudioDeviceTransportTypeVirtual { return false }
        if info.transport == kAudioDeviceTransportTypeAggregate { return false }
        if info.transport == kAudioDeviceTransportTypeBluetooth || info.transport == kAudioDeviceTransportTypeBluetoothLE {
            return true
        }
        let lower = info.name.lowercased()
        if Self.audioKeywords.contains(where: { lower.contains($0) }) { return true }
        // USB·Thunderbolt·AirPlay 같은 외부 오디오 기기만 알림.
        return info.transport == kAudioDeviceTransportTypeUSB
            || info.transport == kAudioDeviceTransportTypeThunderbolt
            || info.transport == kAudioDeviceTransportTypeAirPlay
    }

    private static let audioKeywords = [
        "airpods", "beats", "headphone", "earbud", "speaker", "homepod",
        "헤드폰", "이어폰", "스피커", "에어팟"
    ]

    /// 기기 이름·전송 방식으로 어울리는 SF Symbol을 고른다.
    static func symbol(for name: String, transport: UInt32) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") || lower.contains("에어팟") { return "airpods" }
        if lower.contains("beats") { return "beats.headphones" }
        if lower.contains("headphone") || lower.contains("헤드폰") || lower.contains("earbud") || lower.contains("이어폰") {
            return "headphones"
        }
        if lower.contains("homepod") { return "homepod.fill" }
        if lower.contains("speaker") || lower.contains("스피커") { return "hifispeaker.fill" }
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            return "airpods"
        }
        return "hifispeaker.fill"
    }
}
