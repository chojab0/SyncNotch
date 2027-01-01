import SwiftUI
import AppKit
import Combine

/// 펼친 노치 내용: 아이폰 다이나믹 아일랜드 Now Playing 카드 레이아웃.
struct NotchExpandedView: View {
    @ObservedObject var controller: NotchController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var spectrum: SpectrumEngine
    let palette: NotchPalette
    let metrics: NotchMetrics

    private var panelContentHeight: CGFloat {
        metrics.panelHeight + (controller.lyricExtraInPanel ? Constants.panelLyricExtra : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: metrics.hasNotch ? metrics.notchHeight : 8)
            NowPlayingIslandView(engine: engine, spectrum: spectrum, palette: palette,
                                 showSpectrum: settings.spectrumEnabled,
                                 showLyric: settings.showLyricBar && !engine.barText.isEmpty)
                .frame(height: max(60, panelContentHeight - 14))
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .padding(.bottom, 12)
        }
        .frame(width: metrics.expandedWidth, alignment: .top)
    }
}

struct NowPlayingIslandView: View {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var spectrum: SpectrumEngine
    let palette: NotchPalette
    let showSpectrum: Bool
    let showLyric: Bool

    @State private var dragValue: Double? = nil
    @State private var starPulse = false
    @State private var prevNudge = false
    @State private var nextNudge = false
    // 3D 앨범 아트 플립 (곡이 바뀌면 Y축으로 0°→90° 회전 → 이미지 교체 → -90°→0°)
    @State private var displayedArt: NSImage? = nil
    @State private var displayedKey: String = ""
    @State private var flipAngle: Double = 0
    @State private var flipInProgress = false
    @State private var artworkTask: Task<Void, Never>? = nil

    private var duration: Double { max(engine.snapshot.duration, 0.01) }
    private var displayPos: Double { min(max(dragValue ?? engine.position, 0), duration) }
    private var remaining: Double { max(0, engine.snapshot.duration - displayPos) }

    var body: some View {
        VStack(spacing: 0) {
            topRow
            Spacer(minLength: 8)
            progressRow
            Spacer(minLength: 8)
            controlsRow
            if showLyric && !engine.barText.isEmpty {
                lyricRow.padding(.top, 8)
            }
        }
        .onAppear {
            displayedArt = engine.artwork
            displayedKey = engine.snapshot.trackKey
        }
        .onReceive(engine.$artwork.receive(on: RunLoop.main)) { _ in syncArtwork() }
        .onReceive(engine.$snapshot.receive(on: RunLoop.main)) { _ in syncArtwork() }
    }

    /// 곡(트랙 키)이 바뀌면 앨범 아트를 3D로 뒤집으며 교체한다.
    private func syncArtwork() {
        guard !flipInProgress else { return }
        let key = engine.snapshot.trackKey
        if key.isEmpty {
            artworkTask?.cancel()
            artworkTask = nil
            displayedKey = ""
            displayedArt = nil
            flipAngle = 0
            return
        }
        if key == displayedKey {
            // 같은 곡 안에서 앨범 아트가 늦게 도착/교체된 경우는 뒤집기 없이 바로 반영
            if let art = engine.artwork, displayedArt !== art { displayedArt = art }
            return
        }
        if let art = engine.artwork {
            artworkTask?.cancel()
            artworkTask = nil
            performFlip(to: art, key: key)
        } else if artworkTask == nil {
            // 새 곡의 앨범 아트를 불러오는 동안 잠시 기다렷다가, 그래도 없으면 빈 커버로 뒤집는다.
            artworkTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                artworkTask = nil
                if engine.snapshot.trackKey == key, engine.artwork == nil, displayedKey != key {
                    performFlip(to: nil, key: key)
                }
            }
        }
    }

    private func performFlip(to art: NSImage?, key: String) {
        guard !flipInProgress else { return }
        flipInProgress = true
        artworkTask?.cancel()
        artworkTask = nil
        withAnimation(.easeIn(duration: 0.15)) {
            flipAngle = 90
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            // 90°로 완전히 선 시점에 이미지를 바꿔서, 뒷면(거울상)이 보이지 않게 한다.
            displayedArt = art
            displayedKey = key
            flipAngle = -90
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                    flipAngle = 0
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    flipInProgress = false
                    syncArtwork()
                }
            }
        }
    }

    // MARK: - Top row: 앨범 아트 + 제목/아티스트 + 6캡슐 스펙트럼

    private var topRow: some View {
        HStack(alignment: .center, spacing: 12) {
            artwork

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

            Group {
                if showSpectrum {
                    SpectrumView(bars: spectrum.bars, palette: palette, barWidth: 2, spacing: 4, maxHeight: 32, minHeight: 5)
                        .opacity(engine.hasTrack ? 1.0 : 0.4)
                } else {
                    Color.clear
                }
            }
            .frame(width: 36, height: 32)
        }
        .frame(height: 56)
    }

    private var artwork: some View {
        ZStack {
            if let img = displayedArt {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.07)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 56, height: 56)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                    )
            }
        }
        .frame(width: 56, height: 56)
        .rotation3DEffect(.degrees(flipAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
    }

    // MARK: - Middle row: 경과 · 두꺼운 캡슐 진행 막대 · 남은 시간

    private var progressRow: some View {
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

    // MARK: - Bottom row: 5개 SF Symbols (star · backward · play/pause · forward · airplayaudio)

    private var controlsRow: some View {
        HStack(spacing: 0) {
            Button(action: loveTapped) {
                Image(systemName: engine.isLoved ? "star.fill" : "star")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(engine.isLoved ? Color(hexValue: 0xFFD60A) : Color(white: 0.56))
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
        .frame(height: 38)
    }

    // MARK: - Lyric line (실제 Enhanced LRC 단어 타임스탬프가 있으면 단어별 강조)

    @ViewBuilder private var lyricRow: some View {
        Group {
            if let line = engine.currentLine, let words = line.words, !words.isEmpty {
                WordHighlightLine(words: words, time: engine.position,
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
