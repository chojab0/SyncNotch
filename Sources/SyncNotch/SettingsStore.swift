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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showNotch = defaults.object(forKey: SettingsKey.showNotch) as? Bool ?? true
        showLyricBar = defaults.object(forKey: SettingsKey.showLyricBar) as? Bool ?? true
        hudEnabled = defaults.object(forKey: SettingsKey.hudEnabled) as? Bool ?? true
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
}
