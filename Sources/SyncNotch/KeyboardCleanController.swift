import Foundation
import AppKit
import SwiftUI
import ApplicationServices
import CoreGraphics

/// 키보드 청소 잠금 모드: 전체 화면 어두운 오버레이로 키 입력을 막는다.
/// - 권한 없이도 동작: 오버레이 창이 키 윈도우가 되어 일반 키 입력을 삼킴
/// - 손쉬운 사용 권한이 있으면 CGEvent 탭으로 Cmd+Tab 같은 단축키까지 차단 ("완전 잠금")
/// - 해제: 버튼 1.6초 길게 누르기 · Esc 1.5초 길게 누르기 · Cmd+Option+Esc(항상 허용)
@MainActor
final class KeyboardCleanController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var accessibilityTrusted = AXIsProcessTrusted()
    @Published private(set) var fullLockActive = false
    @Published private(set) var escapeHoldProgress: Double = 0

    private var window: KeyboardCleanWindow?
    private var tapBlocker: EventTapBlocker?
    private var resignObserver: NSObjectProtocol?
    private var escTimer: Timer?
    private var escHoldStart: Date?

    func refreshTrust() {
        accessibilityTrusted = AXIsProcessTrusted()
    }

    func requestAccessibility() {
        EventTapBlocker.requestAccessibilityPrompt()
        refreshTrust()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func activate() {
        guard !isActive else { return }
        isActive = true
        accessibilityTrusted = AXIsProcessTrusted()

        let screens = NSScreen.screens
        let union = screens.dropFirst().reduce(screens.first?.frame ?? .zero) { $0.union($1.frame) }
        let w = KeyboardCleanWindow(contentRect: union, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.acceptsMouseMovedEvents = false
        w.isMovable = false

        let hosting = NSHostingView(rootView: KeyboardCleanView(controller: self))
        w.contentView = hosting
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            if let capture = KeyCaptureNSView.current {
                capture.window?.makeFirstResponder(capture)
            }
        }

        if accessibilityTrusted {
            let blocker = EventTapBlocker()
            blocker.onEscapeHoldUnlock = { [weak self] in
                Task { @MainActor in
                    self?.deactivate()
                }
            }
            if blocker.start() {
                tapBlocker = blocker
                fullLockActive = true
            } else {
                fullLockActive = false
            }
        } else {
            fullLockActive = false
        }

        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isActive else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.window?.makeKeyAndOrderFront(nil)
                if let capture = KeyCaptureNSView.current {
                    capture.window?.makeFirstResponder(capture)
                }
            }
        }

        AppLogger.shared.log("키보드 청소 모드 시작 (완전 잠금: \(fullLockActive))")
    }

    func deactivate() {
        guard isActive else { return }
        isActive = false
        fullLockActive = false
        tapBlocker?.stop()
        tapBlocker = nil
        if let o = resignObserver {
            NotificationCenter.default.removeObserver(o)
            resignObserver = nil
        }
        escTimer?.invalidate()
        escTimer = nil
        escHoldStart = nil
        escapeHoldProgress = 0
        window?.orderOut(nil)
        window?.close()
        window = nil
        AppLogger.shared.log("키보드 청소 모드 해제")
    }

    // MARK: - Esc 길게 누르기 (이벤트 탭이 없을 때 키 윈도우로 들어오는 keyDown 반복으로 판정)

    func handleEscapeKey(down: Bool) {
        if down {
            if escHoldStart == nil {
                escHoldStart = Date()
                escapeHoldProgress = 0
                let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.escTick()
                    }
                }
                RunLoop.main.add(t, forMode: .common)
                escTimer = t
            } else {
                escTick()
            }
        } else {
            escHoldStart = nil
            escapeHoldProgress = 0
            escTimer?.invalidate()
            escTimer = nil
        }
    }

    private func escTick() {
        guard let start = escHoldStart else { return }
        escapeHoldProgress = min(1.0, Date().timeIntervalSince(start) / 1.5)
        if escapeHoldProgress >= 1.0 {
            escHoldStart = nil
            escapeHoldProgress = 0
            escTimer?.invalidate()
            escTimer = nil
            deactivate()
        }
    }
}

