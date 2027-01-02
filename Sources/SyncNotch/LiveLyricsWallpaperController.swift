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

/// 라이브 가사 바탕화면의 **앨범 테두리 물방울 파문** 상태 (v2.3.3 — 진짜 Metal 물결 왜곡).
/// - 파문이 생길 때만 값을 발행하므로, 바탕화면 전체 뷰는 다시 그려지지 않고 배경 왜곡 레이어만 갱신된다.
/// - 음악이 멈추거나 잠금·화면 잠자기·설정 OFF면 clear()로 모두 지워 TimelineView가 완전히 멈춘다.
@MainActor
final class LiveWallpaperRippleModel: ObservableObject {
    struct Drop: Identifiable, Equatable {
        let id: Int
        /// 생성 시각 (Date.timeIntervalSinceReferenceDate) — TimelineView의 date와 같은 시계.
        let born: Double
        let duration: Double
    }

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
        drops.append(Drop(id: nextID, born: now, duration: WaterRippleShader.lifetime))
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
/// 흐르는 색 메시(fluid mesh) 배경 전용 위상 적분기 (v2.4.4 — Timer 제거, VSync TimelineView 구동).
/// - v2.6.0 — **순간이동(teleport) 완전 차단**: 예전에는 `truncatingRemainder(2π)`로 위상을 0으로 되감았는데,
///   방울 속도(`speed[i]`)가 정수가 아니라(0.92 · -0.74 …) 매 `2π`마다(약 12.6초) 모든 방울이 다른 자리로
///   점프했다. 이제 위상을 **감지 않고 앞으로만 계속 누적**한다(Double 정밀도로 수십 년을 더해도 끊김 없음).
/// - 일시정지·가려짐·잠금에서 돌아올 때는 `min(dt, 0.05)`로 dt를 잘라 **그 자리에서 이어 간다** —
///   절대 `now × speed`처럼 시각을 곱해 건너뛰지 않는다 (Strictly monotonic).
/// - 멈춰 있을 때는 TimelineView 자체가 paused라 이 함수가 호출되지 않는다(0 fps).
@MainActor
final class FluidMeshClock {
    /// 현재 위상(라디안). 앞으로만 계속 증가한다.
    private(set) var phase: Double = 0
    private var lastTime: Double?
    /// 초당 위상 변화량(rad/s) — v2.4.4: 기존 0.21의 약 2.4배(0.50 rad/s)로 색들이 더 활발하게 소용돌이친다.
    static let angularSpeed: Double = 0.50
    /// 한 스텝에 더할 수 있는 최대 시간(초) — 일시정지·가려짐에서 돌아올 때의 큰 dt를 잘라 순간이동을 막는다.
    static let maxStep: Double = 0.05

    /// 타임라인 프레임 시각(초, `Date.timeIntervalSinceReferenceDate`)을 받아 그 시점의 위상을 돌려준다.
    func phase(at time: Double) -> Double {
        let last = lastTime
        if let last {
            // v2.6.0 — 시간이 뒤로 가더라도 절대 음수 dt를 더하지 않는다 (strictly monotonic).
            let dt = min(Self.maxStep, max(0.0, time - last))
            if dt > 0 { phase += dt * Self.angularSpeed }
            lastTime = max(last, time)
        } else {
            lastTime = time
        }
        return phase
    }
}

/// v2.4.4 — 정적 블러 앨범 표지 배경용 아주 느린 호흡(회전 + 스케일) 시간 적분기.
/// `FluidMeshClock`과 같은 방식으로 60fps TimelineView가 호출하며, 멈추면 그 자리에 머문다.
@MainActor
final class AmbientBreathClock {
    private(set) var elapsed: Double = 0
    private var lastTime: Double?

    func elapsed(at time: Double) -> Double {
        let last = lastTime
        if let last, time > last {
            elapsed += min(0.05, time - last)
        }
        lastTime = max(last ?? time, time)
        return elapsed
    }
}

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
    /// 앨범 테두리 물방울 파문의 옅은 스페큘러(코스틱) 하이라이트 색 — 앨범 팔레트에서 뽑은 부드러운 색 (v2.3.3).
    @Published var rippleTintRGB: SIMD3<Float> = SIMD3<Float>(1, 1, 1)
    /// 앨범 테두리에서 퍼지는 물방울 파문 (v2.3.3) — 배경 왜곡 레이어만이 이 객체를 구독한다.
    let ripples = LiveWallpaperRippleModel()
    /// v2.4.0 — 흐르는 색 메시(fluid mesh) 배경용 5색 팔레트 (v2.4.1: 색상 다양성 우선 양자화로 뽑은 서로 다른 5색).
    @Published var meshColors: [Color] = AlbumMeshPalette.fallback.colors.map { Color(nsColor: $0) }
    /// v2.6.0 — 팔레트 교체 크로스페이드: 교체 직전의 색과 페이드 시작 시각.
    /// 곡·표지가 바뀔 때 색이 뚝 끊기지 않고 0.9초 easeInOut으로 부드럽게 섞여 넘어간다.
    @Published private(set) var meshColorsPrevious: [Color] = AlbumMeshPalette.fallback.colors.map { Color(nsColor: $0) }
    @Published private(set) var meshColorFadeStart: Date = .distantPast
    /// v2.6.0 — 팔레트 교체 크로스페이드 길이(초) — 0.9초 easeInOut.
    static let meshColorFadeDuration: Double = 0.9

    /// v2.6.0 — 컨트롤러가 방금 팔레트를 어느 곡 기준으로 받아들였는지 기록한다.
    func noteMeshColorsApplied(trackKey: String, isFallback: Bool) {
        meshColorsTrackKey = trackKey
        meshColorsAreFallback = isFallback
    }

    /// v2.6.0 — 새 팔레트를 **절대 뚝 끊지 않고** 0.9초 easeInOut 크로스페이드로 교체한다.
    func setMeshColors(_ colors: [Color]) {
        guard colors != meshColors else { return }
        meshColorsPrevious = meshColors
        meshColors = colors
        meshColorFadeStart = Date()
    }
    /// v2.6.0 — 현재 `meshColors`가 어느 곡(trackKey)에서 나온 팔레트인지. 같은 곡 안에서 팔레트가 다시
    /// 계산돼 색이 재배열·덮어쓰이며 배경이 '확' 바뀌는(순간이동처럼 보이는) 현상을 막는다.
    private(set) var meshColorsTrackKey: String = ""
    /// v2.6.0 — 현재 `meshColors`가 기본(폴백) 팔레트인지.
    private(set) var meshColorsAreFallback: Bool = true
    /// v2.4.4 — 흐르는 색 메시 소용돌이 위상 적분기 — `FluidMeshBackground`의 TimelineView가 구동한다.
    let meshClock = FluidMeshClock()
    /// v2.4.4 — 정적 블러 표지 배경의 아주 느린 회전·스케일 호흡 시간 적분기.
    let breathClock = AmbientBreathClock()
    /// v2.4.0 — 배경 스타일 (기본 흐르는 색 메시).
    @Published var backgroundStyle: WallpaperBackgroundStyle = .fluidMesh
    /// v2.5.5 — 흐르는 색 메시 색감 — 앨범 색 다채롭게(album, 기본) / 오로라·보색 확장(aurora).
    @Published var meshRichness: WallpaperMeshRichness = .album
    /// v2.4.0 — 흐르는 색 메시 움직임 ON/OFF (기본 켜짐). 끄면 그 자리에서 멈춘다.
    @Published var motionEnabled: Bool = true
    /// v2.4.0 — 물방울 물결 왜곡 ON/OFF (기본 켜짐).
    @Published var rippleEnabled: Bool = true
    /// v2.4.0 — 물결 왜곡 강도 (0.2…2.0, 기본 1.2).
    @Published var rippleStrength: Double = 1.2
    /// v2.4.4 — 재생이 시작될 때 라이브 바탕화면이 살짝 줌인하며 나타나는 배율 (1.045 → 1.0, 0.65초 easeOut).
    /// 페이드(불투명도)는 창의 `alphaValue`로 구동하므로 여기서는 줌 스케일만 다룬다.
    @Published var revealScale: Double = 1.0
    /// v2.4.0 — 바탕화면 창이 다른 앱 창에 **완전히 가려진** 상태. 가려진 동안 배경 애니메이션·물결 셰이더를 완전히 멈춘다.
    @Published var occluded: Bool = false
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

