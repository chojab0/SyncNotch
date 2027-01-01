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

/// 라이브 가사 바탕화면의 **앨범 테두리 물방울 파문** 상태 (v2.3.1).
/// - 파문이 생길 때만 값을 발행하므로, 바탕화면 전체 뷰는 다시 그려지지 않고 파문 레이어(Canvas)만 갱신된다.
/// - 음악이 멈추거나 잠금·화면 잠자기·설정 OFF면 clear()로 모두 지워 TimelineView가 완전히 멈춘다.
@MainActor
final class LiveWallpaperRippleModel: ObservableObject {
    struct Drop: Identifiable, Equatable {
        let id: Int
        /// 생성 시각 (Date.timeIntervalSinceReferenceDate) — TimelineView의 date와 같은 시계.
        let born: Double
        let duration: Double
        let maxScale: CGFloat
    }

    /// 파문이 바깥으로 퍼지는 최대 배율 — 앨범 테두리 크기의 1.0 → 2.25배.
    static let maxScale: CGFloat = 2.25
    /// 동시에 살아 있는 파문 최대 개수 — 너무 잦아지지 않게 물방울처럼 여유 있게.
    static let maxConcurrent = 4

    @Published private(set) var drops: [Drop] = []

    private var nextID = 1
    private var cleanupWork: DispatchWorkItem?

    /// 파문 하나를 띄운다. 이미 최대 개수면 가장 오래된 것을 지우고 새로 띄운다.
    func spawn(now: Double = Date().timeIntervalSinceReferenceDate) {
        if drops.count >= Self.maxConcurrent {
            drops.removeFirst(drops.count - Self.maxConcurrent + 1)
        }
        drops.append(Drop(id: nextID, born: now, duration: 1.65, maxScale: Self.maxScale))
        nextID += 1
        scheduleCleanup()
    }

    /// 음악이 멈추거나 화면이 가려질 때 — 남은 파문을 모두 지운다.
    func clear() {
        cleanupWork?.cancel()
        cleanupWork = nil
        if !drops.isEmpty { drops = [] }
    }

