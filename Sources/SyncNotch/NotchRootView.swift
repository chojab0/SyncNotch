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
    @ObservedObject var spectrum: SpectrumEngine

    private var palette: NotchPalette {
        resolvedPalette(settings: settings, engine: engine)
    }

    var body: some View {
        ZStack(alignment: .top) {
            // 항상 마운트된 하나의 지속 알약(접힘 ↔ 펼침 ↔ HUD·연결·충전) — 잠금 중에도 그대로 살아 있다.
            // 잠금 → 해제 → 컴팩트로 갈 때 창·알약·뷰를 새로 만들거나 바꿔 끼우지 않는다.
            normalLayer

            // 잠금 연출은 같은 알약 위에 아이콘만 얹는다(알약 배경은 normalLayer의 검은 알약 하나뿐).
            if let pres = activeLockPresentation {
                LockScreenNotchView(presentation: pres, metrics: controller.metrics, palette: palette)
                    .frame(width: controller.metrics.compactWidth, height: controller.metrics.notchHeight, alignment: .top)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 지금 잠금 연출을 보여야 하는지 (잠금 또는 미리보기 · 해제 모핑 포함).
    private var activeLockPresentation: LockScreenManager.LockPresentation? {
        guard controller.windowMode == .lock else { return nil }
        return locks.presentation
    }

    // MARK: - 일반(접힘 / 펼침 / 보조 알약)

    private var normalLayer: some View {
        let m = controller.metrics
        let expanded = controller.expanded
        let extra = controller.lyricExtraInPanel
        let aux: PillAux? = expanded ? nil : controller.aux
        let lockPres = activeLockPresentation
        // v2.3: 해제 체크 플래시가 끝나면 날개를 모두 비운 맨 하드웨어 노치로 완전히 닫혔다가
        // (postUnlockClosed, 약 0.20초) 다시 라이브 액티비티로 스프링 열린다.
        let postUnlockClosed = lockPres?.stage == .postUnlockClosed
        let width: CGFloat = expanded ? m.expandedWidth
            : (postUnlockClosed ? m.notchWidth : NotchGeometry.auxPillWidth(m, aux: aux))
        let auxHeight = NotchGeometry.auxPillHeight(m, aux: aux)
        let height: CGFloat = expanded
            ? NotchGeometry.expandedShapeHeight(m, lyricExtra: extra)
            : auxHeight
        let radius: CGFloat = expanded ? (m.hasNotch ? 32 : 26)
            : (postUnlockClosed ? (m.hasNotch ? 12 : m.notchHeight / 2) : NotchGeometry.auxCornerRadius(m, aux: aux))
        let shape = CompactNotchShape(bottomRadius: radius, roundTop: !m.hasNotch)
        let layout = PillLayout(width: width, height: height, radius: radius)
        // 잠금 중(.locked/.unlocking/.flash/.postUnlockClosed)에는 컴팩트 내용을 숨긴다.
        // 해제 순간에는 작은 아트가 슬쩍 들어오지 않고, 맨 노치로 닫혔다가 다시 열리며 라이브 액티비티가 들어온다.
        let lockCovering = lockPres != nil && lockPres?.stage != .flash
        let unlockMorphing = lockPres?.stage == .flash
        let showLyric = !expanded && aux == nil && controller.lyricBarVisible && lockPres == nil
        let revealed = controller.auxRevealed
        // v2.3: 펼침이 시작되면 접힌 날개의 작은 앨범 아트·스펙트럼을 먼저 집어넣고(wingContentHidden),
        // 잠시 뒤 알약이 커지면서 큰 카드가 드러난다.
        let musicVisible = aux == nil && revealed && lockPres == nil && !controller.wingContentHidden

        return ZStack(alignment: .top) {
            // v2.3: 엣지 라이트가 켜져 있으면 검은 알약 바로 뒤에 노치 랩 글로우를 그린다.
            // (화면 네 변 글로우는 배경화면 레벨 창으로 내려갔고, 노치 둘레 림만 노치 패널 레벨에 남는다)
            if let glow = controller.edgeGlow, settings.edgeGlowEnabled, controller.windowMode == .normal, !lockCovering {
                NotchWrapGlow(glow: glow, width: width, height: height, radius: radius, roundTop: !m.hasNotch)
                    .transition(.identity)
            }

            // 검은 알약 + 내용: 같은 마스크 모양으로 잘려서 순수 기하학(width·height·radius)으로만 모핑한다.
            // (페이드/블러 전환 없음 — 내용은 즉시 보이고 알약 껍데기가 자라며 드러난다)
            ZStack(alignment: .topLeading) {
                shape
                    .fill(Color.black)
                    .frame(width: width, height: height)
                    .shadow(color: expanded ? Color.black.opacity(0.55) : Color.clear,
                            radius: expanded ? 26 : 0, x: 0, y: expanded ? 14 : 0)

                // 펼친 카드 내용은 항상 마운트한 채 알약 마스크로만 드러낸다.
                // (if expanded로 뷰를 갈아 끼우지 않아 접힐 때 내용이 뚝 끊기지 않는다)
                // v2.3: 펼칠 때만 순간적으로 3pt → 0pt 모션 블러(0.14초 ease-out)가 초점이 맞춰지듯 걷힌다.
                // 접힐 때의 블러는 항상 0pt — 흐릿한 잔상 없이 깔끔하게 닫힌다.
                NotchExpandedView(controller: controller, settings: settings, engine: engine,
                                  spectrum: spectrum, palette: palette, metrics: m)
                    .frame(width: m.expandedWidth, height: height, alignment: .top)
                    .blur(radius: controller.expandBlur)
                    .allowsHitTesting(expanded)

                // 앨범 아트·스펙트럼: 접힘 ↔ 펼침에서 같은 지속 뷰가 실제로 이동·확대/축소된다.
                // HUD(보조 알약) 전환·펼침 시작 시에는 opacity/scale로 먼저 쏙 접혔다가 다시 드러난다.
                MorphingTopRowView(engine: engine, settings: settings, spectrum: spectrum,
                                   palette: palette, metrics: m, expanded: expanded)
                    .opacity(musicVisible ? 1 : 0)
                    .scaleEffect(musicVisible ? 1 : 0.86)
                    .allowsHitTesting(false)
                    // 잠금 해제 → 컴팩트: 잠금 연출이 흰색으로 끝나는 순간 앨범 아트·스펙트럼이
                    // 접힘과 같은 스프링(NotchMotion.seamless)으로 미끄러져 들어온다.
                    // 펼침 시작(접힘 상태에서 날개 집어넣기)은 더 빠른 ease-in(0.075초)으로 쏙 사라진다.
                    .animation(unlockMorphing ? NotchMotion.seamless
                               : (musicVisible ? NotchMotion.expand
                                  : (expanded ? NotchMotion.collapse : NotchMotion.wingRecede)),
                               value: musicVisible)

                if let aux = aux {
                    AuxNotchView(aux: aux, metrics: m)
                        .frame(width: width, height: height, alignment: .top)
                        .opacity(revealed ? 1 : 0)
                        .scaleEffect(revealed ? 1 : 0.92)
                        .allowsHitTesting(false)
                        .animation(revealed ? NotchMotion.expand : NotchMotion.collapse,
                                   value: revealed)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .mask(alignment: .top) {
                shape
                    .fill(Color.white)
                    .frame(width: width, height: height)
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
        .animation(expanded ? NotchMotion.expand : NotchMotion.collapse,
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

    var body: some View {
        switch aux {
        case .hud(let toast):
            HudNotchView(toast: toast, metrics: metrics)
        case .device(let notice):
            DeviceConnectNotchView(notice: notice, metrics: metrics)
        case .charging(let notice):
            ChargingNotchView(notice: notice, metrics: metrics)
        }
    }
}

/// 음량·밝기 HUD (v2.3 · 초슬림 대칭 다이나믹 아일랜드):
/// - 총폭 `notchWidth + 96pt` (날개 48pt씩) — 메뉴 막대 아이콘 쪽으로 절대 넓어지지 않는다.
/// - 왼쪽 날개: 음량/밝기에 따라 바뀌는 선명한 SF Symbol (speaker.slash/wave.1/2/3 · sun.min/max)
/// - 오른쪽 날개: 고정폭(tabular) 숫자 % — 둥근 모서리 안에 넉넉히 들어간다.
/// - 하드웨어 노치 바로 아래: 알약 안쪽을 좌우 16pt 여백으로 가로지르는 슬림 캡슐 진행 막대.
struct HudNotchView: View {
    let toast: HUDToast
    let metrics: NotchMetrics

    private var width: CGFloat {
        max(metrics.compactWidth, metrics.notchWidth + NotchGeometry.hudWingWidth * 2)
    }

    private var height: CGFloat {
        metrics.notchHeight + NotchGeometry.hudExtraHeight
    }

    private var fraction: CGFloat {
        CGFloat(min(100, max(0, toast.value)) / 100.0)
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

    var body: some View {
        VStack(spacing: 0) {
            // 노치 좌우 날개 높이 영역: 왼쪽 아이콘 · 가운데 하드웨어 노치 자리 · 오른쪽 %
            HStack(spacing: 0) {
                Image(systemName: iconName)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: NotchGeometry.hudWingWidth, height: metrics.notchHeight)

                Color.clear
                    .frame(width: metrics.notchWidth, height: 1)

                Text("\(Int(toast.value.rounded()))%")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: NotchGeometry.hudWingWidth - percentTrailingPadding, alignment: .trailing)
                    .padding(.trailing, percentTrailingPadding)
                    .frame(height: metrics.notchHeight)
            }
            .frame(width: width, height: metrics.notchHeight)

            Spacer(minLength: 0)

            // 하드웨어 노치 바로 아래 — 알약 안쪽을 좌우 16pt 여백으로 가로지르는 캡슐 진행 막대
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
            .frame(width: width - NotchGeometry.hudBarSidePadding * 2, height: NotchGeometry.hudBarHeight)
            .padding(.bottom, 5)
        }
        .frame(width: width, height: height)
        .animation(.easeOut(duration: 0.12), value: toast.value)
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
            ZStack {
                ConnectPulseRing()
                Image(systemName: notice.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: NotchGeometry.deviceLeftWingWidth, height: metrics.notchHeight)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 1) {
                Text(notice.deviceName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("연결됨")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.58))
            }
            .padding(.leading, 4)
            .frame(width: NotchGeometry.deviceRightWingWidth, height: metrics.notchHeight, alignment: .leading)
        }
        .frame(width: width, height: metrics.notchHeight)
    }
}

/// 기기 연결 순간 아이콘 주위로 퍼지는 은은한 흰색 펄스 링.
struct ConnectPulseRing: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<2, id: \.self) { i in
                    let phase = (t * 0.85 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0)
                    Circle()
                        .stroke(Color.white.opacity((1.0 - phase) * 0.42), lineWidth: 1.2)
                        .frame(width: 22, height: 22)
                        .scaleEffect(1.0 + CGFloat(phase) * 0.85)
                }
            }
        }
        .frame(width: 38, height: 38)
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
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                Text("충전 중")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: NotchGeometry.chargingLeftWingWidth, height: metrics.notchHeight)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text("\(notice.percent)%")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.95))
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
            .frame(width: NotchGeometry.chargingRightWingWidth, height: metrics.notchHeight)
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
