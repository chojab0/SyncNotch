import Foundation
import AppKit

/// Apple Music에서 읽어 온 현재 재생 정보.
struct TrackInfo: Equatable, Sendable {
    var name: String = ""
    var artist: String = ""
    var album: String = ""
    var duration: Double = 0
    var position: Double = 0
}

/// MusicMonitor가 돌려주는 폴링 결과.
struct MusicSnapshot: Equatable, Sendable {
    enum PlayState: String, Sendable {
        case playing
        case paused
        case stopped
    }

    var state: PlayState = .stopped
    var name: String = ""
    var artist: String = ""
    var album: String = ""
    var duration: Double = 0
    var position: Double = 0
    var loved: Bool = false

    var track: TrackInfo {
        TrackInfo(name: name, artist: artist, album: album, duration: duration, position: position)
    }

    var isActive: Bool {
        state != .stopped && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var trackKey: String {
        "\(name)\u{1F}\(artist)\u{1F}\(album)"
    }
}

/// Enhanced LRC의 단어별 타임스탬프 한 조각.
struct LyricWord: Codable, Equatable, Sendable {
    /// 단어/음절이 시작하는 시각(초).
    var time: Double
    var text: String
    /// 단어/음절이 실제로 끝나는 시각(초) — Apple Music TTML `<span begin end>`의 `end`.
    /// v2.3.3: 길게 끄는 음(Ooh~~~)과 단어 사이 쉼을 정확히 그리려면 종료 시각이 필요하다.
    /// Enhanced LRC처럼 종료 시각이 없는 소스는 nil이며 다음 단어 시작(또는 줄 끝)을 쓴다.
    var end: Double? = nil
}

/// LRC 가사 한 줄. words가 있으면 실제 단어별 타임스탬프(Enhanced LRC)가 있는 것.
struct LyricLine: Codable, Equatable, Sendable {
    var time: Double
    var text: String
    var words: [LyricWord]? = nil
    /// 줄이 실제로 끝나는 시각(초) — Apple Music TTML의 `<p end>`처럼 종료 시각이 있는 소스만 채운다.
    /// nil이면 간주(무음) 계산은 줄 시작 시각을 끝으로 간주한다.
    var end: Double? = nil
    /// v2.6.4 — Apple Music TTML `ttm:role="x-bg"` **배경 보컬** — 본줄 아래 작은 글씨(약 78% 크기)로 함께 표시한다.
    var bgText: String? = nil
    /// v2.6.4 — 배경 보컬의 음절/단어 타임스탬프(있으면 본줄처럼 카라오케 채움).
    var bgWords: [LyricWord]? = nil
    /// v2.6.6 — Apple Music 듀엣/대창(`ttm:agent="v2"` 등)에서 보조 보컬 줄을 오른쪽 정렬로 그린다.
    /// nil/false면 기존처럼 왼쪽 정렬(리드 보컬·일반 솔로곡).
    var isRightAligned: Bool? = nil
}

/// 가사 조회 결과 (디스크 캐시 파일 형식과 동일).
struct LyricResult: Codable, Equatable, Sendable {
    var lyrics: [LyricLine]?
    var duration: Int?
    var source: String?
    var cacheVersion: Int
}

/// 가사 조회 한 번의 결과 묶음.
struct LyricsOutcome: Sendable {
    var lyrics: [LyricLine]?
    var source: String?
    var artworkURL: String?
    var alternateTitle: String?
    var alternateArtist: String?
}

/// 잠금 화면에서 SyncNotch가 어떻게 동작할지.
enum LockScreenMode: String, CaseIterable, Identifiable {
    case notchUI = "notchUI"
    case hideForGlance = "hideForGlance"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .notchUI: return "잠금화면 노치 UI"
        case .hideForGlance: return "숨김 (Glance 양보)"
        }
    }

    var detail: String {
        switch self {
        case .notchUI:
            return "잠금 중 노치에 잠금 아이콘과 Touch ID(또는 비밀번호 마스크) 연출을 띄워요."
        case .hideForGlance:
            return "잠금 화면에서는 노치를 완전히 숨겨 Glance 같은 잠금화면 앱과 겹치지 않아요."
        }
    }
}

