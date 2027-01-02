import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics
import QuartzCore

/// 라이브 가사 카라오케 와이프(Enhanced LRC 단어 타임스탬프)용 재생 헤드(초).
/// 전체 화면 뷰가 아니라 **활성 줄 뷰 하나만** 이 값을 구독해 20fps 갱신이 화면 전체를 다시 그리지 않는다.
@MainActor
final class LiveLyricPlayhead: ObservableObject {
    @Published var position: Double = 0
}

/// v2.6.5 — 지금 **자리를 차지하고 있는 간주 줄**(Apple Music 점 3개 `• • •`)의 인덱스.
/// - 간주 줄은 재생 위치가 간주 구간 `[start, end)`에 들어올 때만 펼쳐지고, 벗어나면 0 높이로 접힌다.
/// - 가사 열은 이 값이 바뀔 때만(간주당 두 번: 열림 · 끝) 레이아웃을 다시 계산해 스크롤 앵커를 정확히 맞춘다.
///   (20fps 재생 위치와 분리된 아주 작은 ObservableObject)
@MainActor
final class LyricInterludeModel: ObservableObject {
    @Published var openIndex: Int? = nil
}

/// v2.6.8 — '구간에만 표시'(timedOnly)에서 지금 **자리를 차지하고 있는 배경 보컬 줄**(인덱스).
/// - 배경 보컬 구간(`[첫 음절 − 0.15초, 마지막 음절 끝 + 0.35초]`) 밖에서는 배경 보컬을 레이아웃에서 아예 뺀다(높이 0).
/// - 그래서 구간이 아니면 본줄 아래에 빈 공간이 남지 않고, 구간이 되면 그 자리가 부드럽게 열리며 아래 가사가 내려간다.
/// - `always` 모드는 예전처럼 항상 자리를 차지한다(이 모델을 쓰지 않는다).
@MainActor
final class LyricBackingVocalModel: ObservableObject {
    @Published var visibleIndices: Set<Int> = []

    func setVisible(_ visible: Bool, index: Int) {
        guard index >= 0 else { return }
        if visible {
            if !visibleIndices.contains(index) { visibleIndices.insert(index) }
        } else if visibleIndices.contains(index) {
            visibleIndices.remove(index)
        }
    }

    func clear() {
        if !visibleIndices.isEmpty { visibleIndices.removeAll() }
    }
}