    private func scheduleCleanup() {
        cleanupWork?.cancel()
        cleanupWork = nil
        guard let oldest = drops.first else { return }
        let remaining = oldest.born + oldest.duration - Date().timeIntervalSinceReferenceDate
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.prune() }
        }
        cleanupWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.02, remaining) + 0.04, execute: work)
    }

    private func prune() {
        let now = Date().timeIntervalSinceReferenceDate
        let alive = drops.filter { now < $0.born + $0.duration }
        if alive.count != drops.count { drops = alive }
        scheduleCleanup()
    }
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
    /// 현재 곡에 가사가 정말 없다고 확정된 상태 (v2.3 — 아트·제목을 화면 가운데로 옮기고 안내 문구를 보여 준다).
    @Published var hasNoLyrics: Bool = false
    /// 지금 새 가사를 불러오는 중인지 (곡이 바뀔 때는 이전 가사를 이미 비웠고, 같은 곡 재조회 중에만 기존 가사를 유지한다).
    @Published var isLoadingLyrics: Bool = false
    @Published var artworkImage: NSImage? = nil
    @Published var ambientImage: NSImage? = nil
    var trackKey: String = ""
    /// 가사 싱크(오프셋 포함) 재생 위치 — 활성 줄 카라오케 와이프만 구독한다.
    let playhead = LiveLyricPlayhead()
    /// 앨범 테두리 물방울 파문 하이라이트 색 — 앨범 팔레트에서 뽑은 부드러운 색 (v2.3.1).
    @Published var rippleTint: Color = Color.white
    /// 앨범 테두리에서 퍼지는 물방울 파문 (v2.3.1) — 파문 레이어만이 이 객체를 구독한다.
    let ripples = LiveWallpaperRippleModel()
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
    private weak var spectrum: SpectrumEngine?
    private var windows: [LiveWallpaperWindow] = []
    private var cancellables = Set<AnyCancellable>()
    private var enabled = false
    private var suspended = false
    private var ambientTask: Task<Void, Never>?
    private var ambientGeneration = 0
    private var lastAmbientKey = ""
    private var screenObserver: NSObjectProtocol?

    // v2.3.1: 물방울 파문 온셋 감지 상태
    private var previousBassEnergy: Double = 0
    private var lastRippleSpawn: TimeInterval = 0
    /// 물방울이 떨어지는 듯한 여유 있는 간격(초) — 0.42~0.55초.
    private let rippleCooldown: TimeInterval = 0.48

    func configure(engine: PlayerEngine, spectrum: SpectrumEngine) {
        guard self.engine == nil else { return }
        self.engine = engine
        self.spectrum = spectrum

        engine.$lyrics.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncLyricsState() }
        }.store(in: &cancellables)

        engine.$lyricsLoading.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.syncLyricsState() }
        }.store(in: &cancellables)

        engine.$currentLineIndex.receive(on: RunLoop.main).sink { [weak self] idx in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                // 새 가사를 불러오는 동안 잠시 nil이 와도 활성 줄을 0으로 튀게 두지 않는다.
                if idx == nil && self.model.isLoadingLyrics { return }
                // 가사가 아직 없는 곡 전환 직후에는 다음 곡의 인덱스를 기다린다.
                if idx != nil && self.model.lines.isEmpty { return }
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

        // v2.3.1: 앨범 테두리 물방울 파문 — 스펙트럼 저음 온셋에 맞춰 조용히 띄운다.
        spectrum.$bars.receive(on: RunLoop.main).sink { [weak self] bars in
            Task { @MainActor [weak self] in self?.handleSpectrum(bars) }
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
        if model.trackKey != key { switchTrack(to: key) }
        let title = snap.isActive ? snap.name : ""
        let artist = snap.isActive ? snap.artist : ""
        if model.title != title { model.title = title }
        if model.artist != artist { model.artist = artist }
        if model.hasTrack != snap.isActive { model.hasTrack = snap.isActive }
        let playing = snap.state == .playing
        if model.isPlaying != playing { model.isPlaying = playing }
        // v2.3.1: 음악이 멈추면 물방울 파문도 즉시 멈춘다.
        if !playing { model.ripples.clear() }
        syncLyricsState()
        scheduleAmbientIfNeeded()
    }

    /// v2.3.2: 곡이 바뀌면 이전 곡의 가사를 **즉시** 지우고 활성 줄을 초기화한다.
    /// (이전에는 불러오는 중이라는 이유로 이전 곡 가사가 남아 다음 곡 제목 아래에 그대로 보였다)
    /// `hasNoLyrics`(앨범 왼쪽↔가운데 슬라이드)는 불러오는 동안 그대로 둔다 —
    /// 로딩이 끝나고 가사가 없음이 **확정됐을 때만** 가운데로 슬라이드한다.
    private func switchTrack(to key: String) {
        if model.trackKey != key { model.trackKey = key }
        if !model.lines.isEmpty { model.lines = [] }
        if model.activeIndex != nil { model.activeIndex = nil }
    }

    /// 스펙트럼 6밴드에서 저음(서브베이스·베이스) 에너지를 읽어, 확 올라오는 **온셋 피크**에만
    /// 앨범 테두리 파문을 띄운다. 재생 중이 아니거나 바탕화면이 꺼져·가려져 있으면 아무것도 하지 않는다.
    private func handleSpectrum(_ bars: [Double]) {
        guard bars.count >= 6 else { return }
        let bass = bars[0] * 0.68 + bars[1] * 0.32
        let rise = bass - previousBassEnergy
        previousBassEnergy = bass
        guard model.isPlaying, isActive, !suspended else {
            model.ripples.clear()
            return
        }
        let now = CACurrentMediaTime()
        let isOnset = bass > 0.46 && rise > 0.05
        guard isOnset, now - lastRippleSpawn >= rippleCooldown else { return }
        lastRippleSpawn = now
        model.ripples.spawn()
    }

    /// 앨범 팔레트의 밝은 색을 물방울 파문 하이라이트에 쓴다.
    private func updateRippleTint() {
        guard let engine = engine else { return }
        let palette = engine.albumPalette
        let blended = palette.top.blended(withFraction: 0.45, of: .white) ?? palette.top
        let tint = Color(nsColor: blended)
        if model.rippleTint != tint { model.rippleTint = tint }
    }

    /// 가사 표시 상태 동기화 (v2.3.2):
    /// - **곡이 실제로 바뀌면 이전 곡 가사를 즉시 지운다** — 불러오는 중에도 이전 곡 가사가 남지 않는다.
    /// - 같은 곡을 **다시 불러오는 중**에만 기존 가사를 유지해 깜박임을 막는다.
    /// - 앨범 왼쪽↔가운데 슬라이드(`hasNoLyrics`)는 `lyricsLoading == false && 가사 없음`이 **확정됐을 때만** 바뀐다.
    ///   그래서 불러오는 동안 앨범이 가운데로 갔다가 돌아오는 튐이 없다.
    private func syncLyricsState() {
        guard let engine = engine else { return }
        // 스냅샷·가사 발행 순서가 엇갈려도 곡 전환을 놓치지 않게 여기서도 확인한다.
        let key = engine.snapshot.isActive ? engine.snapshot.trackKey : ""
        if model.trackKey != key { switchTrack(to: key) }
        let cleaned = engine.lyrics.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if model.isLoadingLyrics != engine.lyricsLoading { model.isLoadingLyrics = engine.lyricsLoading }

        if !engine.hasTrack {
            if !model.lines.isEmpty { model.lines = [] }
            if model.activeIndex != nil { model.activeIndex = nil }
            if model.hasNoLyrics { model.hasNoLyrics = false }
            return
        }
        if !cleaned.isEmpty {
            if model.lines != cleaned { model.lines = cleaned }
            if model.hasNoLyrics { model.hasNoLyrics = false }
            return
        }
        // 지금은 가사 배열이 비어 있다.
        if engine.lyricsLoading {
            // 불러오는 중 — 가사 없음 확정도, 가운데 슬라이드도 하지 않는다.
            return
        }
        // 불러오기 종료 후에도 비어 있음 → 진짜로 가사가 없는 곡으로 확정.
        if !model.lines.isEmpty { model.lines = [] }
        if model.activeIndex != nil { model.activeIndex = nil }
        if !model.hasNoLyrics { model.hasNoLyrics = true }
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
        updateRippleTint()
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
            model.ripples.clear()
            closeWindows()
            statusText = "꺼짐"
        } else if suspended {
            model.ripples.clear()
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
        updateRippleTint()
        statusText = "라이브 가사 바탕화면 표시 중 — 왼쪽 앨범 표지 · 오른쪽 실시간 가사"
        scheduleAmbientIfNeeded()
    }

    private func hideWindows() {
        model.ripples.clear()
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
        model.ripples.clear()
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

        let hosting = NSHostingView(rootView: LiveLyricsWallpaperView(model: model, spectrum: spectrum))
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
    /// v2.3.1: 활성 가사 줄 호흡 스케일·앨범 테두리 물방울 파문이 구독하는 스펙트럼 (없으면 조용히 비활성).
    let spectrum: SpectrumEngine?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let padX = size.width * 0.06
            // 오른쪽은 macOS 데스크톱 아이콘 영역(약 96–110pt)을 침범하지 않도록 여백을 더 넉넉히 둔다 (v2.3)
            let rightPad = max(108, size.width * 0.07)
            let spacing = size.width * 0.05
            let leftW = size.width * 0.40
            let rightW = max(220, size.width - padX - rightPad - spacing - leftW)
            let artSide = min(leftW, size.height * 0.52)
            // 30–34pt — 두 줄까지 자연스럽게 감싸도록 조금 작게 (v2.3)
            let activeSize = min(34, max(28, size.width * 0.023))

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
                //    v2.3: 가사가 없는 곡(확정)이면 앨범·제목·아티스트가 왼쪽에서 **화면 정중앙**으로
                //    스프링(response 0.55s) 이동하고 아래에 “♪ 가사가 없는 곡이에요”를 보여 준다.
                //    가사가 있는 곡으로 바뀌면 다시 왼쪽으로 미끄러져 돌아오면서 가사 칼럼이 페이드 인.
                let columnsHeight = max(200, size.height - size.height * 0.16)
                leftColumn(artSide: artSide, centered: model.hasNoLyrics)
                    .frame(width: leftW, alignment: model.hasNoLyrics ? .center : .leading)
                    .position(x: model.hasNoLyrics ? size.width / 2 : padX + leftW / 2,
                              y: size.height / 2)

                if !model.hasNoLyrics {
                    lyricsColumn(activeSize: activeSize)
                        .frame(width: rightW, height: columnsHeight, alignment: .leading)
                        .position(x: padX + leftW + spacing + rightW / 2, y: size.height / 2)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(.spring(response: 0.55, dampingFraction: 0.86), value: model.hasNoLyrics)
        }
        .ignoresSafeArea()
    }

    // MARK: 왼쪽

    private func leftColumn(artSide: CGFloat, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 26) {
            ZStack {
                // v2.3.1: 앨범 테두리에서 퍼지는 물방울 파문 — 정적 블러 배경 위, 앨범 표지·가사 뒤에 깔린다.
                // 앨범 표지와 같은 ZStack 안에 있어 왼쪽 ↔ 가운데 이동을 그대로 따라간다.
                AlbumRippleLayer(ripples: model.ripples, tint: model.rippleTint,
                                 artSide: artSide, cornerRadius: 26)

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
            }
            .frame(width: artSide, height: artSide)

            VStack(alignment: centered ? .center : .leading, spacing: 8) {
                Text(model.title.isEmpty ? "재생 중인 곡이 없어요" : model.title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(centered ? .center : .leading)
                    .truncationMode(.tail)
                Text(model.artist.isEmpty ? (model.hasTrack ? "Apple Music" : "Apple Music에서 노래를 재생해 보세요") : model.artist)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .multilineTextAlignment(centered ? .center : .leading)
                    .truncationMode(.tail)
                if centered {
                    Text("♪ 가사가 없는 곡이에요")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .padding(.top, 6)
                }
            }
        }
    }

    // MARK: 오른쪽 실시간 가사 (Apple Music 풀스크린 스타일 · v2.3)

    /// 가사 한 줄의 레이아웃 계산 (v2.3):
    /// - 폰트 크기는 30–34pt 범위에서 시작해, 가장 긴 줄도 2줄 안에 들어오도록 필요하면 조금 줄인다.
    /// - 한 줄/두 줄 여부를 실제 폰트 폭으로 재어 행마다 다른 높이를 미리 구한다.
    ///   그래서 두 줄짜리 긴 가사가 잘리지 않고 자연스럽게 감기며, 스크롤 오프셋도 정확하다.
    private struct LyricsLayout {
        var fontSize: CGFloat
        var lineHeight: CGFloat
        var rowHeights: [CGFloat]
        var rowTops: [CGFloat]
        var columnWidth: CGFloat

        func centerY(of index: Int) -> CGFloat {
            guard index >= 0, index < rowHeights.count else { return 0 }
            return rowTops[index] + rowHeights[index] / 2
        }
    }

    private func makeLayout(lines: [LyricLine], fontSize baseSize: CGFloat, columnWidth: CGFloat) -> LyricsLayout {
        let width = max(80, columnWidth)
        func nsFont(_ size: CGFloat) -> NSFont { NSFont.systemFont(ofSize: size, weight: .bold) }
        func singleLineWidth(_ text: String, _ size: CGFloat) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: nsFont(size)]).width
        }
        let cleaned = lines.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        // 가장 긴 줄도 두 줄 안에 들어오도록 전체 폰트 크기를 조금 낮춘다 (최소 24pt).
        var fontSize = baseSize
        if let longest = cleaned.map({ singleLineWidth($0, baseSize) }).max(), longest > width * 1.9 {
            fontSize = max(24, floor(baseSize * width * 1.9 / longest))
        }
        let font = nsFont(fontSize)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let rowGap = fontSize * 0.62
        var heights: [CGFloat] = []
        var tops: [CGFloat] = []
        var cursor: CGFloat = 0
        for text in cleaned {
            let needsTwo = singleLineWidth(text, fontSize) > width * 0.98
            let h = (needsTwo ? 2 : 1) * lineHeight + rowGap
            tops.append(cursor)
            heights.append(h)
            cursor += h
        }
        return LyricsLayout(fontSize: fontSize, lineHeight: lineHeight, rowHeights: heights, rowTops: tops, columnWidth: width)
    }

    /// Apple Music 풀스크린 가사처럼:
    /// - 모든 줄을 한 흐름(VStack)으로 두고, 활성 줄이 **세로 40% 초점 앵커**에 오도록 각 줄을 스프링으로 스크롤한다.
    ///   (v2.3: 예전에는 넘쳐나는 ZStack이 프레임 안에서 세로 가운데 정렬되어 리스트가 위로 밀리고
    ///    활성 줄이 맨 위 가장자리에 붙었다. 이제 topLeading 정렬 + 행별 실제 높이로 정확히 앵커에 맞춘다)
    /// - 활성 줄 위에는 이전 2–3줄이 은은하게 보이고 위쪽 그라데이션 마스크로 부드럽게 사라진다.
    /// - 활성 줄이 넘어갈 때 바로 아래 줄부터 맨 끝 줄까지 rel × 0.038초씩 늦게 출발해 물결처럼 따라 올라온다.
    /// - Enhanced LRC·Apple Music TTML의 실제 음절/단어 타임스탬프가 있는 활성 줄은 노래방처럼 흰색이 차오른다.
    ///   두 줄로 감긴 긴 줄도 `lineLimit(2)` + `minimumScaleFactor`로 절대 말줄임(…)이 생기지 않는다.
    private func lyricsColumn(activeSize: CGFloat) -> some View {
        GeometryReader { lgeo in
            let count = model.lines.count
            let width = lgeo.size.width
            let height = lgeo.size.height
            // 활성 줄이 놓이는 세로 초점 — 뷰포트 높이의 40% (앨범 아트 윗중앙과 나란한 위치)
            let anchorY = height * 0.40
            let layout = makeLayout(lines: model.lines, fontSize: activeSize, columnWidth: width)
            let current = min(max(model.activeIndex ?? 0, 0), max(0, count - 1))
            let scrollCenter = count > 0 ? layout.centerY(of: current) : 0
            let rowYOffset = anchorY - scrollCenter

            ZStack(alignment: .topLeading) {
                if count == 0 {
                    VStack(alignment: .leading, spacing: 14) {
                        if !(model.hasTrack && model.isLoadingLyrics) {
                            Text(model.hasTrack ? "가사가 없어요" : "Apple Music에서 노래를 재생해 보세요")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(.white.opacity(0.78))
                            if model.hasTrack {
                                Text(model.isPlaying ? "이 곡의 가사를 찾지 못했어요" : "일시정지됨")
                                    .font(.system(size: 22, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.42))
                            }
                        }
                    }
                    .frame(width: width, height: height, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<count, id: \.self) { i in
                            let rel = i - current
                            let isActive = rel == 0
                            let distance = abs(rel)
                            let delay = Double(max(0, rel)) * 0.038
                            let rowOpacity: Double = isActive ? 1.0 : (rel < 0 ? (distance == 1 ? 0.42 : (distance == 2 ? 0.24 : 0.13)) : (distance == 1 ? 0.38 : 0.16))
                            lyricRow(index: i,
                                     isActive: isActive,
                                     rowOpacity: rowOpacity,
                                     rowScale: isActive ? 1.0 : (distance == 1 ? 0.96 : 0.94),
                                     fontSize: layout.fontSize,
                                     rowHeight: layout.rowHeights[i],
                                     width: width,
                                     nextTime: i + 1 < count ? model.lines[i + 1].time : model.lines[i].time + 6.0,
                                     spectrum: spectrum)
                                // v2.3.2: 카라오케 와이프·활성 줄 애니메이션을 곡+줄 단위로 새로 만든다 —
                                // 곡이 바뀌면 단어 채움 진행률이 항상 0에서 깨끗하게 다시 시작한다.
                                .id("\(model.trackKey)-\(i)")
                                .offset(y: rowYOffset)
                                .animation(.spring(response: 0.52, dampingFraction: 0.86).delay(delay), value: current)
                        }
                    }
                    .frame(width: width, alignment: .leading)
                    .id(model.trackKey)
                }
            }
            // v2.3: ZStack을 topLeading으로 고정해야 큰 VStack이 프레임 안에서 가운데 정렬돼 위로 밀리지 않는다.
            .frame(width: width, height: height, alignment: .topLeading)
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
                          fontSize: CGFloat, rowHeight: CGFloat, width: CGFloat, nextTime: Double,
                          spectrum: SpectrumEngine?) -> some View {
        let line = model.lines[i]
        let raw = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = Group {
            if isActive, let words = line.words, !words.isEmpty {
                // 실제 음절/단어 타임스탬프가 있는 활성 줄 — 노래방 와이프
                KaraokeLineText(text: raw, fontSize: fontSize, words: words, lineEnd: nextTime,
                                playhead: model.playhead)
            } else {
                // 단어 타임스탬프가 없거나 활성 줄이 아닌 줄 — 깔끔한 텍스트(활성 줄은 은은한 글로우)
                Text(raw)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .lineSpacing(fontSize * 0.06)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.82)
                    .truncationMode(.tail)
                    .shadow(color: isActive ? Color.white.opacity(0.32) : Color.clear,
                            radius: isActive ? 9 : 0)
            }
        }
        Group {
            // v2.3.1: 재생 중인 **활성 줄 하나만** 음악 에너지에 맞춰 아주 살짝 호흡한다.
            // 비활성 줄에는 이 모디파이어를 붙이지 않아, 스펙트럼 틱(30fps)이 와도 다시 그려지지 않는다.
            if isActive, let spectrum = spectrum {
                content.modifier(ActiveLineBreath(spectrum: spectrum))
            } else {
                content
            }
        }
        .frame(width: width, alignment: .leading)
        .frame(height: rowHeight, alignment: .center)
        .scaleEffect(rowScale, anchor: .leading)
        .opacity(rowOpacity)
    }
}