/// 잠금화면 재생 카드의 가로 위치 (v2.4.2 — 잠금화면 설정에서 고른다).
enum LockCardPosition: String, CaseIterable, Identifiable {
    /// 왼쪽 아래 — 화면 왼쪽 가장자리에서 48pt.
    case leading = "leading"
    /// 가운데 아래 — 기본값.
    case center = "center"
    /// 오른쪽 아래 — 화면 오른쪽 가장자리에서 48pt.
    case trailing = "trailing"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .leading: return "왼쪽 아래"
        case .center: return "가운데 아래"
        case .trailing: return "오른쪽 아래"
        }
    }

    var detail: String {
        switch self {
        case .leading: return "화면 왼쪽 아래 — 왼쪽 가장자리에서 48pt 띄워요."
        case .center: return "화면 가운데 아래 — 기본 위치예요."
        case .trailing: return "화면 오른쪽 아래 — 오른쪽 가장자리에서 48pt 띄워요."
        }
    }
}

/// 노치를 세게 클릭(Force Click)했을 때 실행할 동작 (v2.4.3 — 설정 → 일반에서 고른다).
enum NotchForceClickAction: String, CaseIterable, Identifiable {
    case none = "none"
    case playPause = "playPause"
    case nextTrack = "nextTrack"
    case previousTrack = "previousTrack"
    case toggleFavorite = "toggleFavorite"
    case toggleLiveLyricsWallpaper = "toggleLiveLyricsWallpaper"
    case openSettings = "openSettings"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "사용 안 함"
        case .playPause: return "재생 / 일시정지"
        case .nextTrack: return "다음 곡"
        case .previousTrack: return "이전 곡"
        case .toggleFavorite: return "좋아요(★) 토글"
        case .toggleLiveLyricsWallpaper: return "라이브 가사 바탕화면 켜기/끄기"
        case .openSettings: return "SyncNotch 설정 열기"
        }
    }

    var detail: String {
        switch self {
        case .none:
            return "세게 클릭해도 아무 동작도 하지 않아요."
        case .playPause:
            return "재생 중이면 일시정지, 멈춰 있으면 다시 재생해요. (기본값)"
        case .nextTrack:
            return "Apple Music 다음 곡으로 넘어가요."
        case .previousTrack:
            return "Apple Music 이전 곡으로 돌아가요."
        case .toggleFavorite:
            return "지금 곡의 좋아요(★)를 켜고 꺼요."
        case .toggleLiveLyricsWallpaper:
            return "라이브 가사 바탕화면을 켜거나 꺼요."
        case .openSettings:
            return "SyncNotch 설정 창을 앞으로 불러와요."
        }
    }
}

/// 노치 상단 이음새 스타일 (v2.5.2) — 화면 위 베젤과 만나는 노치 윗모서리 모양.
enum NotchTopCornerStyle: String, CaseIterable, Identifiable {
    /// 부드러운 이음새 (역라운드) — boringNotch처럼 노치 위 좌우 모서리가 바깥 위쪽 베젤로 오목하게 휘어
    /// 노치와 화면 사이에 이음새(각진 틈)가 보이지 않는다. (기본)
    case smooth = "smooth"
    /// 기존 직각 — 노치 윗면이 90° 직각으로 베젤에 떨어지는 예전 모양 그대로.
    case straight = "straight"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smooth: return "부드러운 이음새 (역라운드)"
        case .straight: return "기존 직각"
        }
    }

    var detail: String {
        switch self {
        case .smooth:
            return "노치 위 좌우 모서리가 바깥 위쪽 베젤을 향해 오목하게 휘어(역라운드) 노치가 화면 위 가장자리에 자연스럽게 녹아들어요. 컴팩트·펼친 카드·HUD·연결/충전·타이머/알람·잠금화면 노치 모두에 적용돼요."
        case .straight:
            return "노치 윗면이 화면 위 베젤에 90° 직각으로 떨어지는 기존 모양 그대로예요(아래 모서리만 둥글어요)."
        }
    }
}

/// 음량·밝기 HUD 스타일 (v2.3.1).
enum HUDStyle: String, CaseIterable, Identifiable {
    /// 기본 — 하드웨어 노치 아래 슬림 캡슐 진행 막대가 더 내려오는 초슬림 대칭 알약.
    case standard = "standard"
    /// 인라인 — 노치 높이 그대로 한 줄, 오른쪽 날개에 진행 막대(+ %)가 나란히 들어가는 초소형 알약.
    case inline = "inline"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return "기본"
        case .inline: return "인라인"
        }
    }

    var detail: String {
        switch self {
        case .standard:
            return "초슬림 대칭 알약 — 왼쪽 동적 아이콘 · 오른쪽 숫자 %, 하드웨어 노치 바로 아래 슬림 캡슐 진행 막대."
        case .inline:
            return "한 줄 인라인 — 노치 높이 그대로, 왼쪽 아이콘 · 오른쪽 날개에 진행 막대와 %가 나란히 들어가요. 아래 여백 없이 더 콤팩트해요."
        }
    }
}