/// 라이브 가사 바탕화면의 **앨범 테두리 물방울 파문** 상태 (v2.3.3 → v2.6.5 CoreAnimation 파문 링).
/// - 파문이 생길 때만 값을 발행하므로, 바탕화면 전체 뷰는 다시 그려지지 않고 CoreAnimation 링 레이어만 갱신된다.
/// - 음악이 멈추거나 잠금·화면 잠자기·설정 OFF면 clear()로 모두 지워 남은 링 레이어가 곧바로 사라진다(0 fps).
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
    /// v2.7.0 — 위 앰비언트(블러 표지) 이미지가 어느 곡의 것인지. 곡이 바뀌면 이미지와 함께 비우고,
    /// 새 곡 이미지가 준비됐을 때만 그 곡의 키를 기록한다 — 이전 곡의 블러 표지가 새 곡 배경에 남던 문제 차단.
    var ambientImageTrackKey: String = ""
    /// v2.7.0 — `@Published`: 곡이 바뀌면 배경 레이어(NSView)가 반드시 다시 업데이트를 받는다.
    @Published var trackKey: String = ""
    /// 가사 싱크(오프셋 포함) 재생 위치 — 활성 줄 카라오케 와이프만 구독한다.
    let playhead = LiveLyricPlayhead()
    /// 앨범 테두리 물방울 파문의 옅은 스페큘러(코스틱) 하이라이트 색 — 앨범 팔레트에서 뽑은 부드러운 색 (v2.3.3).
    @Published var rippleTintRGB: SIMD3<Float> = SIMD3<Float>(1, 1, 1)
    /// 앨범 테두리에서 퍼지는 물방울 파문 (v2.3.3) — 배경 왜곡 레이어만이 이 객체를 구독한다.
    let ripples = LiveWallpaperRippleModel()
    /// v2.7.0 — 흐르는 색 메시(fluid mesh) 배경의 원본 5색을 **sRGB 숫자 RGBA 튜플**로 보관한다.
    /// SwiftUI `Color` 의 `==` 는 색공간·표현(NSColor 래핑 등)에 따라 서로 다른 색을 같다고 잘못 판단할 수 있어,
    /// 배경 팔레트가 바뀌었는지는 오직 이 숫자 시그니처로만 판정한다.
    @Published private(set) var meshSourceRGB: [[CGFloat]] = AlbumMeshPalette.fallback.colors.map { LiveLyricsWallpaperModel.srgbTuple($0) }
    /// v2.7.0 — `meshSourceRGB` 의 숫자 시그니처(0…255 반올림). 색이 조금이라도 다르면 문자열도 달라진다.
    @Published private(set) var meshSignature: String = ""
    /// v2.7.0 — 팔레트가 실제로 바뀐 횟수(같은 색이면 증가하지 않는다).
    @Published private(set) var meshGeneration: Int = 0
    /// v2.7.0 — 팔레트 교체 크로스페이드 길이(초) — 0.65초 easeInOut.
    static let meshColorFadeDuration: Double = 0.65

    init() {
        meshSignature = Self.signature(meshSourceRGB)
    }

    /// NSColor → sRGB `[r, g, b, a]` (0…1).
    static func srgbTuple(_ color: NSColor) -> [CGFloat] {
        // sRGB로 변환될 수 없는 색(패턴 등)은 컴포넌트 접근이 예외를 낼 수 있으니 중립 흑연으로 대체한다.
        guard let rgb = color.usingColorSpace(.sRGB), rgb.numberOfComponents >= 3 else { return [0.30, 0.31, 0.33, 1] }
        return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
    }

    /// 숫자 팔레트 시그니처 — SwiftUI `Color` 비교 대신 이 문자열을 쓴다.
    static func signature(_ rgb: [[CGFloat]]) -> String {
        rgb.map { c in
            let r = Int(round(max(0, min(1, c.count > 0 ? c[0] : 0)) * 255))
            let g = Int(round(max(0, min(1, c.count > 1 ? c[1] : 0)) * 255))
            let b = Int(round(max(0, min(1, c.count > 2 ? c[2] : 0)) * 255))
            let a = Int(round(max(0, min(1, c.count > 3 ? c[3] : 1)) * 255))
            return "\(r),\(g),\(b),\(a)"
        }.joined(separator: "|")
    }

    /// v2.6.0 — 컨트롤러가 방금 팔레트를 어느 곡 기준으로 받아들였는지 기록한다.
    func noteMeshColorsApplied(trackKey: String, isFallback: Bool) {
        meshColorsTrackKey = trackKey
        meshColorsAreFallback = isFallback
    }

    /// v2.7.0 — 새 숫자 팔레트를 받아들인다. 같은 곡·같은 숫자 색이면 아무 것도 발행하지 않는다
    /// (같은 곡 안 재배열·불필요한 배경 재적용 방지).
    @discardableResult
    func setMeshPalette(rgb: [[CGFloat]], trackKey: String) -> Bool {
        let sig = Self.signature(rgb)
        let changed = sig != meshSignature
        meshColorsTrackKey = trackKey
        meshColorsAreFallback = false
        if changed {
            meshSourceRGB = rgb
            meshSignature = sig
            meshGeneration &+= 1
        }
        return changed
    }
    /// v2.6.0 — 현재 `meshColors`가 어느 곡(trackKey)에서 나온 팔레트인지. 같은 곡 안에서 팔레트가 다시
    /// 계산돼 색이 재배열·덮어쓰이며 배경이 '확' 바뀌는(순간이동처럼 보이는) 현상을 막는다.
    private(set) var meshColorsTrackKey: String = ""
    /// v2.6.0 — 현재 `meshColors`가 기본(폴백) 팔레트인지.
    private(set) var meshColorsAreFallback: Bool = true
    /// v2.4.4 — 흐르는 색 메시 소용돌이 위상 적분기 (v2.6.4부터는 CoreAnimation 배경이 직접 보간한다).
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
    /// v2.6.5 — Apple Music 배경 보컬(x-bg) 표시 방식 — 항상 표시(기본) / 구간에만 표시.
    @Published var backingVocalMode: BackingVocalDisplayMode = .always
    /// v2.6.5 — 지금 펼쳐져 있는 간주 줄 인덱스(Apple Music 점 3개) — 가사 열 레이아웃이 구독한다.
    let interlude = LyricInterludeModel()
    /// v2.6.8 — '구간에만 표시'에서 지금 자리를 차지하는 배경 보컬 줄 인덱스 — 가사 열 레이아웃이 구독한다.
    let backingVocal = LyricBackingVocalModel()
    /// v2.4.4 — 재생이 시작될 때 라이브 바탕화면이 살짝 줌인하며 나타나는 배율 (1.045 → 1.0, 0.65초 easeOut).
    /// v2.6.9 — 퇴장은 그 정확한 역재생(1.0 → 1.045, 0.65초 easeIn, 살짝 줌아웃)으로 바뀐다.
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

    // MARK: - v2.4.4 재생 중에만 보이는 라이브 바탕화면 (스르륵 페이드 + 살짝 줌인 / v2.6.9 10초 유예 + 역재생 퇴장)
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
    /// v2.6.9 — 일시정지·정지 10초 유예 타이머. 유예 안에 다시 재생하면 취소하고 배경을 그대로 유지한다.
    private var pauseDismissWork: DispatchWorkItem?
    /// v2.6.9 — 취소된 유예 타이머가 뒤늦게 깨어나도 무시하도록 하는 세대 번호.
    private var pauseGraceGeneration: Int = 0
    /// 재생 시작 등장: 0.65초 easeOut · opacity 0→1 + scale 1.045→1.0.
    private static let revealDuration: TimeInterval = 0.65
    /// v2.6.9 — 일시정지·정지 유예 시간(초) — 10초 동안 배경을 유지한 뒤 퇴장한다.
    private static let pauseGraceDuration: TimeInterval = 10.0
    /// v2.6.9 — 퇴장은 등장의 정확한 역재생: 0.65초 easeIn · opacity 1→0 + scale 1.0→1.045(살짝 줌아웃) 후 `orderOut`.
    private static let hideDuration: TimeInterval = 0.65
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
        // v2.6.5 — 배경 보컬 표시 방식(항상 표시 ↔ 구간에만 표시)을 모델에 연결
        model.backingVocalMode = settings.backingVocalDisplayMode
        settings.$backingVocalDisplayMode.receive(on: RunLoop.main).sink { [weak self] mode in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.model.backingVocalMode != mode { self.model.backingVocalMode = mode }
            }
        }.store(in: &cancellables)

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
        engine.clock.$lyricPosition.receive(on: RunLoop.main).sink { [weak self] pos in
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
                // v2.7.0 — 표지가 도착/변경되면 색 메시 팔레트도 반드시 다시 맞춘다
                // (예전에는 applyArtwork만 불러 표지가 늦게 온 곡에서 배경이 이전 곡 색에 머물렀다).
                self?.applyArtwork(art)
                self?.updateMeshColors()
            }
        }.store(in: &cancellables)

        engine.$albumPalette.receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleAmbientIfNeeded()
            }
        }.store(in: &cancellables)

        // v2.4.0 — 표지에서 뽑은 5색 팔레트 → 흐르는 색 메시 배경
        // v2.6.8 — `@Published`는 **willSet에서 방출**된다. 방출된 값을 그대로 받아 쓰고,
        // 그 값이 지금 엔진의 현재 `albumMesh`와 짝이 맞을 때만(`albumMeshTrackKey` 포함) 적용한다.
        // → 곡이 바뀔 때 **이전 곡 팔레트가 한 곡 밀려 적용되는** 사고를 원천 차단.
        engine.$albumMesh.receive(on: RunLoop.main).sink { [weak self] newPalette in
            Task { @MainActor [weak self] in
                guard let self = self, let engine = self.engine else { return }
                guard newPalette == engine.albumMesh else { return }
                self.updateMeshColors(palette: newPalette, paletteTrackKey: engine.albumMeshTrackKey)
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
                // v2.6.9 — 화면 구성이 바뀌면 유예 타이머를 취소한다. 재생 중일 때만 다시 띄우고,
                // 멈춘 상태라면 10초를 기다리지 않고 바로 숨긴다.
                self.cancelPauseDismissWork()
                if self.enabled && !self.suspended && self.model.isPlaying {
                    self.revealWindowsIfNeeded()
                } else {
                    self.hideWindowsImmediately()
                }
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
        // v2.7.4 — 매 스냅샷(≈2.2초)마다 팔레트를 한 번 더 맞춘다: 알림을 놓치거나 표지가 늦게 와도
        // 다음 폴 안에 반드시 현재 곡의 진짜 색으로 돌아온다.
        if snap.isActive { updateMeshColors() }
        scheduleAmbientIfNeeded()
        // v2.4.4 — 재생 중일 때만 라이브 바탕화면을 보여 준다:
        // 재생 시작(false→true) → 페이드 + 살짝 줌인으로 등장.
        // v2.6.9 — 일시정지·정지(true→false) → 10초 유예(모션·파문은 즉시 정지) 뒤 페이드아웃 + 살짝 줌아웃으로 퇴장.
        if playingChanged {
            if playing {
                cancelPauseDismissWork()
                revealWindowsIfNeeded()
            } else {
                schedulePauseDismissIfNeeded()
            }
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
        // v2.6.5 — 곡이 바뀌면 이전 곡의 간주 펼침 상태를 지운다.
        if model.interlude.openIndex != nil { model.interlude.openIndex = nil }
        // v2.6.8 — 곡이 바뀌면 이전 곡의 배경 보컬 자리 표시도 지운다.
        model.backingVocal.clear()
        // v2.7.0 — 이전 곡의 블러 표지(ambientImage)는 새 곡 배경으로 절대 남지 않게 즉시 비운다.
        // (비운 동안 '정적 블러 앨범 표지' 모드는 현재 곡의 색 메시를 대신 보여 주고, 새 이미지가 준비되면 바뀐다.)
        if model.ambientImage != nil { model.ambientImage = nil }
        model.ambientImageTrackKey = ""
        lastAmbientKey = ""
        // 새 곡의 팔레트가 엔진에 이미 준비돼 있으면(캐시 표지 등) 즉시 반영한다.
        updateMeshColors()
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
    /// v2.6.8 — **한 곡 밀림(lag) 제거**: 팔레트는 그 팔레트가 나온 곡(`paletteTrackKey`)과 짝지어져야만 적용된다.
    /// · 방출된 값을 직접 받고(`palette:`), 현재 엔진 값과 같을 때만 쓴다.
    /// · 표지가 있는데 팔레트가 폴백이면 표지에서 즉시 다시 뽑는다(`ensureAlbumMesh`).
    /// · 다른 곡의 팔레트면 버리고 새 곡의 진짜 팔레트를 기다린다.
    /// · 같은 곡·같은 색이면 다시 적용하지 않는다(같은 곡 안 재배열 방지).
    private func updateMeshColors(palette emitted: AlbumMeshPalette? = nil, paletteTrackKey emittedKey: String? = nil) {
        guard let engine = engine else { return }
        let key = engine.snapshot.isActive ? engine.snapshot.trackKey : ""
        guard !key.isEmpty else { return }
        var palette = emitted ?? engine.albumMesh
        var paletteKey = emittedKey ?? engine.albumMeshTrackKey
        // v2.7.0 — 표지가 이미 있는데 팔레트가 없거나(폴백) **다른 곡 것**이면 지금 표지에서 직접 다시 뽑는다.
        // (한 곡 밀림·폴백 고착·이전 곡 색 잔류를 한 번에 막는다. 엔진 상태가 어긋나 있어도 여기서 바로잡는다.)
        if palette == .fallback || paletteKey != key, let art = engine.artwork {
            let fresh = AlbumPaletteExtractor.meshPalette(from: art)
            if fresh != .fallback {
                palette = fresh
                paletteKey = key
                engine.ensureAlbumMesh()
            }
        }
        // 폴백(무채색 흑연)은 화면에 적용하지 않는다 — 진짜 팔레트만 보여 준다.
        guard palette != .fallback else { return }
        // 다른 곡에서 뽑은 팔레트면 버리고 새 곡의 진짜 팔레트를 기다린다.
        if !paletteKey.isEmpty && paletteKey != key { return }
        // v2.7.0 — 색 비교는 SwiftUI Color가 아니라 sRGB 숫자 시그니처로 한다.
        let rgb = palette.colors.map { LiveLyricsWallpaperModel.srgbTuple($0) }
        if key == model.meshColorsTrackKey && LiveLyricsWallpaperModel.signature(rgb) == model.meshSignature {
            model.noteMeshColorsApplied(trackKey: key, isFallback: false)
            return
        }
        model.noteMeshColorsApplied(trackKey: key, isFallback: false)
        // 새 곡의 진짜 팔레트는 배경 레이어에서 0.65초 easeInOut 크로스페이드로 부드럽게 섞여 넘어간다.
        model.setMeshPalette(rgb: rgb, trackKey: key)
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

    /// 앨범 팔레트의 밝은 색을 파문 링의 옅은 스페큘러(코스틱) 하이라이트에 쓴다.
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
        // v2.7.0 — 모델에 남은 이전 곡 표지가 아니라 **엔진의 현재 상태**(곡·표지·팔레트)를 기준으로 만든다.
        // 곡과 표지가 어긋난 채로 이전 곡의 블러 표지가 새 곡 이름으로 생성되는 경쟁을 없앤다.
        let key = engine.snapshot.isActive ? engine.snapshot.trackKey : ""
        guard !key.isEmpty, let art = engine.artwork else { return }
        let palette = engine.albumPalette
        let artKey = ObjectIdentifier(art).hashValue
        let ambientKey = "\(key)|\(artKey)|\(palette.top.hashValue)-\(palette.bottom.hashValue)"
        if ambientKey == lastAmbientKey { return }
        lastAmbientKey = ambientKey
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
                self.model.ambientImageTrackKey = key
                self.model.ambientImage = NSImage(cgImage: cg, size: NSSize(width: size.width, height: size.height))
            }
        }
    }

    // MARK: - 표시 상태 (v2.4.4 — 재생 중일 때만 보인다: 스르륵 페이드 + 살짝 줌인)

    /// 설정 토글 · 잠금 상태 · 화면 잠자기 상태에 따라 창을 보이거나 숨긴다.
    /// v2.4.4 — 재생 중이 아니면 아무것도 띄우지 않는다: 이미 떠 있으면 페이드아웃 후 `orderOut`(0% CPU/GPU).
    /// v2.6.9 — 일시정지·정지는 10초 유예 뒤 퇴장하고, 잠금/잠자기/설정 끔/화면 변경은 유예 없이 즉시 숨긴다.
    /// 재생이 시작되면 0.65초 easeOut으로 opacity 0→1 · scale 1.045→1.0 으로 부드럽게 나타난다.
    func setEnabled(_ enabled: Bool, suspended: Bool) {
        self.enabled = enabled
        self.suspended = suspended
        if !enabled {
            // v2.6.9 — 사용자가 설정을 끄면 10초 유예 없이 즉시 닫는다.
            cancelPauseDismissWork()
            model.ripples.clear()
            closeWindows()
            statusText = "꺼짐"
        } else if suspended {
            // v2.6.9 — 화면 잠금·잠자기는 10초 유예 없이 즉시 숨긴다.
            cancelPauseDismissWork()
            model.ripples.clear()
            cancelRevealTransition()
            hideWindowsImmediately()
            statusText = "잠금 중에는 숨겨요"
        } else if model.isPlaying {
            cancelPauseDismissWork()
            revealWindowsIfNeeded()
        } else {
            cancelPauseDismissWork()
            fadeOutWindows()
            if !isActive {
                statusText = "재생 중일 때만 바탕화면에 표시해요"
            }
        }
    }

    /// 재생 시작(false→true) 때 부드럽게 등장: opacity 0→1 + scale 1.045→1.0, 0.65초 easeOut.
    private func revealWindowsIfNeeded() {
        guard engine != nil, enabled, !suspended, model.isPlaying else { return }
        cancelPauseDismissWork()
        // 이미 보이고 있거나 등장 중이면 그대로 둔다. 퇴장 중이었다면 중단하고 다시 등장으로 전환한다.
        // v2.6.9 — 일시정지 유예 중(이미 보이고 있음)에 다시 재생하면 여기서 끝나 페이드인 없이 그대로 유지된다.
        if isActive && revealTransition?.kind != .hiding { return }

        let wasHiding = revealTransition?.kind == .hiding
        let fromOpacity: Double = wasHiding ? Double(windows.first?.alphaValue ?? 0) : 0
        let fromScale: Double = wasHiding ? model.revealScale : Self.revealStartScale

        syncWindows()
        model.revealScale = fromScale
        for w in windows { w.alphaValue = CGFloat(fromOpacity) }
        isActive = true
        if model.occluded { model.occluded = false }
        // v2.7.0 — 이미 보이는 창은 다시 올리지 않고, 숨어 있던 창만 앱을 활성화하지 않는 `orderFront(nil)`로 올린다.
        // (Space 전환 때 WindowServer가 SyncNotch 스페이스로 따라오며 데스크톱 이동을 가로채던 원인 제거)
        for w in windows where !w.isVisible { w.orderFront(nil) }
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

    /// v2.6.9 — 일시정지·정지 유예: 배경을 보이는 상태로 10초 기다린다.
    /// 유예 동안 `model.isPlaying`은 이미 false라 모션·물결 파문은 즉시 멈춰 CPU를 아낀다.
    /// 10초 뒤에도 멈춰 있으면 `fadeOutWindows()`로 페이드아웃 + 살짝 줌아웃 퇴장을 시작한다.
    private func schedulePauseDismissIfNeeded() {
        cancelPauseDismissWork()
        guard isActive, revealTransition?.kind != .hiding else { return }
        pauseGraceGeneration &+= 1
        let gen = pauseGraceGeneration
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, gen == self.pauseGraceGeneration else { return }
                self.pauseDismissWork = nil
                guard !self.model.isPlaying, self.enabled, !self.suspended else { return }
                self.fadeOutWindows()
            }
        }
        pauseDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pauseGraceDuration, execute: work)
    }

    /// v2.6.9 — 대기 중인 일시정지 유예 타이머를 취소한다(재생 재개·잠금·화면 변경·설정 끔·종료).
    private func cancelPauseDismissWork() {
        pauseDismissWork?.cancel()
        pauseDismissWork = nil
        pauseGraceGeneration &+= 1
    }

    /// 일시정지·정지 유예가 끝난 뒤 → 등장의 역재생(0.65초 easeIn 페이드아웃 + 살짝 줌아웃) 뒤 `orderOut` (그 뒤 0% CPU/GPU).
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
        // v2.6.4 — 등장·퇴장은 0.65초/0.45초짜리 짧은 전환 — 30fps로 충분해 깨움을 절반으로.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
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
            // v2.6.9 — 등장(easeOutCubic · 1.045→1.0)의 정확한 역재생: easeInCubic · opacity→0 + scale 1.0→1.045(살짝 줌아웃).
            let eased = raw * raw * raw
            let opacity = t.fromOpacity * (1.0 - eased)
            let scale = t.fromScale + (Self.revealStartScale - t.fromScale) * eased
            for w in windows { w.alphaValue = CGFloat(opacity) }
            if abs(model.revealScale - scale) > 0.0004 { model.revealScale = scale }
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
        cancelPauseDismissWork()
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
        cancelPauseDismissWork()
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
        cancelPauseDismissWork()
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

        let hosting = NSHostingView(rootView: LiveLyricsWallpaperView(model: model, spectrum: spectrum, interlude: model.interlude, backingVocal: model.backingVocal))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        w.contentView = hosting
        w.setFrame(frame, display: true)
        // v2.4.0: 이 창이 다른 앱 창에 완전히 가려지면 배경 애니메이션·물결 셰이더를 0 fps로 멈춘다.
        observeOcclusion(of: w)
        return w
    }

    func shutdown() {
        cancelPauseDismissWork()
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
    /// v2.6.5 — 지금 펼쳐진 간주 줄 인덱스(점 3개) — 바뀔 때만 가사 열 레이아웃을 다시 계산한다.
    @ObservedObject var interlude: LyricInterludeModel
    /// v2.6.8 — '구간에만 표시'에서 지금 자리를 차지하는 배경 보컬 줄 인덱스 — 바뀔 때만 레이아웃을 다시 계산한다.
    @ObservedObject var backingVocal: LyricBackingVocalModel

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
                //    v2.6.5 — 파문도 이제 이 안의 CoreAnimation `CAShapeLayer` 링으로만 그린다(layerEffect 스테이지 퇴역).
                AmbientWallpaperBackground(model: model, ripples: model.ripples, albumFrame: albumFrame, viewSize: size)

                // 2) 어두운 앰비언트 스크림 (가독성 + 무드) — 색 메시일 때는 색이 살아 있도록 조금 더 옅게
                LinearGradient(
                    stops: [
                        // v2.7.4 — 색 메시가 화면에서 꺼져 보이지 않게 스크림을 대폭 옅게(0.20/0.12/0.36 → 0.08/0.02/0.14).
                        .init(color: Color.black.opacity(meshStyle ? 0.08 : 0.28), location: 0.0),
                        .init(color: Color.black.opacity(meshStyle ? 0.02 : 0.20), location: 0.45),
                        .init(color: Color.black.opacity(meshStyle ? 0.14 : 0.44), location: 1.0)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                LinearGradient(
                    colors: [Color.black.opacity(meshStyle ? 0.05 : 0.24), Color.clear, Color.black.opacity(meshStyle ? 0.06 : 0.28)],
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
        // v2.6.9 — 퇴장은 반대로 1.0 → 1.045로 살짝 줌아웃하며 페이드아웃.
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
        /// 각 줄의 최대 높이(간주 줄은 열렸을 때 높이 — 점 3개가 펼쳐질 목표 높이).
        var rowHeights: [CGFloat]
        /// v2.6.5 — 지금 상태의 실제 높이(접힌 간주 줄 = 0) — 스크롤 앵커 계산에 쓴다.
        var rowEffHeights: [CGFloat]
        var rowTops: [CGFloat]
        var columnWidth: CGFloat

        func centerY(of index: Int) -> CGFloat {
            guard index >= 0, index < rowEffHeights.count else { return 0 }
            return rowTops[index] + rowEffHeights[index] / 2
        }
    }

    /// v2.6.5 — `openInterlude`: 지금 펼쳐져 있는 간주 줄 인덱스(없으면 nil).
    /// 닫힌 간주 줄은 높이 0으로 접혀 다음 가사들이 자연스럽게 붙어 있고, 펼쳐진 간주만 제 높이를 차지해
    /// 가사들을 아래로 부드럽게 밀어 낸다. `rowTops`·`centerY`는 이 실제 높이를 반영한다.
    /// v2.6.8 — `backingVocalMode` · `visibleBackingIndices`: '구간에만 표시'(timedOnly)에서는 배경 보컬이
    /// 구간 밖일 때 행 높이에서 배경 보컬 몫을 아예 빼서 빈 공간이 남지 않게 한다(`always`는 기존 그대로).
    private func makeLayout(lines: [LyricLine], fontSize baseSize: CGFloat, columnWidth: CGFloat,
                            openInterlude: Int? = nil,
                            backingVocalMode: BackingVocalDisplayMode = .always,
                            visibleBackingIndices: Set<Int> = []) -> LyricsLayout {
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
        // v2.6.4 — 배경 보컬(x-bg)이 있는 줄은 그 아래 작은 글씨 높이만큼 행 높이를 늘린다.
        // v2.7.0 — 배경 보컬 글자 크기를 Apple Music처럼 본줄의 약 58%로 줄인다.
        let bgMeasureFont = NSFont.systemFont(ofSize: fontSize * 0.58, weight: .semibold)
        let bgLineHeight = ceil(bgMeasureFont.ascender - bgMeasureFont.descender + bgMeasureFont.leading)
        let rowGap = fontSize * 0.62
        var heights: [CGFloat] = []
        var effHeights: [CGFloat] = []
        var tops: [CGFloat] = []
        var cursor: CGFloat = 0
        for (i, text) in cleaned.enumerated() {
            let needsTwo = singleLineWidth(text, fontSize) > width * 0.98
            let hasBg = !(lines[i].bgText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !((lines[i].bgWords ?? []).isEmpty)
            // v2.6.8 — '구간에만 표시'에서 지금 구간 밖이면 배경 보컬은 자리를 차지하지 않는다(빈 공간 0).
            let showBg: Bool
            switch backingVocalMode {
            case .always: showBg = hasBg
            case .timedOnly: showBg = hasBg && visibleBackingIndices.contains(i)
            }
            let h = (needsTwo ? 2 : 1) * lineHeight + rowGap + (showBg ? bgLineHeight + fontSize * 0.58 * 0.20 : 0)
            // v2.6.5 — 간주 줄(`♪`)은 펼쳐졌을 때만 제 높이를 차지하고, 닫히면 0 높이로 접힌다.
            // v2.7.2 — 간주 줄은 가사 줄보다 훨씬 낮은 '끼운 높이'만 차지한다(Apple Music과 같은 모양).
            //   예전엔 가사 한 줄 높이(lineHeight + rowGap)를 그대로 잡고 점 3개를 맨 위에 붙여 아래에 큰 빈 공간이 남았다.
            let interludeH = max(34, fontSize * 0.90) + rowGap * 0.30
            let isInterludeLine = text == LyricDisplayList.interludeText
            let rowH: CGFloat = isInterludeLine ? interludeH : h
            let effH: CGFloat = isInterludeLine ? ((openInterlude == i) ? rowH : 0) : rowH
            tops.append(cursor)
            heights.append(rowH)
            effHeights.append(effH)
            cursor += effH
        }
        return LyricsLayout(fontSize: fontSize, lineHeight: lineHeight, rowHeights: heights,
                            rowEffHeights: effHeights, rowTops: tops, columnWidth: width)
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
            // v2.6.5 — 활성 줄 저음 호흡(1.06×)이 오른쪽 클립 경계에서 글자를 자르지 않도록 안쪽 여유를 둔다.
            let trailingInset = LyricLineContent.trailingBreathInset(forWidth: width)
            let layout = makeLayout(lines: model.lines, fontSize: activeSize, columnWidth: width - trailingInset,
                                    openInterlude: interlude.openIndex,
                                    backingVocalMode: model.backingVocalMode,
                                    visibleBackingIndices: backingVocal.visibleIndices)
            // v2.7.4 — 간주(`• • •`)가 펼쳐져 있으면 스크롤 초점과 활성 줄을 간주 줄로 옮긴다.
            // (그동안 이전 가사가 흰색 활성으로 남아 있었고, 스크롤도 그 줄에 머물렀다.)
            let current = min(max((interlude.openIndex ?? model.activeIndex) ?? 0, 0), max(0, count - 1))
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
                                         trailingInset: trailingInset,
                                         interludeState: interlude,
                                         nextTime: i + 1 < count ? model.lines[i + 1].time : model.lines[i].time + 6.0,
                                         // v2.4.0: 바탕화면이 다른 앱 창에 가려지면 가사 호흡 구독을 끈다.
                                         spectrum: model.occluded ? nil : spectrum)
                                    // v2.3.3: 줄마다 따로 `.id(...)`를 붙이지 않는다 — 바깥 VStack의 `.id(model.trackKey)`가
                                    // 곡이 바뀔 때 모든 줄과 카라오케 진행률을 깨끗이 새로 시작하게 해 준다.
                                    // (줄마다 별도 id를 붙이면 줄 전환 때마다 뷰가 다시 만들어져 한 프레임 튀는 끊김이 생겼다)
                                    .offset(y: rowYOffset)
                                    .animation(.spring(response: 0.52, dampingFraction: 0.86).delay(delay), value: current)
                                    // v2.6.8 — 배경 보컬 자리가 열리고 접힐 때(행 높이·앵커 이동)도 끊김 없이 스프링으로 따라간다.
                                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: rowYOffset)
                                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: layout.rowHeights)
                            } else {
                                Color.clear
                                    .frame(width: width, height: layout.rowEffHeights[i])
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
                          fontSize: CGFloat, rowHeight: CGFloat, width: CGFloat, trailingInset: CGFloat,
                          interludeState: LyricInterludeModel,
                          nextTime: Double, spectrum: SpectrumEngine?) -> some View {
        let line = model.lines[i]
        let raw = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words: [LyricWord]? = (line.words?.isEmpty == false) ? line.words : nil
        // v2.6.4 — Apple Music 배경 보컬(x-bg): 본줄 아래 작은 글씨·카라오케 채움.
        let bgWords: [LyricWord]? = (line.bgWords?.isEmpty == false) ? line.bgWords : nil
        // v2.6.5 — 간주 줄(`♪`)이면 실제 무음 구간을 넘겨 Apple Music 스타일 점 3개(`• • •`) 연출을 맡긴다.
        let isInterlude = raw == LyricDisplayList.interludeText
        let interlude = LyricDisplayList.interludeWindow(at: i, in: model.lines)
        // v2.6.6 — Apple Music 듀엣: 보조 보컬(v2 등) 줄은 오른쪽 정렬 · 호흡 앵커도 오른쪽.
        let rightAligned = line.isRightAligned == true
        // v2.3.3: 활성/비활성에 따라 뷰 종류를 갈아 끼우지 않는다 — 하나의 안정된 뷰 아이덴티티
        // (`LyricLineContent` + 항상 붙어 있는 `ActiveLineBreath`)가 색·불투명도·스케일만 부드럽게 바꾼다.
        // v2.6.5 — 행 높이 프레임은 `LyricLineContent` 안으로 옮겼다(간주 줄이 0 ↔ rowHeight로 접히고 열린다).
        return LyricLineContent(text: raw, fontSize: fontSize, words: words, lineEnd: nextTime,
                                isActive: isActive, playhead: model.playhead,
                                bgText: line.bgText, bgWords: bgWords,
                                backingVocalMode: model.backingVocalMode,
                                trailingInset: trailingInset,
                                rowHeight: rowHeight,
                                interludeStart: interlude?.start, interludeEnd: interlude?.end,
                                interludeState: interludeState, interludeIndex: i,
                                isRightAligned: rightAligned,
                                backingVocalState: backingVocal)
            .modifier(ActiveLineBreath(spectrum: isInterlude ? nil : spectrum, isActive: isActive,
                                       anchor: rightAligned ? .trailing : .leading))
            .frame(width: width, alignment: rightAligned ? .trailing : .leading)
            .scaleEffect(rowScale, anchor: rightAligned ? .trailing : .leading)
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
    /// v2.6.6 — 확대 기준 모서리. 왼쪽 정렬 줄은 `.leading`, 오른쪽 정렬 듀엣 줄은 `.trailing`.
    var anchor: UnitPoint = .leading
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
                    .scaleEffect(scale, anchor: anchor)
                    .onReceive(spectrum.$bars) { bars in
                        let target = isActive ? Self.targetScale(bars) : 1.0
                        let attack: CGFloat = 0.46
                        let release: CGFloat = 0.13
                        var next = scale + (target - scale) * (target > scale ? attack : release)
                        if target == 1.0 && abs(next - 1.0) < 0.001 { next = 1.0 }
                        if next != scale { scale = next }
                    }
            } else {
                content.scaleEffect(scale, anchor: anchor)
            }
        }
    }
}

