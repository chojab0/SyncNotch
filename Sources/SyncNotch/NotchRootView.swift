import SwiftUI
import AppKit

/// 노치 패널 창의 루트 뷰: 잠금 화면 연출 / 접힌 노치 / 펼친 다이나믹 아일랜드 / 보조 알약(HUD·연결·충전).
struct NotchRootView: View {
    @ObservedObject var controller: NotchController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var locks: LockScreenManager
    @ObservedObject var system: SystemControls
    @ObservedObject var login: LaunchAtLoginManager
    @ObservedObject var keyboardClean: KeyboardCleanController
    /// v2.6.4 — 루트는 스펙트럼을 직접 읽지 않고 자식에게 전달만 하므로 관찰하지 않는다
    /// (20Hz `bars` 발행마다 항상 떠 있는 노치 루트 전체가 다시 계산되던 비용 제거).
    let spectrum: SpectrumEngine
    /// v2.5.0 — 내장 타이머/스톱워치 · 시계 앱 감시
    @ObservedObject var timer: BuiltInTimerStore
    @ObservedObject var clockApp: ClockAppMonitor
    /// v2.6.0 — 실험실 Face ID (Beta) — 잠금 화면 오른쪽 날개의 Face ID 연출.
    @ObservedObject var faceID: FaceIDManager

    private var palette: NotchPalette {
        resolvedPalette(settings: settings, engine: engine)
    }