    private weak var settings: SettingsStore?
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
    /// v2.4.0 — 창 가려짐(occlusion) 관찰 토큰.
    /// v2.4.4: 흐르는 색 메시의 Timer는 없앴다 — 배경 안의 VSync 60fps TimelineView가 직접 구동하고
    /// `occluded` · `!isPlaying` · `!motionEnabled` 중 하나라도 해당하면 paused(0 fps)로 멈춘다.
    private var occlusionTokens: [NSObjectProtocol] = []

    // v2.3.1: 물방울 파문 온셋 감지 상태
    private var previousBassEnergy: Double = 0
    private var lastRippleSpawn: TimeInterval = 0
    /// 물방울이 떨어지는 듯한 여유 있는 간격(초) — v2.4.4: 0.48 → 0.36초로 줄여 박자감 있는 저음에 더 생동감 있게.
    private let rippleCooldown: TimeInterval = 0.36

    // MARK: - v2.4.4 재생 중에만 보이는 라이브 바탕화면 (스르륵 페이드 + 살짝 줌인)
    private struct RevealTransition {
        enum Kind { case revealing, hiding }
        var kind: Kind
        var start: CFTimeInterval
        var duration: TimeInterval
        var fromOpacity: Double
        var fromScale: Double
    }
    private var revealTimer: Timer?
    private var revealTransition: RevealTransition?
    /// 재생 시작 등장: 0.65초 easeOut · opacity 0→1 + scale 1.045→1.0.
    private static let revealDuration: TimeInterval = 0.65
    /// 일시정지·정지 퇴장: 0.45초 페이드아웃 후 `orderOut`.
    private static let hideDuration: TimeInterval = 0.45
    private static let revealStartScale: Double = 1.045

    func configure(settings: SettingsStore, engine: PlayerEngine, spectrum: SpectrumEngine) {
        guard self.engine == nil else { return }
        self.settings = settings
        self.engine = engine
        self.spectrum = spectrum

        // v2.4.0 — 바탕화면 배경 옵션(색 메시 / 블러 표지 · 움직임 · 물결 왜곡 · 강도)을 모델에 연결
        model.backgroundStyle = settings.wallpaperBackgroundStyle
        model.meshRichness = settings.wallpaperMeshRichness
        model.motionEnabled = settings.wallpaperMotionEnabled
        model.rippleEnabled = settings.wallpaperRippleEnabled
        model.rippleStrength = min(2.0, max(0.2, settings.wallpaperRippleStrength))

        // v2.5.5 — 흐르는 색 메시 색감(앨범 색 다채롭게 ↔ 오로라·보색 확장) 변경 → 배경에 바로 반영
        settings.$wallpaperMeshRichness.receive(on: RunLoop.main).sink { [weak self] mode in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.model.meshRichness != mode { self.model.meshRichness = mode }
            }
        }.store(in: &cancellables)