/// v2.3.3 — 앨범 표지의 실제 프레임(전체 화면 좌표)을 파문 링 레이어로 전달한다(v2.6.5 CoreAnimation 링).
private struct AlbumFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let rect = nextValue()
        if rect.width > 0 && rect.height > 0 { value = rect }
    }
}

/// v2.4.0 — 라이브 가사 바탕화면의 **배경 레이어**.
/// - v2.6.4 — CPU·GPU 초경량화:
///   · 평상시 배경은 **순수 CoreAnimation 레이어**(바탕 `CAGradientLayer` + 방사형 방울 8개, 궤도 `CAKeyframeAnimation`
///     · 호흡 `CABasicAnimation`)를 렌더 서버(GPU)가 직접 보간한다 — 매 프레임 SwiftUI `Canvas`를 다시 그리지 않아
///     SyncNotch CPU 0%, WindowServer 합성 부담도 최소.
///   · 일시정지·가려짐·잠금·`wallpaperMotionEnabled == false`면 CoreAnimation 레이어 트리 `speed = 0` → 0 fps,
///     다시 켜면 멈춘 지점에서 끊김 없이 이어진다.
/// - v2.6.5 — **진짜 병목이던 파문 왜곡(`layerEffect`) 스테이지를 완전히 퇴역시켰다**:
///   준우 실기기 확인 "흐르는 색 메시 아님 물결 왜곡 끄니깐 부드러운" — 흐르는 색 메시(CoreAnimation)는 이미
///   버터처럼 부드럽고, 남은 프레임 드랍의 유일한 원인은 화면 전체를 덮는 SwiftUI `layerEffect` 파문 스테이지
///   (`NSHostingView` + Metal `WaterRipple` 샘플링)였다. 이제 파문은 **순수 CoreAnimation `CAShapeLayer` 링**
///   (앨범 테두리 둥근 사각형 → 바깥으로 퍼지는 `path` + `lineWidth` + `opacity` 그룹 애니메이션)만으로 그린다 —
///   `NSHostingView`·`layerEffect`·WindowServer 셰이더 샘플링 0, SyncNotch CPU 0%.
///   파문이 없거나 설정 OFF · 일시정지 · 가려짐(occluded) · 잠금이면 앱에 링이 하나도 남지 않는다(0 fps).
private struct AmbientWallpaperBackground: View {
    @ObservedObject var model: LiveLyricsWallpaperModel
    @ObservedObject var ripples: LiveWallpaperRippleModel
    let albumFrame: CGRect
    let viewSize: CGSize

    /// 배경 모션(색 메시 소용돌이 · 정적 표지 호흡)을 살아 있게 할 조건:
    /// 움직임 설정 ON · 음악 재생 중 · 화면에 보임(가려지지 않음). 하나라도 빠지면 레이어 speed = 0 (0 fps).
    private var motionAnimating: Bool {
        model.motionEnabled && model.isPlaying && !model.occluded
    }

    /// v2.6.5 — CoreAnimation 파문 링을 띄워도 되는지: 파문 설정 ON · 재생 중 · 화면에 보임.
    /// (파문이 실제로 생기는 순간은 컨트롤러의 `handleSpectrum`이 저음 온셋에서만 `ripples.spawn()`으로 만든다.)
    private var rippleAllowed: Bool {
        model.rippleEnabled && model.isPlaying && !model.occluded
    }

    var body: some View {
        // v2.7.0 — 배경 레이어에는 SwiftUI Color가 아니라 미리 sRGB 숫자로 풀어 둔 팔레트·시그니처·곡 키를 그대로 넘긴다.
        AmbientWallpaperHostView(style: model.backgroundStyle,
                                 meshRGB: model.meshSourceRGB,
                                 meshSignature: model.meshSignature,
                                 meshGeneration: model.meshGeneration,
                                 trackKey: model.trackKey,
                                 meshColorsAreFallback: model.meshColorsAreFallback,
                                 richness: model.meshRichness,
                                 motionAnimating: motionAnimating,
                                 ambientImage: model.ambientImage,
                                 ambientImageTrackKey: model.ambientImageTrackKey,
                                 rippleDrops: rippleAllowed ? ripples.drops : [],
                                 rippleStrength: CGFloat(model.rippleStrength),
                                 rippleTint: model.rippleTintRGB,
                                 albumFrame: albumFrame,
                                 viewSize: viewSize)
            .frame(width: viewSize.width, height: viewSize.height)
    }
}

/// v2.6.4 — CoreAnimation 배경 레이어(바탕 그라데이션 + 방사형 방울 8개 + 정적 표지 호흡).
/// v2.6.5 — 파문도 같은 AppKit 뷰 안의 **CoreAnimation `CAShapeLayer` 링**으로만 그린다.
/// v2.7.0 — 배경 팔레트는 숫자 sRGB로 비교·크로스페이드하고, 이미지 레이어는 곡 키와 함께 갱신한다.
private struct AmbientWallpaperHostView: NSViewRepresentable {
    let style: WallpaperBackgroundStyle
    /// 원본 5색 sRGB `[r,g,b,a]` (0…1).
    let meshRGB: [[CGFloat]]
    /// 숫자 팔레트 시그니처 — 색이 바뀌었는지 판정하는 유일한 기준.
    let meshSignature: String
    /// v2.7.4 — 팔레트 세대 번호 — 색이 새로 적용될 때마다 달라져 SwiftUI가 반드시 updateNSView를 부르게 한다.
    let meshGeneration: Int
    /// 지금 모델의 곡 키 — 곡이 바뀌면 (색이 같아도) 팔레트를 다시 맞춘다.
    let trackKey: String
    /// v2.6.8 — 지금 색이 아직 기본(폴백)인지 — 폴백 → 첫 진짜 팔레트는 크로스페이드 없이 즉시 적용.
    let meshColorsAreFallback: Bool
    let richness: WallpaperMeshRichness
    let motionAnimating: Bool
    let ambientImage: NSImage?
    /// 이 앰비언트 이미지가 어느 곡의 것인지 (다른 곡 이미지는 표시하지 않는다).
    let ambientImageTrackKey: String
    let rippleDrops: [LiveWallpaperRippleModel.Drop]
    let rippleStrength: CGFloat
    let rippleTint: SIMD3<Float>
    let albumFrame: CGRect
    let viewSize: CGSize

    func makeNSView(context: Context) -> AmbientWallpaperHostNSView {
        AmbientWallpaperHostNSView()
    }

    func updateNSView(_ nsView: AmbientWallpaperHostNSView, context: Context) {
        nsView.updateBackdrop(style: style, rgb: meshRGB, rgbSignature: meshSignature, trackKey: trackKey,
                              richness: richness, animating: motionAnimating, image: ambientImage,
                              imageTrackKey: ambientImageTrackKey, paletteIsFallback: meshColorsAreFallback)
        nsView.updateRipple(drops: rippleDrops, strength: rippleStrength, tint: rippleTint,
                            albumFrame: albumFrame, viewSize: viewSize)
    }
}

final class AmbientWallpaperHostNSView: NSView {
    // 흐르는 색 메시 — 바탕 그라데이션 1장 + 방사형 방울 8개
    private let meshBaseLayer = CAGradientLayer()
    private var meshBlobLayers: [CAGradientLayer] = []
    private let imageLayer = CALayer()
    /// v2.6.5 — 앨범 테두리 파문 링 전용 컨테이너 레이어 (파문이 살아 있는 동안에만 링이 얹힌다).
    private let rippleLayer = CALayer()

    // v2.7.0 — 팔레트 적용 판정은 전부 숫자로만 한다 (SwiftUI Color == 는 다른 색을 같다고 오판할 수 있다).
    private var appliedRGBSignature: String = ""
    private var appliedTrackKey: String = ""
    private var appliedRichness: WallpaperMeshRichness = .album
    /// 지금 레이어에 실제로 걸려 있는 8색 sRGB `[r,g,b,a]` — 크로스페이드 시작점.
    private var displayRGB: [[CGFloat]] = []
    private var rgbFadeFrom: [[CGFloat]] = []
    private var rgbFadeTo: [[CGFloat]] = []
    private var rgbFadeStart: CFTimeInterval = 0
    private var rgbFadeDuration: Double = LiveLyricsWallpaperModel.meshColorFadeDuration
    private var rgbFadeTimer: Timer?
    /// 이미지 레이어에 실제로 올라간 이미지 키 ("곡|이미지주소").
    private var imageAppliedKey: String = ""
    private var richness: WallpaperMeshRichness = .album
    private var style: WallpaperBackgroundStyle = .fluidMesh
    private var backdropAnimating = true
    private var runningState = true
    private var geometrySize: CGSize = .zero
    private var didSetup = false
    private var backdropPaletteApplied = false
    /// v2.6.8 — 지금 화면에 걸려 있는 팔레트가 기본(폴백)인지 — 첫 진짜 팔레트를 즉시 적용할지 결정한다.
    private var backdropPaletteWasFallback = true