/// 라이브 가사 바탕화면의 배경 스타일 (v2.4.0).
enum WallpaperBackgroundStyle: String, CaseIterable, Identifiable {
    /// 흐르는 색 메시 — 앨범 표지에서 뽑은 5색이 큰 물방울처럼 천천히 소용돌이치며 뒤섞여 흐른다(기본).
    case fluidMesh = "fluidMesh"
    /// 정적 블러 앨범 표지 — 예전의 꽉 차는 블러·채도 보정 사진 그대로.
    case blurredCover = "blurredCover"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fluidMesh: return "흐르는 색 메시 · 애플뮤직 스타일"
        case .blurredCover: return "정적 블러 앨범 표지"
        }
    }

    var detail: String {
        switch self {
        case .fluidMesh:
            return "앨범 표지에서 뽑은 5가지 색이 큰 물방울처럼 천천히 소용돌이치며 뒤섞여 흐르는 색 메시 배경이에요(정적인 사진이 아니라 색이 살아 움직여요)."
        case .blurredCover:
            return "앨범 표지를 꽉 차게 블러·채도 보정한 정적 이미지를 배경으로 깔아요."
        }
    }
}

/// v2.7.0 — 엣지 라이트 스타일 (설정 → 배경화면 → 엣지 라이트).
/// "시작점과 끝부분이 있는 스타일" — 소리에 맞춰 엣지를 따라가는 속도가 빨라졌다 느려지는 유성/체이스.
enum EdgeGlowStyle: String, CaseIterable, Identifiable {
    /// 기본 — 화면 네 변에서 안쪽으로 스며드는 은은한 빛 비네트 + 회전 색 스윕 (기존).
    case basic = "basic"
    /// 유성 / 체이스 — 밝은 머리(시작점)가 긴 꼬리(끝부분)를 끌고 화면 둘레를 한 바퀴씩 달린다.
    /// 음악 에너지가 클수록 빠르게, 조용하면 느리게 미끄러진다.
    case comet = "comet"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .basic: return "기본 · 사방 은은한 빛"
        case .comet: return "유성 체이스 · 시작점→끝부분"
        }
    }

    var detail: String {
        switch self {
        case .basic:
            return "화면 네 변에서 안쪽으로 스며드는 부드러운 빛이 음악 에너지에 맞춰 밝아지고 색 스윕이 회전해요."
        case .comet:
            return "밝은 시작점(머리)과 부드럽게 사라지는 끝부분(꼬리)을 가진 빛 유성이 화면 가장자리를 따라 계속 달려요. 조용한 구간은 천천히, 킥·드롭에서는 빨라지고, 노치 둘레 빛도 같은 유성 박자에 맞춰 함께 달려요."
        }
    }
}

/// 스펙트럼 색상 모드.
enum SpectrumColorMode: String, CaseIterable, Identifiable {
    case album = "album"
    case custom = "custom"

    var id: String { rawValue }
    var label: String { self == .album ? "앨범 표지 색 자동" : "직접 지정" }
}

/// 스펙트럼·강조색에 쓰는 두 색 팔레트(위 → 아래 그라데이션 + 강조색).
struct NotchPalette: Equatable {
    var top: NSColor
    var bottom: NSColor
    var accent: NSColor

    static let defaultPalette = NotchPalette(
        top: NSColor(srgbRed: 0.98, green: 0.98, blue: 0.98, alpha: 1),
        bottom: NSColor(srgbRed: 0.66, green: 0.68, blue: 0.72, alpha: 1),
        accent: NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1)
    )

    /// 직접 지정 프리셋 스와치.
    static let presetSwatches: [(name: String, hex: UInt32)] = [
        ("화이트", 0xFFFFFF),
        ("민트", 0x34F5A5),
        ("블루", 0x0A84FF),
        ("인디고", 0x5E5CE6),
        ("핑크", 0xFF375F),
        ("오렌지", 0xFF9F0A)
    ]

    static func from(hex: UInt32) -> NotchPalette {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        let base = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        let top = NSColor(srgbRed: min(1, r + (1 - r) * 0.28), green: min(1, g + (1 - g) * 0.28), blue: min(1, b + (1 - b) * 0.28), alpha: 1)
        let bottom = NSColor(srgbRed: r * 0.72, green: g * 0.72, blue: b * 0.72, alpha: 1)
        return NotchPalette(top: top, bottom: bottom, accent: base)
    }

    static func from(hexString: String) -> NotchPalette {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        return from(hex: UInt32(value & 0xFFFFFF))
    }

    func withAccentBlend() -> NotchPalette {
        NotchPalette(top: top, bottom: bottom, accent: accent)
    }
}