    var body: some View {
        // v2.4.3: 인증 실패 흔들림이 진행되는 동안에만 60fps TimelineView로 알약 전체(검은 알약 + 잠금 아이콘)를
        // 좌우로 흔든다. 평소에는 paused = true라 아무 비용이 없다.
        // v2.4.4: 해제 성공(.unlocking / .flash) 동안에도 이 TimelineView로 알약이 살짝 굵어지는 swell을 그린다.
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !pillAnimating)) { timeline in
            let swell = pillSwell(at: timeline.date)
            let swellX = 1.0 + (LockScreenAuthFeedback.swellScaleX - 1.0) * CGFloat(swell)
            let swellY = 1.0 + (LockScreenAuthFeedback.swellScaleY - 1.0) * CGFloat(swell)
            ZStack(alignment: .top) {
                // 항상 마운트된 하나의 지속 알약(접힘 ↔ 펼침 ↔ HUD·연결·충전) — 잠금 중에도 그대로 살아 있다.
                // 잠금 → 해제 → 컴팩트로 갈 때 창·알약·뷰를 새로 만들거나 바꿔 끼우지 않는다.
                normalLayer()

                // 잠금 연출은 같은 알약 위에 아이콘만 얹는다(알약 배경은 normalLayer의 검은 알약 하나뿐).
                // v2.5.3 — 잠금 아이콘은 알약과 똑같은 실루엣(`CompactNotchShape`) 안으로 클립되고,
                // 알약이 맨 하드웨어 노치까지 닫히는 `.postUnlockClosed` 스프링에 맞춰 안쪽으로 오므라들며 사라진다.
                if let pres = activeLockPresentation {
                    LockScreenNotchView(
                        presentation: pres,
                        metrics: controller.metrics,
                        palette: palette,
                        locks: locks,
                        autoSwitchToPasswordOnType: settings.lockScreenAutoSwitchToPasswordOnType,
                        faceID: faceID,
                        faceIDEnabled: settings.faceIDEnabled,
                        topEarRadius: lockEarRadius
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                    .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // v2.4.4 — anchor .top: 상단 베젤(y = 0)에 딱 붙은 채 좌우·아래로만 살짝 굵어진다(위로는 절대 안 올라감).
            .scaleEffect(x: swellX, y: swellY, anchor: .top)
            .offset(x: shakeDX(at: timeline.date))
        }
    }

    /// v2.4.3 — 잠금 상태에서 오답 흔들림 + 레드 플래시가 살아 있는 동안에만 true.
    private var shakeAnimating: Bool {
        guard controller.windowMode == .lock,
              let pres = locks.presentation,
              pres.stage == .locked,
              locks.authFailureActive else { return false }
        return true
    }

    /// v2.4.4 — 해제 성공(`.unlocking` · `.flash`) 동안 알약 굵어짐을 그리는 동안 true.
    private var unlockSwellAnimating: Bool {
        guard controller.windowMode == .lock, let pres = locks.presentation else { return false }
        return pres.stage == .unlocking || pres.stage == .flash
    }

    /// v2.4.4 — 흔들림·굵어짐 연출이 살아 있는 동안에만 60fps TimelineView. 평소엔 paused(0 fps).
    /// (v2.6.0 — 알람 울림 때의 주황 헤일로·키라인을 없애서 울림 중에는 이 타임라인이 돌지 않는다.)
    private var pillAnimating: Bool { shakeAnimating || unlockSwellAnimating }

    private func shakeDX(at date: Date) -> CGFloat {
        guard shakeAnimating else { return 0 }
        return LockScreenAuthFeedback.shakeOffset(at: date, failureDate: locks.authFailureDate)
    }

    /// v2.4.4 — 지금 프레임의 알약 굵어짐 양(0…1). 오답 흔들림과 해제 성공을 같은 배율로 합친다.
    private func pillSwell(at date: Date) -> Double {
        let failure = shakeAnimating
            ? LockScreenAuthFeedback.failureSwellAmount(at: date, failureDate: locks.authFailureDate)
            : 0
        let unlock = unlockSwellAnimating
            ? LockScreenAuthFeedback.unlockSwellAmount(at: date, startDate: locks.unlockStartedAt)
            : 0
        return max(failure, unlock)
    }

    /// 지금 잠금 연출을 보여야 하는지 (잠금 또는 미리보기 · 해제 모핑 포함).
    private var activeLockPresentation: LockScreenManager.LockPresentation? {
        guard controller.windowMode == .lock else { return nil }
        return locks.presentation
    }

    /// v2.5.3 — 잠금 아이콘 마스크가 검은 알약과 똑같은 실루엣(역라운드 이음새 포함)을 쓰도록 같은 값을 넘긴다.
    private var lockEarRadius: CGFloat {
        let m = controller.metrics
        return NotchEar.radius(style: settings.notchTopCornerStyle,
                               isWideCard: false,
                               roundTop: !m.hasNotch)
    }

    // MARK: - 일반(접힘 / 펼침 / 보조 알약)

    private func normalLayer() -> some View {
        let m = controller.metrics
        let expanded = controller.expanded
        let collapsing = controller.isCollapsing
        let wingPhase = controller.compactWingPhase
        let extra = controller.lyricExtraInPanel
        let lockPres = activeLockPresentation
        // v2.5.0 — 알람(울림) 카드: 잠금 연출이 없을 때 항상 펼침·보조 알약보다 우선한다.
        let ringing = lockPres == nil && controller.isTimerRinging()
        let aux: PillAux? = (expanded || ringing) ? nil : controller.aux
        // v2.5.0 — 접힌 노치에 타이머/스톱워치를 보여 줄지 (음악과 겨루어 더 새로운 쪽).
        // v2.6.0 — 접힘 1단계(카드가 닫히는 중)에는 타이머 날개를 마운트하지 않는다 — 닫힌 뒤 2단계에서 바깥으로 드러난다.
        let timerState: TimerCompactState? = (lockPres == nil && !ringing && !expanded && !collapsing) ? controller.timerCompactState() : nil
        let timerCompact = timerState != nil
        // v2.3: 해제 체크 플래시가 끝나면 날개를 모두 비운 맨 하드웨어 노치로 완전히 닫혔다가
        // (postUnlockClosed, 약 0.20초) 다시 라이브 액티비티로 스프링 열린다.
        let postUnlockClosed = lockPres?.stage == .postUnlockClosed
        // v2.4.4 — 재생 중이 아니거나 아무것도 하지 않을 때(!isPlaying)에는 노치를 하드웨어 노치
        // 실루엣만 남기고 앨범 아트·스펙트럼·가사 알약을 띄우지 않는다.
        // v2.5.0 — 타이머·스톱워치·알람이 하나도 없을 때만 이 유휴 실루엣이 된다.
        let isPlaying = engine.isPlaying
        let hoverReveal = controller.isHovered
        let hasTimer = controller.hasTimerActivity()
        let bareIdle = lockPres == nil && aux == nil && !expanded && !isPlaying && !hoverReveal && !hasTimer && !ringing
        let bare = postUnlockClosed || bareIdle
        // v2.6.0 — 접힘 1단계(날개 내용이 없는 동안)에는 알약이 하드웨어 노치 폭(notchWidth)까지 완전히 닫힌다.
        let wingsClosed = wingPhase == .hidden && lockPres == nil && !expanded && !ringing
        let compactWidthNow: CGFloat
        if wingsClosed {
            compactWidthNow = m.notchWidth
        } else if timerCompact {
            compactWidthNow = NotchGeometry.timerCompactWidth(m, kind: timerState?.kind ?? .none)
        } else if bare {
            compactWidthNow = m.notchWidth
        } else {
            compactWidthNow = NotchGeometry.auxPillWidth(m, aux: aux, hudStyle: settings.hudStyle, hudShowPercent: settings.hudShowPercent)
        }
        let width: CGFloat = ringing ? m.expandedWidth
            : (expanded ? m.expandedWidth : compactWidthNow)
        let auxHeight = NotchGeometry.auxPillHeight(m, aux: aux, hudStyle: settings.hudStyle)
        let height: CGFloat = ringing ? NotchGeometry.timerRingingHeight(m)
            : (expanded ? NotchGeometry.expandedShapeHeight(m, lyricExtra: extra) : auxHeight)
        let coreBare = bare || wingsClosed
        let radius: CGFloat = (ringing || expanded) ? (m.hasNotch ? 32 : 26)
            : (coreBare ? (m.hasNotch ? 12 : m.notchHeight / 2)
               : NotchGeometry.auxCornerRadius(m, aux: aux, hudStyle: settings.hudStyle, hudShowPercent: settings.hudShowPercent))
        // v2.5.2 — 상단 이음새: 부드러운 역라운드(기본) · 기존 직각(0) — 컴팩트·보조 알약·타이머·펼친 카드·알람·잠금 알약 모두에 적용.
        let ear: CGFloat = NotchEar.radius(style: settings.notchTopCornerStyle,
                                           isWideCard: ringing || expanded,
                                           roundTop: !m.hasNotch)
        // 역라운드 이음새는 알약 몸통 **바깥**으로 휘어나므로 실루엣의 몸통 폭은 width, 전체 실루엣은 width + ear×2다.
        // v2.5.5 — 알약 실루엣을 그리는 **고정 캔버스**(패널 전체 프레임 — 절대 변하지 않음).
        let canvas = NotchGeometry.fixedPanelFrame(m)
        let pillShape = PillSilhouette(width: width, height: height, bottomRadius: radius,
                                       topEarRadius: ear, roundTop: !m.hasNotch)
        let layout = PillLayout(width: width, height: height, radius: radius)
        // 잠금 중(.locked/.unlocking/.flash/.postUnlockClosed)에는 컴팩트 내용을 숨긴다.
        let lockCovering = lockPres != nil && lockPres?.stage != .flash
        let unlockMorphing = lockPres?.stage == .flash
        // v2.4.4 — 일시정지·유휴 중에는 가사 알약도 숨긴다(재생 중이거나 호버 중에만).
        // v2.5.0 — 타이머/스톱워치가 컴팩트를 차지하거나 알람이 울리면 가사 알약은 숨긴다.
        let showLyric = !expanded && aux == nil && controller.lyricBarVisible && lockPres == nil
            && (isPlaying || hoverReveal) && !ringing && !timerCompact
        let revealed = controller.auxRevealed
        // v2.4.4: 재생 중이 아니면 호버·펼침 중일 때만 보인다(일시정지 아트·스펙트럼이 노치 밖으로 튀어나오지 않게).
        // v2.5.0 — 타이머가 컴팩트를 차지하거나, 펼친 카드가 타이머 탭이면 음악 날개는 숨긴다.
        // v2.6.0 — 접히는 중에도 카드의 앨범 아트는 카드와 함께 안쪽으로 닫힌다.
        let musicVisible = aux == nil && revealed && lockPres == nil
            && (isPlaying || expanded || hoverReveal || collapsing)
            && !ringing && !timerCompact
            && !(expanded && controller.expandedTab == .timer)
        // v2.6.0 — 컴팩트 날개의 2단계 안무(가운데로 오므라들기 / 바깥으로 미끄러지기).
        // 펼친 카드나 접히는 카드 안에서는 변형하지 않고, 접힌 날개일 때만 scale·opacity를 건다.
        let wingStandalone = !expanded && !collapsing
        let wingShown = wingPhase == .visible || wingPhase == .revealing
        let wingOpacity: Double = wingStandalone ? (wingShown ? 1.0 : 0.0) : 1.0
        let wingScale: CGFloat = wingStandalone ? (wingShown ? 1.0 : 0.70) : 1.0
        let wingAnimation: Animation = (wingPhase == .tucking) ? NotchMotion.wingTuck : NotchMotion.wingReveal
        // v2.3.1: 펼친 카드 내용은 **펼쳐져 있거나 접히는 중이고 HUD·잠금 연출이 덮지 않을 때만** 보인다.
        let expandedContentVisible = (expanded || collapsing) && aux == nil && lockPres == nil && !ringing
        // v2.6.2 — 접힐 때 펼친 카드 내용은 알약이 좁혀지는 동안 먼저 빠르게(easeOut 0.15초) 사라지고,
        // 알약 몸통은 ease-in-out 커브로 부드럽게 감속하며 닫힌다(그 뒤 날개가 미끄러져 나온다).
        let expandedContentOpacity: Double = expandedContentVisible ? (expanded ? 1.0 : 0.0) : 0.0
        let ringContext: TimerRingingContext? = ringing ? TimerRingingContext.make(timer: timer, clockApp: clockApp) : nil

        return ZStack(alignment: .top) {
            // 내용: 같은 마스크 모양으로 잘려서 순수 기하학(width·height·radius·이음새)으로만 모핑한다.
            ZStack(alignment: .topLeading) {
                // 펼친 카드 내용은 항상 마운트한 채 알약 마스크로만 드러낸다.
                // v2.6.0 — 접히는 동안(1단계)에도 마스크 안에 남아 카드와 함께 안쪽으로 닫힌다.
                // v2.5.4: 펼칠 때만 7.5pt → 0pt 모션 블러(0.28초 ease-out)가 초점이 맞춰지듯 걷힌다.
                NotchExpandedView(controller: controller, settings: settings, engine: engine,
                                  spectrum: spectrum, timer: timer, clockApp: clockApp,
                                  palette: palette, metrics: m)
                    .frame(width: m.expandedWidth, height: height, alignment: .top)
                    .blur(radius: controller.expandBlur)
                    .opacity(expandedContentOpacity)
                    .animation(controller.isCollapsing ? NotchMotion.collapseContentFade : NotchMotion.expand,
                               value: expanded)
                    // HUD·잠금 연출이 덮는 순간에는 페이드 없이 즉시 숨겨 제목이 절대 비치지 않는다 (v2.3.1).
                    .transaction(value: aux != nil) { t in if aux != nil { t.disablesAnimations = true } }
                    .transaction(value: lockPres != nil) { t in if lockPres != nil { t.disablesAnimations = true } }
                    .allowsHitTesting(expanded && !ringing)

                // 앨범 아트·스펙트럼: 접힘 ↔ 펼침에서 같은 지속 뷰가 실제로 이동·확대/축소된다.
                // v2.6.0 — 펼치기 1단계에서 컴팩트 날개가 가운데로 오므라들며 사라지고(scale 1→0.70 · opacity 1→0),
                // 접기 2단계에서 닫힌 하드웨어 노치 밖으로 미끄러져 나온다(scale 0.70→1 · opacity 0→1).
                MorphingTopRowView(engine: engine, settings: settings, spectrum: spectrum,
                                   palette: palette, metrics: m, expanded: expanded || collapsing)
                    .opacity(musicVisible ? 1 : 0)
                    .scaleEffect(musicVisible ? 1 : 0.86)
                    .opacity(wingOpacity)
                    .scaleEffect(wingScale)
                    .animation(wingAnimation, value: wingPhase)
                    .allowsHitTesting(false)
                    // 잠금 해제 → 컴팩트: 잠금 연출이 흰색으로 끝나는 순간 앨범 아트·스펙트럼이
                    // 접힘과 같은 스프링(NotchMotion.seamless)으로 미끄러져 들어온다.
                    .animation(unlockMorphing ? NotchMotion.seamless
                               : (musicVisible ? NotchMotion.expand : NotchMotion.collapse),
                               value: musicVisible)

                // v2.5.0 — 접힌 노치의 타이머/스톱워치 날개 (주황 진행 링 + 카운트다운).
                // v2.6.0 — 같은 2단계 안무(오므라들기 → 카드 / 카드 닫힘 → 바깥으로)를 그대로 따른다.
                if let ts = timerState {
                    TimerCompactNotchView(state: ts, timer: timer, clockApp: clockApp, metrics: m)
                        .frame(width: width, height: height, alignment: .top)
                        .opacity(wingOpacity)
                        .scaleEffect(wingScale)
                        .animation(wingAnimation, value: wingPhase)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }

                if let aux = aux {
                    AuxNotchView(aux: aux, metrics: m, settings: settings)
                        .frame(width: width, height: height, alignment: .top)
                        .opacity(revealed ? 1 : 0)
                        // v2.5.5 — anchor: .top — 내용이 가운데에서 줄어들며 윗변이 들뜨는 것처럼 보이지 않게
                        // 윗변을 고정한 채 아래로만 드러난다.
                        .scaleEffect(revealed ? 1 : 0.92, anchor: .top)
                        .allowsHitTesting(false)
                        .animation(revealed ? NotchMotion.expand : NotchMotion.collapse,
                                   value: revealed)
                }

                // v2.5.0 — 알람(울림) 카드: 벨 흔들림 + 타이머 종료 + 다시/끄기 버튼 (v2.5.2: 스누즈 없이 원형 아이콘 버튼만).
                if let ring = ringContext {
                    TimerRingingView(context: ring, timer: timer, clockApp: clockApp,
                                     metrics: m, width: width, height: height)
                        .id(ring)
                        .frame(width: width, height: height, alignment: .top)
                        .transition(.identity)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            // v2.5.5 — 내용 프레임(width×height)을 고정 캔버스의 **가로 가운데 · 맨 위**에 놓는다.
            // 캔버스 자체는 변하지 않으므로, 알약 윗변은 화면 맨 위에 못 박히고 아래로만 자란다.
            .frame(width: canvas.width, height: canvas.height, alignment: .top)
            // v2.5.2 — 검은 실루엣(위 역라운드 이음새 포함)은 배경으로 깔고, 내용은 같은 실루엣의 몸통 영역으로 마스크한다.
            // v2.5.5 — 모양은 `PillSilhouette`(고정 캔버스 + animatable 경로) — 프레임을 애니메이션하지 않는다.
            .background(alignment: .top) {
                pillShape
                    .fill(Color.black)
                    .shadow(color: expanded ? Color.black.opacity(0.55) : Color.clear,
                            radius: expanded ? 26 : 0, x: 0, y: expanded ? 14 : 0)
            }
            .mask(alignment: .top) {
                pillShape
                    .fill(Color.white)
            }
            // v2.4.0 — 노치 둘레 랩 글로우는 알약의 **배경(background, alignment: .top)**으로만 붙인다.
            // v2.6.0 — 알람(울림) 때의 주황 앰버 헤일로(TimerRingHalo)는 완전히 제거했다("끝나면 나오는 테두리 주황색 이거 없애줘").
            // 이제 울림 중에는 순수한 검은 다이나믹 아일랜드 알약만 남는다.
            .background(alignment: .top) {
                if let glow = controller.edgeGlow, settings.edgeGlowEnabled, settings.edgeGlowShowOnNotch,
                   controller.windowMode == .normal, !lockCovering, !ringing {
                    NotchWrapGlow(glow: glow, width: width, height: height, radius: radius, roundTop: !m.hasNotch,
                                  topEarRadius: ear)
                }
            }

            if showLyric {
                LyricBarView(text: engine.barText, width: max(120, m.compactWidth - 8))
                    .padding(.top, m.notchHeight + 6)
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 애플 다이나믹 아일랜드 실제 스프링 커브:
        // 펼침은 살짝 탄성 오버슈트(response 0.35 · damping 0.72),
        // 접힘은 실제 노치보다 좁아지지 않도록 오버슈트 없이 빠르게 정착(response 0.32 · damping 0.96).
        // v2.6.0 — 접기 2단계(날개 복귀)에서 compactWidth로 다시 넓어질 때는 wingReveal 스프링을 쓴다.
        .animation((expanded || ringing || controller.unlockReopenActive) ? NotchMotion.expand
                   : (wingPhase == .revealing ? NotchMotion.wingReveal : NotchMotion.collapse),
                   value: layout)
    }
}

private struct PillLayout: Equatable {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat
}

// MARK: - 보조 알약 (HUD · 기기 연결 · 충전)

struct AuxNotchView: View {
    let aux: PillAux
    let metrics: NotchMetrics
    @ObservedObject var settings: SettingsStore

    var body: some View {
        switch aux {
        case .hud(let toast):
            HudNotchView(toast: toast, metrics: metrics, style: settings.hudStyle, showPercent: settings.hudShowPercent)
        case .device(let notice):
            DeviceConnectNotchView(notice: notice, metrics: metrics)
        case .charging(let notice):
            ChargingNotchView(notice: notice, metrics: metrics)
        case .inputSource(let label):
            InputSourceNotchView(label: label, metrics: metrics)
        case .focus(let notice):
            FocusModeNotchView(notice: notice, metrics: metrics)
        }
    }
}

/// v2.6.5 — 집중 모드(Focus) 켜짐/꺼짐 알림 알약.
/// - 왼쪽 날개: 집중 모드의 SF Symbol을 **그 집중 모드의 시스템 틴트 색**으로 그린다(켜짐일 때 은은한 색 글로우).
/// - 오른쪽 날개: 켜짐이면 선명한 흰색 "켜짐", 꺼짐이면 차분한 회색 "꺼짐".
/// - 약 2.2초 뒤 자동으로 닫힌다(NotchController.showFocusMode).
struct FocusModeNotchView: View {
    let notice: FocusModeNotice
    let metrics: NotchMetrics

    private var tint: Color {
        Color(red: notice.tint.r, green: notice.tint.g, blue: notice.tint.b)
    }

    private var width: CGFloat {
        max(metrics.compactWidth, metrics.notchWidth + NotchGeometry.focusLeftWingWidth + NotchGeometry.focusRightWingWidth)
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                if notice.isOn {
                    Circle()
                        .fill(tint.opacity(0.24))
                        .frame(width: max(20, metrics.notchHeight - 6), height: max(20, metrics.notchHeight - 6))
                        .blur(radius: 4)
                }
                Image(systemName: notice.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(notice.isOn ? tint : Color.white.opacity(0.52))
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: NotchGeometry.focusLeftWingWidth, height: metrics.notchHeight, alignment: .center)

            Spacer(minLength: 0)

            Text(notice.isOn ? "켜짐" : "꺼짐")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(notice.isOn ? Color.white.opacity(0.96) : Color.white.opacity(0.50))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: NotchGeometry.focusRightWingWidth, height: metrics.notchHeight, alignment: .center)
        }
        .frame(width: width, height: metrics.notchHeight)
    }
}

/// v2.5.5 — 키보드 입력 소스(한/영) 전환 순간 노치 높이 그대로 잠깐(약 1.1초) 보이는 알약.
/// - 왼쪽 날개: 부드러운 하늘빛 SF Symbol `globe` (Color(red: 0.48, green: 0.72, blue: 1.0))
/// - 오른쪽 날개: 선명한 흰색 12pt semibold 라벨 (두벌 · ABC …)
struct InputSourceNotchView: View {
    let label: String
    let metrics: NotchMetrics

    private var wingWidth: CGFloat { NotchGeometry.inputSourceWingWidth }

    private var width: CGFloat {
        max(metrics.compactWidth, metrics.notchWidth + wingWidth * 2)
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "globe")
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.48, green: 0.72, blue: 1.0))
                .frame(width: wingWidth, height: metrics.notchHeight)

            Spacer(minLength: 0)

            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: wingWidth, height: metrics.notchHeight, alignment: .center)
        }
        .frame(width: width, height: metrics.notchHeight)
    }
}

