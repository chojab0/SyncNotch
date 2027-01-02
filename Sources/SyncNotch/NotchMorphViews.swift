import SwiftUI
import AppKit
import Combine

/// 접힘 ↔ 펼침을 하나의 지속 뷰로 오가며 실제로 이동·확대/축소되는 상단 요소(앨범 아트 + 6바 스펙트럼).
/// `if expanded { ... } else { ... }`로 뷰를 갈아 끼우지 않고, 같은 뷰의 프레임·위치·모서리만
/// 알약 모핑 스프링과 같은 애니메이션으로 보간한다. 그래서 접힐 때 아트·스펙트럼이 뚝 꺼지지 않고
/// 56pt → 22pt, 오른쪽 32pt → 16pt로 실제로 작아지며 제자리로 돌아온다.
struct MorphingTopRowView: View {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var settings: SettingsStore
    @ObservedObject var spectrum: SpectrumEngine
    let palette: NotchPalette
    let metrics: NotchMetrics
    let expanded: Bool

    private var spectrumOpacity: Double {
        guard settings.spectrumEnabled else { return 0 }
        if expanded {
            return engine.hasTrack ? 1.0 : 0.4
        }
        return engine.hasTrack ? (engine.isPlaying ? 1.0 : 0.45) : 0.0
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            MorphArtworkView(engine: engine, palette: palette, metrics: metrics, expanded: expanded,
                             animatedArtworkEnabled: settings.animatedArtworkEnabled)
            if settings.spectrumEnabled {
                MorphSpectrumView(bars: spectrum.bars, palette: palette, metrics: metrics, expanded: expanded)
                    .opacity(spectrumOpacity)
            }
        }
    }
}

/// 단일 지속 앨범 아트 뷰: 접힌 노치 왼쪽 22pt ↔ 펼친 카드 왼쪽 위 56pt.
/// 크기·위치·모서리 반경이 알약 모핑과 함께 연속으로 보간된다.
struct MorphArtworkView: View {
    @ObservedObject var engine: PlayerEngine
    let palette: NotchPalette
    let metrics: NotchMetrics
    let expanded: Bool
    /// v2.6.3 — 펼친 노치에서 Apple Music 움직이는 앨범 표지(editorialVideo)를 보여 줄지.
    var animatedArtworkEnabled: Bool = true

    // 3D 앨범 아트 플립 (곡이 바뀌면 Y축으로 0°→90° 회전 → 이미지 교체 → -90°→0°)
    @State private var displayedArt: NSImage? = nil
    @State private var displayedKey: String = ""
    @State private var flipAngle: Double = 0
    @State private var flipInProgress = false
    @State private var artworkTask: Task<Void, Never>? = nil

    private var size: CGFloat { expanded ? 56 : 22 }
    private var cornerRadius: CGFloat { expanded ? 12 : 6 }
    private var noteSize: CGFloat { expanded ? 20 : (engine.hasTrack ? 10 : 11) }

    /// 알약 좌표계(왼쪽 위가 원점)에서의 아트 중심.
    private var center: CGPoint {
        if expanded {
            // 펼친 카드: 왼쪽 패딩 20pt + 56pt 아트의 중심. 세로는 하드웨어 노치 + 상단 여백(NotchExpandedView와 같은 값) + 절반.
            return CGPoint(x: 20 + size / 2, y: metrics.notchHeight + Constants.expandedTopPadding + size / 2)
        }
        return CGPoint(x: metrics.wingWidth / 2, y: metrics.notchHeight / 2)
    }

    var body: some View {
        artworkBody
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .rotation3DEffect(.degrees(flipAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
            .frame(width: size, height: size)
            .position(x: center.x, y: center.y)
            .onAppear {
                displayedArt = engine.artwork
                displayedKey = engine.snapshot.trackKey
            }
            .onReceive(engine.$artwork.receive(on: RunLoop.main)) { _ in syncArtwork() }
            .onReceive(engine.$snapshot.receive(on: RunLoop.main)) { _ in syncArtwork() }
    }

    @ViewBuilder private var artworkBody: some View {
        if let img = displayedArt {
            ZStack {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                // v2.6.3 — 펼친 노치에서만 움직이는 앨범 표지(접힌 22pt 날개에서는 정적 표지 · 조회도 쉬어 간다).
                AnimatedArtworkOverlay(
                    title: engine.snapshot.name,
                    artist: engine.snapshot.artist,
                    album: engine.snapshot.album,
                    isPlaying: engine.isPlaying,
                    isActive: expanded,
                    enabled: animatedArtworkEnabled
                )
                .frame(width: size, height: size)
            }
        } else if expanded || engine.hasTrack {
            ZStack {
                LinearGradient(colors: [palette.topColor.opacity(0.6), palette.bottomColor.opacity(0.4)],
                               startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note")
                    .font(.system(size: noteSize, weight: .semibold))
                    .foregroundStyle(.white.opacity(expanded ? 0.45 : 0.85))
            }
            .frame(width: size, height: size)
        } else {
            ZStack {
                Color.clear
                Image(systemName: "music.note")
                    .font(.system(size: noteSize, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.30))
            }
            .frame(width: size, height: size)
        }
    }

    // MARK: - 곡이 바뀔 때 3D 플립으로 아트 교체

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
            // 새 곡의 앨범 아트를 불러오는 동안 잠시 기다렸다가, 그래도 없으면 빈 커버로 뒤집는다.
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
}

/// 단일 지속 6바 스펙트럼 뷰: 접힌 노치 오른쪽(1.5pt 바 · 16pt 높이) ↔ 펼친 카드 오른쪽 위(2pt 바 · 32pt 높이).
/// 바 두께·간격·높이와 중심 위치가 알약 모핑과 함께 연속으로 보간된다.
struct MorphSpectrumView: View {
    let bars: [Double]
    let palette: NotchPalette
    let metrics: NotchMetrics
    let expanded: Bool

    private var barWidth: CGFloat { expanded ? 2 : 1.5 }
    private var spacing: CGFloat { expanded ? 4 : 2.5 }
    private var maxHeight: CGFloat { expanded ? 32 : 16 }
    private var minHeight: CGFloat { expanded ? 5 : 2.5 }
    private var totalWidth: CGFloat { 6 * barWidth + 5 * spacing }

    private var center: CGPoint {
        if expanded {
            // 펼친 카드: 오른쪽 패딩 20pt + 36pt 스펙트럼 슬롯의 중심, 상단 행(높이 56pt) 수직 중앙
            return CGPoint(x: metrics.expandedWidth - 20 - 18,
                           y: metrics.notchHeight + Constants.expandedTopPadding + 28)
        }
        // 접힘: 오른쪽 날개(wingWidth) 중앙
        return CGPoint(x: metrics.compactWidth - metrics.wingWidth / 2,
                       y: metrics.notchHeight / 2)
    }

    var body: some View {
        SpectrumView(bars: bars, palette: palette, barWidth: barWidth, spacing: spacing,
                     maxHeight: maxHeight, minHeight: minHeight)
            .frame(width: totalWidth, height: maxHeight)
            .position(x: center.x, y: center.y)
    }
}