/// 노치 HUD 토스트 종류.
enum HUDKind: Equatable {
    case volume
    case muted
    case brightness
}

struct HUDToast: Equatable {
    var kind: HUDKind
    var value: Double   // 0...100
    var id = UUID()
    /// v2.6.1 — 0…1 정규화 레벨(HUD 진행 막대가 바로 이 값을 스프링으로 따라간다).
    var level: Double { min(1.0, max(0.0, value / 100.0)) }
}

/// 기기 연결(에어팟·블루투스 오디오) 알림.
struct DeviceConnectNotice: Equatable {
    var deviceName: String
    var symbol: String   // SF Symbol 이름 (airpodspro, airpodsmax, airpods, headphones, hifispeaker.fill …)
}

/// 충전 시작 알림.
struct ChargingNotice: Equatable {
    var percent: Int        // 0...100
    var isCharging: Bool
    var onAC: Bool
}

/// 노치 알약에 잠깐 나타나는 보조 모드 (음량·밝기 HUD / 기기 연결 / 충전 / 입력 소스 / 집중 모드).
enum PillAux: Equatable {
    case hud(HUDToast)
    case device(DeviceConnectNotice)
    case charging(ChargingNotice)
    /// v2.5.5 — 키보드 입력 소스 전환(한/영) 표시. 왼쪽 지구본 아이콘 + 오른쪽 짧은 이름(두벌 · ABC …).
    case inputSource(label: String)
    /// v2.6.5 — 집중 모드(Focus) 켜짐/꺼짐 알림. 왼쪽 집중 모드 아이콘(집중 모드 색) + 오른쪽 "켜짐"/"꺼짐".
    case focus(FocusModeNotice)
}

/// v2.6.5 — macOS 집중 모드(Focus) 알림 한 건.
/// - 왼쪽 날개: `symbol`(집중 모드의 실제 SF Symbol, 없으면 `moon.fill`)을 `tint` 색으로 그린다.
/// - 오른쪽 날개: `isOn ? "켜짐" : "꺼짐"`.
struct FocusModeNotice: Equatable, Sendable {
    /// 집중 모드 이름 — "방해금지" · "업무" · "수면" · "개인" …
    var modeName: String
    /// SF Symbol 이름 (`ModeConfigurations.json`의 `symbolImageName`).
    var symbol: String
    /// 집중 모드의 시스템 틴트 색.
    var tint: FocusModeTint
    /// true = 집중 모드 켜짐, false = 꺼짐.
    var isOn: Bool

    /// 기본(방해금지) 모드 — 파일을 읽을 수 없거나 이름·아이콘이 없을 때의 안전한 폴백.
    static let doNotDisturb = FocusModeNotice(modeName: "방해금지",
                                              symbol: "moon.fill",
                                              tint: .doNotDisturb,
                                              isOn: true)
}

/// v2.6.5 — 집중 모드 틴트 색(0…1 sRGB). macOS `tintColorName`을 시스템 색으로 옮긴다.
struct FocusModeTint: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    /// 방해금지 기본 — 애플 시스템 인디고/퍼플.
    static let doNotDisturb = FocusModeTint(r: 0.369, g: 0.361, b: 0.902)   // #5E5CE6 (systemIndigo)

    /// macOS가 알려 주는 `tintColorName`(문자열)을 애플 시스템 색으로 바꾼다.
    /// 모르는 이름이면 방해금지 인디고로 폴백한다.
    static func named(_ name: String?) -> FocusModeTint {
        switch (name ?? "").lowercased() {
        case "red":    return FocusModeTint(r: 1.000, g: 0.271, b: 0.227) // #FF453A
        case "orange": return FocusModeTint(r: 1.000, g: 0.624, b: 0.039) // #FF9F0A
        case "yellow": return FocusModeTint(r: 1.000, g: 0.839, b: 0.039) // #FFD60A
        case "green":  return FocusModeTint(r: 0.188, g: 0.820, b: 0.345) // #30D158
        case "mint":   return FocusModeTint(r: 0.388, g: 0.902, b: 0.886) // #63E6E2
        case "teal":   return FocusModeTint(r: 0.251, g: 0.784, b: 0.878) // #40C8E0
        case "cyan":   return FocusModeTint(r: 0.392, g: 0.824, b: 1.000) // #64D2FF
        case "blue":   return FocusModeTint(r: 0.039, g: 0.518, b: 1.000) // #0A84FF
        case "indigo": return FocusModeTint(r: 0.369, g: 0.361, b: 0.902) // #5E5CE6
        case "purple": return FocusModeTint(r: 0.749, g: 0.353, b: 0.949) // #BF5AF2
        case "pink":   return FocusModeTint(r: 1.000, g: 0.216, b: 0.373) // #FF375F
        case "brown":  return FocusModeTint(r: 0.675, g: 0.557, b: 0.408) // #AC8E68
        case "gray", "grey": return FocusModeTint(r: 0.596, g: 0.596, b: 0.616) // #98989D
        default:       return .doNotDisturb
        }
    }
}