        settings.$wallpaperBackgroundStyle.receive(on: RunLoop.main).sink { [weak self] style in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.model.backgroundStyle != style { self.model.backgroundStyle = style }
            }
        }.store(in: &cancellables)

        settings.$wallpaperMotionEnabled.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.model.motionEnabled != on { self.model.motionEnabled = on }
            }
        }.store(in: &cancellables)

        settings.$wallpaperRippleEnabled.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.model.rippleEnabled != on { self.model.rippleEnabled = on }
                if !on { self.model.ripples.clear() }
            }
        }.store(in: &cancellables)

        settings.$wallpaperRippleStrength.receive(on: RunLoop.main).sink { [weak self] value in
            Task { @MainActor [weak self] in
                let clamped = min(2.0, max(0.2, value))
                guard let self = self else { return }
                if abs(self.model.rippleStrength - clamped) > 0.0001 { self.model.rippleStrength = clamped }
            }
        }.store(in: &cancellables)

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
        // v2.4.0: 바탕화면이 숨거나 가려졌을 때는 발행하지 않는다.
        engine.$lyricPosition.receive(on: RunLoop.main).sink { [weak self] pos in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                guard self.isActive, !self.suspended, !self.model.occluded else { return }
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

        // v2.4.0 — 표지에서 뽑은 5색 팔레트 → 흐르는 색 메시 배경
        engine.$albumMesh.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateMeshColors()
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
                if self.enabled && !self.suspended { self.revealWindowsIfNeeded() }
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
        let playingChanged = model.isPlaying != playing
        if playingChanged { model.isPlaying = playing }
        // v2.3.1: 음악이 멈추면 물방울 파문도 즉시 멈춘다.
        if !playing { model.ripples.clear() }
        syncLyricsState()
        scheduleAmbientIfNeeded()
        // v2.4.4 — 재생 중일 때만 라이브 바탕화면을 보여 준다:
        // 재생 시작(false→true) → 페이드 + 살짝 줌인으로 등장 / 일시정지·정지 → 0.45초 페이드아웃 후 orderOut.
        if playingChanged {
            if playing { revealWindowsIfNeeded() } else { fadeOutWindows() }
        }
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

    /// 스펙트럼 6밴드에서 **저음(서브베이스·베이스 = 킥·베이스라인)만** 읽어, 확 올라오는 **온셋 피크**에만
    /// 앨범 테두리 파문을 띄운다. 중음·보컬·고음 밴드는 보지 않는다 (v2.3.3 — 박자는 저음만).
    /// 재생 중이 아니거나 바탕화면이 꺼져·가려져 있으면 아무것도 하지 않는다.
    private func handleSpectrum(_ bars: [Double]) {
        guard bars.count >= 6 else { return }
        let bass = bars[0] * 0.68 + bars[1] * 0.32
        let rise = bass - previousBassEnergy
        previousBassEnergy = bass
        // v2.4.0: 가려졌거나(occluded) 왜곡 설정이 꺼졌을 때는 파문을 만들지 않는다.
        guard model.isPlaying, isActive, !suspended, !model.occluded, model.rippleEnabled else {
            if !model.ripples.drops.isEmpty { model.ripples.clear() }
            return
        }
        let now = CACurrentMediaTime()
        let isOnset = bass > 0.46 && rise > 0.05
        guard isOnset, now - lastRippleSpawn >= rippleCooldown else { return }
        lastRippleSpawn = now
        model.ripples.spawn()
    }

    /// v2.4.0 — 표지에서 뽑은 5색 팔레트를 흐르는 색 메시 배경으로 옮긴다.
    /// v2.6.0 — 하드 스냅 대신 `setMeshColors`로 0.9초 easeInOut 크로스페이드한다.
    private func updateMeshColors() {
        guard let engine = engine else { return }
        let key = engine.snapshot.isActive ? engine.snapshot.trackKey : ""
        let palette = engine.albumMesh
        let isFallback = palette == .fallback
        // v2.6.0 — "가끔씩 배경이 확바뀌는데? / 순간이동같이" 수정:
        // ① 같은 곡의 팔레트를 이미 갖고 있으면 다시 계산·덮어쓰지 않는다 (같은 곡 안 색 재배열 방지).
        if key == model.meshColorsTrackKey {
            if isFallback { return }                 // 같은 곡을 폴백으로 되돌리지 않는다
            if !model.meshColorsAreFallback { return } // 이미 진짜 팔레트를 갖고 있다 → 그대로 유지
        } else {
            // ② 곡이 실제로 바뀜: 새 곡의 진짜 팔레트가 아직 없으면(폴백) 이전 곡 색을 그대로 두고 기다린다
            //    — 폴백으로 한 번 튀었다가 다시 바뀌는 '확' 플립을 막는다.
            if isFallback { return }
        }
        let colors = palette.colors.map { Color(nsColor: $0) }
        model.noteMeshColorsApplied(trackKey: key, isFallback: isFallback)
        // ③ 새 곡의 진짜 팔레트는 0.9초 easeInOut 크로스페이드로 부드럽게 섞여 넘어간다.
        model.setMeshColors(colors)
    }

    // MARK: - 가려짐(occlusion) 감시 (v2.4.0 — 가려진 배경은 0 fps)
    // v2.4.4: 배경 모션은 이제 컨트롤러의 Timer가 아니라 `AmbientWallpaperBackground` 안의
    // `TimelineView(.animation(minimumInterval: 1/60, paused: !motionAnimating))`가 구동한다.
    // `occluded` · `!isPlaying` · `!motionEnabled` 중 하나라도 해당하면 paused → 정확히 0 fps.

    private func observeOcclusion(of window: NSWindow) {
        let token = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshOcclusion()
            }
        }
        occlusionTokens.append(token)
    }

    /// 바탕화면 창이 하나도 보이지 않으면(다른 앱 창에 완전히 덮임·숨김) occluded = true.
    private func refreshOcclusion() {
        let anyVisible = windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
        let nowOccluded = !anyVisible
        if model.occluded != nowOccluded { model.occluded = nowOccluded }
        if nowOccluded && !model.ripples.drops.isEmpty { model.ripples.clear() }
    }

    /// 앨범 팔레트의 밝은 색을 물결 왜곡의 옅은 스페큘러(코스틱) 하이라이트에 쓴다.
    private func updateRippleTint() {
        guard let engine = engine else { return }
        let palette = engine.albumPalette
        let blended = palette.top.blended(withFraction: 0.45, of: .white) ?? palette.top
        guard let rgb = blended.usingColorSpace(.sRGB) else { return }
        let tint = SIMD3<Float>(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent))
        if model.rippleTintRGB != tint { model.rippleTintRGB = tint }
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

    // MARK: - 표시 상태 (v2.4.4 — 재생 중일 때만 보인다: 스르륵 페이드 + 살짝 줌인)

    /// 설정 토글 · 잠금 상태 · 화면 잠자기 상태에 따라 창을 보이거나 숨긴다.
    /// v2.4.4 — 재생 중이 아니면 아무것도 띄우지 않는다: 이미 떠 있으면 0.45초 페이드아웃 후 `orderOut`(0% CPU/GPU).
    /// 재생이 시작되면 0.65초 easeOut으로 opacity 0→1 · scale 1.045→1.0 으로 부드럽게 나타난다.
    func setEnabled(_ enabled: Bool, suspended: Bool) {
        self.enabled = enabled
        self.suspended = suspended
        if !enabled {
            model.ripples.clear()
            closeWindows()
            statusText = "꺼짐"
        } else if suspended {
            model.ripples.clear()
            cancelRevealTransition()
            hideWindowsImmediately()
            statusText = "잠금 중에는 숨겨요"
        } else if model.isPlaying {
            revealWindowsIfNeeded()
        } else {
            fadeOutWindows()
            if !isActive {
                statusText = "재생 중일 때만 바탕화면에 표시해요"
            }
        }
    }

    /// 재생 시작(false→true) 때 부드럽게 등장: opacity 0→1 + scale 1.045→1.0, 0.65초 easeOut.
    private func revealWindowsIfNeeded() {
        guard engine != nil, enabled, !suspended, model.isPlaying else { return }
        // 이미 보이고 있거나 등장 중이면 그대로 둔다. 퇴장 중이었다면 중단하고 다시 등장으로 전환한다.
        if isActive && revealTransition?.kind != .hiding { return }

        let wasHiding = revealTransition?.kind == .hiding
        let fromOpacity: Double = wasHiding ? Double(windows.first?.alphaValue ?? 0) : 0
        let fromScale: Double = wasHiding ? model.revealScale : Self.revealStartScale

        syncWindows()
        model.revealScale = fromScale
        for w in windows { w.alphaValue = CGFloat(fromOpacity) }
        isActive = true
        if model.occluded { model.occluded = false }
        for w in windows { w.orderFrontRegardless() }
        updateRippleTint()
        updateMeshColors()
        scheduleAmbientIfNeeded()
        // 창이 막 올라오면 occlusionState가 아직 안 갱신될 수 있어 잠시 뒤 한 번 더 확인한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            Task { @MainActor [weak self] in self?.refreshOcclusion() }
        }
        statusText = "라이브 가사 바탕화면 표시 중 — 왼쪽 앨범 표지 · 오른쪽 실시간 가사"
        startRevealTransition(kind: .revealing, fromOpacity: fromOpacity, fromScale: fromScale)
    }

    /// 일시정지·정지 → 0.45초 페이드아웃 뒤 `orderOut` (그 뒤 0% CPU/GPU).
    private func fadeOutWindows() {
        guard isActive else { return }
        model.ripples.clear()
        if revealTransition?.kind == .hiding { return }
        let fromOpacity = Double(windows.first?.alphaValue ?? 0)
        if fromOpacity <= 0.001 {
            finishHide()
            return
        }
        startRevealTransition(kind: .hiding, fromOpacity: fromOpacity, fromScale: model.revealScale)
    }

    private func startRevealTransition(kind: RevealTransition.Kind, fromOpacity: Double, fromScale: Double) {
        stopRevealTimer()
        let duration = kind == .revealing ? Self.revealDuration : Self.hideDuration
        revealTransition = RevealTransition(kind: kind, start: CACurrentMediaTime(), duration: duration,
                                            fromOpacity: fromOpacity, fromScale: fromScale)
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stepRevealTransition() }
        }
        RunLoop.main.add(timer, forMode: .common)
        revealTimer = timer
        stepRevealTransition()
    }

    private func stepRevealTransition() {
        guard let t = revealTransition else {
            stopRevealTimer()
            return
        }
        let raw = min(1.0, max(0.0, (CACurrentMediaTime() - t.start) / t.duration))
        switch t.kind {
        case .revealing:
            // easeOutCubic — 스르륵 빠르게 나타나 끝에서 부드럽게 정착한다.
            let eased = 1.0 - pow(1.0 - raw, 3.0)
            let opacity = t.fromOpacity + (1.0 - t.fromOpacity) * eased
            let scale = t.fromScale + (1.0 - t.fromScale) * eased
            for w in windows { w.alphaValue = CGFloat(opacity) }
            if abs(model.revealScale - scale) > 0.0004 { model.revealScale = scale }
            if raw >= 1.0 {
                for w in windows { w.alphaValue = 1.0 }
                model.revealScale = 1.0
                revealTransition = nil
                stopRevealTimer()
            }
        case .hiding:
            // 0.45초 동안 smoothstep 페이드아웃 — 줌은 그대로 둔다.
            let eased = raw * raw * (3.0 - 2.0 * raw)
            let opacity = t.fromOpacity * (1.0 - eased)
            for w in windows { w.alphaValue = CGFloat(opacity) }
            if raw >= 1.0 {
                finishHide()
            }
        }
    }

    private func finishHide() {
        stopRevealTimer()
        revealTransition = nil
        for w in windows {
            w.orderOut(nil)
            w.alphaValue = 1.0
        }
        isActive = false
        model.revealScale = 1.0
        model.ripples.clear()
        refreshOcclusion()
        if enabled && !suspended {
            statusText = "재생 중일 때만 바탕화면에 표시해요"
        }
    }

    /// 잠금·화면 잠자기처럼 즉시 숨겨야 할 때 (애니메이션 없음).
    private func hideWindowsImmediately() {
        stopRevealTimer()
        revealTransition = nil
        model.ripples.clear()
        for w in windows {
            w.orderOut(nil)
            w.alphaValue = 1.0
        }
        isActive = false
        model.revealScale = 1.0
        refreshOcclusion()
    }

    private func cancelRevealTransition() {
        stopRevealTimer()
        revealTransition = nil
    }

    private func stopRevealTimer() {
        revealTimer?.invalidate()
        revealTimer = nil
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
        stopRevealTimer()
        revealTransition = nil
        model.ripples.clear()
        model.revealScale = 1.0
        for w in windows {
            w.orderOut(nil)
            w.alphaValue = 1.0
            w.contentView = nil
        }
        windows.removeAll()
        let nc = NotificationCenter.default
        for token in occlusionTokens { nc.removeObserver(token) }
        occlusionTokens.removeAll()
        isActive = false
        if model.occluded { model.occluded = false }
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
        // v2.4.0: 이 창이 다른 앱 창에 완전히 가려지면 배경 애니메이션·물결 셰이더를 0 fps로 멈춘다.
        observeOcclusion(of: w)
        return w
    }

    func shutdown() {
        ambientTask?.cancel()
        ambientTask = nil
        let nc = NotificationCenter.default
        for token in occlusionTokens { nc.removeObserver(token) }
        occlusionTokens.removeAll()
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
    /// v2.3.1: 활성 가사 줄 호흡 스케일이 구독하는 스펙트럼 (없으면 조용히 비활성).
    let spectrum: SpectrumEngine?

    /// v2.3.3: 앨범 표지의 실제 화면 프레임 — 물결 왜곡 셰이더의 라운드 사각형 SDF 중심·크기를
    /// 앨범이 왼쪽 ↔ 가운데로 미끄러질 때도 정확히 따라가게 한다.
    @State private var albumFrame: CGRect = .zero
    private static let wallpaperSpace = "syncnotch.wallpaper"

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
            let meshStyle = model.backgroundStyle == .fluidMesh

            ZStack {
                // 1) 꽉 찬 배경 — v2.4.0: 기본은 앨범 5색이 천천히 소용돌이치는 **흐르는 색 메시**,
                //    설정에서 바꾸면 예전의 정적 블러 앨범 표지. 어느 쪽이든 저음 파문이 살아 있을 때만
                //    Metal `layerEffect`(진짜 물결 왜곡)가 이 배경 레이어에만 걸린다.
                AmbientWallpaperBackground(model: model, ripples: model.ripples, albumFrame: albumFrame, viewSize: size)

                // 2) 어두운 앰비언트 스크림 (가독성 + 무드) — 색 메시일 때는 색이 살아 있도록 조금 더 옅게
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(meshStyle ? 0.20 : 0.28), location: 0.0),
                        .init(color: Color.black.opacity(meshStyle ? 0.12 : 0.20), location: 0.45),
                        .init(color: Color.black.opacity(meshStyle ? 0.36 : 0.44), location: 1.0)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                LinearGradient(
                    colors: [Color.black.opacity(meshStyle ? 0.16 : 0.24), Color.clear, Color.black.opacity(meshStyle ? 0.20 : 0.28)],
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
            .coordinateSpace(.named(Self.wallpaperSpace))
            .animation(.spring(response: 0.55, dampingFraction: 0.86), value: model.hasNoLyrics)
            .onPreferenceChange(AlbumFramePreferenceKey.self) { rect in
                if rect != albumFrame { albumFrame = rect }
            }
        }
        .ignoresSafeArea()
        // v2.4.4 — 재생 시작 시 1.045 → 1.0으로 부드럽게 줌인하며 등장 (창 alphaValue 페이드와 함께).
        .scaleEffect(CGFloat(model.revealScale), anchor: .center)
    }

    // MARK: 왼쪽

    private func leftColumn(artSide: CGFloat, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 26) {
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
            .background(
                // v2.3.3: 앨범 표지의 실제 프레임(전체 화면 좌표)을 재어 물결 왜곡 셰이더의 SDF에 넘긴다.
                // 앨범이 왼쪽 ↔ 가운데로 스프링 이동할 때도 그 위치를 그대로 따라간다.
                GeometryReader { proxy in
                    Color.clear.preference(key: AlbumFramePreferenceKey.self,
                                           value: proxy.frame(in: .named(Self.wallpaperSpace)))
                }
            )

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
                            // v2.3.3 끊김 없는 가사 스크롤:
                            // - 캐스케이드 지연은 **화면에 보이는 아래 6줄까지만** — `min(rel, 6) * 0.032` (최대 0.19초).
                            //   예전엔 `rel * 0.038`이라 40번째 줄이 1.52초 늦게 출발해 스프링들이 뒤엉켰다.
                            // - 뷰포트에서 멀리 벗어난 줄(`abs(rel) > 10`)은 텍스트·스프링 애니메이션을 아예 돌리지 않고
                            //   같은 높이의 빈 자리만 유지한다(레이아웃·스크롤 오프셋은 그대로).
                            if distance <= 10 {
                                let delay = Double(min(max(0, rel), 6)) * 0.032
                                let rowOpacity: Double = isActive ? 1.0 : (rel < 0 ? (distance == 1 ? 0.42 : (distance == 2 ? 0.24 : 0.13)) : (distance == 1 ? 0.38 : 0.16))
                                lyricRow(index: i,
                                         isActive: isActive,
                                         rowOpacity: rowOpacity,
                                         rowScale: isActive ? 1.0 : (distance == 1 ? 0.96 : 0.94),
                                         fontSize: layout.fontSize,
                                         rowHeight: layout.rowHeights[i],
                                         width: width,
                                         nextTime: i + 1 < count ? model.lines[i + 1].time : model.lines[i].time + 6.0,
                                         // v2.4.0: 바탕화면이 다른 앱 창에 가려지면 가사 호흡 구독을 끈다.
                                         spectrum: model.occluded ? nil : spectrum)
                                    // v2.3.3: 줄마다 따로 `.id(...)`를 붙이지 않는다 — 바깥 VStack의 `.id(model.trackKey)`가
                                    // 곡이 바뀔 때 모든 줄과 카라오케 진행률을 깨끗이 새로 시작하게 해 준다.
                                    // (줄마다 별도 id를 붙이면 줄 전환 때마다 뷰가 다시 만들어져 한 프레임 튀는 끊김이 생겼다)
                                    .offset(y: rowYOffset)
                                    .animation(.spring(response: 0.52, dampingFraction: 0.86).delay(delay), value: current)
                            } else {
                                Color.clear
                                    .frame(width: width, height: layout.rowHeights[i])
                            }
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

    private func lyricRow(index i: Int, isActive: Bool, rowOpacity: Double, rowScale: CGFloat,
                          fontSize: CGFloat, rowHeight: CGFloat, width: CGFloat, nextTime: Double,
                          spectrum: SpectrumEngine?) -> some View {
        let line = model.lines[i]
        let raw = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words: [LyricWord]? = (line.words?.isEmpty == false) ? line.words : nil
        // v2.3.3: 활성/비활성에 따라 뷰 종류를 갈아 끼우지 않는다 — 하나의 안정된 뷰 아이덴티티
        // (`LyricLineContent` + 항상 붙어 있는 `ActiveLineBreath`)가 색·불투명도·스케일만 부드럽게 바꾼다.
        return LyricLineContent(text: raw, fontSize: fontSize, words: words, lineEnd: nextTime,
                                isActive: isActive, playhead: model.playhead)
            .modifier(ActiveLineBreath(spectrum: spectrum, isActive: isActive))
            .frame(width: width, alignment: .leading)
            .frame(height: rowHeight, alignment: .center)
            .scaleEffect(rowScale, anchor: .leading)
            .opacity(rowOpacity)
    }
}