    // v2.6.5 — CoreAnimation 파문 링 상태
    private var rippleRingLayers: [CAShapeLayer] = []
    private var rippleDropIDs = Set<Int>()
    private var rippleRingsAlive = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        setupLayersIfNeeded()
    }

    private func setupLayersIfNeeded() {
        guard !didSetup else { return }
        if layer == nil { wantsLayer = true }
        guard let root = layer else { return }
        didSetup = true
        root.masksToBounds = true
        root.backgroundColor = NSColor.black.cgColor
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        meshBaseLayer.startPoint = CGPoint(x: 0, y: 0)
        meshBaseLayer.endPoint = CGPoint(x: 1, y: 1)
        meshBaseLayer.contentsScale = scale
        root.addSublayer(meshBaseLayer)
        for _ in 0..<FluidMeshPalette.blobCount {
            let blob = CAGradientLayer()
            blob.type = .radial
            blob.startPoint = CGPoint(x: 0.5, y: 0.5)
            blob.endPoint = CGPoint(x: 1.0, y: 0.5)
            blob.locations = [0.0, 0.34, 0.68, 1.0]
            blob.contentsScale = scale
            root.addSublayer(blob)
            meshBlobLayers.append(blob)
        }
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.contentsScale = scale
        imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        imageLayer.isHidden = true
        root.addSublayer(imageLayer)
        // v2.6.5 — 파문 링은 배경·표지 위, 다른 어떤 것보다 위에 그린다.
        rippleLayer.masksToBounds = false
        rippleLayer.zPosition = 10
        rippleLayer.contentsScale = scale
        root.addSublayer(rippleLayer)
    }

    deinit {
        rgbFadeTimer?.invalidate()
    }

    override var isOpaque: Bool { true }

    override func layout() {
        super.layout()
        setupLayersIfNeeded()
        syncGeometryIfNeeded()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        setupLayersIfNeeded()
        syncGeometryIfNeeded()
    }

    // MARK: - 배경 (CoreAnimation)

    func updateBackdrop(style: WallpaperBackgroundStyle, rgb: [[CGFloat]], rgbSignature: String, trackKey: String,
                        richness: WallpaperMeshRichness, animating: Bool, image: NSImage?,
                        imageTrackKey: String = "", paletteIsFallback: Bool = false) {
        setupLayersIfNeeded()
        self.style = style

        // v2.7.0 — 다른 곡의 앰비언트 이미지는 아예 쓰지 않는다(이전 곡 블러 표지가 남는 문제 차단).
        var usableImage: NSImage? = nil
        if let img = image {
            if imageTrackKey.isEmpty || trackKey.isEmpty || imageTrackKey == trackKey { usableImage = img }
        }
        let meshMode = (style == .fluidMesh) || (usableImage == nil)
        let meshHidden = !meshMode
        if meshBaseLayer.isHidden != meshHidden {
            meshBaseLayer.isHidden = meshHidden
            for blob in meshBlobLayers { blob.isHidden = meshHidden }
        }
        let imageHidden = meshMode
        if imageLayer.isHidden != imageHidden { imageLayer.isHidden = imageHidden }

        if meshMode {
            // v2.7.4 — 색 메시가 보여야 할 때는 레이어 숨김을 무조건 해제한다(토글·전환 뒤 숨은 채 남아 검게 보이던 길 차단).
            if meshBaseLayer.isHidden { meshBaseLayer.isHidden = false }
            for blob in meshBlobLayers where blob.isHidden { blob.isHidden = false }
            let sig = rgbSignature.isEmpty ? Self.rgbSignature(rgb) : rgbSignature
            let target = FluidMeshPalette.rgbPalette(from: rgb, richness: richness)
            // v2.7.4 — 레이어 상태 자가 점검: 색이 비었거나·검/투명·숨김이면 색이 바뀌지 않았어도 다시 쓴다.
            let layerHealthy = displayRGB.count >= 5 && !(meshBaseLayer.colors ?? []).isEmpty && meshBaseLayer.opacity > 0.9
            let changed = (sig != appliedRGBSignature) || (trackKey != appliedTrackKey)
                || (richness != appliedRichness) || !backdropPaletteApplied || !layerHealthy
            // v2.7.4 — 타이머 크로스페이드를 없앴다: 0.65초 페이드 타이머가 멈추거나 중간에 끊기면
            // '이전 곡 색/검정'으로 굳는 사고가 반복됐다. 이제 새 팔레트는 숫자 sRGB로 즉시 쓴다.
            // (표시 중인 색이 목표와 다르면 changed와 무관하게 무조건 다시 맞춘다.)
            if changed || displayRGB != target {
                stopRGBFade()
                appliedRGBSignature = sig
                appliedTrackKey = trackKey
                appliedRichness = richness
                applyRGBImmediate(target)
                backdropPaletteApplied = true
                backdropPaletteWasFallback = paletteIsFallback
            }
        } else if let img = usableImage {
            let key = "\(trackKey)|\(ObjectIdentifier(img).hashValue)"
            if key != imageAppliedKey {
                if let cg = AlbumPaletteExtractor.extractCGImage(from: img) {
                    imageAppliedKey = key
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    imageLayer.contents = cg
                    imageLayer.contentsGravity = .resizeAspectFill
                    CATransaction.commit()
                } else {
                    // 이미지를 그릴 수 없으면 검은 화면 대신 현재 색 메시를 대신 보여 준다(항상 즉시 적용).
                    imageLayer.contents = nil
                    imageLayer.isHidden = true
                    meshBaseLayer.isHidden = false
                    for blob in meshBlobLayers { blob.isHidden = false }
                    let sig = rgbSignature.isEmpty ? Self.rgbSignature(rgb) : rgbSignature
                    let target = FluidMeshPalette.rgbPalette(from: rgb, richness: richness)
                    appliedRGBSignature = sig
                    appliedTrackKey = trackKey
                    appliedRichness = richness
                    stopRGBFade()
                    applyRGBImmediate(target)
                    backdropPaletteApplied = true
                    backdropPaletteWasFallback = paletteIsFallback
                }
            }
        }
        backdropAnimating = animating
        syncRunningState()
        syncGeometryIfNeeded()
    }

    private static func rgbSignature(_ rgb: [[CGFloat]]) -> String {
        LiveLyricsWallpaperModel.signature(rgb)
    }

    // MARK: - v2.7.0 숫자 팔레트 적용 · 0.65초 easeInOut 크로스페이드
    // 예전 `CABasicAnimation(keyPath: "colors")` + SwiftUI Color 비교는 (특히 레이어 트리가 멈춰 있을 때)
    // 색이 검게 굳거나 이전 팔레트가 남는 원인이었다. 이제는 30fps 짧은 타이머로 sRGB 숫자 값을 직접 보간해
    // 레이어 `colors`에 바로 써 넣는다 — 중간 상태가 검게 보이거나 멈춰 있을 수 없다(항상 불투명한 색).

    private func stopRGBFade() {
        rgbFadeTimer?.invalidate()
        rgbFadeTimer = nil
    }

    private func startRGBFade(to target: [[CGFloat]], duration: Double) {
        stopRGBFade()
        let from = displayRGB.isEmpty ? target : displayRGB
        guard from != target, duration > 0.02, from.count == target.count else {
            applyRGBImmediate(target)
            return
        }
        rgbFadeFrom = from
        rgbFadeTo = target
        rgbFadeStart = CACurrentMediaTime()
        rgbFadeDuration = duration
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stepRGBFade() }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        rgbFadeTimer = timer
        stepRGBFade()
    }

    private func stepRGBFade() {
        guard rgbFadeTimer != nil else { return }
        let raw = min(1.0, max(0.0, (CACurrentMediaTime() - rgbFadeStart) / max(0.02, rgbFadeDuration)))
        if raw >= 1.0 {
            stopRGBFade()
            applyRGBImmediate(rgbFadeTo)
            return
        }
        // easeInOut (cubic) — 부드럽게 출발해 부드럽게 정착.
        let eased = raw < 0.5 ? 4.0 * raw * raw * raw : 1.0 - pow(-2.0 * raw + 2.0, 3.0) / 2.0
        let k = CGFloat(eased)
        var mixed: [[CGFloat]] = []
        mixed.reserveCapacity(rgbFadeTo.count)
        for (i, b) in rgbFadeTo.enumerated() {
            let a = i < rgbFadeFrom.count ? rgbFadeFrom[i] : b
            let ar = a.count > 0 ? a[0] : 0, ag = a.count > 1 ? a[1] : 0, ab = a.count > 2 ? a[2] : 0, aa = a.count > 3 ? a[3] : 1
            let br = b.count > 0 ? b[0] : 0, bg = b.count > 1 ? b[1] : 0, bb = b.count > 2 ? b[2] : 0, ba = b.count > 3 ? b[3] : 1
            mixed.append([ar + (br - ar) * k, ag + (bg - ag) * k, ab + (bb - ab) * k, aa + (ba - aa) * k])
        }
        applyRGBImmediate(mixed)
    }

    /// 8색 sRGB 숫자 팔레트를 레이어에 즉시(애니메이션 없이) 써 넣는다.
    private func applyRGBImmediate(_ rgb: [[CGFloat]]) {
        guard rgb.count >= 5 else { return }
        displayRGB = rgb
        var cg: [CGColor] = []
        cg.reserveCapacity(rgb.count)
        for c in rgb {
            let r = max(0, min(1, c.count > 0 ? c[0] : 0))
            let g = max(0, min(1, c.count > 1 ? c[1] : 0))
            let b = max(0, min(1, c.count > 2 ? c[2] : 0))
            let a = max(0, min(1, c.count > 3 ? c[3] : 1))
            cg.append(CGColor(srgbRed: r, green: g, blue: b, alpha: a))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        meshBaseLayer.colors = [cg[1], cg[2], cg[0]]
        for (i, blob) in meshBlobLayers.enumerated() {
            let c = cg[i % cg.count]
            let alpha = CGFloat(FluidMeshPalette.alpha[i])
            blob.colors = [
                c.copy(alpha: alpha) ?? c,
                c.copy(alpha: alpha * 0.86) ?? c,
                c.copy(alpha: alpha * 0.38) ?? c,
                c.copy(alpha: alpha * 0.0) ?? c
            ]
        }
        CATransaction.commit()
    }

    private func syncGeometryIfNeeded() {
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }
        // v2.7.4 — 크기가 같아도 레이어가 아직 0 크기면(초기 부착 레이스) 프레임을 다시 잡는다.
        let baseUnsized = meshBaseLayer.frame.size != size || imageLayer.bounds.size != size
        guard size != geometrySize || baseUnsized else { return }
        geometrySize = size
        let maxSide = max(size.width, size.height)
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        meshBaseLayer.frame = CGRect(origin: .zero, size: size)
        for (i, blob) in meshBlobLayers.enumerated() {
            let r = maxSide * FluidMeshPalette.radiusScale[i]
            blob.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
            blob.position = center
        }
        imageLayer.bounds = CGRect(origin: .zero, size: size)
        imageLayer.position = center
        rippleLayer.frame = CGRect(origin: .zero, size: size)
        CATransaction.commit()
        installMeshAnimations(center: center, size: size)
        installImageAnimations()
        // v2.7.0 — 레이어가 새로 잡히거나 창에 다시 붙을 때도 지금 팔레트를 확실히 다시 써 넣는다(검은 배경 자가 복구).
        if !displayRGB.isEmpty { applyRGBImmediate(displayRGB) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setupLayersIfNeeded()
        syncGeometryIfNeeded()
        if !displayRGB.isEmpty { applyRGBImmediate(displayRGB) }
    }

    private func installMeshAnimations(center: CGPoint, size: CGSize) {
        let angular = FluidMeshClock.angularSpeed
        for (i, blob) in meshBlobLayers.enumerated() {
            let rx = max(1, size.width * FluidMeshPalette.orbitX[i])
            let ry = max(1, size.height * FluidMeshPalette.orbitY[i])
            let rect = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)
            let orbit = CAKeyframeAnimation(keyPath: "position")
            orbit.path = CGPath(ellipseIn: rect, transform: nil)
            orbit.calculationMode = .paced
            orbit.duration = (2.0 * Double.pi) / (angular * max(0.05, abs(FluidMeshPalette.speed[i])))
            orbit.repeatCount = .infinity
            orbit.timingFunction = CAMediaTimingFunction(name: .linear)
            orbit.isRemovedOnCompletion = false
            if FluidMeshPalette.speed[i] < 0 {
                // 반대 방향 공전 — 애니메이션 로컬 시간을 뒤로 흐르게 한다.
                orbit.speed = -1
                orbit.timeOffset = orbit.duration
            }
            blob.add(orbit, forKey: "orbit")

            let breathe = CABasicAnimation(keyPath: "transform.scale")
            breathe.fromValue = 1.0
            breathe.toValue = 1.10
            breathe.duration = 7.0
            breathe.autoreverses = true
            breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breathe.isRemovedOnCompletion = false
            blob.add(breathe, forKey: "breathe")
        }
    }

    private func installImageAnimations() {
        // 회전 ±1.1° — 원래 sin(t·0.34)·1.1° → 왕복 반주기 π/0.34 ≈ 9.24초
        let angle = CGFloat(1.1 * Double.pi / 180.0)
        let rotate = CABasicAnimation(keyPath: "transform.rotation.z")
        rotate.fromValue = -angle
        rotate.toValue = angle
        rotate.duration = Double.pi / 0.34
        rotate.autoreverses = true
        rotate.repeatCount = .infinity
        rotate.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        rotate.isRemovedOnCompletion = false
        imageLayer.add(rotate, forKey: "breathRotate")
        // 스케일 1.085 ± 0.020 — 왕복 반주기 π/0.47 ≈ 6.68초
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.085 - 0.020
        scale.toValue = 1.085 + 0.020
        scale.duration = Double.pi / 0.47
        scale.autoreverses = true
        scale.repeatCount = .infinity
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        scale.isRemovedOnCompletion = false
        imageLayer.add(scale, forKey: "breathScale")
    }

    /// 배경 모션 또는 파문 링이 살아 있을 때만 레이어 트리를 돌린다.
    /// 멈출 때는 `speed = 0`으로 그 자리에 정확히 0 fps, 다시 켜면 멈춘 지점에서 끊김 없이 이어 간다(위상 순간이동 없음).
    private func syncRunningState() {
        let shouldRun = backdropAnimating || rippleRingsAlive
        guard runningState != shouldRun, let root = layer else { return }
        runningState = shouldRun
        let now = CACurrentMediaTime()
        if shouldRun {
            let pausedTime = root.timeOffset
            root.speed = 1.0
            root.timeOffset = 0.0
            root.beginTime = 0.0
            let sincePause = root.convertTime(now, from: nil) - pausedTime
            root.beginTime = now - sincePause
        } else {
            let pausedTime = root.convertTime(now, from: nil)
            root.speed = 0.0
            root.timeOffset = pausedTime
        }
        // v2.7.4 — 멈춤↔재생 전환 때마다 지금 색을 한 번 더 박아 둔다(멈춘 레이어 트리에서 색 변경이 묻히지 않게).
        if !displayRGB.isEmpty { applyRGBImmediate(displayRGB) }
    }

    // MARK: - v2.6.5 CoreAnimation 파문 링 (저음 온셋 · 0% CPU · NSHostingView/layerEffect 제거)

    /// SwiftUI 좌표(왼쪽 위 원점 · y 아래로)의 앨범 프레임을 이 뷰의 레이어 좌표(왼쪽 아래 원점)로 바꾼다.
    private func albumRectInLayer(_ albumFrame: CGRect) -> CGRect {
        CGRect(x: albumFrame.minX,
               y: bounds.height - albumFrame.maxY,
               width: albumFrame.width,
               height: albumFrame.height)
    }

    /// 파문이 생길 때마다 앨범 표지 테두리에 **둥근 사각형 링**(`CAShapeLayer`)을 얹고,
    /// 순수 CoreAnimation(`CAAnimationGroup`: `path` + `lineWidth` + `opacity`)으로 바깥으로 퍼뜨린다.
    /// - 배경 전체를 다시 그리는 SwiftUI `layerEffect` 스테이지가 사라져 CPU 0%, WindowServer 합성 부담도 거의 없다.
    /// - 파문이 없거나 설정 OFF · 일시정지 · 가려짐(occluded) · 잠금이면 링을 모두 즉시 지운다.
    func updateRipple(drops: [LiveWallpaperRippleModel.Drop],
                      strength: CGFloat,
                      tint: SIMD3<Float>,
                      albumFrame: CGRect,
                      viewSize: CGSize) {
        setupLayersIfNeeded()
        let rect = albumRectInLayer(albumFrame)

        guard !drops.isEmpty, rect.width > 1, rect.height > 1 else {
            clearRippleRings()
            rippleDropIDs.removeAll()
            return
        }

        // 수명이 끝나 사라진 파문의 기록은 정리한다(링 레이어는 자기 애니메이션이 끝나면 스스로 빠진다).
        let aliveIDs = Set(drops.map(\.id))
        rippleDropIDs.formIntersection(aliveIDs)

        let newDrops = drops.filter { !rippleDropIDs.contains($0.id) }
        guard !newDrops.isEmpty else { return }

        // 링이 살아 있는 동안에는 레이어 트리가 돌아야 한다(배경 모션이 꺼져 있어도).
        if !rippleRingsAlive {
            rippleRingsAlive = true
            syncRunningState()
        }
        let now = Date().timeIntervalSinceReferenceDate
        for drop in newDrops {
            rippleDropIDs.insert(drop.id)
            let age = max(0, now - drop.born)
            let remaining = max(0.12, drop.duration - age)
            addRippleRing(remaining: remaining, rect: rect, strength: strength, tint: tint)
        }
    }

    /// 파문 하나 = 가늘고 또렷한 스페큘러 링 1장 + 넓고 옅은 광택 헤일로 1장.
    /// 둘 다 앨범 테두리 둥근 사각형에서 시작해 바깥으로 퍼지며(`path` 보간), 빠르게 밝아졌다가 서서히 사라진다.
    private func addRippleRing(remaining: Double, rect: CGRect, strength: CGFloat, tint: SIMD3<Float>) {
        let s = min(2.0, max(0.2, strength))
        // 퍼져 나가는 거리(pt) — 강도 슬라이더(0.2…2.0)에 비례한다.
        let growth = 54 + 62 * s
        let corner = CGFloat(WaterRippleShader.albumCornerRadius)
        let startPath = CGPath(roundedRect: CGRect(origin: .zero, size: rect.size),
                               cornerWidth: corner, cornerHeight: corner, transform: nil)
        let expanded = CGRect(x: -growth, y: -growth,
                              width: rect.width + growth * 2, height: rect.height + growth * 2)
        let endPath = CGPath(roundedRect: expanded,
                             cornerWidth: corner + growth, cornerHeight: corner + growth, transform: nil)

        // 스페큘러 색 — 앨범 대표 색을 살짝 섞은 부드러운 흰빛.
        let tr = CGFloat(min(1, max(0, tint.x)))
        let tg = CGFloat(min(1, max(0, tint.y)))
        let tb = CGFloat(min(1, max(0, tint.z)))
        let specular = CGColor(srgbRed: 0.74 + 0.26 * tr,
                               green: 0.74 + 0.26 * tg,
                               blue: 0.74 + 0.26 * tb,
                               alpha: 1)

        // (시작 두께, 끝 두께, 최대 불투명도)
        let sd = Double(s)
        let rings: [(startWidth: CGFloat, endWidth: CGFloat, peak: Double)] = [
            (16.0, 5.5, 0.055 + 0.045 * sd),   // 넓고 옅은 광택 헤일로
            (2.6, 0.9, 0.24 + 0.20 * sd)       // 가늘고 또렷한 스페큘러 링
        ]

        var added: [CAShapeLayer] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for spec in rings {
            let ring = CAShapeLayer()
            ring.bounds = CGRect(origin: .zero, size: rect.size)
            ring.position = CGPoint(x: rect.midX, y: rect.midY)
            ring.path = endPath
            ring.fillColor = nil
            ring.strokeColor = specular
            ring.lineWidth = spec.endWidth
            ring.lineCap = .round
            ring.lineJoin = .round
            ring.opacity = 0            // 모델 값은 투명 — 애니메이션이 끝나면 저절로 사라진다.
            rippleLayer.addSublayer(ring)
            rippleRingLayers.append(ring)
            added.append(ring)

            let expand = CABasicAnimation(keyPath: "path")
            expand.fromValue = startPath
            expand.toValue = endPath

            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, spec.peak, spec.peak * 0.72, 0]
            fade.keyTimes = [0, 0.10, 0.45, 1.0]
            fade.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
                                    CAMediaTimingFunction(name: .easeInEaseOut),
                                    CAMediaTimingFunction(name: .easeIn)]

            let thin = CABasicAnimation(keyPath: "lineWidth")
            thin.fromValue = spec.startWidth
            thin.toValue = spec.endWidth

            let group = CAAnimationGroup()
            group.animations = [expand, fade, thin]
            group.duration = remaining
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.62, 0.32, 1.0)
            group.isRemovedOnCompletion = true
            group.fillMode = .removed
            ring.add(group, forKey: "ripple")
        }
        CATransaction.commit()

        // 애니메이션이 끝나면 그 파문의 링 두 장을 레이어에서 뺀다.
        let layers = added
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining + 0.05) { [weak self] in
            Task { @MainActor [weak self] in
                self?.removeRippleRings(layers)
            }
        }
    }

    private func removeRippleRings(_ layers: [CAShapeLayer]) {
        for ring in layers {
            ring.removeAllAnimations()
            ring.removeFromSuperlayer()
        }
        rippleRingLayers.removeAll { existing in layers.contains { $0 === existing } }
        if rippleRingLayers.isEmpty, rippleRingsAlive {
            rippleRingsAlive = false
            syncRunningState()
        }
    }

    /// 남은 파문 링을 모두 즉시 지운다(일시정지 · 가려짐 · 잠금 · 설정 OFF).
    private func clearRippleRings() {
        guard !rippleRingLayers.isEmpty || rippleRingsAlive else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for ring in rippleRingLayers {
            ring.removeAllAnimations()
            ring.removeFromSuperlayer()
        }
        rippleRingLayers.removeAll()
        CATransaction.commit()
        rippleRingsAlive = false
        syncRunningState()
    }
}