/// 음량·밝기 HUD (v2.3.1 · 스타일 선택 + % 표시 설정):
/// - **기본(`.standard`)**: 초슬림 대칭 다이나믹 아일랜드 — 총폭 `notchWidth + 96pt`, 왼쪽 동적 SF Symbol,
///   오른쪽 숫자 %, 하드웨어 노치 바로 아래 슬림 캡슐 진행 막대(+15pt).
/// - **인라인(`.inline`)**: 노치 높이 그대로의 한 줄 — 왼쪽 아이콘, 오른쪽 날개에 진행 막대와 %가 나란히.
/// - **% 숨김(`showPercent == false`)**: 숫자를 숨기고 막대가 양쪽 날개 폭을 넓게 채운다.
struct HudNotchView: View {
    let toast: HUDToast
    let metrics: NotchMetrics
    var style: HUDStyle = .standard
    var showPercent: Bool = true

    private var wingWidth: CGFloat {
        NotchGeometry.hudWingWidth(metrics, style: style, showPercent: showPercent)
    }

    private var width: CGFloat {
        max(metrics.compactWidth, metrics.notchWidth + wingWidth * 2)
    }

    private var height: CGFloat {
        style == .inline ? metrics.notchHeight : metrics.notchHeight + NotchGeometry.hudExtraHeight
    }

