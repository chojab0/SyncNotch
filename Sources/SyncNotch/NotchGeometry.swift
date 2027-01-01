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
            m.compactWidth = width + m.wingWidth * 2
        } else {
            m.hasNotch = false
            m.notchWidth = 176
            m.notchHeight = 30
            m.topOffset = max(0, screen.frame.maxY - screen.visibleFrame.maxY) + 8
            m.compactWidth = m.notchWidth + 36 * 2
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

    static func hudWindowFrame(_ m: NotchMetrics) -> CGRect {
        let size = CGSize(width: 264, height: 46)
        let top = m.screenFrame.maxY - m.topOffset - m.notchHeight - 12
        return CGRect(x: m.screenFrame.midX - size.width / 2,
                      y: top - size.height,
                      width: size.width, height: size.height)
    }
}
