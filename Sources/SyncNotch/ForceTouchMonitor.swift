import Foundation
import AppKit
import Combine

/// v2.4.3 — Force Touch 입력을 앱 전체에서 한 곳으로 모아 주는 감시자.
/// - `.pressure` 이벤트로 압력 단계(`stage`)를 발행한다: `2` = 세게 클릭(Force Click) 임계값 통과.
/// - 진행 막대(스크럽 바)를 누르거나 드래그하는 동안의 Force Click은 전역 동작 대신
///   0.25× 정밀 미세 탐색으로 쓰이도록 `scrubBarActive`를 공유한다.
/// - 우리 앱의 창(노치 패널 · 잠금 카드 창)에 들어오는 로컬 이벤트만 본다. 키보드 입력은 보지 않는다.
@MainActor
final class ForceTouchMonitor: ObservableObject {
    static let shared = ForceTouchMonitor()

    /// 현재 압력 단계 (0 = 없음, 1 = 보통 세기, 2 = 세게 클릭 / Force Click).
    @Published private(set) var pressureStage: Int = 0

    /// 진행 막대(스크럽 바)를 누르거나 드래그하는 중인지.
    /// 이 상태에서의 Force Click은 전역 `NotchForceClickAction` 대신 0.25× 정밀 미세 탐색으로 동작한다.
    var scrubBarActive: Bool = false

    private var monitors: [Any] = []

    private init() {}

    func start() {
        guard monitors.isEmpty else { return }
        let pressure = NSEvent.addLocalMonitorForEvents(matching: [.pressure]) { [weak self] event in
            let stage = event.stage
            Task { @MainActor [weak self] in
                guard let self = self, self.pressureStage != stage else { return }
                self.pressureStage = stage
            }
            return event
        }
        if let pressure = pressure { monitors.append(pressure) }

        let mouse = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            let isDown = event.type == .leftMouseDown
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if isDown {
                    // 새 클릭 시작 — 이전 압력 단계만 초기화한다(스크럽 바 플래그는 드래그 제스처가 관리).
                    if self.pressureStage != 0 { self.pressureStage = 0 }
                } else {
                    if self.pressureStage != 0 { self.pressureStage = 0 }
                    self.scrubBarActive = false
                }
            }
            return event
        }
        if let mouse = mouse { monitors.append(mouse) }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        pressureStage = 0
        scrubBarActive = false
    }
}
