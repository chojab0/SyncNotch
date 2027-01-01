import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics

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
            let passiveSize = max(18, activeSize * 0.70)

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

                    lyricsColumn(activeSize: activeSize, passiveSize: passiveSize)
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

    // MARK: 오른쪽 실시간 가사

    private func lyricsColumn(activeSize: CGFloat, passiveSize: CGFloat) -> some View {
        GeometryReader { lgeo in
            let centerY = lgeo.size.height * 0.5
            let lineStep = activeSize * 1.50
            let current = model.activeIndex ?? 0
            ZStack(alignment: .topLeading) {
                if model.lines.isEmpty {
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
                    let lower = max(0, current - 3)
                    let upper = min(model.lines.count - 1, current + 3)
                    if lower <= upper {
                        ForEach(lower...upper, id: \.self) { i in
                            let delta = i - current
                            let isActive = model.activeIndex == i
                            let raw = model.lines[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
                            Text(raw)
                                .font(.system(size: isActive ? activeSize : passiveSize,
                                              weight: isActive ? .bold : .semibold))
                                .foregroundStyle(isActive ? Color.white
                                                          : Color.white.opacity(max(0.14, 0.44 - Double(abs(delta)) * 0.09)))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: lgeo.size.width, alignment: .leading)
                                .position(x: lgeo.size.width / 2,
                                          y: centerY + CGFloat(delta) * lineStep)
                        }
                    }
                }
            }
            .frame(width: lgeo.size.width, height: lgeo.size.height)
            .animation(.easeInOut(duration: 0.45), value: model.activeIndex)
        }
    }
}
