import Foundation
import AppKit
import QuartzCore

/// Apple Music 재생 상태·가사·앨범 아트를 한곳에서 관리한다.
/// - 1초 폴링 + `com.apple.Music.playerInfo` 분산 알림으로 즉시 갱신
/// - 20fps 로컬 타임라인 보간으로 가사가 끊기지 않게
@MainActor
final class PlayerEngine: ObservableObject {

    @Published private(set) var snapshot = MusicSnapshot()
    @Published private(set) var position: Double = 0
    @Published private(set) var artwork: NSImage?
    @Published private(set) var albumPalette: NotchPalette = .defaultPalette
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var lyricsSource: String?
    @Published private(set) var lyricsLoading = false
    @Published private(set) var lyricsFailed = false
    @Published private(set) var currentLineIndex: Int? = nil
    /// 접힌 노치 아래 1줄 가사 바에 표시할 텍스트 (""이면 숨김).
    @Published private(set) var barText: String = ""

    private let monitor = MusicMonitor.shared
    private let lyricsService = LyricsService.shared
    private let artworkLoader = ArtworkLoader.shared

    private var pollTask: Task<Void, Never>?
    private var tickTimer: Timer?
    private var musicObserver: NSObjectProtocol?
    private var pollInFlight = false
    private var lastTickTime: CFTimeInterval = CACurrentMediaTime()
    private var loadGeneration = 0
    private var artworkGeneration = 0
    private var loadTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var currentTrackKey: String = ""

    var isPlaying: Bool { snapshot.state == .playing }
    var hasTrack: Bool { snapshot.isActive }
    var isLoved: Bool { snapshot.loved }

    var displayTitle: String {
        snapshot.isActive ? snapshot.name : "재생 중인 곡이 없어요"
    }

    var displayArtist: String {
        snapshot.isActive
            ? (snapshot.artist.isEmpty ? "Apple Music" : snapshot.artist)
            : "Apple Music에서 노래를 틀어 보세요"
    }

    var lyricsSourceLabel: String {
        if lyricsLoading { return "가사를 찾는 중…" }
        if let source = lyricsSource, !lyrics.isEmpty { return "\(source) · \(lyrics.count)줄" }
        if lyricsFailed { return "이 곡의 가사를 찾지 못했어요" }
        return lyrics.isEmpty ? "대기 중" : "\(lyrics.count)줄"
    }

