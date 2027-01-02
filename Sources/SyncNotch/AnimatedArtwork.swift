import Foundation
import AppKit
import SwiftUI
import Combine
import AVFoundation
import QuartzCore

// MARK: - v2.6.3 Apple Music 움직이는 앨범 표지 (editorialVideo · 음소거 HLS 루프)

/// Apple Music 카탈로그의 **움직이는 앨범 표지(editorialVideo)** 를 찾아 주는 서비스.
///
/// - `AppleMusicLyricsService`의 Apple Music 웹 토큰·세션 토큰 요청을 그대로 빌려
///   `/v1/catalog/{storefront}/search?types=albums&extend=editorialVideo` →
///   `/v1/catalog/{storefront}/albums/{id}?extend=editorialVideo` 순서로 찾는다.
/// - 앨범 `attributes.editorialVideo` 안에서 `motionDetailSquare.video` (없으면 `motionDetailRaw` →
///   `motionDetailTall` → `motionSquareVideo1x1`) 의 `.m3u8` HLS URL을 고른다.
/// - 결과는 **메모리 캐시**에 저장한다 — 지원하지 않는 앨범은 nil(네거티브 캐시)로 기억해
///   같은 앨범을 두 번 다시 조회하지 않는다(키: `album|artist|storefront`).
/// - 로그인 전이거나 일시적인 네트워크 오류는 캐시하지 않고 nil을 돌려준다(정적 표지 유지).
@MainActor
final class AnimatedArtworkService: ObservableObject {
    static let shared = AnimatedArtworkService()

    private enum Entry {
        case url(URL)
        case none
    }

    private struct LookupOutcome: Sendable {
        let url: URL?
        /// false면 일시 오류(캐시하지 않고 다음에 다시 시도).
        let cacheable: Bool
    }

    private var cache: [String: Entry] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 96
    private var inFlight: [String: Task<LookupOutcome, Never>] = [:]

    private init() {}

    /// 재생 중인 곡의 움직이는 앨범 표지 HLS(`.m3u8`) URL. 없으면 nil.
    func animatedArtworkURL(title: String, artist: String, album: String) async -> URL? {
        let trimmedAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAlbum.isEmpty || !trimmedTitle.isEmpty else { return nil }
        let lyrics = AppleMusicLyricsService.shared
        guard lyrics.isSignedIn else { return nil }
        guard let storefront = await lyrics.animatedArtworkStorefront() else { return nil }

        let key = Self.cacheKey(album: trimmedAlbum, artist: trimmedArtist, storefront: storefront)
        if let cached = cache[key] {
            switch cached {
            case .url(let url): return url
            case .none: return nil
            }
        }
        if let running = inFlight[key] {
            return await running.value.url
        }
        let task = Task<LookupOutcome, Never> { [weak self] in
            guard let self else { return LookupOutcome(url: nil, cacheable: false) }
            return await self.lookup(album: trimmedAlbum, artist: trimmedArtist, title: trimmedTitle, storefront: storefront)
        }
        inFlight[key] = task
        let outcome = await task.value
        inFlight[key] = nil
        store(outcome, for: key)
        return outcome.url
    }

    /// 테스트·디버그용: 메모리 캐시 비우기.
    func clearCache() {
        cache.removeAll()
        cacheOrder.removeAll()
    }

    // MARK: 캐시

    private static func cacheKey(album: String, artist: String, storefront: String) -> String {
        "\(normalized(album))|\(normalized(artist))|\(storefront)"
    }

