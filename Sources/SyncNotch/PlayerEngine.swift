import Foundation
import AppKit
import QuartzCore

/// v2.6.4 — **20fps 재생 위치 전용 클럭**.
/// 기존에는 `position` · `lyricPosition`이 `PlayerEngine`의 `@Published`라서 20Hz 틱마다
/// `PlayerEngine`을 구독하는 모든 뷰(노치 루트·펼친 카드·설정 창 등)가 통째로 다시 계산됐다.
/// 이제 위치는 이 작은 객체만 발행하고, 카라오케 와이프·진행 막대처럼 **위치가 실제로 필요한 뷰만** 구독한다.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var position: Double = 0
    @Published var lyricPosition: Double = 0
}

/// Apple Music 재생 상태·가사·앨범 아트를 한곳에서 관리한다.
/// - 1초 폴링 + `com.apple.Music.playerInfo` 분산 알림으로 즉시 갱신
/// - 20fps 로컬 타임라인 보간으로 가사가 끊기지 않게
@MainActor
final class PlayerEngine: ObservableObject {

    @Published private(set) var snapshot = MusicSnapshot()
    /// v2.6.4 — 20fps 위치는 `clock`이 발행한다(PlayerEngine.objectWillChange 20Hz 폭주 제거).
    let clock = PlaybackClock()
    var position: Double { clock.position }
    @Published private(set) var artwork: NSImage?
    @Published private(set) var albumPalette: NotchPalette = .defaultPalette
    /// v2.4.0: 흐르는 색 메시(fluid mesh) 배경용 5색 팔레트 — 표지에서 대표색·위·아래·왼·오른쪽 색을 뽑는다.
    @Published private(set) var albumMesh: AlbumMeshPalette = .fallback
    /// v2.6.8 — `albumMesh`가 **어떤 곡(trackKey)의 표지에서 뽑혔는지**를 함께 기록한다.
    /// 곡이 바뀌는 순간 이전 곡 팔레트가 새 곡 이름으로 적용되어 **배경이 한 곡 밀리는** 사고를 막는다.
    /// 항상 `albumMesh`보다 **먼저** 갱신된다(방출 시점에 짝이 맞도록).
    private(set) var albumMeshTrackKey: String = ""
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var lyricsSource: String?
    @Published private(set) var lyricsLoading = false
    @Published private(set) var lyricsFailed = false
    @Published private(set) var currentLineIndex: Int? = nil
    /// 가사 싱크용 재생 위치(초) — `position + lyricsOffsetSeconds`. 가사 줄 판정·단어 강조·라이브 가사가 모두 이 값을 쓴다.
    var lyricPosition: Double { clock.lyricPosition }
    /// 가사 싱크 미세 조정(초) — 기본 0.0. 사용자가 설정에서 조정할 때만 바뀐다.
    private(set) var lyricsOffsetSeconds: Double = 0
    /// 접힌 노치 아래 1줄 가사 바에 표시할 텍스트 (""이면 숨김).
    @Published private(set) var barText: String = ""

    /// 현재 선택된 가사 소스 (AppDelegate가 SettingsStore와 연결한다). 기본은 LRCLIB/NetEase.
    var lyricsSourceProvider: () -> LyricsSource = { .lrclib }

    // 타임라인 앵커: (anchorDate 시각의 재생 위치 = anchorPosition).
    // AppleScript 폴링이 값을 읽는 시점은 폴링 구간의 대략 중간이므로, 그 중간 시각을 기준점으로 삼아
    // 폴링 왕복 지연(rtt/2)만큼 가사가 뒤처지지 않게 한다.
    private var anchorPosition: Double = 0
    private var anchorDate: Date = Date()

    private let monitor = MusicMonitor.shared
    private let lyricsService = LyricsService.shared
    private let artworkLoader = ArtworkLoader.shared

