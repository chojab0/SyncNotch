import AppKit

/// 화면에서 계산한 노치 치수 (모두 화면 좌표 기준).
struct NotchMetrics: Equatable {
    var screenFrame: CGRect = CGRect(x: 0, y: 0, width: 1512, height: 982)
    var hasNotch: Bool = false
    var notchWidth: CGFloat = 184
    var notchHeight: CGFloat = 30
    var topOffset: CGFloat = 6
    var wingWidth: CGFloat = 40
    var compactWidth: CGFloat = 264
    var expandedWidth: CGFloat = 424
    var panelHeight: CGFloat = 158
    var lyricBarHeight: CGFloat = 34
    var shadowMargin: CGFloat = 28
}

enum NotchGeometry {

    static func metrics(for screen: NSScreen) -> NotchMetrics {
        var m = NotchMetrics()
        m.screenFrame = screen.frame
        m.wingWidth = Constants.wingWidth
        m.expandedWidth = Constants.expandedWidth
        m.panelHeight = Constants.panelHeightBase
        m.lyricBarHeight = Constants.lyricBarHeight
        m.shadowMargin = Constants.shadowMargin

        let topInset = screen.safeAreaInsets.top
        if topInset > 1, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = max(120, min(280, screen.frame.width - left.width - right.width))
            m.hasNotch = true
            m.notchWidth = width
            m.notchHeight = topInset
            m.topOffset = 0
            // 접힌 알약은 항상 실제 하드웨어 노치보다 좌우로 최소 10pt 이상 넓어야 한다
            // (접힐 때 스프링이 줄어들어 실제 노치 모서리가 드러나는 현상 방지).
            m.compactWidth = max(width + m.wingWidth * 2, width + 10)
        } else {
            m.hasNotch = false
            m.notchWidth = 176
            m.notchHeight = 30
            m.topOffset = max(0, screen.frame.maxY - screen.visibleFrame.maxY) + 8
            m.compactWidth = max(m.notchWidth + 36 * 2, m.notchWidth + 10)
        }
        return m
    }

    /// 노치가 있는 내장 디스플레이 우선, 없으면 메인 화면.
    static func primaryScreen() -> NSScreen? {
        if let notch = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 1 && $0.auxiliaryTopLeftArea != nil }) {
            return notch
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    // MARK: - 화면 좌표(origin: 아래-왼쪽) 프레임

    static func compactShapeRect(_ m: NotchMetrics) -> CGRect {
        CGRect(x: m.screenFrame.midX - m.compactWidth / 2,
               y: m.screenFrame.maxY - m.topOffset - m.notchHeight,
               width: m.compactWidth, height: m.notchHeight)
    }

    static func compactWindowFrame(_ m: NotchMetrics, lyricBarVisible: Bool) -> CGRect {
        let extra = lyricBarVisible ? m.lyricBarHeight : 0
        let h = m.notchHeight + extra
        return CGRect(x: m.screenFrame.midX - m.compactWidth / 2,
                      y: m.screenFrame.maxY - m.topOffset - h,
                      width: m.compactWidth, height: h)
    }

    static func expandedShapeHeight(_ m: NotchMetrics, lyricExtra: Bool) -> CGFloat {
        m.notchHeight + m.panelHeight + (lyricExtra ? Constants.panelLyricExtra : 0)
    }

    static func expandedShapeRect(_ m: NotchMetrics, lyricExtra: Bool) -> CGRect {
        let h = expandedShapeHeight(m, lyricExtra: lyricExtra)
        return CGRect(x: m.screenFrame.midX - m.expandedWidth / 2,
                      y: m.screenFrame.maxY - m.topOffset - h,
                      width: m.expandedWidth, height: h)
    }

    static func expandedWindowFrame(_ m: NotchMetrics, lyricExtra: Bool) -> CGRect {
        let s = expandedShapeRect(m, lyricExtra: lyricExtra)
        return CGRect(x: s.minX - m.shadowMargin,
                      y: s.minY - m.shadowMargin,
                      width: s.width + m.shadowMargin * 2,
                      height: s.height + m.shadowMargin)
    }

    static func lockWindowFrame(_ m: NotchMetrics) -> CGRect {
        let sideMargin: CGFloat = 26
        let bottomMargin: CGFloat = 24
        return CGRect(x: m.screenFrame.midX - m.compactWidth / 2 - sideMargin,
                      y: m.screenFrame.maxY - m.topOffset - m.notchHeight - bottomMargin,
                      width: m.compactWidth + sideMargin * 2,
                      height: m.notchHeight + bottomMargin)
    }

    // MARK: - 노치 알약 보조 모드(HUD · 기기 연결 · 충전) 치수

    /// 음량·밝기 HUD: 노치 좌우 날개에 아이콘과 막대+%를 담는다.
    /// 오른쪽은 100%(세 자리+%)까지도 둥근 모서리 안쪽 18pt 여백을 두고 넉넉히 들어가도록 108pt.
    static let hudWingWidth: CGFloat = 108
    /// 기기 연결 알림: 왼쪽 아이콘+펄스 링, 오른쪽 기기 이름+"연결됨".
    static let deviceLeftWingWidth: CGFloat = 78
    static let deviceRightWingWidth: CGFloat = 148
    /// 충전 알림: 왼쪽 "충전 중", 오른쪽 %+미니 충전 링.
    static let chargingLeftWingWidth: CGFloat = 88
    static let chargingRightWingWidth: CGFloat = 108

    static func auxPillWidth(_ m: NotchMetrics, aux: PillAux?) -> CGFloat {
        guard let aux = aux else { return m.compactWidth }
        switch aux {
        case .hud:
            return max(m.compactWidth, m.notchWidth + hudWingWidth * 2)
        case .device:
            return max(m.compactWidth, m.notchWidth + deviceLeftWingWidth + deviceRightWingWidth)
        case .charging:
            return max(m.compactWidth, m.notchWidth + chargingLeftWingWidth + chargingRightWingWidth)
        }
    }

    /// 보조 모드가 떠 있는 동안의 패널 프레임 (노치와 같은 높이, 좌우로만 넓어짐).
    static func auxWindowFrame(_ m: NotchMetrics, aux: PillAux?) -> CGRect {
        let w = auxPillWidth(m, aux: aux)
        return CGRect(x: m.screenFrame.midX - w / 2,
                      y: m.screenFrame.maxY - m.topOffset - m.notchHeight,
                      width: w, height: m.notchHeight)
    }
}