    private func store(_ outcome: LookupOutcome, for key: String) {
        guard outcome.cacheable else { return }
        if cache[key] == nil {
            cacheOrder.append(key)
            while cacheOrder.count > cacheLimit {
                let oldest = cacheOrder.removeFirst()
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = outcome.url.map { Entry.url($0) } ?? .none
    }

    // MARK: 카탈로그 조회

    private func lookup(album: String, artist: String, title: String, storefront: String) async -> LookupOutcome {
        let lyrics = AppleMusicLyricsService.shared
        var terms: [String] = []
        if !album.isEmpty {
            if !artist.isEmpty { terms.append("\(album) \(artist)") }
            terms.append(album)
        } else if !title.isEmpty {
            if !artist.isEmpty { terms.append("\(title) \(artist)") }
            terms.append(title)
        }

        var sawSuccessResponse = false
        for term in terms {
            let data: Data
            do {
                data = try await lyrics.animatedArtworkCatalogData(
                    "/v1/catalog/{storefront}/search",
                    query: [
                        URLQueryItem(name: "term", value: term),
                        URLQueryItem(name: "types", value: "albums"),
                        URLQueryItem(name: "limit", value: "12"),
                        URLQueryItem(name: "extend", value: "editorialVideo")
                    ]
                )
            } catch {
                continue
            }
            sawSuccessResponse = true
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [String: Any],
                  let albums = (results["albums"] as? [String: Any])?["data"] as? [[String: Any]],
                  !albums.isEmpty else { continue }

            // 점수가 높은(= 같은 앨범·같은 아티스트일 가능성이 큰) 앨범부터 검사한다.
            let ranked = albums.compactMap { albumDict -> (dict: [String: Any], score: Double)? in
                guard let attributes = albumDict["attributes"] as? [String: Any] else { return nil }
                guard let score = Self.relevance(attributes, album: album, artist: artist, title: title) else { return nil }
                return (albumDict, score)
            }.sorted { $0.score > $1.score }

            guard !ranked.isEmpty else { continue }
            for candidate in ranked {
                let attributes = candidate.dict["attributes"] as? [String: Any]
                // 1) 검색 응답에 이미 editorialVideo가 실려 있으면 바로 사용
                if let url = Self.motionURL(from: attributes) {
                    return LookupOutcome(url: url, cacheable: true)
                }
                // 2) 앨범 상세에서 editorialVideo 확인
                guard let albumID = candidate.dict["id"] as? String else { continue }
                if let detail = try? await lyrics.animatedArtworkCatalogData(
                    "/v1/catalog/{storefront}/albums/\(albumID)",
                    query: [URLQueryItem(name: "extend", value: "editorialVideo")]
                ),
                   let detailJSON = try? JSONSerialization.jsonObject(with: detail) as? [String: Any],
                   let detailAttributes = (detailJSON["data"] as? [[String: Any]])?.first?["attributes"] as? [String: Any] {
                    if let url = Self.motionURL(from: detailAttributes) {
                        return LookupOutcome(url: url, cacheable: true)
                    }
                }
            }
            // 관련 앨범을 찾았는데 editorialVideo가 없다 → 네거티브 캐시(다시 조회하지 않음).
            return LookupOutcome(url: nil, cacheable: true)
        }
        // 응답은 성공했는데 관련 앨범이 없었으면 네거티브 캐시, 요청 자체가 실패했으면 캐시하지 않는다.
        return LookupOutcome(url: nil, cacheable: sawSuccessResponse)
    }

    /// 앨범 검색 결과 중 재생 중인 곡의 앨범과 아티스트가 맞는지 점수(관련 없으면 nil).
    private static func relevance(_ attributes: [String: Any], album: String, artist: String, title: String) -> Double? {
        let candidateAlbum = normalized(attributes["name"] as? String ?? "")
        let candidateArtist = normalized(attributes["artistName"] as? String ?? "")
        let wantedAlbum = normalized(album)
        let wantedArtist = normalized(artist)
        let wantedTitle = normalized(title)

        var score = 0.0
        if !wantedAlbum.isEmpty {
            if candidateAlbum == wantedAlbum { score += 3 }
            else if candidateAlbum.contains(wantedAlbum) || wantedAlbum.contains(candidateAlbum) { score += 1.5 }
            else { return nil }
        } else if !wantedTitle.isEmpty {
            // 앨범명이 없을 때만 곡 제목으로 완화 매칭(싱글 앨범명 = 곡 제목인 경우가 많음).
            if candidateAlbum == wantedTitle || candidateAlbum.contains(wantedTitle) { score += 1 }
            else { return nil }
        }
        if !wantedArtist.isEmpty {
            if candidateArtist == wantedArtist { score += 2 }
            else if candidateArtist.contains(wantedArtist) || wantedArtist.contains(candidateArtist) { score += 1 }
            else { score -= 1 }
        }
        guard score > 0 else { return nil }
        return score
    }

    /// `attributes.editorialVideo`에서 `.m3u8` 움직이는 표지 URL을 고른다.
    /// 우선순위: `motionDetailSquare` → `motionDetailRaw` → `motionDetailTall` → `motionSquareVideo1x1`.
    static func motionURL(from attributes: [String: Any]?) -> URL? {
        guard let attributes,
              let editorial = attributes["editorialVideo"] as? [String: Any] else { return nil }
        let keys = [
            "motionDetailSquare", "motionDetailRaw", "motionDetailTall", "motionSquareVideo1x1",
            "motionSquareVideo", "motionTallVideo1x1"
        ]
        for key in keys {
            let entry = editorial[key]
            var candidates: [String] = []
            if let text = entry as? String {
                candidates.append(text)
            } else if let dict = entry as? [String: Any] {
                for field in ["video", "videoUrl", "url"] {
                    if let text = dict[field] as? String { candidates.append(text) }
                }
            }
            for candidate in candidates where candidate.lowercased().contains(".m3u8") {
                if let url = URL(string: candidate) { return url }
            }
        }
        return nil
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - 음소거 · 반복 HLS 재생 레이어 (AVPlayerLayer · NSViewRepresentable)

/// v2.6.3 — 음소거된 HLS(`.m3u8`) 영상을 `AVPlayerLayer`로 그리는 가벼운 뷰.
/// - 정적 앨범 표지 **위에 겹쳐** 두고, `.readyToPlay`가 된 뒤에만 `onReady(true)`로 페이드 인한다.
///   (실패하거나 준비되지 않으면 아무것도 그리지 않아 정적 표지가 그대로 보인다)
/// - `isPlaying == false`이거나 창이 가려지면(가림·숨김·다른 스페이스) 즉시 `pause()` —
///   유휴 상태에서 CPU/GPU를 쓰지 않는다.
/// - 끝에 도달하면 처음으로 되감아 반복한다(음소거 루프).
struct AnimatedArtworkLayerView: NSViewRepresentable {
    let url: URL
    let isPlaying: Bool
    let onReady: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AnimatedArtworkNSView {
        let view = AnimatedArtworkNSView()
        view.wantsLayer = true
        let coordinator = context.coordinator
        coordinator.onReady = onReady
        coordinator.attach(to: view)
        coordinator.load(url: url)
        coordinator.setWantsPlayback(isPlaying)
        return view
    }

    func updateNSView(_ nsView: AnimatedArtworkNSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onReady = onReady
        coordinator.load(url: url)
        coordinator.setWantsPlayback(isPlaying)
    }

    static func dismantleNSView(_ nsView: AnimatedArtworkNSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator {
        private weak var view: AnimatedArtworkNSView?
        var onReady: ((Bool) -> Void)?
        private var player: AVPlayer?
        private var item: AVPlayerItem?
        private var statusObservation: NSKeyValueObservation?
        private var loopObserver: NSObjectProtocol?
        private var loadedURL: URL?
        private var failedURL: URL?
        private var isReady = false
        private var wantsPlayback = false
        private var windowVisible = true

        func attach(to view: AnimatedArtworkNSView) {
            self.view = view
            windowVisible = view.currentlyVisible()
            view.onVisibilityChange = { [weak self] visible in
                self?.windowVisible = visible
                self?.applyPlaybackState()
            }
        }

        func load(url: URL) {
            if loadedURL == url || failedURL == url { return }
            teardown()
            loadedURL = url
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .pause
            if let layer = view?.playerLayer {
                layer.player = player
            }
            self.player = player
            self.item = item
            statusObservation = item.observe(\.status, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.handleStatus() }
            }
            loopObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                guard let self, let player = self.player else { return }
                player.seek(to: .zero)
                self.applyPlaybackState()
            }
            applyPlaybackState()
        }

        func setWantsPlayback(_ playing: Bool) {
            wantsPlayback = playing
            applyPlaybackState()
        }

        private func handleStatus() {
            guard let item else { return }
            switch item.status {
            case .readyToPlay:
                isReady = true
                onReady?(true)
                applyPlaybackState()
            case .failed:
                isReady = false
                failedURL = loadedURL
                onReady?(false)
                player?.pause()
                player?.replaceCurrentItem(with: nil)
            default:
                break
            }
        }

        private func applyPlaybackState() {
            guard let player else { return }
            let shouldPlay = wantsPlayback && windowVisible && isReady
            if shouldPlay {
                if player.rate == 0 { player.play() }
            } else if player.rate != 0 {
                player.pause()
            }
        }

        func teardown() {
            statusObservation?.invalidate()
            statusObservation = nil
            if let token = loopObserver {
                NotificationCenter.default.removeObserver(token)
                loopObserver = nil
            }
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
            item = nil
            view?.playerLayer.player = nil
            loadedURL = nil
            isReady = false
        }
    }
}

/// `AVPlayerLayer`를 백킹 레이어로 쓰는 NSView — 비율 유지(.resizeAspectFill)로 채운다.
final class AnimatedArtworkNSView: NSView {
    let playerLayer: AVPlayerLayer = {
        let layer = AVPlayerLayer()
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = NSColor.clear.cgColor
        return layer
    }()

    /// 창이 보이는 상태(가림·숨김·다른 스페이스 아님)가 바뀔 때 알린다.
    var onVisibilityChange: ((Bool) -> Void)?
    private var occlusionObserver: NSObjectProtocol?

    override func makeBackingLayer() -> CALayer {
        playerLayer
    }

    override func layout() {
        super.layout()
        if playerLayer.frame != bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let token = occlusionObserver {
            NotificationCenter.default.removeObserver(token)
            occlusionObserver = nil
        }
        guard let window else {
            onVisibilityChange?(false)
            return
        }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.onVisibilityChange?(self?.currentlyVisible() ?? false)
        }
        onVisibilityChange?(currentlyVisible())
    }

    func currentlyVisible() -> Bool {
        guard let window, window.isVisible, !NSApp.isHidden else { return false }
        return window.occlusionState.contains(.visible)
    }

    deinit {
        if let token = occlusionObserver {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

// MARK: - 정적 표지 위에 얹는 공용 오버레이

/// v2.6.3 — 정적 앨범 표지 **위에** 움직이는 표지(HLS)를 겹쳐 보여 주는 공용 오버레이.
/// - 설정 OFF · 지원하지 않는 앨범 · Apple Music 로그인 전이면 아무것도 그리지 않는다(정적 표지 그대로).
/// - 곡이 바뀌면 이전 영상은 정리되고 새 곡의 editorialVideo를 찾는다(서비스 캐시).
/// - 준비 완료 전에는 투명, `.readyToPlay` 뒤 0.55초 페이드 인.
struct AnimatedArtworkOverlay: View {
    let title: String
    let artist: String
    let album: String
    /// 실제 재생 중인지 — 아니면 영상을 즉시 멈춘다(정지 화면으로 정적 표지 위에 머무름).
    let isPlaying: Bool
    /// 이 표지가 지금 화면에 보이는지(펼친 노치·잠금 카드 등). false면 조회·재생 모두 쉬어 간다.
    let isActive: Bool
    var enabled: Bool = true

    @State private var url: URL?
    @State private var ready = false

    private var trackID: String {
        "\(title)\u{1F}\(artist)\u{1F}\(album)"
    }

    private var taskID: String {
        "\(trackID)|\(enabled ? 1 : 0)|\(isActive ? 1 : 0)"
    }

    var body: some View {
        ZStack {
            if enabled, isActive, let url {
                AnimatedArtworkLayerView(url: url, isPlaying: isPlaying && isActive, onReady: { ready = $0 })
                    .opacity(ready ? 1 : 0)
                    .animation(.easeIn(duration: 0.55), value: ready)
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
        .task(id: taskID) {
            ready = false
            url = nil
            guard enabled, isActive else { return }
            let found = await AnimatedArtworkService.shared.animatedArtworkURL(title: title, artist: artist, album: album)
            guard !Task.isCancelled else { return }
            url = found
        }
        .onChange(of: trackID) { _, _ in
            ready = false
        }
    }
}