    private var pollTask: Task<Void, Never>?
    private var tickTimer: Timer?
    private var musicObserver: NSObjectProtocol?
    private var pollInFlight = false
    private var pendingRefresh = false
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
                // v2.4.0: com.apple.Music.playerInfo 알림이 1차 신호, 폴링은 드리프트 보정만 한다.
                // 재생 중 2.2초, 일시정지·정지 중에는 7초 간격으로 AppleScript 호출을 크게 줄였다.
                let interval = (self?.snapshot.state == .playing)
                    ? Constants.refreshPeriodPlaying
                    : Constants.refreshPeriodPaused
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }

        syncTickTimer()
        lastTickTime = CACurrentMediaTime()
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        stopTickTimer()
        loadTask?.cancel()
        artworkTask?.cancel()
        if let observer = musicObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            musicObserver = nil
        }
    }

    /// 재생 중에만 20fps 타임라인 보간 타이머를 돌린다 — 일시정지·정지 중에는 타이머 없이 깨움 0회 (v2.4.0).
    private func syncTickTimer() {
        if snapshot.state == .playing && snapshot.isActive {
            startTickTimer()
        } else {
            stopTickTimer()
        }
    }

    private func startTickTimer() {
        guard tickTimer == nil else { return }
        let timer = Timer(timeInterval: Constants.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        // v2.6.4 — 톨러런스로 시스템 타이머 병합을 허용(깨움 절감, 가사 타이밍 오차 ±5ms).
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
        lastTickTime = CACurrentMediaTime()
    }

    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    func refreshSoon() {
        if pollInFlight {
            // 폴링 중에 알림이 오면 놓치지 않도록 끝난 뒤 한 번 더 읽는다 (v2.4.0).
            pendingRefresh = true
            return
        }
        Task { @MainActor [weak self] in
            await self?.refresh()
        }
    }

    func refresh() async {
        if pollInFlight {
            pendingRefresh = true
            return
        }
        pollInFlight = true
        let queryStart = Date()
        let snap = await monitor.readNowPlaying()
        let queryEnd = Date()
        pollInFlight = false
        let rtt = max(0, queryEnd.timeIntervalSince(queryStart))
        // AppleScript가 Music에서 위치를 읽는 순간 ≈ 질의 구간의 중간. 그 시각을 앵커로 삼는다.
        let midpoint = queryStart.addingTimeInterval(rtt * 0.5)
        apply(snap, at: midpoint)
        if pendingRefresh {
            pendingRefresh = false
            await refresh()
        }
    }

    private func apply(_ snap: MusicSnapshot, at reference: Date = Date()) {
        let newKey = snap.isActive ? snap.trackKey : ""
        if newKey != currentTrackKey {
            currentTrackKey = newKey
            snapshot = snap
            anchorPosition = snap.position
            anchorDate = reference
            publishPosition(snap.position)
            if newKey.isEmpty {
                clearTrack()
            } else {
                beginTrackLoad(snap)
            }
            updateCurrentLine()
            syncTickTimer()
            return
        }

        snapshot = snap
        if snap.state != .playing {
            // 일시정지 · 정지: 그 위치에 즉시 고정한다.
            anchorPosition = snap.position
            anchorDate = reference
            publishPosition(snap.position)
        } else {
            // 기준점(폴링 중간 시각)에서 예측한 위치와 실제 위치를 맞춘다.
            let predicted = timelinePosition(at: reference)
            let drift = snap.position - predicted
            if abs(drift) > 0.35 {
                // 탐색(seek) · 트랙 반복 등 큰 변화는 즉시 반영한다.
                anchorPosition = snap.position
                anchorDate = reference
            } else if abs(drift) > 0.008 {
                // 작은 오차는 절반만 보정 — 위치가 튀지 않으면서 다음 폴링에 정확히 맞는다.
                anchorPosition = predicted + drift * 0.5
                anchorDate = reference
            } else {
                anchorPosition = predicted
                anchorDate = reference
            }
            publishPosition(timelinePosition(at: Date()))
        }
        updateCurrentLine()
        syncTickTimer()
    }

    /// 기준 시각 기준으로 보간한 현재 재생 위치(초).
    private func timelinePosition(at date: Date) -> Double {
        let raw: Double
        if snapshot.state == .playing {
            raw = anchorPosition + date.timeIntervalSince(anchorDate)
        } else {
            raw = anchorPosition
        }
        let duration = snapshot.duration
        if duration > 0 { return min(max(0, raw), duration) }
        return max(0, raw)
    }

    /// 재생 위치와 가사 싱크 위치(position + 오프셋)를 함께 발행한다.
    private func publishPosition(_ value: Double) {
        let clamped = max(0, value)
        if abs(clamped - clock.position) > 0.0001 { clock.position = clamped }
        let lyric = clamped + lyricsOffsetSeconds
        if abs(lyric - clock.lyricPosition) > 0.0001 { clock.lyricPosition = lyric }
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
        albumMeshTrackKey = ""
        albumMesh = .fallback
        currentLineIndex = nil
        if clock.lyricPosition != 0 { clock.lyricPosition = 0 }
        publishBar()
    }

    private func beginTrackLoad(_ snap: MusicSnapshot) {
        loadGeneration += 1
        artworkGeneration += 1
        let lyricsGen = loadGeneration
        let artGen = artworkGeneration
        loadTask?.cancel()
        artworkTask?.cancel()

        // v2.3.2: 곡이 실제로 바뀌었으니 이전 곡의 가사를 **즉시** 비운다.
        // (같은 곡을 다시 불러오는 reloadLyrics()만 기존 가사를 유지해 깜박임을 막는다)
        lyrics = []
        lyricsSource = nil
        lyricsFailed = false
        lyricsLoading = true
        currentLineIndex = nil
        let newLyric = max(0, snap.position) + lyricsOffsetSeconds
        if abs(newLyric - clock.lyricPosition) > 0.0001 { clock.lyricPosition = newLyric }
        artwork = nil
        albumPalette = .defaultPalette
        albumMeshTrackKey = ""
        albumMesh = .fallback
        publishBar()

        let track = snap.track
        let key = snap.trackKey

        if let cached = artworkLoader.cachedImage(trackKey: key) {
            artwork = cached
            albumPalette = AlbumPaletteExtractor.palette(from: cached)
            albumMeshTrackKey = key
            albumMesh = AlbumPaletteExtractor.meshPalette(from: cached)
        }

        // 가사 + iTunes 카탈로그(600x600 표지 URL)
        loadTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.lyricsService.resolve(track: track, source: self.lyricsSourceProvider())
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
        // v2.7.0 — 이미 다른 곡으로 넘어갔는데 늦게 도착한 표지는 버린다(이전 곡 표지가 새 곡 배경을 덮지 않게).
        let currentKey = snapshot.isActive ? snapshot.trackKey : ""
        guard trackKey.isEmpty || currentKey == trackKey else { return }
        artworkLoader.store(image, trackKey: trackKey)
        artwork = image
        albumPalette = AlbumPaletteExtractor.palette(from: image)
        // v2.6.8 — 한 곡 밀림 방지: 팔레트가 어느 곡의 표지에서 나왔는지 먼저 기록한 뒤 발행한다.
        albumMeshTrackKey = trackKey
        albumMesh = AlbumPaletteExtractor.meshPalette(from: image)
    }

    /// v2.6.8 — 표지가 있는데도 색 메시가 아직 폴백이면 표지에서 다시 뽑는다.
    /// v2.7.0 — 폴백뿐 아니라 **곡 키가 어긋난(이전 곡) 팔레트**도 지금 표지에서 다시 뽑아 바로잡는다.
    @discardableResult
    func ensureAlbumMesh() -> AlbumMeshPalette {
        let key = snapshot.isActive ? snapshot.trackKey : ""
        if let art = artwork, albumMesh == .fallback || (albumMeshTrackKey != key && !key.isEmpty) {
            let recomputed = AlbumPaletteExtractor.meshPalette(from: art)
            if recomputed != .fallback {
                albumMeshTrackKey = key
                if recomputed != albumMesh { albumMesh = recomputed }
            }
        }
        return albumMesh
    }

    private func tick() {
        guard snapshot.isActive, snapshot.state == .playing else { return }
        // 앵커(anchorDate + anchorPosition)로 매 틱 현재 시각의 위치를 계산한다 — 폴링 사이에도 정확히 흐른다.
        publishPosition(timelinePosition(at: Date()))
        updateCurrentLine()
    }

    private func updateCurrentLine() {
        guard snapshot.isActive else {
            if currentLineIndex != nil { currentLineIndex = nil }
            publishBar()
            return
        }
        let idx = LyricTimeline.lineIndex(at: lyricPosition, in: lyrics)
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
        let clamped = max(0, min(seconds, maxTime))
        // 탐색은 즉시 반영: 앵커를 새 위치로 옮기고 가사 줄·단어 강조를 바로 다시 계산한다.
        anchorPosition = clamped
        anchorDate = Date()
        publishPosition(clamped)
        updateCurrentLine()
        Task { @MainActor [weak self] in
            await MusicController.shared.seek(to: seconds)
            await self?.refresh()
        }
    }

    /// 가사 싱크 미세 조정(초) — 설정 슬라이더(−3.0…+3.0)가 호출한다. 기본값 0.0.
    func setLyricsOffset(_ seconds: Double) {
        let clamped = max(-3.0, min(3.0, seconds))
        guard abs(clamped - lyricsOffsetSeconds) > 0.0001 else { return }
        lyricsOffsetSeconds = clamped
        clock.lyricPosition = clock.position + clamped
        updateCurrentLine()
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
        let source = lyricsSourceProvider()
        loadGeneration += 1
        let gen = loadGeneration
        loadTask?.cancel()
        // v2.3.2: 같은 곡을 다시 불러오는 중에는 기존 가사를 그대로 둔다 (깜박임 방지).
        // 곡이 바뀔 때의 즉시 삭제는 beginTrackLoad()가 담당한다.
        lyricsLoading = true
        lyricsFailed = false
        publishBar()
        loadTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.lyricsService.reload(track: track, source: source)
            if Task.isCancelled || gen != self.loadGeneration { return }
            if let lines = outcome.lyrics, !lines.isEmpty {
                let display = LyricDisplayList.build(from: lines)
                if !display.isEmpty {
                    self.lyrics = display
                    self.lyricsSource = outcome.source
                    self.lyricsFailed = false
                } else {
                    self.lyrics = []
                    self.lyricsSource = nil
                    self.currentLineIndex = nil
                    self.lyricsFailed = true
                }
            } else {
                self.lyrics = []
                self.lyricsSource = nil
                self.currentLineIndex = nil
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
