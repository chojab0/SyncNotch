import Foundation
import CoreGraphics

/// 앱 전체에서 쓰는 고정값과 경로.
enum Constants {
    static let appName = "SyncNotch"
    static let appVersion = "2.7.2"
    static let bundleIdentifier = "com.chojab.syncnotch"

    /// 가사 캐시 버전 (v2.6.6: Apple Music TTML 듀엣 `ttm:agent` 정렬을 저장하기 이전 캐시를 자동 폐기).
    static let cacheVersion = 10

    /// Apple Music 원본 가사(TTML) 캐시 파일 구분자 — LRCLIB/NetEase 캐시와 따로 저장한다.
    static let appleMusicCacheVariant = "apple"

    /// Apple Music 재생 정보 폴링 주기(초) — v2.4.0: 알림(com.apple.Music.playerInfo)이 1차 신호,
    /// 폴링은 드리프트 보정만 한다. 재생 중 2.2초, 일시정지·정지 중 7초.
    static let refreshPeriodPlaying: Double = 2.2
    static let refreshPeriodPaused: Double = 7.0

    /// 로컬 타임라인 보간 틱(초) — 20fps.
    static let tickInterval: Double = 0.05

    /// 노치 레이아웃 기본값 (실제 값은 NotchGeometry가 화면에서 계산).
    static let wingWidth: CGFloat = 40
    static let expandedWidth: CGFloat = 424
    static let panelHeightBase: CGFloat = 142   // v2.3.3: 158 → 142, 세로 여백 16pt 압축(다이나믹 아일랜드 비례)
    static let panelLyricExtra: CGFloat = 28
    /// 펼친 카드에서 하드웨어 노치 아래 콘텐츠가 시작하는 여백 · 카드 맨 아래 여백 (v2.3.3).
    /// `MorphingTopRowView`의 펼침 아트·스펙트럼 좌표도 이 값을 그대로 쓴다.
    static let expandedTopPadding: CGFloat = 2
    static let expandedBottomPadding: CGFloat = 12
    static let lyricBarHeight: CGFloat = 34   // 간격 6 + 알약 28
    static let shadowMargin: CGFloat = 28

    // MARK: - 노치 보조 알림 표시 시간(초)
    static let hudDuration: Double = 1.5
    static let deviceNoticeDuration: Double = 2.6
    static let chargingNoticeDuration: Double = 2.5
    /// v2.5.5 — 키보드 입력 소스(한/영) 전환 표시 시간(초).
    static let inputSourceNoticeDuration: Double = 1.1
    /// v2.6.5 — 집중 모드(Focus) 켜짐/꺼짐 노치 알림 표시 시간(초).
    static let focusModeNoticeDuration: Double = 2.2