/// v2.3.3 — 재생 중인 **활성 가사 줄 전용** 호흡 스케일 (저음 전용).
/// - `SpectrumEngine`의 30fps `bars`에서 **저음(서브베이스·베이스 = 킥·베이스라인)만** 읽는다.
///   보컬·중음·고음 밴드는 무시하므로 박자(킥)에만 정확히 맞춰 움직인다.
/// - 활성 줄이 아니면 스케일이 조용히 1.0으로 가라앉는다 — 모디파이어는 모든 줄에 항상 붙어 있어
///   줄이 활성 ↔ 비활성으로 바뀔 때 뷰가 새로 만들어지지 않는다(끊김 없는 전환).
/// - 어택은 빠르게(킥을 바로 따라가고), 릴리즈는 느리게(스르륵 잦아드는 감쇠) — 박자 사이에 잔잔히 쉰다.
private struct ActiveLineBreath: ViewModifier {
    let spectrum: SpectrumEngine?
    let isActive: Bool
    @State private var scale: CGFloat = 1.0

    private static func targetScale(_ bars: [Double]) -> CGFloat {
        guard bars.count >= 6 else { return 1.0 }
        let bass = bars[0] * 0.68 + bars[1] * 0.32
        let drive = min(1.0, max(0.0, (bass - 0.24) / 0.60))
        // smoothstep — 킥에 바로 반응하되 피크 부근에서 완만하게 둥글어지는 곡선.
        let eased = drive * drive * (3.0 - 2.0 * drive)
        return 1.0 + CGFloat(eased) * 0.060
    }

