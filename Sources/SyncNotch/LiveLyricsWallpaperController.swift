import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

/// 라이브 가사 카라오케 와이프(Enhanced LRC 단어 타임스탬프)용 재생 헤드(초).
/// 전체 화면 뷰가 아니라 **활성 줄 뷰 하나만** 이 값을 구독해 20fps 갱신이 화면 전체를 다시 그리지 않는다.
@MainActor
final class LiveLyricPlayhead: ObservableObject {
    @Published var position: Double = 0
}

/// 라이브 가사 바탕화면(“beatpaper” 느낌)의 화면 모델.
/// PlayerEngine의 20fps position 틱을 그대로 구독하지 않고, 가사 줄·트랙·재생 상태가
/// 실제로 바뀔 때만 @Published 값을 갱신해 전체 화면 SwiftUI가 불필요하게 다시 그려지지 않는다.
@MainActor
final class LiveLyricsWallpaperModel: ObservableObject {
    @Published var title: String = ""
    @Published var artist: String = ""
    @Published var hasTrack: Bool = false
    @Published var isPlaying: Bool = false
    @Published var lines: [LyricLine] = []
    @Published var activeIndex: Int? = nil
    @Published var artworkImage: NSImage? = nil
    @Published var ambientImage: NSImage? = nil
    var trackKey: String = ""
    /// 가사 싱크(오프셋 포함) 재생 위치 — 활성 줄 카라오케 와이프만 구독한다.
    let playhead = LiveLyricPlayhead()
}

