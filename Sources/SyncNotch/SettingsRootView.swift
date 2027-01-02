import SwiftUI
import AppKit

enum SettingsSection: String, CaseIterable, Identifiable {
    case home
    case music
    case spectrum
    case audio
    case lock
    case wallpaper
    case timer
    case labs
    case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "홈 / 미리보기"
        case .music: return "음악 & 가사"
        case .spectrum: return "스펙트럼 & 색상"
        case .audio: return "음량 & 밝기"
        case .lock: return "잠금화면"
        case .wallpaper: return "배경화면"
        case .timer: return "타이머"
        case .labs: return "실험실"
        case .general: return "일반"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .music: return "music.note"
        case .spectrum: return "waveform"
        case .audio: return "speaker.wave.2.fill"
        case .lock: return "lock.fill"
        case .wallpaper: return "photo.on.rectangle.angled"
        case .timer: return "timer"
        case .labs: return "flask.fill"
        case .general: return "gearshape.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .home: return "노치 상태와 미리보기, 빠른 실행"
        case .music: return "Apple Music 연동, 가사, 앨범 아트"
        case .spectrum: return "6캡슐 스펙트럼과 색상 모드"
        case .audio: return "시스템 음량·디스플레이 밝기·노치 HUD"
        case .lock: return "잠금화면 노치 UI와 Glance 양보"
        case .wallpaper: return "앨범 아트 앰비언트 바탕화면"
        case .timer: return "내장 타이머 · 스톱워치 · 시계 앱 연동 · 알람 미리보기"
        case .labs: return "실험실 Face ID (Beta) · 웅캠 얼굴 잠금 해제"
        case .general: return "로그인 시 자동 실행, 메뉴 막대, 키보드 청소"
        }
    }
}

/// AppDelegate가 넘겨주는 실행 클로저 모음.
struct SettingsActions {
    var previewLock: (Bool) -> Void
    /// v2.6.3 — 잠금 화면 미리보기 종류를 명시적으로 고른다(지문 · 비밀번호 · Face ID · 듀얼).
    var previewBiometric: (LockScreenManager.PreviewKind) -> Void
    var previewLockCard: () -> Void
    /// v2.4.3 — '오답 흔들림 미리보기' (잠금 연출 위에서 흔들림 + 애플 레드 플래시 한 번).
    var previewAuthFailure: () -> Void
    var startKeyboardClean: () -> Void
    var refreshLyrics: () -> Void
    var quit: () -> Void
    var expandNotch: () -> Void
}

/// SyncNotch 메인 컨트롤 & 설정 창 (일반 앱 창, 다크 리퀴드 글래스).
struct SettingsRootView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var system: SystemControls
    @ObservedObject var locks: LockScreenManager
    @ObservedObject var login: LaunchAtLoginManager
    @ObservedObject var keyboardClean: KeyboardCleanController
    /// v2.6.4 — 설정 루트는 스펙트럼을 자식에게 전달만 하므로 관찰하지 않는다(20Hz 전체 재계산 방지).
    let spectrum: SpectrumEngine
    @ObservedObject var wallpaper: WallpaperSyncController
    @ObservedObject var liveWallpaper: LiveLyricsWallpaperController
    @ObservedObject var notch: NotchController
    @ObservedObject var edgeGlow: EdgeGlowController
    @ObservedObject var updates: UpdateManager
    @ObservedObject var appleMusic: AppleMusicLyricsService
    @ObservedObject var timer: BuiltInTimerStore
    @ObservedObject var clockApp: ClockAppMonitor
    /// v2.6.0 — 실험실 Face ID (Beta).
    @ObservedObject var faceID: FaceIDManager
    let actions: SettingsActions

    @State private var section: SettingsSection = .home

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hexValue: 0x0B0B11), Color(hexValue: 0x12121C)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            HStack(spacing: 0) {
                sidebar
                Rectangle()
                    .fill(Color.white.opacity(0.07))
                    .frame(width: 1)
                detail
            }
        }
        .frame(minWidth: 720, minHeight: 520)
        .preferredColorScheme(.dark)
    }

    // MARK: - 사이드바

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SyncNotch")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    Text("v\(Constants.appVersion)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .padding(.top, 34)
            .padding(.bottom, 14)
            .padding(.horizontal, 8)

            ForEach(SettingsSection.allCases) { item in
                Button {
                    section = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 18)
                            .foregroundStyle(section == item ? Color.syncMint : Color.white.opacity(0.55))
                        Text(item.title)
                            .font(.system(size: 13, weight: section == item ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(section == item ? 1.0 : 0.75))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(section == item ? Color.white.opacity(0.10) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 8)

            // v2.3: 새 버전이 있으면 사이드바 아래에 은은한 민트 점과 태그를 띄운다.
            if updates.hasUpdate {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.syncMint)
                        .frame(width: 6, height: 6)
                    Text("새 버전 \(updates.release?.tag ?? "")")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.syncMint)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(engine.hasTrack ? (engine.isPlaying ? Color.syncMint : Color.orange) : Color.white.opacity(0.3))
                    .frame(width: 6, height: 6)
                Text(engine.hasTrack ? (engine.isPlaying ? "Apple Music 재생 중" : "Apple Music 일시정지") : "Apple Music 대기 중")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 10)
        .frame(width: 198)
        .background(Color.white.opacity(0.025))
    }

    // MARK: - 상세

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(section.title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                    Text(section.subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .padding(.top, 26)

                sectionContent
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var sectionContent: some View {
        switch section {
        case .home:
            HomeSectionView(settings: settings, engine: engine, locks: locks, spectrum: spectrum, notch: notch, actions: actions)
        case .music:
            MusicSectionView(settings: settings, engine: engine, appleMusic: appleMusic, actions: actions)
        case .spectrum:
            SpectrumSectionView(settings: settings, engine: engine, spectrum: spectrum, edgeGlow: edgeGlow)
        case .audio:
            AudioSectionView(settings: settings, system: system, notch: notch)
        case .lock:
            LockSectionView(settings: settings, locks: locks, actions: actions, engine: engine)
        case .wallpaper:
            WallpaperSectionView(settings: settings, wallpaper: wallpaper, liveWallpaper: liveWallpaper, edgeGlow: edgeGlow)
        case .timer:
            TimerSectionView(settings: settings, timer: timer, clockApp: clockApp)
        case .labs:
            LabsSectionView(settings: settings, faceID: faceID, previewBiometric: actions.previewBiometric)
        case .general:
            GeneralSectionView(settings: settings, login: login, keyboardClean: keyboardClean, updates: updates, actions: actions)
        }
    }
}

// MARK: - 공통 UI 조각

struct SettingsCard<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.075), lineWidth: 1)
        )
    }
}

struct SettingsCardTitle: View {
    let title: String
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage = systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.syncMint.opacity(0.85))
            }
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.6))
        }
    }
}

struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.syncMint)
        }
    }
}

struct SettingsNoteText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.white.opacity(0.45))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsButton: View {
    let title: String
    var systemImage: String? = nil
    var prominent: Bool = false
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage = systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(prominent ? Color.syncMint.opacity(0.20) : Color.white.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(prominent ? Color.syncMint.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 1)
            )
            .foregroundStyle(prominent ? Color.syncMint : Color.white.opacity(0.9))
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { inside in
            if enabled {
                NSCursor.pointingHand.set()
            }
            if !inside {
                NSCursor.arrow.set()
            }
        }
    }
}

struct SettingsInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 84, alignment: .leading)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
