import Foundation
import IOKit.ps

/// 맥북 전원 상태(배터리 → AC/충전) 변화를 IOKit.ps 공개 API로 감지한다 (권한 없음).
/// 전원을 꽂아 충전이 시작되면 노치 알약에 충전 애니메이션을 띄우는 데 쓴다.
final class PowerSourceMonitor {
    static let shared = PowerSourceMonitor()

    struct Snapshot {
        var percent: Int
        var isCharging: Bool
        var onAC: Bool
        var hasBattery: Bool
    }

    /// 배터리 → AC/충전 전환이 시작될 때 메인 스레드에서 호출.
    var onChargingStart: ((ChargingNotice) -> Void)?
    /// 충전 중 배터리 % 등이 바뀔 때 메인 스레드에서 호출.
    var onChargingUpdate: ((ChargingNotice) -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var lastOnAC = false
    private var lastCharging = false
    private var lastPercent = -1
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        if let snap = Self.readSnapshot(), snap.hasBattery {
            lastOnAC = snap.onAC
            lastCharging = snap.isCharging
            lastPercent = snap.percent
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { ctx in
            guard let ctx = ctx else { return }
            let monitor = Unmanaged<PowerSourceMonitor>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async {
                monitor.handleChange()
            }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = nil
        }
        started = false
    }

    private func handleChange() {
        guard let snap = Self.readSnapshot(), snap.hasBattery else { return }
        let startedCharging = (snap.isCharging && !lastCharging) || (snap.onAC && !lastOnAC)
        let notice = ChargingNotice(percent: snap.percent, isCharging: snap.isCharging, onAC: snap.onAC)
        if startedCharging {
            onChargingStart?(notice)
        } else if snap.percent != lastPercent || snap.isCharging != lastCharging || snap.onAC != lastOnAC {
            onChargingUpdate?(notice)
        }
        lastOnAC = snap.onAC
        lastCharging = snap.isCharging
        lastPercent = snap.percent
    }

    static func readSnapshot() -> Snapshot? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let descCF = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() else { continue }
            let desc = descCF as NSDictionary
            let type = desc[kIOPSTypeKey as String] as? String
            if let type = type, type != (kIOPSInternalBatteryType as String) { continue }
            let current = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
            let percent = maxCap > 0 ? Int((Double(current) / Double(maxCap) * 100.0).rounded()) : current
            let state = desc[kIOPSPowerSourceStateKey as String] as? String ?? ""
            let onAC = state == (kIOPSACPowerValue as String)
            let charging = desc[kIOPSIsChargingKey as String] as? Bool ?? false
            return Snapshot(percent: min(100, max(0, percent)), isCharging: charging, onAC: onAC, hasBattery: true)
        }
        return nil
    }
}