/// 배경화면 바로 위·데스크톱 아이콘 바로 아래에 깔리는 클릭 통과 창.
final class LiveWallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 라이브 가사 바탕화면 창들을 화면마다 하나씩 관리한다 (기본 OFF).
/// - 다른 앱 창·데스크톱 아이콘을 가리지 않고 바탕화면 레벨에만 그린다.
/// - 잠금/화면 잠자기 중에는 숨기고, 끄거나 종료하면 모든 창을 닫는다. (바탕화면 설정 자체는 건드리지 않음)
@MainActor
final class LiveLyricsWallpaperController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var statusText = "꺼짐"

    let model = LiveLyricsWallpaperModel()

    private weak var engine: PlayerEngine?
    private var windows: [LiveWallpaperWindow] = []
    private var cancellables = Set<AnyCancellable>()
    private var enabled = false
    private var suspended = false
    private var ambientTask: Task<Void, Never>?
    private var ambientGeneration = 0
    private var lastAmbientKey = ""
    private var screenObserver: NSObjectProtocol?

    func configure(engine: PlayerEngine) {
        guard self.engine == nil else { return }
        self.engine = engine

        engine.$lyrics.receive(on: RunLoop.main).sink { [weak self] lines in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                // 빈/공백 가사 줄은 표시 목록에서 제외한다. (♪ 간주 줄은 LyricDisplayList가 진짜 긴 간주에만 넣어 준다)
                let cleaned = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                if self.model.lines != cleaned { self.model.lines = cleaned }
            }
        }.store(in: &cancellables)

        engine.$currentLineIndex.receive(on: RunLoop.main).sink { [weak self] idx in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.model.activeIndex != idx { self.model.activeIndex = idx }
            }
        }.store(in: &cancellables)

        // 카라오케 와이프용 재생 헤드 — 20fps 위치(가사 오프셋 포함)를 활성 줄 뷰에만 흘려보낸다.
        engine.$lyricPosition.receive(on: RunLoop.main).sink { [weak self] pos in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if abs(self.model.playhead.position - pos) > 0.0001 { self.model.playhead.position = pos }
            }
        }.store(in: &cancellables)

        engine.$snapshot.receive(on: RunLoop.main).sink { [weak self] snap in
            Task { @MainActor [weak self] in
                self?.apply(snap)
            }
        }.store(in: &cancellables)

        engine.$artwork.receive(on: RunLoop.main).sink { [weak self] art in
            Task { @MainActor [weak self] in
                self?.applyArtwork(art)
            }
        }.store(in: &cancellables)

        engine.$albumPalette.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleAmbientIfNeeded()
            }
        }.store(in: &cancellables)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.enabled && !self.suspended { self.showWindows() }
            }
        }
    }

    private func apply(_ snap: MusicSnapshot) {
        let key = snap.isActive ? snap.trackKey : ""
        if model.trackKey != key { model.trackKey = key }
        let title = snap.isActive ? snap.name : ""
        let artist = snap.isActive ? snap.artist : ""
        if model.title != title { model.title = title }
        if model.artist != artist { model.artist = artist }
        if model.hasTrack != snap.isActive { model.hasTrack = snap.isActive }
        let playing = snap.state == .playing
        if model.isPlaying != playing { model.isPlaying = playing }
        scheduleAmbientIfNeeded()
    }

    private func applyArtwork(_ art: NSImage?) {
        if model.artworkImage !== art { model.artworkImage = art }
        scheduleAmbientIfNeeded()
    }

    // MARK: - 배경 앰비언트 이미지 (트랙·표지가 바뀔 때만 생성)

    private static func ambientPixelSize() -> CGSize {
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            // 블러 배경이라 1x 포인트 해상도면 충분하고, 생성·메모리 비용이 절반이다.
            return CGSize(width: max(screen.frame.width, 320), height: max(screen.frame.height, 240))
        }
        return CGSize(width: 1512, height: 982)
    }

    private func scheduleAmbientIfNeeded() {
        guard let engine = engine else { return }
        let art = model.artworkImage
        let palette = engine.albumPalette
        let artKey = art.map { ObjectIdentifier($0).hashValue } ?? 0
        let key = "\(model.trackKey)|\(artKey)|\(palette.top.hashValue)-\(palette.bottom.hashValue)"
        if key == lastAmbientKey { return }
        lastAmbientKey = key
        ambientGeneration += 1
        let gen = ambientGeneration
        ambientTask?.cancel()
        let size = Self.ambientPixelSize()
        ambientTask = Task { [weak self] in
            let cg = await Task.detached(priority: .utility) { () -> CGImage? in
                return WallpaperRenderer.ambientCGImage(artwork: art, palette: palette, pixelSize: size)
            }.value
            guard let self = self, !Task.isCancelled, gen == self.ambientGeneration else { return }
            if let cg = cg {
                self.model.ambientImage = NSImage(cgImage: cg, size: NSSize(width: size.width, height: size.height))
            }
        }
    }

    // MARK: - 표시 상태

    /// 설정 토글 · 잠금 상태 · 화면 잠자기 상태에 따라 창을 보이거나 숨긴다.
    func setEnabled(_ enabled: Bool, suspended: Bool) {
        self.enabled = enabled
        self.suspended = suspended
        if !enabled {
            closeWindows()
            statusText = "꺼짐"
        } else if suspended {
            hideWindows()
            statusText = "잠금 중에는 숨겨요"
        } else {
            showWindows()
        }
    }

    private func showWindows() {
        guard engine != nil else { return }
        syncWindows()
        for w in windows { w.orderFrontRegardless() }
        if !isActive { isActive = true }
        statusText = "라이브 가사 바탕화면 표시 중 — 왼쪽 앨범 표지 · 오른쪽 실시간 가사"
        scheduleAmbientIfNeeded()
    }

    private func hideWindows() {
        for w in windows { w.orderOut(nil) }
        isActive = false
    }

    private func syncWindows() {
        let screens = NSScreen.screens
        if windows.count != screens.count {
            closeWindows()
            for screen in screens { windows.append(makeWindow(for: screen)) }
            return
        }
        for (i, screen) in screens.enumerated() where windows[i].frame != screen.frame {
            windows[i].setFrame(screen.frame, display: true)
        }
    }

    private func closeWindows() {
        for w in windows {
            w.orderOut(nil)
            w.contentView = nil
        }
        windows.removeAll()
        isActive = false
    }

    /// 바탕화면 벽지 바로 위, 데스크톱 아이콘보다는 아래인 안전한 레벨.
    /// (측정값: desktopWindow = -2147483623, desktopIconWindow = -2147483603)
    private static func desktopLevel() -> NSWindow.Level {
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        let icon = Int(CGWindowLevelForKey(.desktopIconWindow))
        let level = icon > desktop ? min(desktop + 1, icon - 1) : desktop
        return NSWindow.Level(rawValue: level)
    }

    private func makeWindow(for screen: NSScreen) -> LiveWallpaperWindow {
        let frame = screen.frame
        let w = LiveWallpaperWindow(contentRect: NSRect(origin: .zero, size: frame.size),
                                    styleMask: [.borderless],
                                    backing: .buffered,
                                    defer: false,
                                    screen: screen)
        w.isOpaque = true
        w.backgroundColor = .black
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.isMovable = false
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.level = Self.desktopLevel()

        let hosting = NSHostingView(rootView: LiveLyricsWallpaperView(model: model))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        w.contentView = hosting
        w.setFrame(frame, display: true)
        return w
    }

    func shutdown() {
        ambientTask?.cancel()
        ambientTask = nil
        if let o = screenObserver {
            NotificationCenter.default.removeObserver(o)
            screenObserver = nil
        }
        closeWindows()
        cancellables.removeAll()
    }
}

// MARK: - 라이브 가사 바탕화면 뷰

