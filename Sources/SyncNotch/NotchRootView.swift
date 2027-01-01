import SwiftUI
import AppKit

/// 노치 패널 창의 루트 뷰: 잠금 화면 연출 / 접힌 노치 / 펼친 다이나믹 아일랜드.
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

    private var normalLayer: some View {
        let m = controller.metrics
        let expanded = controller.expanded
        let extra = controller.lyricExtraInPanel
        let shapeW: CGFloat = expanded ? m.expandedWidth : m.compactWidth
        let shapeH: CGFloat = expanded ? NotchGeometry.expandedShapeHeight(m, lyricExtra: extra) : m.notchHeight

        return ZStack(alignment: .top) {
            Group {
                if expanded {
                    ExpandedNotchShape(bottomRadius: m.hasNotch ? 32 : 26, roundTop: !m.hasNotch)
                } else {
                    CompactNotchShape(bottomRadius: m.hasNotch ? 12 : m.notchHeight / 2, roundTop: !m.hasNotch)
                }
            }
            .fill(Color.black)
            .frame(width: shapeW, height: shapeH)
            .shadow(color: expanded ? Color.black.opacity(0.55) : Color.clear, radius: 26, x: 0, y: 14)
            .animation(.spring(response: 0.40, dampingFraction: 0.82), value: shapeH)

            if !expanded {
                VStack(spacing: 6) {
                    CompactBarView(engine: engine, settings: settings, spectrum: spectrum, palette: palette, metrics: m)
                    if controller.lyricBarVisible {
                        LyricBarView(text: engine.barText, width: max(120, m.compactWidth - 8))
                            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                    }
                }
                .frame(width: m.compactWidth, alignment: .top)
                .transition(.opacity)
            }

            if expanded {
                NotchExpandedView(controller: controller, settings: settings, engine: engine,
                                  spectrum: spectrum, palette: palette, metrics: m)
                    .frame(width: m.expandedWidth, height: shapeH, alignment: .top)
                    .transition(
                        .asymmetric(
                            insertion: .opacity
                                .combined(with: .scale(scale: 0.94, anchor: .top))
                                .combined(with: .modifier(active: BlurTransitionModifier(radius: 6),
                                                          identity: BlurTransitionModifier(radius: 0))),
                            removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
                        )
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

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
                    SpectrumView(bars: spectrum.bars, palette: palette, barWidth: 2.5, spacing: 2, maxHeight: 17, minHeight: 3)
                        .opacity(engine.isPlaying ? 1.0 : 0.45)
                }
            }
            .frame(width: metrics.wingWidth, height: metrics.notchHeight)
        }
        .frame(width: metrics.compactWidth, height: metrics.notchHeight)
    }
}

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