// MARK: - v2.6.4 / v2.7.0 흐르는 색 메시 팔레트 (숫자 sRGB 전용)

/// 앨범 표지에서 뽑은 색(보라·회색 포함)으로 8개의 보석 방울 색을 만든다.
/// - **8개의 작고 진한 보석 방울**: 깊은 바탕 3개(anchor) + 빛나는 강조 5개(accent).
/// - **채도 부스트는 색이 있는 색에만**: `s ≥ 0.16` 인 색은 채도 ×1.34, 회색·실버·차콜·크림 같은 중성색은
///   채도를 지켜 미스트 실버그레이로 빛난다. 밝기 바닥은 0.22.
/// - `aurora` 모드는 앨범의 지배 색상(H)에서 아날로그(±28°)·삼각·보색(+110° / −70°) 리본 색을 합성한다.
/// - v2.7.0 — SwiftUI `Color`/`NSColor` 를 거치지 않고 **sRGB 숫자 `[r,g,b,a]`(0…1)** 로만 계산한다.
///   (CoreAnimation 레이어에는 이 숫자에서 만든 `CGColor` 를 그대로 넣어 색공간·비교 문제를 없앤다.)
enum FluidMeshPalette {
    static let blobCount = 8
    static let orbitX: [CGFloat] = [0.34, 0.40, 0.36, 0.44, 0.41, 0.38, 0.43, 0.37]
    static let orbitY: [CGFloat] = [0.27, 0.33, 0.34, 0.30, 0.35, 0.31, 0.26, 0.36]
    static let speed: [Double] = [0.92, -0.74, 0.58, -0.84, 0.68, -0.62, 0.78, -0.70]
    static let radiusScale: [CGFloat] = [0.48, 0.44, 0.40, 0.36, 0.34, 0.33, 0.32, 0.31]
    /// v2.7.4 — 더 밝고 선명한 색 메시(블롭 불투명도 0.86…0.68).
    static let alpha: [Double] = [0.86, 0.82, 0.78, 0.76, 0.74, 0.72, 0.70, 0.68]
    /// 색 메시 전용 채도 부스트(×1.34 — 색이 있는 색에만 적용).
    static let saturationBoost: CGFloat = 1.42
    /// 이 채도 미만은 중성색(회색·실버·차콜·크림)으로 보고 채도를 부풀리지 않는다.
    static let neutralSaturationThreshold: CGFloat = 0.16
    /// 밝기 바닥(어두운 파랑·보라도 또렷하게 빛나도록).
    static let brightnessFloor: CGFloat = 0.30
    /// 오로라 모드 합성 각도(도): 아날로그 ±28°, 삼각·보색 +110° / −70°.
    static let auroraAnalogous: [Double] = [28, -28, 110, -70]

    private static let fallbackRGB: [CGFloat] = [0.30, 0.31, 0.33, 1]

    private static func raw(_ index: Int, in source: [[CGFloat]]) -> [CGFloat] {
        guard !source.isEmpty else { return fallbackRGB }
        return source[index % source.count]
    }

    private static func clamp01(_ v: CGFloat) -> CGFloat { max(0, min(1, v)) }

