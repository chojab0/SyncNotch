import SwiftUI
import AppKit
import Combine

/// 펼친 노치 내용: 아이폰 다이나믹 아일랜드 Now Playing 카드 레이아웃 + v2.5.0 타이머 탭.
struct NotchExpandedView: View {
    @ObservedObject var controller: NotchController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    /// v2.6.4 — 펼친 카드는 스펙트럼을 직접 그리지 않는다(자식에게 넘기던 것도 제거) → 20Hz 재계산 방지.
    let spectrum: SpectrumEngine
    @ObservedObject var timer: BuiltInTimerStore
    @ObservedObject var clockApp: ClockAppMonitor
    let palette: NotchPalette
    let metrics: NotchMetrics

    private var panelContentHeight: CGFloat {
        metrics.panelHeight + (controller.lyricExtraInPanel ? Constants.panelLyricExtra : 0)
    }

    /// v2.5.0 — 상단 탭 줄 높이. 노치 기기는 노치 좌우 날개 안에, 노치 없는 기기는 따로 한 줄을 쓴다.
    private var headerHeight: CGFloat {
        metrics.hasNotch ? metrics.notchHeight : 26
    }

    var body: some View {
        VStack(spacing: 0) {
            // v2.5.0 — 왼쪽 날개의 음악 ↔ 타이머 탭 전환 (아이콘 2개)
            HStack(spacing: 0) {
                ExpandedTabSwitcher(selected: controller.expandedTab) { tab in
                    controller.selectExpandedTab(tab)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, metrics.hasNotch ? 16 : 18)
            .frame(height: headerHeight, alignment: .center)

            Group {
                if controller.expandedTab == .timer {
                    // v2.6.0 — 타이머 눈금자 드래그 중에는 마우스가 노치 밖으로 나가도 접히지 않는 가드.
                    TimerExpandedIslandView(timer: timer, clockApp: clockApp, onDragActive: { active in
                        controller.setDragGuard(active)
                    })
                } else {
                    NowPlayingIslandView(engine: engine, palette: palette,
                                         showLyric: settings.showLyricBar && !engine.barText.isEmpty)
                }
            }
            .frame(height: max(60, panelContentHeight - (metrics.hasNotch ? 0 : 26) - Constants.expandedTopPadding - Constants.expandedBottomPadding))
            .padding(.horizontal, 20)
            .padding(.top, Constants.expandedTopPadding)
            .padding(.bottom, Constants.expandedBottomPadding)
        }
        .frame(width: metrics.expandedWidth, alignment: .top)
    }
}

struct NowPlayingIslandView: View {
    @ObservedObject var engine: PlayerEngine
    let palette: NotchPalette
    let showLyric: Bool

    @State private var starPulse = false
    @State private var prevNudge = false
    @State private var nextNudge = false

    private var duration: Double { max(engine.snapshot.duration, 0.01) }

    var body: some View {
        // v2.3.3: 세로 여백을 조여 다이나믹 아일랜드 비례로 — 아트↔재생바·재생바↔버튼 사이 최소 간격을 4pt로 줄이고
        // 남는 높이는 두 Spacer가 반으로 나눠 갖는다(카드 높이를 16pt 줄였어도 숨 쉴 틈은 유지).
        // v2.6.4 — 20fps 위치는 진행 막대·가사 줄 두 리프 뷰만 각자 `PlaybackClock`을 구독해 갱신한다.
        // (펼친 카드는 접혀 있어도 항상 마운트돼 있어, 전체가 20Hz로 다시 계산되던 비용을 없앤다)
        VStack(spacing: 0) {
            topRow
            Spacer(minLength: 4)
            IslandProgressRow(engine: engine, clock: engine.clock, duration: duration)
            Spacer(minLength: 4)
            controlsRow
            if showLyric && !engine.barText.isEmpty {
                IslandLyricLine(engine: engine, clock: engine.clock).padding(.top, 6)
            }
        }
    }

    // MARK: - Top row: (모핑 아트·스펙트럼 자리) + 제목/아티스트