/// Apple Music 풀스크린 가사 스타일:
/// 왼쪽(~40%) 큰 라운드 앨범 표지 + 곡 제목·아티스트, 오른쪽(~43%) 실시간 싱크 가사.
/// 배경은 같은 앨범 아트를 꽉 차게 블러 + 채도 보정한 앰비언트 이미지 위에 어두운 스크림.
struct LiveLyricsWallpaperView: View {
    @ObservedObject var model: LiveLyricsWallpaperModel

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let padX = size.width * 0.06
            let spacing = size.width * 0.05
            let leftW = size.width * 0.40
            let rightW = max(200, size.width - padX * 2 - spacing - leftW)
            let artSide = min(leftW, size.height * 0.52)
            let activeSize = min(44, max(26, size.width * 0.028))

            ZStack {
                // 1) 꽉 찬 블러 앨범 아트 배경 (이미 만들어 둔 앰비언트 이미지 — 정적)
                if let bg = model.ambientImage {
                    Image(nsImage: bg)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    LinearGradient(colors: [Color(hexValue: 0x14141C), Color(hexValue: 0x08080C)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(width: size.width, height: size.height)
                }

                // 2) 어두운 앰비언트 스크림 (가독성 + 무드)
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.28), location: 0.0),
                        .init(color: Color.black.opacity(0.20), location: 0.45),
                        .init(color: Color.black.opacity(0.44), location: 1.0)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                LinearGradient(
                    colors: [Color.black.opacity(0.24), Color.clear, Color.black.opacity(0.28)],
                    startPoint: .leading, endPoint: .trailing
                )

                // 3) 왼쪽 앨범 표지 + 곡 정보 / 오른쪽 실시간 가사
                HStack(alignment: .center, spacing: spacing) {
                    leftColumn(artSide: artSide)
                        .frame(width: leftW, alignment: .leading)

                    lyricsColumn(activeSize: activeSize)
                        .frame(width: rightW, height: max(200, size.height - size.height * 0.16), alignment: .leading)
                }
                .padding(.horizontal, padX)
                .padding(.vertical, size.height * 0.08)
                .frame(width: size.width, height: size.height)
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
    }

    // MARK: 왼쪽