    /// v2.6.1 — 진행 막대는 `toast.level`(0…1)을 그대로 따라간다.
    private var fraction: CGFloat {
        CGFloat(toast.level)
    }

    private var iconName: String {
        switch toast.kind {
        case .volume: return SystemSymbol.volume(volume: toast.value, isMuted: false)
        case .muted: return SystemSymbol.volume(volume: 0, isMuted: true)
        case .brightness: return SystemSymbol.brightness(toast.value)
        }
    }

    /// 오른쪽 날개 안쪽 여백 — 둥근 오른쪽 모서리와 % 숫자가 겹치지 않는다.
    private let percentTrailingPadding: CGFloat = 9

    private var percentText: some View {
        Text("\(Int(toast.value.rounded()))%")
            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.88))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    var body: some View {
        switch style {
        case .inline:
            inlineBody
        case .standard:
            standardBody
        }
    }

    // MARK: 기본 — 노치 아래 슬림 캡슐 진행 막대

    private var standardBody: some View {
        let sidePadding: CGFloat = showPercent ? NotchGeometry.hudBarSidePadding : 8
        return VStack(spacing: 0) {
            // 노치 좌우 날개 높이 영역: 왼쪽 아이콘 · 가운데 하드웨어 노치 자리 · 오른쪽 %(설정 시)
            HStack(spacing: 0) {
                Image(systemName: iconName)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: wingWidth, height: metrics.notchHeight)

                Color.clear
                    .frame(width: metrics.notchWidth, height: 1)

                if showPercent {
                    percentText
                        .frame(width: wingWidth - percentTrailingPadding, alignment: .trailing)
                        .padding(.trailing, percentTrailingPadding)
                        .frame(height: metrics.notchHeight)
                } else {
                    Color.clear
                        .frame(width: wingWidth, height: metrics.notchHeight)
                }
            }
            .frame(width: width, height: metrics.notchHeight)

            Spacer(minLength: 0)

            // 하드웨어 노치 바로 아래 — 알약 안쪽을 가로지르는 캡슐 진행 막대 (% 숨김 시 더 넓게)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(height: NotchGeometry.hudBarHeight)
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.96))
                        .frame(width: geo.size.width * fraction, height: NotchGeometry.hudBarHeight)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(width: width - sidePadding * 2, height: NotchGeometry.hudBarHeight)
            .padding(.bottom, 5)
        }
        .frame(width: width, height: height)
        // v2.6.1 — 느린 easeOut 0.12 → 즉각 반응하는 스프링 0.14/0.90 (키 연타를 120Hz로 바로 따라간다).
        .animation(NotchMotion.hudBar, value: toast.level)
    }

    // MARK: 인라인 — 노치 높이 그대로 한 줄, 오른쪽 날개에 진행 막대(+ %)

    /// v2.4.2 — 인라인 HUD 아이콘 잘림/깜빡임 수정:
    /// - 왼쪽 날개는 알약이 자라는 만큼 늘어나는 유연한 슬롯이고, 아이콘은 그 안의
    ///   **고정 컨테이너(높이 = 노치 높이 · leading 정렬 · 왼쪽 14pt 인셋)**에 들어 있다.
    ///   → 컴팩트(264pt)에서 인라인(340pt)으로 알약이 자라는 동안에도 아이콘이 마스크 가장자리에
    ///     걸려 잘리지 않고, 알약 왼쪽 끝과 함께 매끄럽게 밀려 나간다.
    /// - 오른쪽 날개(막대 + %)도 같은 방식으로 오른쪽 끝에 붙어 알약이 자라며 자연스럽게 드러난다.
    /// - 아이콘은 지연 없이 알약이 드러나는 순간 opacity/scale 전환만으로 부드럽게 켜진다.
    private var inlineBody: some View {
        HStack(spacing: 0) {
            // 왼쪽 날개 — 아이콘은 항상 알약 왼쪽 끝 + 14pt, 세로 가운데.
            Image(systemName: iconName)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.96))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22, height: metrics.notchHeight, alignment: .leading)
                .padding(.leading, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            Color.clear
                .frame(width: metrics.notchWidth, height: 1)

            HStack(spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.24))
                            .frame(height: NotchGeometry.hudInlineBarHeight)
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.96))
                            .frame(width: max(NotchGeometry.hudInlineBarHeight, geo.size.width * fraction),
                                   height: NotchGeometry.hudInlineBarHeight)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                .frame(height: NotchGeometry.hudInlineBarHeight)

                if showPercent {
                    percentText
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
            }
            .padding(.leading, showPercent ? 2 : 8)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // v2.6.1 — 인라인 HUD 막대도 같은 초고속 스프링.
        .animation(NotchMotion.hudBar, value: toast.level)
    }
}