/// v2.3.1 — 재생 중인 **활성 가사 줄 전용** 호흡 스케일.
/// `SpectrumEngine`의 30fps `bars`를 이 작은 자식 뷰 하나만 구독하므로, 다른 수십 줄은 전혀 재평가되지 않는다.
/// 저음(킥·베이스)과 보컬 대역을 섞은 에너지가 피크일 때 1.00 → 약 1.05로 부드럽게 부풀고,
/// 조용해지거나 일시정지하면 천천히 1.00으로 가라앉는다. `anchor: .leading`이라 왼쪽 여백은 고정이다.
private struct ActiveLineBreath: ViewModifier {
    let spectrum: SpectrumEngine
    @State private var scale: CGFloat = 1.0

    private static func targetScale(_ bars: [Double]) -> CGFloat {
        guard bars.count >= 6 else { return 1.0 }
        let low = (bars[0] + bars[1]) * 0.5
        let vocal = (bars[2] + bars[3]) * 0.5
        let energy = low * 0.55 + vocal * 0.45
        // 휴지 상태(≈0.15)는 1.00, 피크(≈0.85)에서 1.055 — 완만한 smoothstep 호흡 곡선.
        let drive = min(1.0, max(0.0, (energy - 0.24) / 0.58))
        let eased = drive * drive * (3 - 2 * drive)
        return 1.0 + CGFloat(eased) * 0.055
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: .leading)
            .onReceive(spectrum.$bars) { bars in
                let target = Self.targetScale(bars)
                // 어택은 조금 빠르게, 릴리즈는 천천히 — 숨을 들이쉬고 내쉬는 듯한 완만한 곡선.
                let k: CGFloat = target > scale ? 0.40 : 0.14
                var next = scale + (target - scale) * k
                if target == 1.0 && abs(next - 1.0) < 0.001 { next = 1.0 }
                scale = next
            }
    }
}