/// v2.5.5 — 흐르는 색 메시(fluid mesh) 배경의 색감 모드 (설정 → 배경화면).
enum WallpaperMeshRichness: String, CaseIterable, Identifiable {
    /// 앨범 색 다채롭게(기본) — 표지에서 뽑은 색 그대로, 채도·블렌딩만 다듬어 보석 같은 8개의 색 방울로 섞는다.
    case album = "album"
    /// 오로라·보색 확장 — 앨범 대표 색상(H)에서 아날로그(±28°)·삼각(+110° / −70°) 리본 색을 합성해
    /// 단색·두 색 표지도 여러 빛깔의 오로라 띠로 피어난다.
    case aurora = "aurora"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .album: return "앨범 색 다채롭게"
        case .aurora: return "오로라·보색 확장"
        }
    }

    var detail: String {
        switch self {
        case .album:
            return "앨범 표지에서 뽑은 색(보라·회색 같은 중성색 포함)을 그대로 살려, 작고 진한 보석 방울 8개가 normal(깊은 바탕 3개)과 screen·plusLighter(빛나는 강조 5개)로 진짜 섞이고 빛나요. 채도 부스트는 색이 있는 색에만 1.34배, 회색·실버·차콜은 채도를 낮게 지켜 흐린 회색으로 빛나요."
        case .aurora:
            return "같은 8방울 블렌딩 엔진에, 앨범의 대표 색상(H)에서 아날로그(+28°·−28°)와 삼각·보색(+110°·−70°) 리본 색을 합성해 더해요. 보라 한 가지뿐인 단색 표지도 여러 빛깔의 오로라 띠로 피어나요."
        }
    }
}

/// 가사 소스: 기본 LRCLIB/NetEase(로그인 불필요) 또는 Apple Music 원본 TTML(음절별, 1회 로그인).
enum LyricsSource: String, CaseIterable, Identifiable {
    case lrclib
    case appleMusic

    var id: String { rawValue }

    /// 설정 피커에 그대로 보여 주는 이름.
    var label: String {
        switch self {
        case .lrclib: return "LRCLIB / NetEase (기본, 로그인 불필요)"
        case .appleMusic: return "Apple Music 원본 (음절별, 1회 로그인)"
        }
    }
}

/// v2.6.5 — Apple Music TTML 배경 보컬(`ttm:role="x-bg"`) 표시 방식.
/// "백보컬 항상 표시랑 그 구간에 표시? 그걸로 나눠줘" — 설정 → 음악 & 가사에서 고른다.
enum BackingVocalDisplayMode: String, CaseIterable, Identifiable {
    /// 본줄이 보이는 동안에는 언제나 본줄 아래에 함께 표시한다 (v2.6.4까지의 동작).
    case always
    /// 재생 위치가 배경 보컬이 실제로 들리는 구간에 들어올 때만 부드럽게 나타났다가 구간이 끝나면 사라진다.
    case timedOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .always: return "항상 표시"
        case .timedOnly: return "구간에만 표시"
        }
    }

    var detail: String {
        switch self {
        case .always:
            return "본줄이 보일 때마다 그 아래에 배경 보컬을 함께 보여 줘요."
        case .timedOnly:
            return "배경 보컬이 실제로 나오는 구간(첫 음절 0.15초 전 ~ 마지막 음절 끝 0.35초 후)에만 부드럽게 나타났다가 사라져요."
        }
    }

    /// '구간에만 표시'의 앞뒤 여유(초) — 첫 배경 보컬 시작 0.15초 전 ~ 마지막 배경 보컬 끝 0.35초 후.
    static let windowLead: Double = 0.15
    static let windowTail: Double = 0.35
    /// 구간에 들어올 때 페이드 인 · 나갈 때 페이드 아웃 길이(초).
    static let fadeInDuration: Double = 0.16
    static let fadeOutDuration: Double = 0.30
}

/// 노치 패널 안에서 보여 주는 페이지.
enum PanelPage: Equatable {
    case nowPlaying
    case settings
}