/// 에어팟·블루투스 오디오 연결: 왼쪽 SF Symbol + 펄스 링, 오른쪽 기기 이름 + "연결됨".
struct DeviceConnectNotchView: View {
    let notice: DeviceConnectNotice
    let metrics: NotchMetrics

    private var width: CGFloat {
        max(metrics.compactWidth, metrics.notchWidth + NotchGeometry.deviceLeftWingWidth + NotchGeometry.deviceRightWingWidth)
    }

    var body: some View {
        HStack(spacing: 0) {
            // v2.4.3 — 펄스 링까지 노치 높이 안에 딱 맞춰 위·아래로 잘리지 않게 하고,
            // 왼쪽 아이콘은 노치 높이의 세로 가운데에 둔다.
            ZStack {
                ConnectPulseRing(maxDiameter: max(20, metrics.notchHeight - 2))
                Image(systemName: notice.symbol)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: NotchGeometry.deviceLeftWingWidth, height: metrics.notchHeight, alignment: .center)

            Spacer(minLength: 0)

            // v2.4.3 — 기기 이름 + "연결됨"을 노치 높이 안에서 세로 가운데 정렬하고
            // 오른쪽 모서리에서 14pt 띄워, 타이틀이 위 베젤·노치에 붙지 않고 둥근 모서리도 침범하지 않는다.
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.deviceName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("연결됨")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
            }
            .frame(width: NotchGeometry.deviceRightWingWidth - 14, height: metrics.notchHeight, alignment: .trailing)
            .padding(.trailing, 14)
        }
        .frame(width: width, height: metrics.notchHeight)
    }
}