    private static func rgbToHSB(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> (h: CGFloat, s: CGFloat, v: CGFloat) {
        let maxc = max(r, g, b)
        let minc = min(r, g, b)
        let v = maxc
        let d = maxc - minc
        let s = maxc <= 0 ? 0 : d / maxc
        guard d > 0.0001 else { return (0, s, v) }
        var h: CGFloat
        if maxc == r {
            h = ((g - b) / d).truncatingRemainder(dividingBy: 6)
        } else if maxc == g {
            h = (b - r) / d + 2
        } else {
            h = (r - g) / d + 4
        }
        h /= 6
        if h < 0 { h += 1 }
        return (h, s, v)
    }

    private static func hsbToRGB(h: CGFloat, s: CGFloat, v: CGFloat, a: CGFloat = 1) -> [CGFloat] {
        let hue = ((h.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0) * 6.0
        let sat = clamp01(s)
        let val = clamp01(v)
        let i = Int(floor(hue)) % 6
        let f = hue - floor(hue)
        let p = val * (1 - sat)
        let q = val * (1 - sat * f)
        let t = val * (1 - sat * (1 - f))
        switch i {
        case 0: return [val, t, p, a]
        case 1: return [q, val, p, a]
        case 2: return [p, val, t, a]
        case 3: return [p, q, val, a]
        case 4: return [t, p, val, a]
        default: return [val, p, q, a]
        }
    }

    /// 색을 sRGB HSB로 바꿔 **색이 있는 색만** 채도를 올린다(×1.34).
    static func vivid(_ color: [CGFloat], brighten: CGFloat = 1.0) -> [CGFloat] {
        let r = clamp01(color.count > 0 ? color[0] : 0)
        let g = clamp01(color.count > 1 ? color[1] : 0)
        let b = clamp01(color.count > 2 ? color[2] : 0)
        let a = clamp01(color.count > 3 ? color[3] : 1)
        let hsb = rgbToHSB(r, g, b)
        if hsb.s < neutralSaturationThreshold {
            let liftedB = min(1.0, max(brightnessFloor, hsb.v * 1.10 * brighten))
            return hsbToRGB(h: hsb.h, s: hsb.s, v: liftedB, a: a)
        }
        let boostedS = min(1.0, max(0.0, hsb.s * saturationBoost))
        // v2.7.4 — 채도 있는 색은 밝기도 함께 끌어올린다(1.04 → 1.16) — Apple Music처럼 선명하고 화사하게.
        let liftedB = min(1.0, max(brightnessFloor, hsb.v * 1.16 * brighten))
        return hsbToRGB(h: hsb.h, s: boostedS, v: liftedB, a: a)
    }

    /// 지금 모드의 8방울 색 팔레트 (앞 3개 = 바탕 anchor, 뒤 5개 = 강조 accent).
    static func rgbPalette(from source: [[CGFloat]], richness: WallpaperMeshRichness) -> [[CGFloat]] {
        // v2.7.4 — 바탕 5색부터 한 단계 밝게(어두운 앨범도 칙칙하지 않게).
        let base: [[CGFloat]] = (0..<5).map { vivid(raw($0, in: source), brighten: 1.08) }
        let anchors: [[CGFloat]] = [base[0], base[1], base[2]]
        let accents: [[CGFloat]]
        switch richness {
        case .album:
            accents = [
                vivid(raw(3, in: source), brighten: 1.10),
                vivid(raw(4, in: source), brighten: 1.10),
                vivid(raw(0, in: source), brighten: 1.14),
                vivid(raw(3, in: source), brighten: 1.16),
                vivid(raw(4, in: source), brighten: 1.16)
            ]
        case .aurora:
            accents = auroraAccents(from: base, source: source)
        }
        return anchors + accents
    }

    /// 오로라 모드: 앨범의 지배 색상(H)에서 아날로그(±28°)·삼각·보색(+110° / −70°) 리본 색 4개를
    /// 합성하고, 남는 1자리에는 앨범 색(4번째)을 밝혀 넣는다.
    /// 색이 있는 색이 하나도 없는 표지(흑백)에서는 보라 리본을 지어내지 않고 앨범 색 그대로 쓴다.
    static func auroraAccents(from base: [[CGFloat]], source: [[CGFloat]]) -> [[CGFloat]] {
        let albumAccents: [[CGFloat]] = [
            vivid(raw(3, in: source), brighten: 1.10),
            vivid(raw(4, in: source), brighten: 1.10),
            vivid(raw(0, in: source), brighten: 1.14),
            vivid(raw(3, in: source), brighten: 1.16),
            vivid(raw(4, in: source), brighten: 1.16)
        ]
        var bestScore: CGFloat = -1
        var best: (h: CGFloat, s: CGFloat, b: CGFloat) = (0.72, 0.72, 0.86)
        for c in base {
            let hsb = rgbToHSB(clamp01(c.count > 0 ? c[0] : 0), clamp01(c.count > 1 ? c[1] : 0), clamp01(c.count > 2 ? c[2] : 0))
            if hsb.s < neutralSaturationThreshold { continue }
            let score = hsb.s * hsb.v
            if score > bestScore { bestScore = score; best = (hsb.h, hsb.s, hsb.v) }
        }
        // 색이 있는 색이 전혀 없으면(흑백 표지) 보라를 합성하지 않고 앨범 색을 그대로 쓴다.
        if bestScore < 0 { return albumAccents }
        let dominantHue = best.h
        let dominantSat = min(1.0, max(0.55, best.s))
        let dominantBri = min(1.0, max(0.60, best.b))
        func ribbon(_ degrees: Double, _ satMul: CGFloat, _ briMul: CGFloat) -> [CGFloat] {
            let rawHue = dominantHue + CGFloat(degrees) / 360.0
            let hue = ((rawHue.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0)
            return hsbToRGB(h: hue,
                            s: min(1.0, dominantSat * satMul),
                            v: min(1.0, max(brightnessFloor, dominantBri * briMul)),
                            a: 1)
        }
        return [
            ribbon(auroraAnalogous[2], 0.95, 1.06),  // 삼각 +110°
            ribbon(auroraAnalogous[3], 0.95, 1.04),  // 삼각 −70° (보색 쪽)
            ribbon(auroraAnalogous[0], 1.00, 1.08),  // 아날로그 +28°
            ribbon(auroraAnalogous[1], 1.00, 1.04),  // 아날로그 −28°
            vivid(raw(3, in: source), brighten: 1.14)            // 앨범 색
        ]
    }
}

/// v2.3.3 — 가사 한 줄의 **안정된 단일 뷰**. 활성/비활성 전환 때 뷰를 갈아 끼우지 않는다.
/// - 단어 타임스탬프가 있는 줄(Apple Music TTML · Enhanced LRC)은 단어/음절마다 실제 `[time, end]` 구간으로
///   불투명도가 차오른다: `0.35 + 0.65 * easeOut(p_i)`, `p_i = clamp((t - time) / max(0.05, end - time), 0, 1)`.
///   → 길게 끄는 음(Ooh~~~)은 실제 길이만큼 천천히, 짧은 음절은 박자에 맞춰 또렷하게 차고,
///     단어 사이 쉼에서는 멈춰 있으며, 두 줄로 감긴 가사도 읽는 순서대로 음절별로 차오른다.
/// - 단어 타임스탬프가 없는 줄은 깔끔한 흰색 텍스트(활성 줄만 은은한 글로우).
/// - v2.6.1 — 잠금화면 풀배경(오른쪽 열) 가사에서도 같은 카리오케 채움을 쓰도록 파일 밖으로 공개한다.
/// - v2.6.4 — Apple Music TTML `ttm:role="x-bg"` **배경 보컬**을 본줄 바로 아래에 Apple Music 스타일로 그린다:
///   약 78% 크기 · 부드러운 투명도(활성 0.42 → 채워지면 0.72, 비활성 0.60) · 단어 타임스탬프가 있으면 카라오케 채움.
/// - v2.6.5 —
///   · **배경 보컬 표시 방식**(`backingVocalMode`): `.always`는 늘 함께 보여 주고, `.timedOnly`는 배경 보컬 구간
///     (첫 음절 −0.15초 ~ 마지막 음절 끝 +0.35초)에만 페이드 인/아웃으로 나타났다가 사라진다
///     (타임스탬프가 없는 배경 보컬 텍스트는 그 줄이 활성일 때만 보여 준다).
///   · **오른쪽 클리핑 수정**: 활성 줄 저음 호흡(scaleEffect 최대 1.06× · anchor .leading)이 오른쪽 클립 경계에서
///     글자를 자르지 않도록 `trailingInset`(줄 폭의 6%)만큼 오른쪽 안쪽 여유를 둔다.
///   · **Apple Music 간주 점 3개(`• • •`)**: `♪` 간주 줄은 점 3개로 그린다 — 간주 구간에 들어오면 스프링으로
///     열려 아래 가사를 부드럽게 밀어 내리고, 구간 진행률만큼 왼쪽부터 차례로 채워지며(은은한 호흡 스케일),
///     끝나기 직전에 접혀 다음 가사가 박자에 맞춰 올라온다.
/// - v2.6.6 — **Apple Music 듀엣/대창 오른쪽 정렬**: `isRightAligned`면 본줄·배경 보컬·카라오케를 모두
///   오른쪽 정렬하고, 저음 호흡이 오른쪽 가장자리에 고정되도록 `ActiveLineBreath` 앵커를 `.trailing`으로 쓴다
///   (호흡 여유 패딩도 왼쪽으로 대칭 이동). 왼쪽 정렬 줄은 기존과 완전히 동일.
struct LyricLineContent: View {
    let text: String
    let fontSize: CGFloat
    let words: [LyricWord]?
    let lineEnd: Double
    let isActive: Bool
    let playhead: LiveLyricPlayhead
    /// v2.6.4 — 배경 보컬(x-bg) 텍스트(타임스탬프 없는 경우).
    let bgText: String?
    /// v2.6.4 — 배경 보컬(x-bg) 음절/단어 타임스탬프.
    let bgWords: [LyricWord]?
    /// v2.6.5 — 배경 보컬 표시 방식 (항상 표시 / 구간에만 표시).
    let backingVocalMode: BackingVocalDisplayMode
    /// v2.6.5 — 줄 오른쪽 안쪽 여유(pt) — 저음 호흡 확대가 클립 경계를 넘지 않게.
    let trailingInset: CGFloat
    /// v2.6.5 — 행 높이(pt). 0보다 크면 뷰가 스스로 `.frame(height:)`를 잡는다.
    /// 간주 줄은 `interludeOpen`에 따라 0 ↔ rowHeight로 접히고 열린다.
    let rowHeight: CGFloat
    /// v2.6.5 — 간주 줄의 실제 무음 구간 `[start, end)`. 일반 가사 줄이면 nil.
    let interludeStart: Double?
    let interludeEnd: Double?
    /// v2.6.5 — 간주 줄이 열려 있는 동안 인덱스를 알려 주는 가사 열 공용 상태(스크롤 앵커용).
    let interludeState: LyricInterludeModel?
    let interludeIndex: Int
    /// v2.6.6 — Apple Music 듀엣: 보조 보컬(v2 등) 줄이면 오른쪽 정렬(본줄·배경 보컬 모두).
    let isRightAligned: Bool
    /// v2.6.8 — '구간에만 표시'에서 지금 배경 보컬이 자리를 차지하는지 알려 주는 공용 상태(가사 열 레이아웃이 구독).
    let backingVocalState: LyricBackingVocalModel?

    /// v2.7.3 — 글자(음절)별 채움 진행률(0...1, ease-out 적용) — 단어 → 글자 배열. 활성 줄일 때만 갱신된다.
    @State private var fills: [[Double]] = []
    /// v2.6.4 — 배경 보컬 단어별 채움 진행률.
    @State private var bgFills: [Double] = []
    /// v2.7.3 — 글자(음절)별 Sing 리프트 포락선(0…1) — 단어 → 글자 배열.
    /// 그 글자가 불리는 동안 코사인 곡선으로 부드럽게 떠올랐다 끝나면 살며시 내려앉는다.
    @State private var lifts: [[Double]] = []
    /// v2.6.5 — '구간에만 표시'에서 현재 재생 위치의 배경 보컬 노출 정도(0…1).
    @State private var bgReveal: Double = 0
    /// v2.6.5 — 간주 점 3개: 구간 안에서 열렸는지 · 구간 진행률(0…1) · 호흡 파형(-1…1).
    @State private var interludeOpen = false
    @State private var interludeProgress: Double = 0
    @State private var interludeWave: Double = 0
    /// v2.7.0 — 보컬이 들어오기 직전 설렘 박동 램프(0 → 1, 마지막 0.9초).
    @State private var interludeApproach: Double = 0

    init(text: String, fontSize: CGFloat, words: [LyricWord]?, lineEnd: Double,
         isActive: Bool, playhead: LiveLyricPlayhead,
         bgText: String? = nil, bgWords: [LyricWord]? = nil,
         backingVocalMode: BackingVocalDisplayMode = .always,
         trailingInset: CGFloat = 0,
         rowHeight: CGFloat = 0,
         interludeStart: Double? = nil, interludeEnd: Double? = nil,
         interludeState: LyricInterludeModel? = nil, interludeIndex: Int = -1,
         isRightAligned: Bool = false,
         backingVocalState: LyricBackingVocalModel? = nil) {
        self.text = text
        self.fontSize = fontSize
        self.words = words
        self.lineEnd = lineEnd
        self.isActive = isActive
        self.playhead = playhead
        self.bgText = bgText
        self.bgWords = bgWords
        self.backingVocalMode = backingVocalMode
        self.trailingInset = trailingInset
        self.rowHeight = rowHeight
        self.interludeStart = interludeStart
        self.interludeEnd = interludeEnd
        self.interludeState = interludeState
        self.interludeIndex = interludeIndex
        self.isRightAligned = isRightAligned
        self.backingVocalState = backingVocalState
    }

    /// v2.6.5 — 활성 줄 저음 호흡(`ActiveLineBreath` 최대 1.06× · anchor .leading)이 오른쪽 클립 경계를 넘지 않도록
    /// 줄 텍스트의 오른쪽에 미리 비워 두는 안쪽 여유(pt).
    /// 1.06 × (폭 − 0.06·폭) = 0.9964 × 폭 < 폭 — 최대 확대에서도 오른쪽 글자가 잘리지 않는다.
    /// v2.6.6 — 오른쪽 정렬(듀엣 v2) 줄은 호흡이 `.trailing` 앵커로 왼쪽으로 퍼지므로 반대쪽(왼쪽)에 같은 여유를 둔다.
    static func trailingBreathInset(forWidth width: CGFloat) -> CGFloat {
        max(16, width * 0.06)
    }

    /// v2.6.6 — 오른쪽 정렬 줄이면 `.trailing`, 아니면 기존 `.leading`.
    private var lineAlignment: HorizontalAlignment { isRightAligned ? .trailing : .leading }
    private var textAlignment: TextAlignment { isRightAligned ? .trailing : .leading }
    private var frameAlignment: Alignment { isRightAligned ? .trailing : .leading }

    private var isInterlude: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines) == LyricDisplayList.interludeText
    }

    private var hasKaraoke: Bool { !(words ?? []).isEmpty }
    /// v2.7.0 — 배경 보컬 글자 크기 — Apple Music처럼 본줄의 약 58%.
    private var bgFontSize: CGFloat { max(10, fontSize * 0.58) }
    /// v2.7.0 — 배경 보컬 한 줄이 차지하는 높이(접힘 0 ↔ 열림 이 높이로 부드럽게 여닫는다).
    private var bgSlotHeight: CGFloat {
        let f = NSFont.systemFont(ofSize: bgFontSize, weight: .semibold)
        return ceil(f.ascender - f.descender + f.leading)
    }
    private var bgPlainText: String { (bgText ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var bgWordList: [LyricWord]? {
        if let w = bgWords, !w.isEmpty { return w }
        return nil
    }
    private var hasBackingVocals: Bool { bgWordList != nil || !bgPlainText.isEmpty }

    /// v2.6.5 — 배경 보컬이 실제로 들리는 구간 `[시작, 끝]`.
    /// `bgWords` 타임스탬프가 있으면 첫 단어 시작 − 0.15초 ~ 마지막 단어 끝 + 0.35초.
    /// 타임스탬프가 없으면 nil — 이때는 줄 활성 상태를 따른다.
    private var bgTimedWindow: (start: Double, end: Double)? {
        guard let bwords = bgWordList, !bwords.isEmpty else { return nil }
        let first = bwords.map(\.time).min() ?? bwords[0].time
        var lastEnd = first
        for (i, w) in bwords.enumerated() {
            let end: Double
            if let explicit = w.end, explicit > w.time {
                end = explicit
            } else if i + 1 < bwords.count {
                end = max(bwords[i + 1].time, w.time + 0.05)
            } else {
                end = max(w.time + 0.3, min(lineEnd, w.time + 0.9))
            }
            lastEnd = max(lastEnd, end)
        }
        return (first - BackingVocalDisplayMode.windowLead, lastEnd + BackingVocalDisplayMode.windowTail)
    }

    /// v2.6.5 — 재생 위치 `t`에서의 배경 보컬 노출 정도(0…1).
    /// 구간에 들어오면 0.16초 페이드 인, 끝나기 0.30초 전부터 페이드 아웃.
    private func backingVocalReveal(at t: Double) -> Double {
        guard hasBackingVocals else { return 0 }
        guard backingVocalMode == .timedOnly else { return 1 }
        guard let window = bgTimedWindow else {
            // 음절/단어 타임스탬프가 없는 배경 보컬 텍스트는 줄 활성 상태를 따른다.
            return isActive ? 1 : 0
        }
        if t <= window.start || t >= window.end { return 0 }
        let fadeIn = min(1.0, max(0.0, (t - window.start) / BackingVocalDisplayMode.fadeInDuration))
        let fadeOut = min(1.0, max(0.0, (window.end - t) / BackingVocalDisplayMode.fadeOutDuration))
        let p = min(fadeIn, fadeOut)
        return p * p * (3.0 - 2.0 * p)
    }

    /// 지금 이 줄에서 배경 보컬을 얼마나 보여 줄지(0…1).
    private var backingVocalOpacity: Double {
        guard hasBackingVocals else { return 0 }
        switch backingVocalMode {
        case .always:
            return 1
        case .timedOnly:
            if bgTimedWindow == nil { return isActive ? 1 : 0 }
            return bgReveal
        }
    }

    /// v2.6.8 — 배경 보컬이 **지금 자리를 차지해야 하는지**.
    /// - `always`: 배경 보컬이 있는 줄이면 항상(기존과 동일).
    /// - `timedOnly`: 재생 위치가 구간 안일 때만(타임스탬프 없는 텍스트는 줄이 활성일 때만).
    ///   구간 밖이면 숨김(opacity 0)만 하는 게 아니라 **레이아웃에서 아예 빼서** 빈 공간이 남지 않는다.
    private var backingVocalVisible: Bool {
        guard hasBackingVocals else { return false }
        switch backingVocalMode {
        case .always: return true
        case .timedOnly:
            if bgTimedWindow != nil { return bgReveal > 0.001 }
            return isActive
        }
    }

    /// v2.6.8 — 가사 열 레이아웃 모델에 "이 줄이 지금 배경 보컬 자리를 차지한다"를 알린다.
    private func syncBackingVocalVisibility() {
        guard let state = backingVocalState else { return }
        if backingVocalMode == .timedOnly {
            state.setVisible(backingVocalVisible, index: interludeIndex)
        } else {
            // 항상 표시 모드에서는 자리 표시 모델을 쓸 필요가 없다(위성이 남아 있으면 지운다).
            state.setVisible(false, index: interludeIndex)
        }
    }

    /// v2.6.5 — 간주 구간의 열림·진행률·호흡 파형을 재생 위치에서 갱신한다.
    private func updateInterlude(at t: Double) {
        guard let start = interludeStart, let end = interludeEnd, end > start else {
            // 구간 정보가 없으면 예전처럼 활성 줄일 때만 보여 준다.
            let open = isActive
            if interludeOpen != open { interludeOpen = open }
            return
        }
        let span = end - start
        let p = min(1.0, max(0.0, (t - start) / span))
        // 간주가 끝나기 직전(최대 0.42초 · 구간의 15%)부터 접어 다음 가사가 박자에 맞춰 올라온다.
        let collapseLead = min(0.42, span * 0.15)
        let shouldOpen = t >= start && t < end - collapseLead
        if interludeOpen != shouldOpen { interludeOpen = shouldOpen }
        // 가사 열 레이아웃용 펼침 인덱스 — 간주 구간 [start, end) 내내 유지하고 끝나면 비운다.
        // (접히는 동안에도 레이아웃 자리는 유지해 스크롤 앵커가 튀지 않고, 끝나는 순간
        //  다음 줄이 활성 줄이 되며 스프링으로 제자리에 앉는다.)
        if let state = interludeState {
            if t >= start && t < end {
                if state.openIndex != interludeIndex { state.openIndex = interludeIndex }
            } else if state.openIndex == interludeIndex {
                state.openIndex = nil
            }
        }
        // 닫힌 동안에는 불필요한 상태 갱신을 하지 않는다(20fps 재렌더 절약).
        guard shouldOpen else { return }
        if abs(p - interludeProgress) > 0.001 { interludeProgress = p }
        // v2.7.0 — 호흡 파형: 평소엔 아주 잔잔한 1.6초 주기, 보컬이 들어오기 직전 마지막 0.9초 동안
        // 점들이 점점 부풀며 0.5초 주기로 설레는 박동(breathing pulse)을 한다.
        let remaining = (end - collapseLead) - t
        let approach = min(1.0, max(0.0, 1.0 - remaining / 0.9))
        let slow = sin(t * 2 * Double.pi / 1.6)
        let fast = sin(t * 2 * Double.pi / 0.5)
        let wave = slow * (1.0 - approach) + fast * (0.35 + 0.9 * approach)
        if abs(wave - interludeWave) > 0.02 { interludeWave = wave }
        if abs(approach - interludeApproach) > 0.01 { interludeApproach = approach }
    }

    /// 시작은 빠르게, 끝은 부드럽게 — 20fps 재생 헤드에서도 매끈하게 차오른다.
    private static func eased(_ p: Double) -> Double {
        let clamped = min(1.0, max(0.0, p))
        return 1.0 - pow(1.0 - clamped, 1.7)
    }

    /// v2.7.3 — 단어 하나의 실제 발음 구간(초). `end`(Apple Music TTML 원본 종료 시각)가 있으면 그 구간 전체를
    /// 쓰고(길게 끄는 음은 천천히), 없으면 다음 단어 시작(마지막 단어는 줄 끝, 최대 0.9초)까지를 쓴다.
    private func wordSpan(at i: Int, in words: [LyricWord]) -> Double {
        let w = words[i]
        let end: Double
        if let explicit = w.end, explicit > w.time {
            end = explicit
        } else if i + 1 < words.count {
            end = max(words[i + 1].time, w.time + 0.05)
        } else {
            end = max(w.time + 0.3, min(lineEnd, w.time + 0.9))
        }
        return max(0.05, end - w.time)
    }

    /// v2.7.3 — 단어 하나를 **글자(음절) 조각**으로 나눈다. 공백이 아닌 글자 수 n으로 단어 구간 `[start, start+span)`을
    /// 균등하게 n등분하고, 공백 글자는 시간을 차지하지 않는다(소리도 없고 띄우지도 않는다).
    private static func charSlices(_ text: String, start: Double, span: Double)
        -> [(text: Character, isSpace: Bool, start: Double, span: Double)] {
        let chars = Array(text)
        let spoken = max(1, chars.filter { !$0.isWhitespace }.count)
        let slice = max(0.02, span / Double(spoken))
        var out: [(text: Character, isSpace: Bool, start: Double, span: Double)] = []
        out.reserveCapacity(chars.count)
        var k = 0
        for ch in chars {
            if ch.isWhitespace {
                out.append((ch, true, start, 0))
            } else {
                out.append((ch, false, start + Double(k) * slice, slice))
                k += 1
            }
        }
        return out
    }

    /// v2.7.0 → v2.7.3 — **글자(음절)별** 리프트 포락선(0…1), 단어 → 글자 배열.
    /// 그 글자가 시작될 때 코사인 이징으로 부드럽게 떠오르고(최대 0.16초), 글자가 끝난 뒤 0.36초 동안
    /// 코사인 곡선(정점·바닥 모두 기울기 0 → C¹ 연속)으로 살며시 내려앉는다.
    /// 앞 글자가 내려앉는 동안 다음 글자가 떠올라 이웃 글자의 포락선이 겹치며 물결처럼 흐른다.
    /// 활성 줄이 아니게 된 뒤에도 이 값은 재생 위치를 따라 자연스럽게 0으로 가라앉는다(줄 전환 때 툭 내려앉지 않음).
    private func computeLifts(at t: Double, words: [LyricWord]) -> [[Double]] {
        var result: [[Double]] = []
        result.reserveCapacity(words.count)
        for (i, word) in words.enumerated() {
            let slices = Self.charSlices(word.text, start: word.time, span: wordSpan(at: i, in: words))
            var row: [Double] = []
            row.reserveCapacity(slices.count)
            for sl in slices {
                if sl.isSpace { row.append(0); continue }
                let attack = min(0.16, max(0.05, sl.span * 0.55))
                let release = 0.36
                let riseP = min(1.0, max(0.0, (t - sl.start) / attack))
                let rise = 0.5 - 0.5 * cos(Double.pi * riseP)          // 0 → 1, 양끝 기울기 0
                let fallP = min(1.0, max(0.0, (t - (sl.start + sl.span)) / release))
                let fall = 0.5 + 0.5 * cos(Double.pi * fallP)          // 1 → 0, 양끝 기울기 0
                row.append(max(0.0, min(1.0, rise * fall)))
            }
            result.append(row)
        }
        return result
    }

    /// v2.7.3 — **글자(음절)별** 채움 진행률(0…1), 단어 → 글자 배열. 글자 하나가 불리는 동안 그 글자 폭만큼 차오른다.
    private func computeFills(at t: Double, words: [LyricWord]) -> [[Double]] {
        var result: [[Double]] = []
        result.reserveCapacity(words.count)
        for (i, word) in words.enumerated() {
            let slices = Self.charSlices(word.text, start: word.time, span: wordSpan(at: i, in: words))
            var row: [Double] = []
            row.reserveCapacity(slices.count)
            for sl in slices {
                if sl.isSpace { row.append(0); continue }
                row.append(Self.eased((t - sl.start) / sl.span))
            }
            result.append(row)
        }
        return result
    }

    /// v2.6.8 — 배경 보컬(작은 글씨)은 단어 단위 채움 진행률 0…1 그대로 쓴다.
    private func computeWordFills(at t: Double, words: [LyricWord]) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(words.count)
        for (i, word) in words.enumerated() {
            result.append(Self.eased((t - word.time) / wordSpan(at: i, in: words)))
        }
        return result
    }

    var body: some View {
        Group {
            if isInterlude {
                // v2.6.5 — Apple Music 간주: 점 3개가 간주 구간에만 스프링으로 열리고 진행률만큼 채워진다.
                // v2.7.0 — 현재 활성 자리의 **맨 위**에 살고, 보컬이 들어오는 순간 위로 떠오르며 접히고 사라진다
                //           (바로 그 자리로 첫 가사가 스르륵 올라와 앉는다).
                interludeDotsRow
                    // v2.7.2 — 점 3개를 좁아진 간주 칸의 세로 가운데에 놓는다(예전엔 맨 위에 붙어 아래가 텅 비었다).
                    .frame(height: interludeOpen ? rowHeight : 0, alignment: .leading)
                    .clipped()
                    .opacity(interludeOpen ? 1 : 0)
                    .offset(y: interludeOpen ? 0 : -max(8, fontSize * 0.55))
                    .animation(.spring(response: 0.40, dampingFraction: 0.80), value: interludeOpen)
            } else {
                lyricBody
                    .frame(height: rowHeight > 0 ? rowHeight : nil, alignment: .center)
                    // v2.6.8 — 배경 보컬이 구간에 들어오고 나갈 때 행 높이가 부드럽게 열리고 접히게(아래 가사가 스르르 밀림).
                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: backingVocalVisible)
            }
        }
        .padding(isRightAligned ? .leading : .trailing, trailingInset)
        .onReceive(playhead.$position) { t in
            if isInterlude {
                updateInterlude(at: t)
                return
            }
            // v2.7.0 — Sing 음절 리프트: 활성 줄뿐 아니라 방금 끝난 줄도 이 값을 따라 부드럽게 내려앉는다.
            if let words, !words.isEmpty {
                let nextLifts = computeLifts(at: t, words: words)
                if nextLifts != lifts { lifts = nextLifts }
            }
            if isActive, let words, !words.isEmpty {
                let next = computeFills(at: t, words: words)
                if next != fills { fills = next }
            }
            if hasBackingVocals, backingVocalMode == .timedOnly, bgTimedWindow != nil {
                let next = backingVocalReveal(at: t)
                if abs(next - bgReveal) > 0.004 { bgReveal = next }
            }
            if isActive, let bwords = bgWordList {
                let next = computeWordFills(at: t, words: bwords)
                if next != bgFills { bgFills = next }
            }
        }
        .onChange(of: isActive) { _, active in
            if isInterlude {
                updateInterlude(at: playhead.position)
                return
            }
            if let words, !words.isEmpty {
                if active {
                    fills = computeFills(at: playhead.position, words: words)
                } else if !fills.isEmpty {
                    fills = []
                }
            }
            if let bwords = bgWordList {
                if active {
                    bgFills = computeWordFills(at: playhead.position, words: bwords)
                } else if !bgFills.isEmpty {
                    bgFills = []
                }
            }
            if backingVocalMode == .timedOnly {
                bgReveal = backingVocalReveal(at: playhead.position)
            }
        }
        .onChange(of: backingVocalMode) { _, _ in
            let reveal = backingVocalReveal(at: playhead.position)
            bgReveal = reveal
            // @State 쓰기 직후 같은 턴에서 읽으면 이전 값일 수 있어, 방금 계산한 reveal로 직접 알린다.
            if backingVocalMode == .timedOnly {
                let visible = bgTimedWindow == nil ? isActive : reveal > 0.001
                backingVocalState?.setVisible(visible, index: interludeIndex)
            } else {
                backingVocalState?.setVisible(false, index: interludeIndex)
            }
        }
        // v2.6.8 — 보임/숨김 상태가 바뀌면 가사 열 레이아웃에 자리 차지 여부를 알린다.
        .onChange(of: backingVocalVisible) { _, _ in
            syncBackingVocalVisibility()
        }
        .onAppear {
            if isInterlude {
                updateInterlude(at: playhead.position)
                return
            }
            if let words, !words.isEmpty {
                lifts = computeLifts(at: playhead.position, words: words)
            }
            if isActive, let words, !words.isEmpty {
                fills = computeFills(at: playhead.position, words: words)
            }
            if isActive, let bwords = bgWordList {
                bgFills = computeWordFills(at: playhead.position, words: bwords)
            }
            let reveal = backingVocalReveal(at: playhead.position)
            bgReveal = reveal
            if backingVocalMode == .timedOnly {
                let visible = bgTimedWindow == nil ? isActive : reveal > 0.001
                backingVocalState?.setVisible(visible, index: interludeIndex)
            } else {
                backingVocalState?.setVisible(false, index: interludeIndex)
            }
        }
        .onDisappear {
            // 화면 밖으로 밀려 사라진 줄은 자리 표시를 지운다(구간이 지나간 뒤 빈 자리가 남지 않게).
            backingVocalState?.setVisible(false, index: interludeIndex)
        }
    }

    /// 일반 가사 줄 — 본줄(+ 단어별 카라오케) 아래에 배경 보컬.
    private var lyricBody: some View {
        let showBackingVocal = backingVocalVisible
        // v2.7.0 — 배경 보컬은 자기 자리(높이 0 ↔ 한 줄 높이)를 클립된 슬롯으로 부드럽게 여닫는다.
        // '구간에만 표시'에서는 실제로 들리는 구간에만 슬롯이 스르륵 열려 아래 가사를 밀어 내리고,
        // 구간이 끝나면 0 높이로 깔끔하게 접힌다(빈 공간이 남지 않는다).
        let bgSlot: CGFloat = showBackingVocal ? bgSlotHeight : 0
        return VStack(alignment: lineAlignment, spacing: showBackingVocal ? bgFontSize * 0.20 : 0) {
            Group {
                if let words, !words.isEmpty {
                    karaokeText(words: words)
                } else {
                    Text(text)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .lineSpacing(fontSize * 0.06)
                        .multilineTextAlignment(textAlignment)
                        .minimumScaleFactor(0.82)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: frameAlignment)
                        .shadow(color: isActive ? Color.white.opacity(0.32) : Color.clear,
                                radius: isActive ? 9 : 0)
                }
            }
            if hasBackingVocals {
                backingVocalLine
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .frame(height: bgSlot, alignment: .top)
                    .clipped()
                    .opacity(backingVocalOpacity)
                    .offset(y: showBackingVocal ? 0 : -bgFontSize * 0.45)
                    .animation(.spring(response: 0.36, dampingFraction: 0.88), value: showBackingVocal)
            }
        }
    }