    func body(content: Content) -> some View {
        Group {
            if let spectrum = spectrum {
                content
                    .scaleEffect(scale, anchor: .leading)
                    .onReceive(spectrum.$bars) { bars in
                        let target = isActive ? Self.targetScale(bars) : 1.0
                        let attack: CGFloat = 0.46
                        let release: CGFloat = 0.13
                        var next = scale + (target - scale) * (target > scale ? attack : release)
                        if target == 1.0 && abs(next - 1.0) < 0.001 { next = 1.0 }
                        if next != scale { scale = next }
                    }
            } else {
                content.scaleEffect(scale, anchor: .leading)
            }
        }
    }
}

/// v2.3.3 — 앨범 표지의 실제 프레임(전체 화면 좌표)을 물결 왜곡 배경 레이어로 전달한다.
private struct AlbumFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let rect = nextValue()
        if rect.width > 0 && rect.height > 0 { value = rect }
    }
}

/// v2.4.0 — 라이브 가사 바탕화면의 **배경 레이어**.
/// - 기본 스타일은 표지 5색이 활발하게 소용돌이치는 **흐르는 색 메시**(`FluidMeshBackground`),
///   설정에서 바꾸면 정적 블러 앨범 표지(`BreathingAmbientImage` — 움직임 ON이면 아주 느리게 숨 쉰다).
/// - 저음 온셋 파문이 살아 있고 화면에 보이며 설정이 켜져 있을 때만 60fps `TimelineView`로
///   Metal `layerEffect`(진짜 물결 왜곡)를 적용한다 — 왜곡은 이 배경 레이어에만 적용되므로
///   앨범 표지·제목·가사는 항상 선명하다.
/// - 파문이 없거나 일시정지·잠금·가려짐(occluded)·설정 OFF면 `TimelineView`가 paused로 완전히 멈춘다(0 fps).
/// - v2.6.0: 배경 모션의 안쪽 `TimelineView`는 **30fps(`minimumInterval: 1/30`)**로 제한하고
///   `FluidMeshBackground`를 **0.5× 내부 해상도**로 그려 GPU 부담을 크게 줄였다(부드러운 그라데이션은
///   GPU 바이쿨리어 필터 업스케일로도 차이를 알 수 없다).
/// - v2.6.0: 물결은 파문이 **실제로 퍼지는 동안만** 켜진다 — `ripples.isEmpty`이면 `layerEffect`와
///   바깥 `TimelineView`를 통째로 거치지 않아 평소 재생 중 Metal 셰이더 비용이 **0**이다.
/// - v2.4.4: 배경 모션 자체도 안쪽 `TimelineView`가 구동한다 — 움직임 ON · 재생 중 · 화면에 보임일 때만
///   살아 움직이고, 가려지거나 · 일시정지 · 움직임 OFF면 정확히 0 fps로 그 자리에 머문다.
/// - `default.metallib`이 번들에 없으면(비정상 환경) 조용히 원본 배경만 그린다 — 크래시 없음.
private struct AmbientWallpaperBackground: View {
    @ObservedObject var model: LiveLyricsWallpaperModel
    @ObservedObject var ripples: LiveWallpaperRippleModel
    let albumFrame: CGRect
    let viewSize: CGSize

    /// v2.4.4 — 배경 모션(색 메시 소용돌이 · 정적 표지 호흡)을 살아 있게 할 조건:
    /// 움직임 설정 ON · 음악 재생 중 · 화면에 보임(가려지지 않음). 하나라도 빠지면 paused(0 fps).
    private var motionAnimating: Bool {
        model.motionEnabled && model.isPlaying && !model.occluded
    }

    /// v2.6.0 — 물결 왜곡을 켜야 하는지: 파문이 실제로 퍼지고 있고 · 보이고 · 설정 ON · 셰이더 있음.
    private var rippleActive: Bool {
        WaterRippleShader.isAvailable && model.rippleEnabled && !model.occluded && !ripples.drops.isEmpty
    }

    var body: some View {
        Group {
            if rippleActive {
                // v2.6.1 — 프레임 드랍 수정: 물결 왜곡을 **0.5× 논리 크기 레이어**에 먼저 그리고 GPU가 2×로 부드럽게 업스케일한다.
                // 레이어 텍스처가 1/4 픽셀이라 `layerEffect` 프래그먼트 셰이더 호출이 4× 줄어든다.
                rippleStage
            } else {
                // 유휴(파문 없음): `layerEffect`·TimelineView 없이 원본 배경만 그린다.
                ambientBase(size: viewSize)
            }
        }
    }