/// v2.3.1 — 앨범 테두리에서 퍼져 나가는 물방울 파문 레이어.
/// - `LiveWallpaperRippleModel`만 구독하는 작은 자식 뷰 — 파문이 뜰 때만 다시 그린다.
/// - 앨범 표지 뒤(ZStack 맨 아래)에 깔려 표지·가사 글자를 가리지 않으며,
///   앨범이 왼쪽 ↔ 가운데로 움직일 때(가사 없음 ↔ 있음) 그 테두리를 그대로 따라간다.
/// - 파문이 하나도 없으면 TimelineView가 `paused`로 완전히 멈춰 비용이 0이고,
///   매 프레임 비싼 `.blur` 없이 `Canvas`의 얇은 라운드 사각 스트로크만 그린다.
private struct AlbumRippleLayer: View {
    @ObservedObject var ripples: LiveWallpaperRippleModel
    let tint: Color
    let artSide: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let extent = artSide * LiveWallpaperRippleModel.maxScale
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: ripples.drops.isEmpty)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for drop in ripples.drops {
                    let raw = (now - drop.born) / drop.duration
                    guard raw >= 0 else { continue }
                    let p = min(1.0, raw)
                    // ease-out — 처음엔 빠르게 퍼지고 끝으로 갈수록 천천히 잦아든다.
                    let eased = 1.0 - pow(1.0 - p, 2.4)
                    let scale = 1.0 + CGFloat(eased) * (drop.maxScale - 1.0)
                    let side = artSide * scale
                    let rect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
                    let ring = Path(roundedRect: rect, cornerRadius: cornerRadius * scale)
                    let fade = pow(1.0 - p, 1.5)
                    // 물방울이 만든 잔물결: 바깥쪽은 팔레트 색 은은한 번짐, 안쪽은 얇은 흰 하이라이트 마루.
                    context.stroke(ring, with: .color(tint.opacity(0.16 * fade)), lineWidth: 6.0 * (1.0 - 0.45 * p))
                    context.stroke(ring, with: .color(tint.opacity(0.30 * fade)), lineWidth: 2.4 * (1.0 - 0.35 * p))
                    context.stroke(ring, with: .color(Color.white.opacity(0.42 * fade)), lineWidth: 1.1)
                }
            }
        }
        .frame(width: extent, height: extent)
        .allowsHitTesting(false)
    }
}