    private var topRow: some View {
        HStack(alignment: .center, spacing: 12) {
            // 앨범 아트는 MorphArtworkView가 이 자리(56×56)로 직접 모핑해 온다 — 여기서는 레이아웃 자리만 잡는다.
            Color.clear.frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text(engine.displayTitle)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(engine.hasTrack ? 1.0 : 0.78))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(engine.displayArtist)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color(white: 0.56))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 6바 스펙트럼은 MorphSpectrumView가 이 자리(36×32 슬롯)로 직접 모핑해 온다.
            Color.clear.frame(width: 36, height: 32)
        }
        .frame(height: 56)
    }

    // MARK: - Bottom row: 5개 SF Symbols (star · backward · play/pause · forward · airplayaudio)

    private var controlsRow: some View {
        HStack(spacing: 0) {
            Button(action: loveTapped) {
                Image(systemName: engine.isLoved ? "star.fill" : "star")
                    .font(.system(size: 18, weight: .semibold))
                    // v2.7.0 — 다이나믹 아일랜드 모노크롬 컨트롤처럼: 활성이면 순수 흰색, 아니면 옅은 흰색.
                    .foregroundStyle(engine.isLoved ? Color.white : Color.white.opacity(0.55))
                    .scaleEffect(starPulse ? 1.28 : 1.0)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 38, height: 36)
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 40))
            .frame(maxWidth: .infinity, alignment: .center)

            Button(action: prevTapped) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: prevNudge ? -3 : 0)
                    .frame(width: 38, height: 36)
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 44))
            .frame(maxWidth: .infinity, alignment: .center)

            Button(action: { engine.togglePlayPause() }) {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 40, height: 36)
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 48))
            .frame(maxWidth: .infinity, alignment: .center)

            Button(action: nextTapped) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: nextNudge ? 3 : 0)
                    .frame(width: 38, height: 36)
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 44))
            .frame(maxWidth: .infinity, alignment: .center)

            Button(action: openSoundSettings) {
                Image(systemName: "airplayaudio")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color(white: 0.56))
                    .frame(width: 38, height: 36)
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 40))
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(height: 36)
    }

    // MARK: - Actions

    private func loveTapped() {
        engine.toggleLoved()
        withAnimation(.spring(response: 0.24, dampingFraction: 0.5)) {
            starPulse = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.6)) {
                starPulse = false
            }
        }
    }

    private func prevTapped() {
        engine.previousTrack()
        withAnimation(.easeOut(duration: 0.12)) {
            prevNudge = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
                prevNudge = false
            }
        }
    }

    private func nextTapped() {
        engine.nextTrack()
        withAnimation(.easeOut(duration: 0.12)) {
            nextNudge = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
                nextNudge = false
            }
        }
    }

    private func openSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Enhanced LRC 단어 타임스탬프로 실제로 채워지는 가사 한 줄.
struct WordHighlightLine: View {
    let words: [LyricWord]
    let time: Double
    let font: Font
    var activeOpacity: Double = 0.95

    var body: some View {
        let activeCount = LyricTimeline.activeWordCount(words: words, at: time)
        HStack(spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { pair in
                Text(pair.element.text)
                    .font(font)
                    .foregroundStyle(Color.white.opacity(pair.offset < activeCount ? activeOpacity : 0.30))
            }
        }
        .lineLimit(1)
        .animation(.easeOut(duration: 0.16), value: activeCount)
    }
}

// MARK: - v2.6.4 20fps 위치를 각자 구독하는 리프 뷰 (진행 막대 · 가사 줄)

/// 펼친 카드의 진행 막대 — `PlaybackClock`만 구독해 접힌 동안에도 도는 20fps 재계산을 이 작은 뷰에 가둔다.
private struct IslandProgressRow: View {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var clock: PlaybackClock
    let duration: Double

    @State private var dragValue: Double? = nil

    private var displayPos: Double { min(max(dragValue ?? clock.position, 0), duration) }
    private var remaining: Double { max(0, duration - displayPos) }

    var body: some View {
        HStack(spacing: 10) {
            Text(formatClock(displayPos))
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(white: 0.58))
                .frame(width: 36, alignment: .leading)

            NotchSlider(
                value: displayPos,
                range: 0...duration,
                trackHeight: 6.5,
                fillColor: Color.white.opacity(0.58),
                trackColor: Color.white.opacity(0.22),
                timeTooltip: true,
                onChanged: { v in
                    dragValue = v
                },
                onEditingChanged: { editing in
                    if !editing {
                        if let v = dragValue {
                            engine.seek(to: v)
                        }
                        dragValue = nil
                    }
                }
            )
            .frame(maxWidth: .infinity)

            Text("-\(formatClock(remaining))")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(white: 0.58))
                .frame(width: 42, alignment: .trailing)
        }
        .frame(height: 18)
    }
}

/// 펼친 카드의 가사 한 줄 — 단어 타임스탬프가 있으면 `PlaybackClock.lyricPosition`으로 단어별 강조.
private struct IslandLyricLine: View {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        Group {
            if let line = engine.currentLine, let words = line.words, !words.isEmpty {
                WordHighlightLine(words: words, time: clock.lyricPosition,
                                  font: .system(size: 12.5, weight: .semibold), activeOpacity: 0.95)
            } else {
                ZStack {
                    Text(engine.barText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .id(engine.barText)
                        .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.30), value: engine.barText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .frame(height: 16)
        .clipped()
    }
}