    /// v2.6.1 — 물결 왜곡 전용 얇은 레이어.
    /// - 배경을 `viewSize × rippleRenderScale`(0.5×) 크기로 그린 뒤 그 레이어에만 `layerEffect`를 건다.
    /// - 30fps TimelineView(1/60 → 1/30)로 셰이더·발행 빈도를 절반으로.
    /// - 셰이더의 좌표·상수(pt 기준)는 `renderScale`을 곱해 맞춰 시각적 크기·파장은 1:1 그대로다.
    private var rippleStage: some View {
        let rs = Self.rippleRenderScale
        let low = CGSize(width: max(1, viewSize.width * rs), height: max(1, viewSize.height * rs))
        return TimelineView(.animation(minimumInterval: Self.rippleFrameInterval, paused: false)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            if !model.occluded, !ripples.drops.isEmpty,
               let shader = WaterRippleShader.makeShader(now: now, drops: ripples.drops,
                                                          viewSize: viewSize, albumFrame: albumFrame,
                                                          tint: model.rippleTintRGB,
                                                          strength: model.rippleStrength,
                                                          renderScale: rs) {
                ambientBase(size: low)
                    .frame(width: low.width, height: low.height)
                    .layerEffect(shader, maxSampleOffset: WaterRippleShader.scaledMaxSampleOffset(renderScale: rs), isEnabled: true)
                    .scaleEffect(1.0 / rs, anchor: .center)
                    .frame(width: viewSize.width, height: viewSize.height)
                    .clipped()
            } else {
                ambientBase(size: viewSize)
            }
        }
    }

    /// 현재 설정된 배경 스타일 그대로(크기만 받아서 그린다).
    @ViewBuilder private func ambientBase(size: CGSize) -> some View {
        if model.backgroundStyle == .fluidMesh {
            FluidMeshBackground(colors: model.meshColors,
                                 previousColors: model.meshColorsPrevious,
                                 fadeStart: model.meshColorFadeStart,
                                 fadeDuration: LiveLyricsWallpaperModel.meshColorFadeDuration,
                                 clock: model.meshClock,
                                 size: size, animating: motionAnimating,
                                 richness: model.meshRichness)
        } else if let bg = model.ambientImage {
            BreathingAmbientImage(image: bg, clock: model.breathClock,
                                  size: size, animating: motionAnimating)
        } else {
            // 표지 준비 전에는 기본 색 메시로 부드럽게 보여 준다.
            FluidMeshBackground(colors: model.meshColors,
                                 previousColors: model.meshColorsPrevious,
                                 fadeStart: model.meshColorFadeStart,
                                 fadeDuration: LiveLyricsWallpaperModel.meshColorFadeDuration,
                                 clock: model.meshClock,
                                 size: size, animating: motionAnimating,
                                 richness: model.meshRichness)
        }
    }

    // MARK: - v2.6.1 프레임 드랍 상수
    /// 물결 왜곡 레이어의 렌더링 배율 — 0.5× (프래그먼트 셰이더 4× 절감, 업스케일은 GPU 바이쿨리어).
    static let rippleRenderScale: CGFloat = 0.5
    /// 물결 왜곡 프레임 간격 — 30fps.
    static let rippleFrameInterval: Double = 1.0 / 30.0
}

/// v2.4.4 — 정적 블러 앨범 표지 배경에 아주 느린 회전(±1.1°)과 스케일 호흡(1.065…1.105)을 더한다.
/// - `움직임 ON`이면 정지 사진처럼 얼어붙어 보이지 않고 은은하게 살아 숨 쉰다.
/// - 회전해도 화면 가장자리가 드러나지 않도록 최소 스케일 1.065 이상을 유지한다.
/// - `TimelineView(.animation(minimumInterval: 1/60, paused: !animating))`가 VSync 60fps로 구동하고,
///   가려짐 · 일시정지 · 움직임 OFF면 paused(0 fps)로 그 자리에 멈춘다.
private struct BreathingAmbientImage: View {
    let image: NSImage
    let clock: AmbientBreathClock
    let size: CGSize
    let animating: Bool

    var body: some View {
        // v2.6.0 — 아주 느린 호흡이므로 30fps면 충분하다 (GPU·배터리 부담 감소).
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animating)) { timeline in
            let t = clock.elapsed(at: timeline.date.timeIntervalSinceReferenceDate)
            let angle = sin(t * 0.34) * 1.1
            let scale = CGFloat(1.085 + 0.020 * sin(t * 0.47 + 0.9))
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .scaleEffect(scale)
                .rotationEffect(.degrees(angle))
                .clipped()
        }
    }
}

/// v2.5.5 — 앨범 표지에서 뽑은 색(보라·회색 포함)이 화면 곳곳을 헤엄치며 뒤섞여 흐르는 **색 메시 배경**.
/// - **8개의 작고 진한 보석 방울**: 깊은 바탕 3개(`normal`) + 빛나는 강조 5개(`screen` / `plusLighter`).
///   예전에는 큰 `0.57~0.66` 블롭 5개가 모두 `normal` 알파로 서로 위에 덧칠해져 뒤의 블롭이 앞을 덮어 버렸다.
///   이제 Canvas의 **진짜 블렌드 모드**로 색이 섞이고 빛난다(반지름 0.31…0.48 · 알파 0.62…0.78).
/// - **v2.5.5 채도 부스트는 색이 있는 색에만**: `s ≥ 0.16` 인 색은 채도 ×1.34, 회색·실버·차콜·크림 같은
///   중성색(`s < 0.16`)은 채도를 지켜 미스트 실버그레이로 빛난다(보라로 물들지 않음). 밝기 바닥은 0.22.
/// - **v2.5.5 `meshRichness`**: `album`(기본)은 표지에서 뽑은 색 그대로, `aurora`는 앨범의 지배 색상(H)에서
///   아날로그(±28°)·삼각·보색(+110° / −70°) 리본 색을 합성해 단색·두 색 표지도 여러 빛깔의 오로라 띠로 피어난다.
/// - v2.4.4: `TimelineView(.animation(minimumInterval: 1/60, paused: !animating))`가 매 VSync 프레임
///   `FluidMeshClock.phase(at:)`를 진행시킨다 — 120Hz ProMotion에서 정확히 2:1(60fps). 멈춰 있으면 0 fps.
private struct FluidMeshBackground: View {
    let colors: [Color]
    /// v2.6.0 — 팔레트 크로스페이드: 이전 색 · 시작 시각 · 길이(초, 0.9s easeInOut).
    var previousColors: [Color] = []
    var fadeStart: Date = .distantPast
    var fadeDuration: Double = 0.9
    let clock: FluidMeshClock
    let size: CGSize
    let animating: Bool
    /// v2.5.5 — 색감 모드 (앨범 색 다채롭게 / 오로라·보색 확장).
    var richness: WallpaperMeshRichness = .album

    /// v2.6.0 — 내부 렌더링 해상도 배율 (0.45~0.5×) — GPU 비용을 4분의 1로.
    /// v2.6.1 — 0.5× → **0.35×**: 부드러운 색 메시는 GPU 바이쿨리어 업스케일과 거의 구분되지 않으면서 픽셀 부담이 2× 더 줄어든다.
    static let renderScale: CGFloat = 0.35
    /// v2.6.0 — 느리게 떠다니는 방울은 30fps면 60fps와 구분되지 않는다 (GPU 부담 절반).
    /// v2.6.1 — **24fps**: 아주 느리게 흐르는 그라데이션엔 충분하고 WindowServer를 120Hz로 지키기에 더 가볍다.
    static let frameInterval: Double = 1.0 / 24.0