/// Enhanced LRC·Apple Music TTML의 실제 음절/단어 타임스탬프가 있는 활성 줄 — Apple Music 노래방 가사처럼
/// 왼쪽에서 오른쪽으로 흰색이 부드럽게 차오른다(채워진 부분 white · 남은 부분 white 35%).
/// 단어 타임스탬프가 없으면 이 뷰를 쓰지 않는다 — 가짜 동일 간격 단어 점프를 만들지 않는다.
/// v2.3: 두 줄까지 자연스럽게 감기며(긴 줄도 말줄임 없음) 줄 간격·줄바꿈을 일반 가사 줄과 똑같이 맞춘다.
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
        return ZStack(alignment: .topLeading) {
            Text(text)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.35))
                .lineLimit(2)
                .lineSpacing(fontSize * 0.06)
                .multilineTextAlignment(.leading)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(text)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(Color.white)
                .lineLimit(2)
                .lineSpacing(fontSize * 0.06)
                .multilineTextAlignment(.leading)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mask {
                    GeometryReader { geo in
                        LinearGradient(stops: [
                            .init(color: Color.white, location: 0.0),
                            .init(color: Color.white, location: CGFloat(soft)),
                            .init(color: Color.white.opacity(0.0), location: CGFloat(edge)),
                            .init(color: Color.white.opacity(0.0), location: 1.0)
                        ], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
        }
        .shadow(color: Color.white.opacity(0.22), radius: 8)
    }
}