    // MARK: - 데이터 폴더 (~/.syncnotch)
    static let dataDirectory: URL = {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".syncnotch", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let cacheDirectory: URL = {
        let url = dataDirectory.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let catalogCacheDirectory: URL = {
        let url = cacheDirectory.appendingPathComponent("catalog", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let artworkCacheDirectory: URL = {
        let url = cacheDirectory.appendingPathComponent("artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let logDirectory: URL = {
        let url = dataDirectory.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// 인앱 업데이터가 내려받은 zip과 압축 해제 파일을 두는 임시 폴더 (macOS 권장 캐시 위치).
    static let updatesDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        let url = base.appendingPathComponent("SyncNotch", isDirectory: true)
            .appendingPathComponent("updates", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// 앨범 아트 배경화면 임시 파일 (macOS 권장 캐시 위치).
    static let wallpaperDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        let url = base.appendingPathComponent("SyncNotch", isDirectory: true)
            .appendingPathComponent("wallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let wallpaperOriginalsKey = "SyncNotch.wallpaperOriginals.v1"
}

/// UserDefaults 키.
enum SettingsKey {
    static let showNotch = "showNotch"
    static let showLyricBar = "showLyricBar"
    static let hudEnabled = "hudEnabled"
    static let hudStyle = "hudStyle"
    static let hudShowPercent = "hudShowPercent"
    static let lockScreenMode = "lockScreenMode"
    static let expandOnHover = "expandOnHover"
    static let spectrumEnabled = "spectrumEnabled"
    static let realAudioEnabled = "realAudioEnabled"
    static let colorMode = "spectrumColorMode"
    static let customColorHex = "spectrumCustomColorHex"
    static let wallpaperSync = "wallpaperSyncEnabled"
    static let menuBarIcon = "menuBarIconEnabled"
    static let deviceNoticeEnabled = "deviceNoticeEnabled"
    static let chargingNoticeEnabled = "chargingNoticeEnabled"
    static let liveLyricsWallpaper = "liveLyricsWallpaperEnabled"
    static let lyricsOffsetSeconds = "lyricsOffsetSeconds"
    static let edgeGlowEnabled = "edgeGlowEnabled"
    static let edgeGlowColorMode = "edgeGlowColorMode"
    static let lyricsSource = "lyricsSource"
    static let autoCheckUpdates = "autoCheckUpdates"
    static let edgeGlowThickness = "edgeGlowThickness"
    static let edgeGlowIntensity = "edgeGlowIntensity"
    static let edgeGlowBlur = "edgeGlowBlur"
    /// v2.7.0 — 엣지 라이트 스타일: 기본(사방 은은한 빛) / 유성·체이스(시작점→끝부분).
    static let edgeGlowStyle = "edgeGlowStyle"
    /// 엣지 라이트를 노치 알약 둘레에도 표시할지 (기본 꺼짐 — 배경화면 위에만).
    static let edgeGlowShowOnNotch = "edgeGlowShowOnNotch"
    /// 잠금화면 리퀴드 글래스 재생 카드 (v2.4.0, 기본 켜짐 — 재생 중이거나 일시정지된 곡이 있을 때만).
    static let lockScreenNowPlayingEnabled = "lockScreenNowPlayingEnabled"
    /// 잠금화면 재생 카드 위에 실시간 싱크 가사 한 줄 (v2.4.0, 기본 켜짐).
    static let lockScreenNowPlayingShowLyrics = "lockScreenNowPlayingShowLyrics"
    /// 잠금화면 인증 실패(지문 불일치·비밀번호 오답) 시 노치 오답 흔들림 + 애플 레드 플래시 (v2.4.3, 기본 켜짐).
    static let lockScreenAuthFailureShakeEnabled = "lockScreenAuthFailureShakeEnabled"
    /// 잠금 중 키 입력을 감지하면 노치 오른쪽 날개를 Touch ID → 비밀번호 마스크 애니메이션으로 전환 (v2.4.3, 기본 켜짐).
    static let lockScreenAutoSwitchToPasswordOnType = "lockScreenAutoSwitchToPasswordOnType"
    /// 노치를 세게 클릭(Force Click)했을 때 실행할 동작 (v2.4.3, 기본 playPause).
    static let notchForceClickAction = "notchForceClickAction"
    /// 잠금화면 재생 카드 가로 위치 (v2.4.2 — leading / center(기본) / trailing).
    static let lockScreenCardPosition = "lockScreenCardPosition"
    /// 잠금화면 재생 카드의 화면 아래 여유 (v2.4.2 — 24…240pt, 기본 64pt).
    static let lockScreenCardBottomOffset = "lockScreenCardBottomOffset"
    /// v2.6.1 — 잠금화면 카드 사용자 지정 위치 X (0.08…0.92, 기본 0.5) · Y (0.12…0.88, 기본 0.76) · 사용 여부.
    static let lockCardPosX = "lockCardPosX"
    static let lockCardPosY = "lockCardPosY"
    static let useCustomLockCardPosition = "useCustomLockCardPosition"
    /// 라이브 가사 바탕화면 배경 스타일 — 흐르는 색 메시(fluidMesh) / 정적 블러 앨범 표지(blurredCover) (v2.4.0).
    static let wallpaperBackgroundStyle = "wallpaperBackgroundStyle"
    /// 흐르는 색 메시의 느린 소용돌이 움직임 ON/OFF (v2.4.0, 기본 켜짐).
    static let wallpaperMotionEnabled = "wallpaperMotionEnabled"
    /// 물방울 물결 왜곡 ON/OFF (v2.4.0, 기본 켜짐).
    static let wallpaperRippleEnabled = "wallpaperRippleEnabled"
    /// 물결 왜곡 강도 0.2…2.0 (v2.4.0, 기본 1.2).
    static let wallpaperRippleStrength = "wallpaperRippleStrength"
    /// 흐르는 색 메시 색감 — 앨범 색 다채롭게(album, 기본) / 오로라·보색 확장(aurora) (v2.5.5).
    static let wallpaperMeshRichness = "wallpaperMeshRichness"
    /// 키보드 입력 소스(한/영) 노치 표시 (v2.5.5, 기본 켜짐).
    static let showInputSourceIndicator = "showInputSourceIndicator"
    /// 시계(Clock.app) 타이머·스톱워치 연동 (v2.5.0, 기본 켜짐).
    static let clockAppSyncEnabled = "clockAppSyncEnabled"
    /// 내장 타이머 종료 로컬 알림 (v2.5.0, 기본 켜짐).
    static let timerNotificationEnabled = "timerNotificationEnabled"
    /// 내장 타이머 종료 차임 (v2.5.0, 기본 켜짐).
    static let timerChimeEnabled = "timerChimeEnabled"
    /// 노치 상단 이음새 스타일 — 부드러운 역라운드(smooth, 기본) / 기존 직각(straight) (v2.5.2).
    static let notchTopCornerStyle = "notchTopCornerStyle"
    /// 강한 트랙패드 햅틱 — MultitouchSupport Force Touch 액추에이터 (v2.5.4, 기본 켜짐).
    static let strongHapticsEnabled = "strongHapticsEnabled"
    /// 햅틱 세기 — 0.15…0.85 (v2.6.0: 기본 0.45 · 슬라이더 상한 0.85로 안전 클램프 — 트랙패드를 거칠게 울리지 않게).
    static let hapticStrength = "hapticStrength"
    /// v2.6.0 — 실험실 Face ID (Beta): 기본 꺼짐. 웹캠 얼굴 인식으로 잠금 화면을 풀어요.
    static let faceIDEnabled = "faceIDEnabled"
    /// v2.6.0 — 실험실 Face ID 생존 확인 엄격도: 보통(normal) / 강함(strong · 깜빡임 또는 시선 이동 시차 필요).
    static let faceIDStrictness = "faceIDStrictness"
    /// v2.6.3 — Apple Music 움직이는 앨범 표지(editorialVideo · 음소거 HLS 루프, 지원 앨범만 · 기본 켜짐).
    static let animatedArtworkEnabled = "animatedArtworkEnabled"
    /// v2.6.5 — Apple Music 배경 보컬(x-bg) 표시 방식: 항상 표시(always, 기본) / 구간에만 표시(timedOnly).
    static let backingVocalDisplayMode = "backingVocalDisplayMode"
    /// v2.6.5 — 집중 모드(Focus) 켜짐/꺼짐 노치 알림 (기본 켜짐).
    static let focusModeNoticeEnabled = "focusModeNoticeEnabled"
}