    // v2.5.5 — 8개의 작고 진한 보석 방울: 0…2 = 깊은 바탕(anchor, normal) · 3…7 = 빛나는 강조(accent, screen/plusLighter)
    private static let blobCount = 8
    private static let orbitX: [CGFloat] = [0.34, 0.40, 0.36, 0.44, 0.41, 0.38, 0.43, 0.37]
    private static let orbitY: [CGFloat] = [0.27, 0.33, 0.34, 0.30, 0.35, 0.31, 0.26, 0.36]
    private static let speed: [Double] = [0.92, -0.74, 0.58, -0.84, 0.68, -0.62, 0.78, -0.70]
    private static let radiusScale: [CGFloat] = [0.48, 0.44, 0.40, 0.36, 0.34, 0.33, 0.32, 0.31]
    private static let alpha: [Double] = [0.78, 0.74, 0.70, 0.70, 0.68, 0.66, 0.64, 0.62]
    /// v2.6.0 — "부담스럽기도 하고…" 수정: `.plusLighter` · `.screen` 가산 블렌드는 밝은 네온 핫스팟을 만들어
    /// 눈부셨다 → **전부 부드러운 `.normal`**(벨벳처럼 겹쳐 섞임)으로 바꿨다 — 번쩍임·네온 핫스팟 없음.
    private static let blend: [GraphicsContext.BlendMode] = [.normal, .normal, .normal, .normal, .normal, .normal, .normal, .normal]
    /// v2.5.5 — 색 메시 전용 채도 부스트(×1.34 — 색이 있는 색에만 적용).
    private static let saturationBoost: CGFloat = 1.34
    /// v2.5.5 — 이 채도 미만은 중성색(회색·실버·차콜·크림)으로 보고 채도를 부풀리지 않는다.
    private static let neutralSaturationThreshold: CGFloat = 0.16
    /// v2.5.5 — 밝기 바닥(어두운 파랑·보라도 또렷하게 빛나도록).
    private static let brightnessFloor: CGFloat = 0.22
    /// v2.5.5 — 오로라 모드 합성 각도(도): 아날로그 ±28°, 삼각·보색 +110° / −70°.
    private static let auroraAnalogous: [Double] = [28, -28, 110, -70]

    /// 표지에서 뽑은 원본 색(가공 전).
    private func raw(_ index: Int, in source: [Color]) -> Color {
        guard !source.isEmpty else { return Color(hexValue: 0x2A2A44) }
        return source[index % source.count]
    }