    /// v2.6.5 — Apple Music 스타일 간주 점 3개(`• • •`).
    /// 간주 구간에 들어오면 왼쪽 점부터 차례로 채워지고, 각 점은 진행률에 맞춰 밝아지며 아주 은은하게 숨 쉰다.
    private var interludeDotsRow: some View {
        // v2.7.2 — 점 3개를 더 크고 통통하게(Apple Music 간주 점 느낌). 좁아진 간주 칸의 세로 가운데에 놓는다.
        let dotSize: CGFloat = max(12, fontSize * 0.42)
        let gap: CGFloat = max(8, fontSize * 0.24)
        return HStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { i in
                interludeDot(at: i, size: dotSize)
            }
        }
        .frame(maxWidth: .infinity, alignment: isRightAligned ? .trailing : .leading)
    }

    /// 간주 점 하나 — 왼쪽부터 차례로 차오르고(○ → ●), 보컬이 들어오기 직전에는 점점 커지며 설레는 박동을 한다.
    private func interludeDot(at index: Int, size: CGFloat) -> some View {
        let fill: Double = min(1.0, max(0.0, interludeProgress * 3.0 - Double(index)))
        let dotOpacity: Double = 0.24 + 0.76 * fill
        // 평소 잔잔한 호흡 + 보컬 직전(approach→1) 점점 커지는 숨가쁜 박동.
        let breath = (0.055 + 0.075 * interludeApproach) * interludeWave * (0.35 + 0.65 * fill)
        let approachGrow = 0.10 * interludeApproach * fill
        let dotScale: CGFloat = CGFloat(0.90 + 0.10 * fill + breath + approachGrow)
        return Circle()
            .fill(Color.white)
            .frame(width: size, height: size)
            .opacity(dotOpacity)
            .scaleEffect(dotScale)
            .shadow(color: Color.white.opacity(0.30 * fill), radius: size * 0.9, x: 0, y: 0)
    }

    /// 단어별로 실제 불투명도가 다른 **연결된 `Text`** — 자연 줄바꿈(2줄)에서도 읽는 순서대로 음절별로 차오른다.
    private func karaokeText(words: [LyricWord]) -> some View {
        let activeFills: [[Double]] = isActive
            ? (fills.count == words.count ? fills : computeFills(at: playhead.position, words: words))
            : []
        // v2.6.8 — Apple Music Sing풍 음절별 카라오케 + 지속 시간 기반 팝(느린 음은 드리미하게, 빠른 음은 스케일 없이).
        // v2.7.3 — 이제 리프트·스케일·글로우·채움이 단어가 아니라 글자(음절) 하나하나에 적용된다.
        return SingKaraokeLine(words: words, activeFills: activeFills, liftAmounts: lifts, isActive: isActive,
                               fontSize: fontSize, lineEnd: lineEnd, isRightAligned: isRightAligned)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .shadow(color: isActive ? Color.white.opacity(0.22) : Color.clear, radius: isActive ? 8 : 0)
    }

    // MARK: - v2.6.4 배경 보컬 (Apple Music 스타일 · 본줄 아래 작은 글씨)

    @ViewBuilder private var backingVocalLine: some View {
        if let bwords = bgWordList {
            bgKaraokeText(words: bwords)
        } else {
            Text(bgPlainText)
                .font(.system(size: bgFontSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(isActive ? 0.62 : 0.50))
                .lineLimit(1)
                .lineSpacing(bgFontSize * 0.06)
                .multilineTextAlignment(textAlignment)
                .minimumScaleFactor(0.78)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: frameAlignment)
        }
    }

    private func bgKaraokeText(words: [LyricWord]) -> some View {
        let activeFills: [Double] = isActive
            ? (bgFills.count == words.count ? bgFills : computeWordFills(at: playhead.position, words: words))
            : []
        var combined = Text("")
        for (i, word) in words.enumerated() {
            let p = i < activeFills.count ? activeFills[i] : 1.0
            let opacity = isActive ? (0.42 + 0.30 * p) : 0.60
            combined = combined + Text(word.text).foregroundStyle(Color.white.opacity(opacity))
        }
        return combined
            .font(.system(size: bgFontSize, weight: .semibold))
            .lineLimit(1)
            .lineSpacing(bgFontSize * 0.06)
            .multilineTextAlignment(textAlignment)
            .minimumScaleFactor(0.78)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
    }
}


