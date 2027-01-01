import Foundation
import ApplicationServices

/// 키보드 청소 모드의 "완전 잠금"용 CGEvent 탭.
/// 손쉬운 사용 권한이 있을 때만 시작되며, 모든 키 입력을 삼킨다.
/// 안전장치: Cmd+Option+Esc는 항상 통과, Esc를 1.5초간 길게 누르면 해제 콜백.
final class EventTapBlocker {
    var onEscapeHoldUnlock: (() -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var escDownAt: TimeInterval?

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPrompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options: [String: Any] = [key: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func start() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
            | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { (_, type, event, refcon) -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
                let blocker = Unmanaged<EventTapBlocker>.fromOpaque(refcon).takeUnretainedValue()
                return blocker.process(type: type, event: event)
            },
            userInfo: userInfo
        ) else { return false }

        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        runLoopSource = source

        let thread = Thread { [weak self] in
            guard let self = self, let source = self.runLoopSource else { return }
            let rl = CFRunLoopGetCurrent()
            self.runLoop = rl
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
        thread.name = "SyncNotch.EventTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    private func process(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        switch type {
        case .flagsChanged:
            // 수정자 키 상태 이벤트는 통과 (Cmd+Opt+Esc 같은 시스템 단축키가 항상 동작하도록)
            return Unmanaged.passUnretained(event)
        case .keyDown, .keyUp:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let isEscape = keyCode == 53
            if isEscape && flags.contains(.maskCommand) && flags.contains(.maskAlternate) {
                return Unmanaged.passUnretained(event)   // Cmd+Opt+Esc 항상 허용
            }
            if isEscape {
                if type == .keyDown {
                    let now = CFAbsoluteTimeGetCurrent()
                    if let down = escDownAt {
                        if now - down >= 1.5 {
                            escDownAt = nil
                            DispatchQueue.main.async { [weak self] in
                                self?.onEscapeHoldUnlock?()
                            }
                        }
                    } else {
                        escDownAt = now
                    }
                } else {
                    escDownAt = nil
                }
            }
            return nil   // 키 입력 삼킴
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    func stop() {
        escDownAt = nil
        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let rl = runLoop {
            CFRunLoopStop(rl)
        }
        tap = nil
        runLoopSource = nil
        runLoop = nil
    }
}
