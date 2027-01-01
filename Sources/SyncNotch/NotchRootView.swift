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
            if controller.windowMode == .lock, let pres = locks.presentation {
                LockScreenNotchView(presentation: pres, metrics: controller.metrics, palette: palette)
                    .frame(width: controller.metrics.compactWidth, height: controller.metrics.notchHeight, alignment: .top)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if controller.windowMode == .normal {
                normalLayer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - 일반(접힘 / 펼침 / 보조 알약)

    private var normalLayer: some View {
        let m = controller.metrics
        let expanded = controller.expanded
        let extra = controller.lyricExtraInPanel
        let aux: PillAux? = expanded ? nil : controller.aux
        let width: CGFloat = expanded ? m.expandedWidth : NotchGeometry.auxPillWidth(m, aux: aux)
        let height: CGFloat = expanded
            ? NotchGeometry.expandedShapeHeight(m, lyricExtra: extra)
            : m.notchHeight
        let radius: CGFloat = expanded ? (m.hasNotch ? 32 : 26) : (m.hasNotch ? 12 : m.notchHeight / 2)
        let shape = CompactNotchShape(bottomRadius: radius, roundTop: !m.hasNotch)
        let layout = PillLayout(width: width, height: height, radius: radius)
        let showLyric = !expanded && aux == nil && controller.lyricBarVisible

        return ZStack(alignment: .top) {
            // 검은 알약 + 내용: 같은 마스크 모양으로 잘려서 순수 기하학(width·height·radius)으로만 모핑한다.
            // (페이드/블러 전환 없음 — 내용은 즉시 보이고 알약 껍데기가 자라며 드러난다)
            ZStack(alignment: .top) {
                shape
                    .fill(Color.black)
                    .frame(width: width, height: height)
                    .shadow(color: expanded ? Color.black.opacity(0.55) : Color.clear,
                            radius: expanded ? 26 : 0, x: 0, y: expanded ? 14 : 0)

                if expanded {
                    NotchExpandedView(controller: controller, settings: settings, engine: engine,
                                      spectrum: spectrum, palette: palette, metrics: m)
                        .frame(width: m.expandedWidth, height: height, alignment: .top)
                        .transition(.asymmetric(insertion: .scale(scale: 0.96, anchor: .top), removal: .identity))
                } else if let aux = aux {
                    AuxNotchView(aux: aux, metrics: m)
                        .frame(width: width, height: height, alignment: .top)
                        .transition(.identity)
                } else {
                    CompactBarView(engine: engine, settings: settings, spectrum: spectrum, palette: palette, metrics: m)
                        .frame(width: m.compactWidth, height: m.notchHeight, alignment: .top)
                        .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
        // 펼칠 때만 살짝 탄성 스프링, 접힐 때는 오버슈트 없는 크리티컬 댐핑(실제 노치가 드러나지 않게).
        .animation(expanded ? .spring(response: 0.40, dampingFraction: 0.80)
                            : .spring(response: 0.32, dampingFraction: 1.0),
                   value: layout)
    }
}

private struct PillLayout: Equatable {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat
}

// MARK: - 접힌 노치

/// 접힌 노치의 왼쪽(앨범 아트 썸네일) + 오른쪽(작은 스펙트럼).
struct CompactBarView: View {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var settings: SettingsStore
    @ObservedObject var spectrum: SpectrumEngine
    let palette: NotchPalette
    let metrics: NotchMetrics

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                if let art = engine.artwork {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 22, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else if engine.hasTrack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [palette.topColor.opacity(0.6), palette.bottomColor.opacity(0.4)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        )
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.30))
                }
            }
            .frame(width: metrics.wingWidth, height: metrics.notchHeight)

            Spacer(minLength: 0)

            ZStack {
                if engine.hasTrack && settings.spectrumEnabled {
                    SpectrumView(bars: spectrum.bars, palette: palette, barWidth: 1.5, spacing: 2.5, maxHeight: 16, minHeight: 2.5)
                        .opacity(engine.isPlaying ? 1.0 : 0.45)
                }
            }
            .frame(width: metrics.wingWidth, height: metrics.notchHeight)
        }
        .frame(width: metrics.compactWidth, height: metrics.notchHeight)
    }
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

/// 음량·밝기 HUD: 노치 왼쪽에 아이콘, 오른쪽에 매끄러운 캡슐 막대 + 숫자 %.
struct HudNotchView: View {
    let toast: HUDToast
    let metrics: NotchMetrics

    private var width: CGFloat {
        max(metrics.compactWidth, metrics.notchWidth + NotchGeometry.hudWingWidth * 2)
    }

    private var fraction: CGFloat {
        CGFloat(min(100, max(0, toast.value)) / 100.0)
    }

    private var iconName: String {
        switch toast.kind {
        case .volume: return "speaker.wave.2.fill"
        case .muted: return "speaker.slash.fill"
        case .brightness: return "sun.max.fill"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: iconName)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .frame(width: NotchGeometry.hudWingWidth, height: metrics.notchHeight)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.24))
                            .frame(height: 5)
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.95))
                            .frame(width: max(5, geo.size.width * fraction), height: 5)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(width: 46, height: 12)

                Text("\(Int(toast.value.rounded()))%")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(width: 30, alignment: .trailing)
            }
            .frame(width: NotchGeometry.hudWingWidth, height: metrics.notchHeight)
        }
        .frame(width: width, height: metrics.notchHeight)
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