/// 기기 연결 순간 아이콘 주위로 퍼지는 은은한 흰색 펄스 링.
/// v2.4.3 — 링이 알약(노치 높이) 밖으로 넘치지 않도록 `maxDiameter` 안에서만 커진다.
struct ConnectPulseRing: View {
    /// 펄스 링이 커져도 벗어나지 않는 최대 지름(pt).
    var maxDiameter: CGFloat = 30
    private let baseDiameter: CGFloat = 22

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let maxScale = max(1.0, maxDiameter / baseDiameter)
            ZStack {
                ForEach(0..<2, id: \.self) { i in
                    let phase = (t * 0.85 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0)
                    Circle()
                        .stroke(Color.white.opacity((1.0 - phase) * 0.42), lineWidth: 1.2)
                        .frame(width: baseDiameter, height: baseDiameter)
                        .scaleEffect(1.0 + CGFloat(phase) * (maxScale - 1.0))
                }
            }
        }
        .frame(width: maxDiameter, height: maxDiameter)
    }
}

/// 충전 시작: 왼쪽 "충전 중", 오른쪽 배터리 % + 미니 충전 링(채워지는 원 + 번개).
struct ChargingNotchView: View {
    let notice: ChargingNotice
    let metrics: NotchMetrics

    private var width: CGFloat {
        max(metrics.compactWidth, metrics.notchWidth + NotchGeometry.chargingLeftWingWidth + NotchGeometry.chargingRightWingWidth)
    }