    private func leftColumn(artSide: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            ZStack {
                if let art = model.artworkImage {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: artSide, height: artSide)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: artSide, height: artSide)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: max(30, artSide * 0.22), weight: .semibold))
                                .foregroundStyle(.white.opacity(0.35))
                        )
                }
            }
            .frame(width: artSide, height: artSide)
            .shadow(color: Color.black.opacity(0.55), radius: 42, x: 0, y: 26)

            VStack(alignment: .leading, spacing: 8) {
                Text(model.title.isEmpty ? "재생 중인 곡이 없어요" : model.title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(model.artist.isEmpty ? (model.hasTrack ? "Apple Music" : "Apple Music에서 노래를 재생해 보세요") : model.artist)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    // MARK: 오른쪽 실시간 가사 (Apple Music 풀스크린 스타일 · v2.2)

    /// Apple Music 풀스크린 가사처럼:
    /// - 모든 줄을 한 흐름(VStack)으로 두고, 활성 줄이 초점 슬롯(세로 중앙)에 오도록 각 줄을 스프링으로 스크롤한다.
    /// - 활성 줄이 넘어갈 때 **바로 아래 줄부터 맨 끝 줄까지 `rel × 0.038초`씩 늦게 출발**해
    ///   가사 블록이 물결(캐스케이드)처럼 차례로 따라 올라온다 — 줄이 순간이동하거나 잘리지 않는다.
    /// - 활성 줄: 흰색 100% · scale 1.0 / 한 줄 아래: 38% · 0.96 / 그 아래: 16% · 0.94
    /// - Enhanced LRC의 실제 단어 타임스탬프가 있는 활성 줄은 노래방처럼 왼쪽→오른쪽으로 흰색이 차오른다.
    ///   단어 타임스탬프가 없는 일반 LRC 활성 줄은 은은한 글로우 강조만 한다(가짜 단어 점프 없음).
    private func lyricsColumn(activeSize: CGFloat) -> some View {
        GeometryReader { lgeo in
            let centerY = lgeo.size.height * 0.5
            let lineStep = activeSize * 1.80
            let current = model.activeIndex ?? 0
            let count = model.lines.count
            ZStack(alignment: .topLeading) {
                if count == 0 {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(model.hasTrack ? "가사가 없어요" : "Apple Music에서 노래를 재생해 보세요")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white.opacity(0.78))
                        if model.hasTrack {
                            Text(model.isPlaying ? "이 곡의 가사를 찾지 못했어요" : "일시정지됨")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                    }
                    .frame(width: lgeo.size.width, height: lgeo.size.height, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<count, id: \.self) { i in
                            let rel = i - current
                            let distance = abs(rel)
                            let isActive = rel == 0
                            let delay = Double(max(0, rel)) * 0.038
                            lyricRow(index: i,
                                     isActive: isActive,
                                     rowOpacity: isActive ? 1.0 : (distance == 1 ? 0.38 : 0.16),
                                     rowScale: isActive ? 1.0 : (distance == 1 ? 0.96 : 0.94),
                                     fontSize: activeSize,
                                     lineStep: lineStep,
                                     width: lgeo.size.width,
                                     nextTime: i + 1 < count ? model.lines[i + 1].time : model.lines[i].time + 6.0)
                                .offset(y: -CGFloat(current) * lineStep)
                                .animation(.spring(response: 0.52, dampingFraction: 0.86).delay(delay), value: current)
                        }
                    }
                    .frame(width: lgeo.size.width, alignment: .leading)
                    .offset(y: centerY - lineStep / 2)
                    .id(model.trackKey)
                }
            }
            .frame(width: lgeo.size.width, height: lgeo.size.height)
            .clipped()
            .mask {
                LinearGradient(stops: [
                    .init(color: Color.white.opacity(0.0), location: 0.0),
                    .init(color: Color.white.opacity(1.0), location: 0.14),
                    .init(color: Color.white.opacity(1.0), location: 0.86),
                    .init(color: Color.white.opacity(0.0), location: 1.0)
                ], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    @ViewBuilder
    private func lyricRow(index i: Int, isActive: Bool, rowOpacity: Double, rowScale: CGFloat,
                          fontSize: CGFloat, lineStep: CGFloat, width: CGFloat, nextTime: Double) -> some View {
        let line = model.lines[i]
        let raw = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        Group {
            if isActive, let words = line.words, !words.isEmpty {
                // 실제 단어 타임스탬프(Enhanced LRC)가 있는 활성 줄 — 노래방 와이프
                KaraokeLineText(text: raw, fontSize: fontSize, words: words, lineEnd: nextTime,
                                playhead: model.playhead)
            } else {
                // 단어 타임스탬프가 없거나 활성 줄이 아닌 줄 — 깔끔한 텍스트(활성 줄은 은은한 글로우)
                Text(raw)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(color: isActive ? Color.white.opacity(0.32) : Color.clear,
                            radius: isActive ? 9 : 0)
            }
        }
        .frame(width: width, height: lineStep, alignment: .leading)
        .scaleEffect(rowScale, anchor: .leading)
        .opacity(rowOpacity)
    }
}

/// Enhanced LRC의 실제 단어 타임스탬프가 있는 활성 줄 — Apple Music 노래방 가사처럼
/// 왼쪽에서 오른쪽으로 흰색이 부드럽게 차오른다(채워진 부분 white · 남은 부분 white 35%).
/// 단어 타임스탬프가 없으면 이 뷰를 쓰지 않는다 — 가짜 동일 간격 단어 점프를 만들지 않는다.
private struct KaraokeLineText: View {
    let text: String
    let fontSize: CGFloat
    let words: [LyricWord]
    let lineEnd: Double
    @ObservedObject var playhead: LiveLyricPlayhead

    /// 0...1 — 줄의 글자 수 기준으로 단어 경계 사이를 선형 보간한 진행률.
    private var progress: Double {
        let t = playhead.position
        let total = max(1.0, Double(words.reduce(0) { $0 + max(1, $1.text.count) }))
        var done = 0.0
        for (i, word) in words.enumerated() {
            let start = word.time
            let end = (i + 1 < words.count) ? words[i + 1].time : max(lineEnd, start + 0.8)
            let chars = Double(max(1, word.text.count))
            if t >= end { done += chars; continue }
            if t <= start { break }
            let span = max(0.08, end - start)
            done += chars * min(1.0, max(0.0, (t - start) / span))
            break
        }
        return min(1.0, max(0.0, done / total))
    }

    var body: some View {
        let p = progress
        let soft = min(0.985, max(0.0, p - 0.02))
        let edge = min(1.0, max(soft + 0.02, p + 0.02))
        return Text(text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.35))
            .lineLimit(1)
            .truncationMode(.tail)
            .overlay {
                GeometryReader { geo in
                    Text(text)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                        .mask {
                            LinearGradient(stops: [
                                .init(color: Color.white, location: 0.0),
                                .init(color: Color.white, location: CGFloat(soft)),
                                .init(color: Color.white.opacity(0.0), location: CGFloat(edge)),
                                .init(color: Color.white.opacity(0.0), location: 1.0)
                            ], startPoint: .leading, endPoint: .trailing)
                        }
                }
            }
            .shadow(color: Color.white.opacity(0.22), radius: 8)
    }
}
