import Foundation
import SwiftUI
import AppKit

/// UserDefaults에 저장되는 사용자 설정.
@MainActor
final class SettingsStore: ObservableObject {
    private let defaults: UserDefaults

    @Published var showNotch: Bool { didSet { defaults.set(showNotch, forKey: SettingsKey.showNotch) } }
    @Published var showLyricBar: Bool { didSet { defaults.set(showLyricBar, forKey: SettingsKey.showLyricBar) } }
    @Published var hudEnabled: Bool { didSet { defaults.set(hudEnabled, forKey: SettingsKey.hudEnabled) } }
    /// 음량·밝기 HUD 스타일 — 기본 / 인라인 (v2.3.1).
    @Published var hudStyle: HUDStyle { didSet { defaults.set(hudStyle.rawValue, forKey: SettingsKey.hudStyle) } }
    /// HUD에 숫자 % 표시 여부 (v2.3.1, 기본 켬).
    @Published var hudShowPercent: Bool { didSet { defaults.set(hudShowPercent, forKey: SettingsKey.hudShowPercent) } }
    @Published var lockScreenMode: LockScreenMode { didSet { defaults.set(lockScreenMode.rawValue, forKey: SettingsKey.lockScreenMode) } }
    @Published var expandOnHover: Bool { didSet { defaults.set(expandOnHover, forKey: SettingsKey.expandOnHover) } }
    @Published var spectrumEnabled: Bool { didSet { defaults.set(spectrumEnabled, forKey: SettingsKey.spectrumEnabled) } }
    @Published var realAudioEnabled: Bool { didSet { defaults.set(realAudioEnabled, forKey: SettingsKey.realAudioEnabled) } }
    @Published var colorMode: SpectrumColorMode { didSet { defaults.set(colorMode.rawValue, forKey: SettingsKey.colorMode) } }
    @Published var customColorHex: String { didSet { defaults.set(customColorHex, forKey: SettingsKey.customColorHex) } }
    @Published var wallpaperSync: Bool { didSet { defaults.set(wallpaperSync, forKey: SettingsKey.wallpaperSync) } }
    @Published var menuBarIcon: Bool { didSet { defaults.set(menuBarIcon, forKey: SettingsKey.menuBarIcon) } }
    @Published var deviceNoticeEnabled: Bool { didSet { defaults.set(deviceNoticeEnabled, forKey: SettingsKey.deviceNoticeEnabled) } }
    @Published var chargingNoticeEnabled: Bool { didSet { defaults.set(chargingNoticeEnabled, forKey: SettingsKey.chargingNoticeEnabled) } }
    @Published var liveLyricsWallpaper: Bool { didSet { defaults.set(liveLyricsWallpaper, forKey: SettingsKey.liveLyricsWallpaper) } }
    /// 가사 싱크 미세 조정(초) — 기본 0.0, -3.0…+3.0. 노치 가사 바·카드·라이브 가사 바탕화면에 모두 적용.
    @Published var lyricsOffsetSeconds: Double { didSet { defaults.set(lyricsOffsetSeconds, forKey: SettingsKey.lyricsOffsetSeconds) } }
    /// 오디오에 반응하는 화면 가장자리 엣지 라이트 (기본 꺼짐).
    @Published var edgeGlowEnabled: Bool { didSet { defaults.set(edgeGlowEnabled, forKey: SettingsKey.edgeGlowEnabled) } }
    /// 엣지 라이트 색상 모드 — 앨범 표지 색 자동 / 직접 지정.
    @Published var edgeGlowColorMode: SpectrumColorMode { didSet { defaults.set(edgeGlowColorMode.rawValue, forKey: SettingsKey.edgeGlowColorMode) } }
    /// v2.7.0 — 엣지 라이트 스타일 (기본 · 유성 체이스).
    @Published var edgeGlowStyle: EdgeGlowStyle { didSet { defaults.set(edgeGlowStyle.rawValue, forKey: SettingsKey.edgeGlowStyle) } }
    /// 가사 소스 — LRCLIB/NetEase(기본) 또는 Apple Music 원본 TTML(1회 로그인).
    @Published var lyricsSource: LyricsSource { didSet { defaults.set(lyricsSource.rawValue, forKey: SettingsKey.lyricsSource) } }
    /// 앱을 켤 때 새 버전을 조용히 한 번 확인할지 (기본 켬).
    @Published var autoCheckUpdates: Bool { didSet { defaults.set(autoCheckUpdates, forKey: SettingsKey.autoCheckUpdates) } }
    /// 엣지 라이트 두께 (4…48pt, 기본 20pt — 선명하게 보이는 두께).
    @Published var edgeGlowThickness: Double { didSet { defaults.set(edgeGlowThickness, forKey: SettingsKey.edgeGlowThickness) } }
    /// 엣지 라이트 강도/밝기 (0.2…1.5, 기본 1.0).
    @Published var edgeGlowIntensity: Double { didSet { defaults.set(edgeGlowIntensity, forKey: SettingsKey.edgeGlowIntensity) } }
    /// 엣지 라이트 번짐 블러 (6…48pt, 기본 20pt).
    @Published var edgeGlowBlur: Double { didSet { defaults.set(edgeGlowBlur, forKey: SettingsKey.edgeGlowBlur) } }
    /// 엣지 라이트를 노치 알약 둘레에도 표시할지 (v2.3.3 — 기본 꺼짐: 배경화면 위에만 빛나고 앱 창 위에는 절대 뜨지 않는다).
    @Published var edgeGlowShowOnNotch: Bool { didSet { defaults.set(edgeGlowShowOnNotch, forKey: SettingsKey.edgeGlowShowOnNotch) } }
    /// 잠금화면 리퀴드 글래스 재생 카드 (v2.4.0 — 기본 켜짐: 재생 중이거나 일시정지된 곡이 있을 때만 표시).
    @Published var lockScreenNowPlayingEnabled: Bool { didSet { defaults.set(lockScreenNowPlayingEnabled, forKey: SettingsKey.lockScreenNowPlayingEnabled) } }
    /// 잠금화면 재생 카드 위에 실시간 싱크 가사 한 줄 표시 (v2.4.0 — 기본 켜짐).
    @Published var lockScreenNowPlayingShowLyrics: Bool { didSet { defaults.set(lockScreenNowPlayingShowLyrics, forKey: SettingsKey.lockScreenNowPlayingShowLyrics) } }
    /// 잠금화면 인증 실패 시 오답 흔들림 + 애플 레드 플래시 (v2.4.3 — 기본 켜짐).
    @Published var lockScreenAuthFailureShakeEnabled: Bool { didSet { defaults.set(lockScreenAuthFailureShakeEnabled, forKey: SettingsKey.lockScreenAuthFailureShakeEnabled) } }
    /// 잠금 중 키 입력 시 Touch ID → 비밀번호 마스크 애니메이션으로 전환 (v2.4.3 — 기본 켜짐).
    @Published var lockScreenAutoSwitchToPasswordOnType: Bool { didSet { defaults.set(lockScreenAutoSwitchToPasswordOnType, forKey: SettingsKey.lockScreenAutoSwitchToPasswordOnType) } }
    /// 노치를 세게 클릭(Force Click)했을 때 실행할 동작 (v2.4.3 — 기본 재생/일시정지).
    @Published var notchForceClickAction: NotchForceClickAction { didSet { defaults.set(notchForceClickAction.rawValue, forKey: SettingsKey.notchForceClickAction) } }
    /// 잠금화면 재생 카드 가로 위치 (v2.4.2 — 왼쪽 아래 / 가운데 아래(기본) / 오른쪽 아래).
    @Published var lockScreenCardPosition: LockCardPosition { didSet { defaults.set(lockScreenCardPosition.rawValue, forKey: SettingsKey.lockScreenCardPosition) } }
    /// 잠금화면 재생 카드의 화면 아래 여유 (v2.4.2 — 24…240pt, 기본 64pt).
    @Published var lockScreenCardBottomOffset: Double { didSet { defaults.set(lockScreenCardBottomOffset, forKey: SettingsKey.lockScreenCardBottomOffset) } }
    /// v2.6.1 — 잠금화면 카드 사용자 지정 위치 X (0.08…0.92, 기본 0.5 = 가로 가운데).
    @Published var lockCardPosX: Double {
        didSet {
            let clamped = min(LockCardCustomPosition.maxX, max(LockCardCustomPosition.minX, lockCardPosX))
            if clamped != lockCardPosX { lockCardPosX = clamped }
            defaults.set(clamped, forKey: SettingsKey.lockCardPosX)
        }
    }
    /// v2.6.1 — 잠금화면 카드 사용자 지정 위치 Y (0.12…0.88, 기본 0.76 — 화면 위 0에서 아래 1로 잰 값).
    @Published var lockCardPosY: Double {
        didSet {
            let clamped = min(LockCardCustomPosition.maxY, max(LockCardCustomPosition.minY, lockCardPosY))
            if clamped != lockCardPosY { lockCardPosY = clamped }
            defaults.set(clamped, forKey: SettingsKey.lockCardPosY)
        }
    }
    /// v2.6.1 — 미리보기에서 카드를 한 번이라도 드래그하면 자동으로 켜지는 사용자 지정 위치 플래그(기본 꺼짐 = 기존 위치 피커·여유 슬라이더 사용).
    @Published var useCustomLockCardPosition: Bool { didSet { defaults.set(useCustomLockCardPosition, forKey: SettingsKey.useCustomLockCardPosition) } }
    /// 라이브 가사 바탕화면 배경 스타일 (v2.4.0 — 기본 흐르는 색 메시).
    @Published var wallpaperBackgroundStyle: WallpaperBackgroundStyle { didSet { defaults.set(wallpaperBackgroundStyle.rawValue, forKey: SettingsKey.wallpaperBackgroundStyle) } }
    /// 흐르는 색 메시의 느린 소용돌이 움직임 (v2.4.0 — 기본 켜짐).
    @Published var wallpaperMotionEnabled: Bool { didSet { defaults.set(wallpaperMotionEnabled, forKey: SettingsKey.wallpaperMotionEnabled) } }
    /// 물방울 물결 왜곡 ON/OFF (v2.4.0 — 기본 켜짐).
    @Published var wallpaperRippleEnabled: Bool { didSet { defaults.set(wallpaperRippleEnabled, forKey: SettingsKey.wallpaperRippleEnabled) } }
    /// 물결 왜곡 강도 (0.2…2.0, 기본 1.2 — v2.4.0).
    @Published var wallpaperRippleStrength: Double { didSet { defaults.set(wallpaperRippleStrength, forKey: SettingsKey.wallpaperRippleStrength) } }
    /// 흐르는 색 메시 색감 — 앨범 색 다채롭게(기본) / 오로라·보색 확장 (v2.5.5).
    @Published var wallpaperMeshRichness: WallpaperMeshRichness { didSet { defaults.set(wallpaperMeshRichness.rawValue, forKey: SettingsKey.wallpaperMeshRichness) } }
    /// 키보드 입력 소스(한/영) 전환을 노치에 잠깐 표시할지 (v2.5.5 — 기본 켜짐).
    @Published var showInputSourceIndicator: Bool { didSet { defaults.set(showInputSourceIndicator, forKey: SettingsKey.showInputSourceIndicator) } }
    /// 시계(Clock.app) 타이머·스톱워치 연동 (v2.5.0 — 기본 켜짐).
    @Published var clockAppSyncEnabled: Bool { didSet { defaults.set(clockAppSyncEnabled, forKey: SettingsKey.clockAppSyncEnabled) } }
    /// 내장 타이머 종료 로컬 알림 (v2.5.0 — 기본 켜짐).
    @Published var timerNotificationEnabled: Bool { didSet { defaults.set(timerNotificationEnabled, forKey: SettingsKey.timerNotificationEnabled) } }
    /// 내장 타이머 종료 차임 (v2.5.0 — 기본 켜짐).
    @Published var timerChimeEnabled: Bool { didSet { defaults.set(timerChimeEnabled, forKey: SettingsKey.timerChimeEnabled) } }
    /// 노치 상단 이음새 스타일 (v2.5.2 — 기본 부드러운 역라운드).
    @Published var notchTopCornerStyle: NotchTopCornerStyle { didSet { defaults.set(notchTopCornerStyle.rawValue, forKey: SettingsKey.notchTopCornerStyle) } }
    /// 강한 트랙패드 햅틱 — MultitouchSupport Force Touch 액추에이터 (v2.5.4 — 기본 켜짐).
    @Published var strongHapticsEnabled: Bool { didSet { defaults.set(strongHapticsEnabled, forKey: SettingsKey.strongHapticsEnabled) } }
    /// 강한 햅틱 세기 (v2.6.0 — 0.15…0.85, 기본 0.45. 예전 기본값 1.0은 저장돼 있으면 0.45로 자동 이전).
    @Published var hapticStrength: Double {
        didSet {
            let clamped = min(StrongHapticEngine.maxStrength, max(StrongHapticEngine.minStrength, hapticStrength))
            if clamped != hapticStrength { hapticStrength = clamped }
            defaults.set(clamped, forKey: SettingsKey.hapticStrength)
        }
    }
    /// v2.6.0 — 실험실 Face ID (Beta). 기본 꺼짐 — "대신에 그래도 보안은 챙겨주자".
    @Published var faceIDEnabled: Bool { didSet { defaults.set(faceIDEnabled, forKey: SettingsKey.faceIDEnabled) } }
    /// v2.6.0 — 실험실 Face ID 생존 확인 엄격도 (보통 / 강함).
    @Published var faceIDStrictness: FaceIDStrictness { didSet { defaults.set(faceIDStrictness.rawValue, forKey: SettingsKey.faceIDStrictness) } }
    /// v2.6.3 — Apple Music 움직이는 앨범 표지(editorialVideo · 음소거 HLS 루프). 기본 켜짐.
    @Published var animatedArtworkEnabled: Bool { didSet { defaults.set(animatedArtworkEnabled, forKey: SettingsKey.animatedArtworkEnabled) } }
    /// v2.6.5 — Apple Music 배경 보컬(x-bg) 표시 방식 — 항상 표시(기본) / 구간에만 표시.
    @Published var backingVocalDisplayMode: BackingVocalDisplayMode { didSet { defaults.set(backingVocalDisplayMode.rawValue, forKey: SettingsKey.backingVocalDisplayMode) } }
    /// v2.6.5 — 집중 모드(Focus) 켜짐/꺼짐 노치 알림. 기본 켜짐.
    @Published var focusModeNoticeEnabled: Bool { didSet { defaults.set(focusModeNoticeEnabled, forKey: SettingsKey.focusModeNoticeEnabled) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showNotch = defaults.object(forKey: SettingsKey.showNotch) as? Bool ?? true
        showLyricBar = defaults.object(forKey: SettingsKey.showLyricBar) as? Bool ?? true
        hudEnabled = defaults.object(forKey: SettingsKey.hudEnabled) as? Bool ?? true
        hudStyle = HUDStyle(rawValue: defaults.string(forKey: SettingsKey.hudStyle) ?? "") ?? .standard
        hudShowPercent = defaults.object(forKey: SettingsKey.hudShowPercent) as? Bool ?? true
        lockScreenMode = LockScreenMode(rawValue: defaults.string(forKey: SettingsKey.lockScreenMode) ?? "") ?? .notchUI
        expandOnHover = defaults.object(forKey: SettingsKey.expandOnHover) as? Bool ?? true
        spectrumEnabled = defaults.object(forKey: SettingsKey.spectrumEnabled) as? Bool ?? true
        realAudioEnabled = defaults.object(forKey: SettingsKey.realAudioEnabled) as? Bool ?? false
        colorMode = SpectrumColorMode(rawValue: defaults.string(forKey: SettingsKey.colorMode) ?? "") ?? .album
        customColorHex = defaults.string(forKey: SettingsKey.customColorHex) ?? "34F5A5"
        wallpaperSync = defaults.object(forKey: SettingsKey.wallpaperSync) as? Bool ?? false
        menuBarIcon = defaults.object(forKey: SettingsKey.menuBarIcon) as? Bool ?? false
        deviceNoticeEnabled = defaults.object(forKey: SettingsKey.deviceNoticeEnabled) as? Bool ?? true
        chargingNoticeEnabled = defaults.object(forKey: SettingsKey.chargingNoticeEnabled) as? Bool ?? true
        liveLyricsWallpaper = defaults.object(forKey: SettingsKey.liveLyricsWallpaper) as? Bool ?? false
        lyricsOffsetSeconds = max(-3.0, min(3.0, defaults.object(forKey: SettingsKey.lyricsOffsetSeconds) as? Double ?? 0.0))
        edgeGlowEnabled = defaults.object(forKey: SettingsKey.edgeGlowEnabled) as? Bool ?? false
        edgeGlowColorMode = SpectrumColorMode(rawValue: defaults.string(forKey: SettingsKey.edgeGlowColorMode) ?? "") ?? .album
        edgeGlowStyle = EdgeGlowStyle(rawValue: defaults.string(forKey: SettingsKey.edgeGlowStyle) ?? "") ?? .basic
        lyricsSource = LyricsSource(rawValue: defaults.string(forKey: SettingsKey.lyricsSource) ?? "") ?? .lrclib
        autoCheckUpdates = defaults.object(forKey: SettingsKey.autoCheckUpdates) as? Bool ?? true
        edgeGlowThickness = min(48, max(4, defaults.object(forKey: SettingsKey.edgeGlowThickness) as? Double ?? 20.0))
        edgeGlowIntensity = min(1.5, max(0.2, defaults.object(forKey: SettingsKey.edgeGlowIntensity) as? Double ?? 1.0))
        edgeGlowBlur = min(48, max(6, defaults.object(forKey: SettingsKey.edgeGlowBlur) as? Double ?? 20.0))
        edgeGlowShowOnNotch = defaults.object(forKey: SettingsKey.edgeGlowShowOnNotch) as? Bool ?? false
        lockScreenNowPlayingEnabled = defaults.object(forKey: SettingsKey.lockScreenNowPlayingEnabled) as? Bool ?? true
        lockScreenNowPlayingShowLyrics = defaults.object(forKey: SettingsKey.lockScreenNowPlayingShowLyrics) as? Bool ?? true
        lockScreenAuthFailureShakeEnabled = defaults.object(forKey: SettingsKey.lockScreenAuthFailureShakeEnabled) as? Bool ?? true
        lockScreenAutoSwitchToPasswordOnType = defaults.object(forKey: SettingsKey.lockScreenAutoSwitchToPasswordOnType) as? Bool ?? true
        notchForceClickAction = NotchForceClickAction(rawValue: defaults.string(forKey: SettingsKey.notchForceClickAction) ?? "") ?? .playPause
        lockScreenCardPosition = LockCardPosition(rawValue: defaults.string(forKey: SettingsKey.lockScreenCardPosition) ?? "") ?? .center
        lockScreenCardBottomOffset = min(240, max(24, defaults.object(forKey: SettingsKey.lockScreenCardBottomOffset) as? Double ?? 64.0))
        lockCardPosX = min(LockCardCustomPosition.maxX, max(LockCardCustomPosition.minX, defaults.object(forKey: SettingsKey.lockCardPosX) as? Double ?? LockCardCustomPosition.defaultX))
        lockCardPosY = min(LockCardCustomPosition.maxY, max(LockCardCustomPosition.minY, defaults.object(forKey: SettingsKey.lockCardPosY) as? Double ?? LockCardCustomPosition.defaultY))
        useCustomLockCardPosition = defaults.object(forKey: SettingsKey.useCustomLockCardPosition) as? Bool ?? false
        wallpaperBackgroundStyle = WallpaperBackgroundStyle(rawValue: defaults.string(forKey: SettingsKey.wallpaperBackgroundStyle) ?? "") ?? .fluidMesh
        wallpaperMotionEnabled = defaults.object(forKey: SettingsKey.wallpaperMotionEnabled) as? Bool ?? true
        wallpaperRippleEnabled = defaults.object(forKey: SettingsKey.wallpaperRippleEnabled) as? Bool ?? true
        wallpaperRippleStrength = min(2.0, max(0.2, defaults.object(forKey: SettingsKey.wallpaperRippleStrength) as? Double ?? 1.2))
        wallpaperMeshRichness = WallpaperMeshRichness(rawValue: defaults.string(forKey: SettingsKey.wallpaperMeshRichness) ?? "") ?? .album
        showInputSourceIndicator = defaults.object(forKey: SettingsKey.showInputSourceIndicator) as? Bool ?? true
        clockAppSyncEnabled = defaults.object(forKey: SettingsKey.clockAppSyncEnabled) as? Bool ?? true
        timerNotificationEnabled = defaults.object(forKey: SettingsKey.timerNotificationEnabled) as? Bool ?? true
        timerChimeEnabled = defaults.object(forKey: SettingsKey.timerChimeEnabled) as? Bool ?? true
        notchTopCornerStyle = NotchTopCornerStyle(rawValue: defaults.string(forKey: SettingsKey.notchTopCornerStyle) ?? "") ?? .smooth
        strongHapticsEnabled = defaults.object(forKey: SettingsKey.strongHapticsEnabled) as? Bool ?? true
        // v2.6.0 — 기본 0.45 (0.15…0.85). v2.5.4의 예전 기본값 1.0이 저장돼 있으면 새 기본값 0.45로 이전한다.
        if let stored = defaults.object(forKey: SettingsKey.hapticStrength) as? Double {
            let migrated = stored >= 0.99 ? StrongHapticEngine.defaultStrength : stored
            hapticStrength = min(StrongHapticEngine.maxStrength, max(StrongHapticEngine.minStrength, migrated))
        } else {
            hapticStrength = StrongHapticEngine.defaultStrength
        }
        faceIDEnabled = defaults.object(forKey: SettingsKey.faceIDEnabled) as? Bool ?? false
        faceIDStrictness = FaceIDStrictness(rawValue: defaults.string(forKey: SettingsKey.faceIDStrictness) ?? "") ?? .normal
        animatedArtworkEnabled = defaults.object(forKey: SettingsKey.animatedArtworkEnabled) as? Bool ?? true
        backingVocalDisplayMode = BackingVocalDisplayMode(rawValue: defaults.string(forKey: SettingsKey.backingVocalDisplayMode) ?? "") ?? .always
        focusModeNoticeEnabled = defaults.object(forKey: SettingsKey.focusModeNoticeEnabled) as? Bool ?? true
    }

    var customColor: Color {
        Color(hex: customColorHex)
    }

    func setCustomColor(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        let r = max(0, min(255, Int(round(ns.redComponent * 255.0))))
        let g = max(0, min(255, Int(round(ns.greenComponent * 255.0))))
        let b = max(0, min(255, Int(round(ns.blueComponent * 255.0))))
        customColorHex = String(format: "%02X%02X%02X", r, g, b)
    }

    func selectSwatch(_ hex: UInt32) {
        customColorHex = String(format: "%02X%02X%02X", (hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF)
    }

    /// v2.6.1 — 잠금화면 카드 위치를 기존(가운데 아래 · 기본 아래 여유)으로 되돌리고 사용자 지정 위치를 끈다.
    func resetLockCardCustomPosition() {
        lockCardPosX = LockCardCustomPosition.defaultX
        lockCardPosY = LockCardCustomPosition.defaultY
        useCustomLockCardPosition = false
    }
}
