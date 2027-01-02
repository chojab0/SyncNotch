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

    /// 실제 NSWindow에 적용하는 프레임의 좌우 투명 여유(최소).
    /// 둥근 모서리·스프링 오버슈트·그림자가 창 가장자리에 절대 잘리지 않도록 항상 40pt 이상 둔다.
    static let panelSideBreathingRoom: CGFloat = 40

    /// 보이는 알약의 영역(호버/클릭 히트 테스트용) — 창 프레임이 아니라 실제 검은 알약 크기.
    static func compactShapeRect(_ m: NotchMetrics) -> CGRect {
        CGRect(x: m.screenFrame.midX - m.compactWidth / 2,
               y: m.screenFrame.maxY - m.topOffset - m.notchHeight,
               width: m.compactWidth, height: m.notchHeight)
    }

    /// 접힌 알약 + 가사 알약의 히트 영역(호버/클릭 판정용).
    static func compactWindowFrame(_ m: NotchMetrics, lyricBarVisible: Bool) -> CGRect {
        let extra = lyricBarVisible ? m.lyricBarHeight : 0
        let h = m.notchHeight + extra
        return CGRect(x: m.screenFrame.midX - m.compactWidth / 2,
                      y: m.screenFrame.maxY - m.topOffset - h,
                      width: m.compactWidth, height: h)
    }

    /// 모든 모드의 NSWindow 프레임을 계산한다.
    /// - 폭: `max(하드웨어 노치 폭 + 120, 목표 알약 폭 + 80)` — 좌우로 최소 40pt의 투명 여유.
    /// - 가로: 항상 화면 중앙(screen.frame.midX)에 대칭.
    /// - 세로: 화면 맨 위(screen.frame.maxY - topOffset)에 상단 고정, 아래로만 높이 확장.
    static func panelFrame(_ m: NotchMetrics,
                           pillWidth: CGFloat,
                           pillHeight: CGFloat,
                           bottomMargin: CGFloat = 0) -> CGRect {
        let width = max(m.notchWidth + 120, pillWidth + panelSideBreathingRoom * 2)
        let height = pillHeight + bottomMargin
        return CGRect(x: m.screenFrame.midX - width / 2,
                      y: m.screenFrame.maxY - m.topOffset - height,
                      width: width,
                      height: height)
    }

    /// 컴팩트 모드의 실제 NSWindow 프레임(좌우 여유 포함).
    static func compactPanelFrame(_ m: NotchMetrics, lyricBarVisible: Bool) -> CGRect {
        let h = m.notchHeight + (lyricBarVisible ? m.lyricBarHeight : 0)
        return panelFrame(m, pillWidth: m.compactWidth, pillHeight: h)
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
        panelFrame(m,
                   pillWidth: m.expandedWidth,
                   pillHeight: expandedShapeHeight(m, lyricExtra: lyricExtra),
                   bottomMargin: m.shadowMargin)
    }

    static func lockWindowFrame(_ m: NotchMetrics) -> CGRect {
        panelFrame(m, pillWidth: m.compactWidth, pillHeight: m.notchHeight, bottomMargin: 24)
    }

    // MARK: - v2.5.3 고정 패널 프레임 (노치 들뜸·윗틈 원천 제거)

    /// v2.5.3 — 일반(컴팩트·유휴·HUD 기본/인라인·기기 연결·충전·타이머·펼침·알람)과 잠금까지
    /// **모든 모드가 나눠 쓰는 단 하나의 고정 NSPanel 프레임**.
    /// - 예전에는 모드가 바뀔 때마다 창의 높이·폭을 바꿨는데, `NSAnimationContext(duration: 0)`으로도
    ///   WindowServer가 리사이즈된 창을 SwiftUI 알약보다 한두 프레임 늦게 합성해 노치가 잠깐 들떠 보이는
    ///   윗틈이 생겼다("자꾸 들뜨는데 / 노치").
    /// - 이제 창의 origin·size는 전환 중에 **전혀 변하지 않는다** — 윗변은 항상 `screen.frame.maxY - topOffset`에
    ///   못 박힌 채, 가장 큰 카드(펼침 + 가사 알약 여유 + 아래 그림자)를 담을 만큼 넉넉한 고정 크기다.
    /// - 보이는 알약 바깥의 투명 여백은 `ignoresMouseEvents`(visiblePillRect 밖)로 모두 클릭이 통과한다(v2.5.2).
    static func fixedPanelFrame(_ m: NotchMetrics) -> CGRect {
        let widestPill = max(m.expandedWidth, m.compactWidth,
                             m.notchWidth + deviceLeftWingWidth + deviceRightWingWidth,
                             m.notchWidth + chargingLeftWingWidth + chargingRightWingWidth,
                             m.notchWidth + inputSourceWingWidth * 2,
                             m.notchWidth + focusLeftWingWidth + focusRightWingWidth,
                             m.notchWidth + hudInlineWingWithPercent * 2)
        let width = max(m.notchWidth + 120, widestPill + panelSideBreathingRoom * 2)
        let expandedHeight = expandedShapeHeight(m, lyricExtra: true) + m.shadowMargin
        let ringingHeight = timerRingingHeight(m) + m.shadowMargin
        let height = max(expandedHeight, ringingHeight)
        let top = m.screenFrame.maxY - m.topOffset
        return CGRect(x: m.screenFrame.midX - width / 2,
                      y: top - height,
                      width: width,
                      height: height)
    }

    // MARK: - 노치 알약 보조 모드(HUD · 기기 연결 · 충전) 치수

    /// 음량·밝기 HUD (v2.3 초슬림 대칭 알약):
    /// - 날개 폭 48pt씩 — `notchWidth + 96pt` 총폭으로 메뉴 막대 아이콘 영역까지 절대 넓어지지 않는다.
    ///   왼쪽 날개 = 동적 SF Symbol, 오른쪽 날개 = 고정폭 숫자 %.
    /// - 하드웨어 노치 바로 아래 `hudExtraHeight` 만큼 알약이 내려오고, 그 안에 좌우 16pt 여백의
    ///   슬림 캡슐 진행 막대가 노치를 가로지른다.
    static let hudWingWidth: CGFloat = 48
    static let hudExtraHeight: CGFloat = 15
    static let hudCornerRadius: CGFloat = 16
    /// v2.4.3 — 노치 기기의 단일 행 인라인 알약(컴팩트 · 인라인 HUD · 기기 연결 · 충전) 공통 아래 모서리 반지름.
    /// 기존 12pt + 이차곡선은 32pt 높이에서 거의 각진 사각형처럼 보였다 → 16pt + 진짜 원호로 다듬는다.
    static let auxInlineCornerRadius: CGFloat = 16
    /// HUD 진행 막대 캡슐 두개.
    static let hudBarHeight: CGFloat = 4.5
    static let hudBarSidePadding: CGFloat = 16
    /// v2.3.1: 인라인 HUD — 한 줄(노치 높이 그대로)에 오른쪽 날개로 막대(+ %)가 들어간다.
    static let hudInlineBarHeight: CGFloat = 4.5
    /// 인라인 HUD 날개 폭 — % 숫자까지 넣을 때는 벌리고, 숨기면 기본 48pt와 같게 유지한다.
    static let hudInlineWingWithPercent: CGFloat = 78
    /// 기기 연결 알림: 왼쪽 아이콘+펄스 링, 오른쪽 기기 이름+"연결됨".
    static let deviceLeftWingWidth: CGFloat = 78
    static let deviceRightWingWidth: CGFloat = 148
    /// 충전 알림: 왼쪽 "충전 중", 오른쪽 %+미니 충전 링.
    static let chargingLeftWingWidth: CGFloat = 88
    static let chargingRightWingWidth: CGFloat = 108
    /// v2.5.5 — 키보드 입력 소스(한/영) 알림: 왼쪽 지구본 · 오른쪽 짧은 이름, 노치 높이 그대로.
    static let inputSourceWingWidth: CGFloat = 44
    /// v2.6.5 — 집중 모드(Focus) 알림: 왼쪽 집중 모드 아이콘 · 오른쪽 "켜짐"/"꺼짐".
    static let focusLeftWingWidth: CGFloat = 44
    static let focusRightWingWidth: CGFloat = 56

    static func auxIsHUD(_ aux: PillAux?) -> Bool {
        if case .hud = aux { return true }
        return false
    }

    /// v2.3.1: HUD 스타일·% 표시 설정에 따른 날개 폭 (양쪽 대칭 — 하드웨어 노치가 화면 중앙에 그대로 맞는다).
    static func hudWingWidth(_ m: NotchMetrics, style: HUDStyle, showPercent: Bool) -> CGFloat {
        switch style {
        case .standard: return hudWingWidth
        case .inline: return showPercent ? hudInlineWingWithPercent : hudWingWidth
        }
    }

    static func auxPillWidth(_ m: NotchMetrics, aux: PillAux?, hudStyle: HUDStyle = .standard, hudShowPercent: Bool = true) -> CGFloat {
        guard let aux = aux else { return m.compactWidth }
        switch aux {
        case .hud:
            let wing = hudWingWidth(m, style: hudStyle, showPercent: hudShowPercent)
            return max(m.compactWidth, m.notchWidth + wing * 2)
        case .device:
            return max(m.compactWidth, m.notchWidth + deviceLeftWingWidth + deviceRightWingWidth)
        case .charging:
            return max(m.compactWidth, m.notchWidth + chargingLeftWingWidth + chargingRightWingWidth)
        case .inputSource:
            return max(m.compactWidth, m.notchWidth + inputSourceWingWidth * 2)
        case .focus:
            return max(m.compactWidth, m.notchWidth + focusLeftWingWidth + focusRightWingWidth)
        }
    }

    /// 보조 알약의 높이 — 기본 HUD만 하드웨어 노치 아래로 15pt 더 내려와 진행 막대를 담는다.
    /// 인라인 HUD는 노치 높이 그대로(한 줄)다.
    static func auxPillHeight(_ m: NotchMetrics, aux: PillAux?, hudStyle: HUDStyle = .standard) -> CGFloat {
        if auxIsHUD(aux) { return hudStyle == .inline ? m.notchHeight : m.notchHeight + hudExtraHeight }
        return m.notchHeight
    }

    /// 보조 알약의 아래 모서리 반경 (노치 기기: 기본 HUD 16pt · 인라인 HUD·나머지 12pt / 노치 없는 기기: 완전 캡슐).
    static func auxCornerRadius(_ m: NotchMetrics, aux: PillAux?, hudStyle: HUDStyle = .standard, hudShowPercent: Bool = true) -> CGFloat {
        let height = auxPillHeight(m, aux: aux, hudStyle: hudStyle)
        if m.hasNotch { return auxInlineCornerRadius }
        return height / 2
    }

    /// 보조 모드가 떠 있는 동안의 패널 프레임 (노치와 같은 윗면에 고정, 좌우 40pt 여유 포함).
    static func auxWindowFrame(_ m: NotchMetrics, aux: PillAux?, hudStyle: HUDStyle = .standard, hudShowPercent: Bool = true) -> CGRect {
        panelFrame(m,
                   pillWidth: auxPillWidth(m, aux: aux, hudStyle: hudStyle, hudShowPercent: hudShowPercent),
                   pillHeight: auxPillHeight(m, aux: aux, hudStyle: hudStyle))
    }

    // MARK: - v2.5.0 타이머 · 스톱워치 · 알람

    /// 컴팩트 타이머의 좌우 날개 폭 (양쪽 대칭 — 하드웨어 노치가 화면 중앙에 그대로 맞는다).
    static let timerCompactWingWidth: CGFloat = 44
    /// 컴팩트 스톱워치의 좌우 날개 폭 — `01:23.4` 같은 0.1초 표기를 담는다.
    static let stopwatchCompactWingWidth: CGFloat = 50
    /// 알람(울림) 카드가 하드웨어 노치 아래로 더 내려오는 높이.
    /// v2.5.2 — 원형 아이콘 버튼(40pt)에 맞춰 90 → 100pt.
    static let timerRingingExtraHeight: CGFloat = 100

    static func timerCompactWidth(_ m: NotchMetrics, kind: TimerCompactKind) -> CGFloat {
        switch kind {
        case .none: return m.compactWidth
        case .timer: return max(m.compactWidth, m.notchWidth + timerCompactWingWidth * 2)
        case .stopwatch: return max(m.compactWidth, m.notchWidth + stopwatchCompactWingWidth * 2)
        }
    }

    static func timerRingingHeight(_ m: NotchMetrics) -> CGFloat {
        m.notchHeight + timerRingingExtraHeight
    }

    /// 알람(울림) 카드의 NSWindow 프레임 — 펼친 카드와 같은 폭에 좀 더 낮은 높이.
    static func timerRingingWindowFrame(_ m: NotchMetrics) -> CGRect {
        panelFrame(m,
                   pillWidth: m.expandedWidth,
                   pillHeight: timerRingingHeight(m),
                   bottomMargin: m.shadowMargin)
    }

    /// 알람(울림) 카드의 보이는 영역 (히트 테스트용).
    static func timerRingingShapeRect(_ m: NotchMetrics) -> CGRect {
        let h = timerRingingHeight(m)
        return CGRect(x: m.screenFrame.midX - m.expandedWidth / 2,
                      y: m.screenFrame.maxY - m.topOffset - h,
                      width: m.expandedWidth, height: h)
    }
}