// MARK: - v2.6.8 Apple Music Sing풍 음절별 카라오케 (지속 시간 기반 팝)

/// 음절(단어) 뷰를 공백 없이 이어 붙이며 폭이 넘치면 줄바꿈하는 가사 전용 플로우 레이아웃.
/// (단어마다 `scaleEffect` 팝을 주려면 연결된 `Text` 한 덩어리 대신 음절별 뷰가 필요하다.)
private struct SingSyllableFlow: Layout {
    var lineSpacing: CGFloat = 0
    var alignTrailing: Bool = false

    private struct Row {
        var items: [(index: Int, x: CGFloat, size: CGSize)]
        var width: CGFloat
        var height: CGFloat
    }

    private func rows(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row(items: [], width: 0, height: 0)
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if current.width > 0 && current.width + s.width > maxWidth + 0.5 {
                rows.append(current)
                current = Row(items: [], width: 0, height: 0)
            }
            current.items.append((i, current.width, s))
            current.width += s.width
            current.height = max(current.height, s.height)
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rs = rows(subviews: subviews, maxWidth: maxWidth)
        let gap = CGFloat(max(0, rs.count - 1)) * lineSpacing
        let height = rs.reduce(0) { $0 + $1.height } + gap
        let width = rs.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rs = rows(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rs {
            let offsetX = alignTrailing ? max(0, bounds.width - row.width) : 0
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: bounds.minX + offsetX + item.x, y: y),
                                           proposal: ProposedViewSize(item.size))
            }
            y += row.height + lineSpacing
        }
    }
}

/// v2.6.8 — Apple Music Sing 스타일 **글자(음절)별 카라오케 + 지속 시간 기반 팝**.
/// v2.7.0 — 정품 Apple Music Sing(준우 화면 기록 8:30:30 · 8:31:51 관찰)을 그대로 재현한다:
/// - 채워진 글자는 왼쪽에서 오른쪽으로 **부드러운 진행률 채움**(밝은 흰 글자가 글자 폭만큼 차오른다).
/// - 발음되는 동안 글자가 베이스라인에서 **부드럽게 위로 떠오르고**(`offset(y: -lift)`), 끝나면 살며시 내려앉는다.
/// v2.7.3 — 리프트·스케일·글로우·채움이 **단어가 아니라 글자(음절) 하나하나**에 적용된다:
///   "웃음꽃은"처럼 여러 음절이 한 단어로 묶여 와도 `웃 → 음 → 꽃 → 은`이 차례로 떠오르며 물결친다.
///   · 길게 끄는 글자(≥ 0.45초): 최대 `-3.4pt` · `1.08×` · 흰 글로우 `0.45`, radius 8
///   · 중간(0.18~0.45초): 최대 `-2.0pt` · `1.045×` · 글로우 `0.25`, radius 5
///   · 짧음(0.08~0.18초): `-0.8pt` · 스케일 없음 · 글로우 없음 — 연타 가사가 떨리지 않는 깔끔한 채움만.
///   · 아주 빠름(글자 < 0.08초 또는 단어 전체 < 0.14초): 리프트·스케일·글로우 없이 채움만 — 빠른 랩이 떨리지 않는다.
/// - 포락선은 코사인 곡선(출발·정점·바닥의 기울기가 모두 0 → C¹ 연속)이고, 내려앉는 0.36초가 다음 글자의
///   상승과 겹쳐 이웃 글자가 유영하듯 차례로 떠오른다.
/// - 20Hz 재생 위치 갱신 사이는 글자마다 `.animation(.easeOut(duration: 0.08))`으로 이어 60fps처럼 매끈하다.
/// - 왼쪽 정렬·오른쪽 정렬(듀엣) 모두 같은 흐름으로 동작한다(플로우 레이아웃이 정렬을 담당).
private struct SingKaraokeLine: View {
    let words: [LyricWord]
    /// 활성 줄일 때 글자별 진행률(0…1) — 단어 → 글자 배열. 비활성이면 빈 배열.
    let activeFills: [[Double]]
    /// v2.7.3 — 글자별 리프트 포락선(0…1) — 단어 → 글자 배열.
    let liftAmounts: [[Double]]
    let isActive: Bool
    let fontSize: CGFloat
    let lineEnd: Double
    let isRightAligned: Bool

    private func span(of index: Int) -> Double {
        let w = words[index]
        let end: Double
        if let explicit = w.end, explicit > w.time {
            end = explicit
        } else if index + 1 < words.count {
            end = max(words[index + 1].time, w.time + 0.05)
        } else {
            end = max(w.time + 0.3, min(lineEnd, w.time + 0.9))
        }
        return max(0.05, end - w.time)
    }

    var body: some View {
        SingSyllableFlow(lineSpacing: fontSize * 0.06, alignTrailing: isRightAligned) {
            // 다른 가사 ForEach와 같은 `0..<count` 형태 — 인덱스는 항상 Int.
            // 줄바꿈은 단어 단위 그대로(단어 안 글자들이 줄에서 갈라지지 않는다).
            ForEach(0..<words.count, id: \.self) { i in
                syllable(at: i)
            }
        }
    }

    /// 단어 하나 — 안의 글자(음절)마다 따로 채우고·떠오르고·커지고·빛난다.
    private func syllable(at i: Int) -> some View {
        let chars = Array(words[i].text)
        let wordSpan = span(of: i)
        let nonSpace = max(1, chars.filter { !$0.isWhitespace }.count)
        let charSpan = max(0.02, wordSpan / Double(nonSpace))
        // 지속 시간에 따른 Sing 파라미터 (doc 참고) — 아주 빠른 글자·단어는 튀지 않게 채움만.
        let liftMax: CGFloat
        let scaleGain: CGFloat
        let glowMax: Double
        let glowRadius: CGFloat
        if charSpan < 0.08 || wordSpan < 0.14 {
            liftMax = 0; scaleGain = 0; glowMax = 0; glowRadius = 0
        } else if charSpan >= 0.45 {
            liftMax = 3.4; scaleGain = 0.080; glowMax = 0.45; glowRadius = 8
        } else if charSpan >= 0.18 {
            liftMax = 2.0; scaleGain = 0.045; glowMax = 0.25; glowRadius = 5
        } else {
            liftMax = 0.8; scaleGain = 0.0; glowMax = 0.0; glowRadius = 0
        }
        let font = Font.system(size: fontSize, weight: .bold)
        let fillRow: [Double] = (isActive && i < activeFills.count) ? activeFills[i] : []
        let liftRow: [Double] = i < liftAmounts.count ? liftAmounts[i] : []

        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(0..<chars.count, id: \.self) { c in
                characterView(chars[c],
                              fill: c < fillRow.count ? fillRow[c] : (isActive ? 1.0 : 0.0),
                              envelope: c < liftRow.count ? liftRow[c] : 0.0,
                              font: font, liftMax: liftMax, scaleGain: scaleGain,
                              glowMax: glowMax, glowRadius: glowRadius)
            }
        }
    }

    /// 글자 하나 — 채우기 진행률 + 리프트(float up) + 지속 시간별 스케일·글로우.
    /// 공백은 채우지도 띄우지도 않고 제 폭만 지킨다(앞 단어와의 간격 유지).
    private func characterView(_ ch: Character, fill rawFill: Double, envelope rawEnv: Double,
                               font: Font, liftMax: CGFloat, scaleGain: CGFloat,
                               glowMax: Double, glowRadius: CGFloat) -> some View {
        let isSpace = ch.isWhitespace
        let fill = isSpace ? 0.0 : max(0.0, min(1.0, rawFill))
        let env: CGFloat = isSpace ? 0.0 : CGFloat(max(0.0, min(1.0, rawEnv)))
        let lift = liftMax * env
        let scale = 1.0 + scaleGain * env
        let glow = glowMax * Double(env)
        return ZStack(alignment: .leading) {
            // 바탕(아직 안 부른 부분) — 은은한 흰색.
            Text(String(ch))
                .font(font)
                .foregroundStyle(Color.white.opacity(isActive ? 0.34 : 1.0))
            // 채워지는 부분 — 글자 폭만큼 왼쪽에서 오른쪽으로 밝은 흰색이 차오른다.
            if isActive && !isSpace {
                Text(String(ch))
                    .font(font)
                    .foregroundStyle(Color.white)
                    .mask(Self.fillMask(fill))
                    .shadow(color: Color.white.opacity(glow), radius: glowRadius, x: 0, y: 0)
            }
        }
        .scaleEffect(scale, anchor: .center)
        .offset(y: -lift)
        // v2.7.3 — 20Hz 재생 위치 갱신 사이를 0.08초 easeOut으로 이어, 글자가 떠오르고 커지는 움직임이 60fps처럼 매끈하다.
        .animation(.easeOut(duration: 0.08), value: env)
    }

    /// 글자 폭의 `fill`(0…1)까지 꽉 찬 흰색, 그 뒤 0.1 정도만 부드럽게 사라지는 왼쪽→오른쪽 마스크.
    private static func fillMask(_ fill: Double) -> LinearGradient {
        let stops: [Gradient.Stop]
        if fill <= 0.001 {
            stops = [.init(color: Color.white.opacity(0.0), location: 0.0),
                     .init(color: Color.white.opacity(0.0), location: 1.0)]
        } else if fill >= 0.999 {
            stops = [.init(color: Color.white, location: 0.0),
                     .init(color: Color.white, location: 1.0)]
        } else {
            stops = [.init(color: Color.white, location: 0.0),
                     .init(color: Color.white, location: max(0.0, fill - 0.06)),
                     .init(color: Color.white.opacity(0.0), location: min(1.0, fill + 0.10))]
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }
}
