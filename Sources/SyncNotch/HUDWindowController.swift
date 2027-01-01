import Foundation
import AppKit
import SwiftUI
import CoreGraphics

final class HUDModel: ObservableObject {
    @Published var toast: HUDToast?
    @Published var visible = false
}

/// 노치 아래에 잠깐 스쳐 지나가는 음량·밝기 HUD 토스트.
/// - 클릭을 가로채지 않는(ignoresMouseEvents) 패널, 1.6초 뒤 자동으로 사라짐
@MainActor
final class HUDWindowController {
    private let model = HUDModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var metricsProvider: () -> NotchMetrics = { NotchMetrics() }
    private var suppressProvider: () -> Bool = { false }

    func configure(metricsProvider: @escaping () -> NotchMetrics, suppressProvider: @escaping () -> Bool) {
        self.metricsProvider = metricsProvider
        self.suppressProvider = suppressProvider
    }

    func show(_ toast: HUDToast) {
        if suppressProvider() { return }
        ensurePanel()
        guard let panel = panel else { return }
        panel.setFrame(NotchGeometry.hudWindowFrame(metricsProvider()), display: true)

        model.toast = toast
        if !model.visible {
            model.visible = true
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                panel.animator().alphaValue = 1
            }
        }

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.hide()
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private func hide() {
        guard let panel = panel, model.visible else { return }
        model.visible = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor [weak panel] in
                panel?.orderOut(nil)
            }
        })
    }

    func shutdown() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
    }

    private func ensurePanel() {
        if panel != nil { return }
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = NSHostingView(rootView: HUDToastView(model: model))
        panel = p
    }
}

struct HUDToastView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        HStack(spacing: 10) {
            if let toast = model.toast {
                Image(systemName: iconName(toast.kind))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 18)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.22))
                            .frame(height: 5)
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.92))
                            .frame(width: max(5, geo.size.width * CGFloat(min(100, max(0, toast.value)) / 100.0)), height: 5)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 14)
                Text("\(Int(toast.value.rounded()))%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 34, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 244, height: 36)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.95))
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                )
        )
        .opacity(model.visible ? 1 : 0)
        .scaleEffect(model.visible ? 1 : 0.92, anchor: .top)
        .offset(y: model.visible ? 0 : -6)
        .animation(.spring(response: 0.34, dampingFraction: 0.8), value: model.visible)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func iconName(_ kind: HUDKind) -> String {
        switch kind {
        case .volume: return "speaker.wave.2.fill"
        case .muted: return "speaker.slash.fill"
        case .brightness: return "sun.max.fill"
        }
    }
}