final class KeyboardCleanWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 오버레이 창에서 모든 키 입력을 삼키는 NSView.
final class KeyCaptureNSView: NSView {
    static weak var current: KeyCaptureNSView?
    weak var controller: KeyboardCleanController?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            KeyCaptureNSView.current = self
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.window?.makeFirstResponder(self)
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if event.modifierFlags.contains(.command) && event.modifierFlags.contains(.option) {
                return   // Cmd+Opt+Esc는 시스템 Force Quit에 맡김
            }
            controller?.handleEscapeKey(down: true)
        }
        // 그 외 모든 키는 삼킨다 (super 호출하지 않아 삑소리·입력 없음)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 53 {
            controller?.handleEscapeKey(down: false)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        // 수정자 키 이벤트는 무시
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Cmd+Q, Cmd+W 같은 단축키도 막는다. Cmd+Opt+Esc만 통과.
        if event.keyCode == 53 && event.modifierFlags.contains(.command) && event.modifierFlags.contains(.option) {
            return false
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

struct KeyCaptureView: NSViewRepresentable {
    let controller: KeyboardCleanController

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let v = KeyCaptureNSView()
        v.controller = controller
        return v
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.controller = controller
    }
}

struct KeyboardCleanView: View {
    @ObservedObject var controller: KeyboardCleanController

    @State private var holdProgress: Double = 0
    @State private var pressing = false
    @State private var holdStart: Date?
    @State private var holdTimer: Timer?

    var body: some View {
        ZStack {
            Color.black.opacity(0.94)
                .ignoresSafeArea()

            KeyCaptureView(controller: controller)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 14) {
                Spacer()
                Image(systemName: "keyboard")
                    .font(.system(size: 58, weight: .regular))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.bottom, 4)
                Text("키보드 청소 모드")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                Text("키를 눌러도 아무 일도 일어나지 않아요. 마음껏 닦으세요!")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.6))
                if controller.fullLockActive {
                    Label("완전 잠금 켜짐 — Cmd+Tab 같은 단축키도 차단돼요", systemImage: "lock.shield.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.syncMint.opacity(0.85))
                        .padding(.top, 2)
                }
                Spacer()

                if controller.escapeHoldProgress > 0 {
                    ProgressView(value: controller.escapeHoldProgress)
                        .progressViewStyle(.linear)
                        .tint(Color.syncMint)
                        .frame(width: 220)
                }

                holdButton

                Text("버튼을 1.6초간 길게 누르거나 Esc를 1.5초간 길게 누르면 해제돼요 · Cmd+⌥+Esc는 항상 열려 있어요")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)

                if !controller.accessibilityTrusted {
                    HStack(spacing: 10) {
                        Text("모든 단축키까지 막는 '완전 잠금'은 손쉬운 사용 권한이 필요해요.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.5))
                        Button("권한 요청") {
                            controller.requestAccessibility()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.syncMint)
                        Button("설정 열기") {
                            controller.openAccessibilitySettings()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(.top, 4)
                }
                Spacer().frame(height: 26)
            }
            .padding(.horizontal, 30)
        }
        .onDisappear {
            stopHoldTimer()
        }
    }

    private var holdButton: some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(pressing ? 0.16 : 0.10))
                .frame(width: 72, height: 72)
            Circle()
                .trim(from: 0, to: holdProgress)
                .stroke(Color.syncMint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 72, height: 72)
            Image(systemName: "lock.open.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
        }
        .scaleEffect(pressing ? 0.94 : 1.0)
        .animation(.spring(response: 0.28, dampingFraction: 0.6), value: pressing)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    startHoldIfNeeded()
                }
                .onEnded { _ in
                    cancelHold()
                }
        )
        .padding(.bottom, 4)
    }

    private func startHoldIfNeeded() {
        guard holdStart == nil else { return }
        pressing = true
        holdStart = Date()
        holdProgress = 0
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { _ in
            Task { @MainActor in
                guard let start = holdStart else { return }
                let p = min(1.0, Date().timeIntervalSince(start) / 1.6)
                holdProgress = p
                if p >= 1.0 {
                    stopHoldTimer()
                    controller.deactivate()
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        holdTimer = t
    }

    private func cancelHold() {
        pressing = false
        stopHoldTimer()
        holdProgress = 0
    }

    private func stopHoldTimer() {
        holdStart = nil
        holdTimer?.invalidate()
        holdTimer = nil
    }
}