    private var fraction: CGFloat {
        CGFloat(min(100, max(0, notice.percent))) / 100.0
    }

    var body: some View {
        HStack(spacing: 0) {
            // v2.4.3 — 기기 연결 배너와 같은 세로 가운데 정렬·11.5pt 타이포·16pt 둥근 모서리.
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                Text("충전 중")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(width: NotchGeometry.chargingLeftWingWidth, height: metrics.notchHeight, alignment: .center)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text("\(notice.percent)%")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.22), lineWidth: 2.2)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.35), value: notice.percent)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 17, height: 17)
            }
            .frame(width: NotchGeometry.chargingRightWingWidth - 14, height: metrics.notchHeight, alignment: .trailing)
            .padding(.trailing, 14)
        }
        .frame(width: width, height: metrics.notchHeight)
    }
}

// MARK: - 가사 한 줄 알약

/// 노치 바로 아래에 뜨는 1줄 가사 알약 (부드러운 크로스페이드).
struct LyricBarView: View {
    let text: String
    let width: CGFloat

    var body: some View {
        ZStack {
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 14)
                .frame(width: width, height: 28, alignment: .center)
                .id(text)
                .transition(.opacity)
        }
        .frame(width: width, height: 28)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.92))
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
                )
        )
        .clipShape(Capsule(style: .continuous))
        .animation(.easeInOut(duration: 0.30), value: text)
    }
}