    /// `Color`를 sRGB HSB로 바꿔 **색이 있는 색만** 채도를 올린다(×1.34).
    /// - 중성색(`s < 0.16`)은 원래의 은은한 색조·낮은 채도를 그대로 두고 밝기만 최소 0.22로 올린다 —
    ///   보라+회색 표지에서 회색이 보라로 물들지 않고 미스트 실버그레이로 빛난다.
    private static func vivid(_ color: Color, brighten: CGFloat = 1.0) -> Color {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return color }
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < neutralSaturationThreshold {
            let liftedB = min(1.0, max(brightnessFloor, b * brighten))
            return Color(hue: Double(h), saturation: Double(s), brightness: Double(liftedB), opacity: Double(a))
        }
        let boostedS = min(1.0, max(0.0, s * saturationBoost))
        let liftedB = min(1.0, max(brightnessFloor, b * 1.04 * brighten))
        return Color(hue: Double(h), saturation: Double(boostedS), brightness: Double(liftedB), opacity: Double(a))
    }

    /// 지금 모드의 8방울 색 팔레트 (앞 3개 = 바탕 anchor, 뒤 5개 = 강조 accent).
    private func palette(for source: [Color]) -> [Color] {
        let base: [Color] = (0..<5).map { Self.vivid(raw($0, in: source)) }
        let anchors: [Color] = [base[0], base[1], base[2]]
        let accents: [Color]
        switch richness {
        case .album:
            accents = [
                Self.vivid(raw(3, in: source), brighten: 1.10),
                Self.vivid(raw(4, in: source), brighten: 1.10),
                Self.vivid(raw(0, in: source), brighten: 1.14),
                Self.vivid(raw(3, in: source), brighten: 1.16),
                Self.vivid(raw(4, in: source), brighten: 1.16)
            ]
        case .aurora:
            accents = auroraAccents(from: base, source: source)
        }
        return anchors + accents
    }

    /// v2.6.0 — 이전 팔레트 → 새 팔레트를 0.9초 easeInOut(smoothstep)으로 색 보간한다.
    /// 교체 직후가 아니면(평소) 새 팔레트를 그대로 돌려준다.
    private func blendedPalette(at now: Double) -> [Color] {
        let target = palette(for: colors)
        guard fadeDuration > 0.01, !previousColors.isEmpty, previousColors != colors else { return target }
        let elapsed = now - fadeStart.timeIntervalSinceReferenceDate
        guard elapsed >= 0, elapsed < fadeDuration else { return target }
        let t = min(1.0, max(0.0, elapsed / fadeDuration))
        let eased = t * t * (3.0 - 2.0 * t)   // easeInOut
        let from = palette(for: previousColors)
        return zip(from, target).map { Self.mixColor($0, $1, eased) }
    }

    /// 두 `Color`를 sRGB에서 성분별로 선형 보간한다.
    private static func mixColor(_ a: Color, _ b: Color, _ t: Double) -> Color {
        guard let na = NSColor(a).usingColorSpace(.sRGB), let nb = NSColor(b).usingColorSpace(.sRGB) else { return b }
        let k = CGFloat(min(1.0, max(0.0, t)))
        return Color(.sRGB,
                     red: Double(na.redComponent + (nb.redComponent - na.redComponent) * k),
                     green: Double(na.greenComponent + (nb.greenComponent - na.greenComponent) * k),
                     blue: Double(na.blueComponent + (nb.blueComponent - na.blueComponent) * k),
                     opacity: Double(na.alphaComponent + (nb.alphaComponent - na.alphaComponent) * k))
    }

    /// v2.5.5 — 오로라 모드: 앨범의 지배 색상(H)에서 아날로그(±28°)·삼각·보색(+110° / −70°) 리본 색 4개를
    /// 합성하고, 남는 1자리에는 앨범 색(4번째)을 밝혀 넣는다. 회색뿐인 표지도 기본 보라로 폴백해 피어난다.
    private func auroraAccents(from base: [Color], source: [Color]) -> [Color] {
        var best: (h: CGFloat, s: CGFloat, b: CGFloat) = (0.72, 0.72, 0.86)
        var bestScore: CGFloat = -1
        for c in base {
            guard let rgb = NSColor(c).usingColorSpace(.sRGB) else { continue }
            var h: CGFloat = 0
            var s: CGFloat = 0
            var b: CGFloat = 0
            var a: CGFloat = 0
            rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            if s < Self.neutralSaturationThreshold { continue }
            let score = s * b
            if score > bestScore { bestScore = score; best = (h, s, b) }
        }
        if bestScore < 0 { best = (0.72, 0.72, 0.86) }
        let dominantHue = best.h
        let dominantSat = min(1.0, max(0.55, best.s))
        let dominantBri = min(1.0, max(0.60, best.b))
        func ribbon(_ degrees: Double, _ satMul: CGFloat, _ briMul: CGFloat) -> Color {
            let rawHue = dominantHue + CGFloat(degrees) / 360.0
            let hue = ((rawHue.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0)
            return Color(hue: Double(hue),
                         saturation: Double(min(1.0, dominantSat * satMul)),
                         brightness: Double(min(1.0, max(Self.brightnessFloor, dominantBri * briMul))),
                         opacity: 1)
        }
        return [
            ribbon(Self.auroraAnalogous[2], 0.95, 1.06),  // 삼각 +110°
            ribbon(Self.auroraAnalogous[3], 0.95, 1.04),  // 삼각 −70° (보색 쪽)
            ribbon(Self.auroraAnalogous[0], 1.00, 1.08),  // 아날로그 +28°
            ribbon(Self.auroraAnalogous[1], 1.00, 1.04),  // 아날로그 −28°
            Self.vivid(raw(3, in: source), brighten: 1.14)            // 앨범 색
        ]
    }

    var body: some View {
        // v2.6.0 — 30fps TimelineView + 0.5× 내부 해상도 Canvas → GPU 바이쿨리어 업스케일.
        TimelineView(.animation(minimumInterval: Self.frameInterval, paused: !animating)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let phase = clock.phase(at: now)
            let blobs = blendedPalette(at: now)
            let low = CGSize(width: max(1, size.width * Self.renderScale),
                             height: max(1, size.height * Self.renderScale))
            Canvas { context, canvasSize in
                let full = Path(CGRect(origin: .zero, size: canvasSize))
                // 1) 바탕: 위 → 아래 대각선 색 그라데이션 (강조색 → 보조색 → 대표색) — normal
                context.blendMode = .normal
                context.fill(full, with: .linearGradient(
                    Gradient(colors: [blobs[1], blobs[2], blobs[0]]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: canvasSize.width, y: canvasSize.height)))
                // 2) 작고 진한 보석 방울 8개가 서로 다른 궤도·속도로 소용돌이치며 블렌드 모드로 진짜 섞이고 빛난다
                let maxSide = max(canvasSize.width, canvasSize.height)
                for i in 0..<Self.blobCount {
                    let c = blobs[i % blobs.count]
                    let a = phase * Self.speed[i] + Double(i) * 1.37
                    let cx = canvasSize.width * 0.5 + CGFloat(cos(a)) * canvasSize.width * Self.orbitX[i]
                    let cy = canvasSize.height * 0.5 + CGFloat(sin(a * 1.18 + Double(i) * 0.6)) * canvasSize.height * Self.orbitY[i]
                    let breathe = 1.0 + 0.10 * sin(phase * 0.9 + Double(i) * 1.1)
                    let radius = maxSide * Self.radiusScale[i] * CGFloat(breathe)
                    let blobAlpha = Self.alpha[i]
                    let gradient = Gradient(stops: [
                        .init(color: c.opacity(blobAlpha), location: 0.0),
                        .init(color: c.opacity(blobAlpha * 0.86), location: 0.34),
                        .init(color: c.opacity(blobAlpha * 0.38), location: 0.68),
                        .init(color: c.opacity(0.0), location: 1.0)
                    ])
                    context.blendMode = Self.blend[i]
                    context.fill(full, with: .radialGradient(gradient,
                                                             center: CGPoint(x: cx, y: cy),
                                                             startRadius: 0,
                                                             endRadius: radius))
                }
                context.blendMode = .normal
            }
            .frame(width: low.width, height: low.height)
            // 0.5×로 그린 Canvas를 GPU가 부드럽게(바이쿨리어) 2× 업스케일해 화면을 채운다.
            .scaleEffect(1.0 / Self.renderScale, anchor: .center)
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .frame(width: size.width, height: size.height)
    }
}

/// v2.3.3 — 가사 한 줄의 **안정된 단일 뷰**. 활성/비활성 전환 때 뷰를 갈아 끼우지 않는다.
/// - 단어 타임스탬프가 있는 줄(Apple Music TTML · Enhanced LRC)은 단어/음절마다 실제 `[time, end]` 구간으로
///   불투명도가 차오른다: `0.35 + 0.65 * easeOut(p_i)`, `p_i = clamp((t - time) / max(0.05, end - time), 0, 1)`.
///   → 길게 끄는 음(Ooh~~~)은 실제 길이만큼 천천히, 짧은 음절은 박자에 맞춰 또렷하게 차고,
///     단어 사이 쉼에서는 멈춰 있으며, 두 줄로 감긴 가사도 읽는 순서대로 음절별로 차오른다.
/// - 단어 타임스탬프가 없는 줄은 깔끔한 흰색 텍스트(활성 줄만 은은한 글로우).
/// - v2.6.1 — 잠금화면 풀배경(오른쪽 열) 가사에서도 같은 카리오케 채움을 쓰도록 파일 밖으로 공개한다.
struct LyricLineContent: View {
    let text: String
    let fontSize: CGFloat
    let words: [LyricWord]?
    let lineEnd: Double
    let isActive: Bool
    let playhead: LiveLyricPlayhead

    /// 단어별 채움 진행률(0...1, ease-out 적용). 활성 줄일 때만 갱신된다.
    @State private var fills: [Double] = []

    init(text: String, fontSize: CGFloat, words: [LyricWord]?, lineEnd: Double,
         isActive: Bool, playhead: LiveLyricPlayhead) {
        self.text = text
        self.fontSize = fontSize
        self.words = words
        self.lineEnd = lineEnd
        self.isActive = isActive
        self.playhead = playhead
    }

    private var hasKaraoke: Bool { !(words ?? []).isEmpty }

    /// 시작은 빠르게, 끝은 부드럽게 — 20fps 재생 헤드에서도 매끈하게 차오른다.
    private static func eased(_ p: Double) -> Double {
        let clamped = min(1.0, max(0.0, p))
        return 1.0 - pow(1.0 - clamped, 1.7)
    }

    /// 단어별 실제 구간으로 채움 진행률을 계산한다.
    /// - `word.end`(Apple Music TTML 원본 종료 시각)가 있으면 그 구간 전체를 쓴다 — 길게 끄는 음은 천천히,
    ///   짧은 음절은 빠르게, 단어 사이 공백(쉼)에서는 멈춰 있다.
    /// - Enhanced LRC처럼 end가 없으면 다음 단어 시작(마지막 단어는 줄 끝, 최대 0.9초)까지를 구간으로 쓴다.
    private func computeFills(at t: Double, words: [LyricWord]) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(words.count)
        for (i, word) in words.enumerated() {
            let end: Double
            if let explicit = word.end, explicit > word.time {
                end = explicit
            } else if i + 1 < words.count {
                end = max(words[i + 1].time, word.time + 0.05)
            } else {
                end = max(word.time + 0.3, min(lineEnd, word.time + 0.9))
            }
            let span = max(0.05, end - word.time)
            result.append(Self.eased((t - word.time) / span))
        }
        return result
    }

    var body: some View {
        Group {
            if let words, !words.isEmpty {
                karaokeText(words: words)
            } else {
                Text(text)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .lineSpacing(fontSize * 0.06)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.82)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: isActive ? Color.white.opacity(0.32) : Color.clear,
                            radius: isActive ? 9 : 0)
            }
        }
        .onReceive(playhead.$position) { t in
            guard isActive, let words, !words.isEmpty else { return }
            let next = computeFills(at: t, words: words)
            if next != fills { fills = next }
        }
        .onChange(of: isActive) { _, active in
            guard let words, !words.isEmpty else { return }
            if active {
                fills = computeFills(at: playhead.position, words: words)
            } else if !fills.isEmpty {
                fills = []
            }
        }
        .onAppear {
            if isActive, let words, !words.isEmpty {
                fills = computeFills(at: playhead.position, words: words)
            }
        }
    }

    /// 단어별로 실제 불투명도가 다른 **연결된 `Text`** — 자연 줄바꿈(2줄)에서도 읽는 순서대로 음절별로 차오른다.
    private func karaokeText(words: [LyricWord]) -> some View {
        let activeFills: [Double] = isActive
            ? (fills.count == words.count ? fills : computeFills(at: playhead.position, words: words))
            : []
        var combined = Text("")
        for (i, word) in words.enumerated() {
            let p = i < activeFills.count ? activeFills[i] : 1.0
            let opacity = isActive ? (0.35 + 0.65 * p) : 1.0
            combined = combined + Text(word.text).foregroundStyle(Color.white.opacity(opacity))
        }
        return combined
            .font(.system(size: fontSize, weight: .bold))
            .lineLimit(2)
            .lineSpacing(fontSize * 0.06)
            .multilineTextAlignment(.leading)
            .minimumScaleFactor(0.82)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shadow(color: isActive ? Color.white.opacity(0.22) : Color.clear, radius: isActive ? 8 : 0)
    }
}