    func start() {
        musicObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSoon()
            }
        }

        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: UInt64(Constants.refreshPeriod * 1_000_000_000))
            }
        }

        let timer = Timer(timeInterval: Constants.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
        lastTickTime = CACurrentMediaTime()
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        tickTimer?.invalidate()
        tickTimer = nil
        loadTask?.cancel()
        artworkTask?.cancel()
        if let observer = musicObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            musicObserver = nil
        }
    }

    func refreshSoon() {
        if pollInFlight { return }
        Task { @MainActor [weak self] in
            await self?.refresh()
        }
    }

    func refresh() async {
        if pollInFlight { return }
        pollInFlight = true
        let snap = await monitor.readNowPlaying()
        pollInFlight = false
        apply(snap)
    }

    private func apply(_ snap: MusicSnapshot) {
        let newKey = snap.isActive ? snap.trackKey : ""
        if newKey != currentTrackKey {
            currentTrackKey = newKey
            snapshot = snap
            position = snap.position
            if newKey.isEmpty {
                clearTrack()
            } else {
                beginTrackLoad(snap)
            }
            return
        }

        snapshot = snap
        if snap.state != .playing {
            position = snap.position
        } else {
            let drift = snap.position - position
            if abs(drift) > 0.6 {
                position = snap.position
            } else {
                position += drift * 0.2
            }
        }
        updateCurrentLine()
    }

    private func clearTrack() {
        loadGeneration += 1
        artworkGeneration += 1
        loadTask?.cancel()
        artworkTask?.cancel()
        lyrics = []
        lyricsSource = nil
        lyricsLoading = false
        lyricsFailed = false
        artwork = nil
        albumPalette = .defaultPalette
        currentLineIndex = nil
        publishBar()
    }

    private func beginTrackLoad(_ snap: MusicSnapshot) {
        loadGeneration += 1
        artworkGeneration += 1
        let lyricsGen = loadGeneration
        let artGen = artworkGeneration
        loadTask?.cancel()
        artworkTask?.cancel()

        lyrics = []
        lyricsSource = nil
        lyricsFailed = false
        lyricsLoading = true
        currentLineIndex = nil
        artwork = nil
        albumPalette = .defaultPalette
        publishBar()

        let track = snap.track
        let key = snap.trackKey

        if let cached = artworkLoader.cachedImage(trackKey: key) {
            artwork = cached
            albumPalette = AlbumPaletteExtractor.palette(from: cached)
        }

        // 가사 + iTunes 카탈로그(600x600 표지 URL)
        loadTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.lyricsService.resolve(track: track)
            if Task.isCancelled || lyricsGen != self.loadGeneration { return }
            if let lines = outcome.lyrics, !lines.isEmpty {
                let display = LyricDisplayList.build(from: lines)
                if !display.isEmpty {
                    self.lyrics = display
                    self.lyricsSource = outcome.source
                    self.lyricsFailed = false
                } else {
                    self.lyricsFailed = true
                }
            } else {
                self.lyricsFailed = true
            }
            self.lyricsLoading = false
            self.updateCurrentLine()
            self.publishBar()

            // 앨범 아트: 캐시에 없으면 로컬 → iTunes 600x600
            if self.artwork == nil {
                self.artworkTask = Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if let local = await self.artworkLoader.loadLocalArtwork() {
                        if Task.isCancelled || artGen != self.artworkGeneration { return }
                        self.setArtwork(local, trackKey: key)
                        return
                    }
                    if let urlString = outcome.artworkURL,
                       let remote = await self.artworkLoader.loadRemoteArtwork(urlString: urlString) {
                        if Task.isCancelled || artGen != self.artworkGeneration { return }
                        self.setArtwork(remote, trackKey: key)
                    }
                }
            }
        }
    }

    private func setArtwork(_ image: NSImage, trackKey: String) {
        artworkLoader.store(image, trackKey: trackKey)
        artwork = image
        albumPalette = AlbumPaletteExtractor.palette(from: image)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = now - lastTickTime
        lastTickTime = now
        guard snapshot.isActive, snapshot.state == .playing else { return }
        if dt > 0 && dt < 1.0 {
            position = min(max(snapshot.duration, position), position + dt)
        }
        updateCurrentLine()
    }

    private func updateCurrentLine() {
        guard snapshot.isActive else {
            if currentLineIndex != nil { currentLineIndex = nil }
            publishBar()
            return
        }
        let idx = LyricTimeline.lineIndex(at: position, in: lyrics)
        if idx != currentLineIndex {
            currentLineIndex = idx
        }
        publishBar()
    }

    private func publishBar() {
        guard snapshot.isActive else {
            if !barText.isEmpty { barText = "" }
            return
        }
        var text = ""
        if !lyrics.isEmpty {
            if let idx = currentLineIndex, idx >= 0, idx < lyrics.count {
                let lineText = lyrics[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
                text = (lineText.isEmpty || lineText == LyricDisplayList.interludeText) ? "♪  ·  ·  ·" : lineText
            } else {
                text = "♪  ·  ·  ·"
            }
        } else if lyricsFailed {
            text = "♪  \(snapshot.name)"
        } else {
            text = ""
        }
        if text != barText { barText = text }
    }

    // MARK: - Transport

    func togglePlayPause() {
        Task { @MainActor [weak self] in
            await MusicController.shared.togglePlayPause()
            await self?.refresh()
        }
    }

    func nextTrack() {
        Task { @MainActor [weak self] in
            await MusicController.shared.next()
            await self?.refresh()
        }
    }

    func previousTrack() {
        Task { @MainActor [weak self] in
            await MusicController.shared.previous()
            await self?.refresh()
        }
    }

    func seek(to seconds: Double) {
        let maxTime = max(snapshot.duration, seconds)
        position = max(0, min(seconds, maxTime))
        updateCurrentLine()
        Task { @MainActor [weak self] in
            await MusicController.shared.seek(to: seconds)
            await self?.refresh()
        }
    }

    func toggleLoved() {
        let target = !snapshot.loved
        snapshot.loved = target
        Task { @MainActor [weak self] in
            await MusicController.shared.setLoved(target)
            await self?.refresh()
        }
    }

    func reloadLyrics() {
        guard snapshot.isActive else { return }
        let track = snapshot.track
        loadGeneration += 1
        let gen = loadGeneration
        loadTask?.cancel()
        lyrics = []
        lyricsSource = nil
        lyricsLoading = true
        lyricsFailed = false
        currentLineIndex = nil
        publishBar()
        loadTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.lyricsService.reload(track: track)
            if Task.isCancelled || gen != self.loadGeneration { return }
            if let lines = outcome.lyrics, !lines.isEmpty {
                let display = LyricDisplayList.build(from: lines)
                if !display.isEmpty {
                    self.lyrics = display
                    self.lyricsSource = outcome.source
                    self.lyricsFailed = false
                } else {
                    self.lyricsFailed = true
                }
            } else {
                self.lyricsFailed = true
            }
            self.lyricsLoading = false
            self.updateCurrentLine()
            self.publishBar()
        }
    }

    // MARK: - 가사 표시 도우미

    /// 현재 줄 (없으면 nil).
    var currentLine: LyricLine? {
        guard let idx = currentLineIndex, idx >= 0, idx < lyrics.count else { return nil }
        return lyrics[idx]
    }

    var nextLineText: String {
        LyricTimeline.nextText(after: currentLineIndex, in: lyrics)
    }
}
