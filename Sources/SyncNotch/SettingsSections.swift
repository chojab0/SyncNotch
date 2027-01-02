import SwiftUI
import AppKit

// MARK: - 홈 / 미리보기

struct HomeSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var locks: LockScreenManager
    @ObservedObject var spectrum: SpectrumEngine
    @ObservedObject var notch: NotchController
    let actions: SettingsActions

    private var palette: NotchPalette {
        resolvedPalette(settings: settings, engine: engine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            nowPlayingCard
            statusCard
            previewCard
            SettingsNoteText("미리보기는 약 2.5초간 잠금 상태를 보여 준 뒤 lock.open 아이콘·흰 체크 플래시와 함께 다이나믹 아일랜드처럼 해제되는 모습을 재생해요. 실제 잠금 화면에서의 표시는 macOS 보안 정책에 따라 달라질 수 있어요.")
        }
    }

    private var nowPlayingCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "지금 재생 중", systemImage: "music.note")
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    if let art = engine.artwork {
                        Image(nsImage: art)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 68, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.2), Color.white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 68, height: 68)
                            .overlay(Image(systemName: "music.note").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white.opacity(0.4)))
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(engine.displayTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(engine.hasTrack ? 1 : 0.7))
                        .lineLimit(1)
                    Text(engine.displayArtist)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                    ZStack {
                        Text(engine.hasTrack && !engine.barText.isEmpty ? engine.barText : "가사를 불러오면 여기에 표시돼요")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(engine.hasTrack && !engine.barText.isEmpty ? Color.syncMint.opacity(0.9) : Color.white.opacity(0.35))
                            .lineLimit(1)
                            .id(engine.barText)
                            .transition(.opacity)
                    }
                    .animation(.easeInOut(duration: 0.3), value: engine.barText)
                    .padding(.top, 3)
                }
                Spacer(minLength: 8)
                SpectrumView(bars: spectrum.bars, palette: palette, barWidth: 3.5, spacing: 3.5, maxHeight: 38, minHeight: 5)
                    .frame(width: 42, height: 38)
                    .opacity(settings.spectrumEnabled ? 1 : 0.2)
            }
            HStack(spacing: 8) {
                SettingsButton(title: engine.isPlaying ? "일시정지" : "재생", systemImage: engine.isPlaying ? "pause.fill" : "play.fill") {
                    engine.togglePlayPause()
                }
                SettingsButton(title: "이전 곡", systemImage: "backward.fill") { engine.previousTrack() }
                SettingsButton(title: "다음 곡", systemImage: "forward.fill") { engine.nextTrack() }
                Spacer()
            }
        }
    }

    private var statusCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "노치 상태", systemImage: "rectangle.topthird.inset.filled")
            SettingsInfoRow(label: "디스플레이", value: notch.metrics.hasNotch ? "노치 디스플레이 감지됨 (노치 \(Int(notch.metrics.notchWidth))×\(Int(notch.metrics.notchHeight))pt)" : "노치 없음 — 상단 중앙 알약 모드로 표시")
            SettingsInfoRow(label: "Apple Music", value: musicStatusText)
            SettingsInfoRow(label: "가사", value: engine.lyricsSourceLabel)
            SettingsInfoRow(label: "스펙트럼", value: settings.spectrumEnabled ? spectrum.statusMessage : "꺼짐")
            SettingsInfoRow(label: "잠금화면", value: settings.lockScreenMode.label)
        }
    }

    private var musicStatusText: String {
        if !engine.hasTrack { return "재생 중인 곡 없음" }
        return engine.isPlaying ? "재생 중 · \(Int(engine.position))초 / \(Int(engine.snapshot.duration))초" : "일시정지됨"
    }

    private var previewCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "미리보기 · 빠른 실행", systemImage: "sparkles")
            HStack(spacing: 8) {
                SettingsButton(title: "잠금화면 Touch ID 미리보기", systemImage: "touchid") {
                    // v2.6.3 — 미리보기 종류를 명시적으로 고정한다(실험실 Face ID가 켜져 있어도 가로채이지 않음).
                    actions.previewBiometric(.touchID)
                }
                SettingsButton(title: "잠금화면 비밀번호 미리보기", systemImage: "asterisk") {
                    actions.previewBiometric(.password)
                }
            }
            HStack(spacing: 8) {
                SettingsButton(title: "잠금화면 재생 카드 미리보기", systemImage: "play.rectangle.on.rectangle") {
                    actions.previewLockCard()
                }
                Spacer()
            }
            HStack(spacing: 8) {
                SettingsButton(title: "노치 펼쳐 보기", systemImage: "rectangle.expand.vertical") {
                    actions.expandNotch()
                }
                SettingsButton(title: "키보드 청소 잠금 시작", systemImage: "keyboard", prominent: true) {
                    actions.startKeyboardClean()
                }
            }
            SettingsNoteText("노치에 마우스를 올리거나 클릭하면 펼쳐지고, 바깥을 클릭하면 접혀요. 잠금화면 연출은 실제 잠금 이벤트 때도 자동으로 재생돼요.")
        }
    }
}

// MARK: - 음악 & 가사

struct MusicSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var appleMusic: AppleMusicLyricsService
    let actions: SettingsActions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsCardTitle(title: "노치 표시", systemImage: "rectangle.topthird.inset.filled")
                SettingsToggleRow(title: "노치 표시", subtitle: "맥북 노치에 다이나믹 아일랜드 음악 카드를 띄워요.", isOn: $settings.showNotch)
                SettingsToggleRow(title: "노치 아래 가사 한 줄", subtitle: "접힌 노치 바로 아래에 실시간 싱크 가사를 한 줄로 보여 줘요. 노치를 펼치면 카드 아래에도 표시돼요.", isOn: $settings.showLyricBar)
                SettingsToggleRow(title: "호버하면 노치 펼치기", subtitle: "노치에 마우스를 올리면 아이폰 다이나믹 아일랜드처럼 펼쳐져요. 끄면 클릭할 때만 펼쳐져요.", isOn: $settings.expandOnHover)
            }

            SettingsCard {
                SettingsCardTitle(title: "Apple Music 연동", systemImage: "music.note")
                SettingsInfoRow(label: "곡", value: engine.hasTrack ? engine.snapshot.name : "—")
                SettingsInfoRow(label: "아티스트", value: engine.hasTrack && !engine.snapshot.artist.isEmpty ? engine.snapshot.artist : "—")
                SettingsInfoRow(label: "앨범", value: engine.hasTrack && !engine.snapshot.album.isEmpty ? engine.snapshot.album : "—")
                SettingsInfoRow(label: "가사", value: engine.lyricsSourceLabel)
                SettingsInfoRow(label: "앨범 아트", value: engine.artwork != nil ? "불러옴 (로컬 원본 또는 iTunes 600×600)" : "없음")
                // v2.6.3 — Apple Music 움직이는 앨범 표지(editorialVideo) 토글 (기본 켜짐)
                SettingsToggleRow(
                    title: "움직이는 앨범 표지 (지원 앨범만)",
                    subtitle: "Apple Music에 움직이는 표지(editorialVideo)가 있는 앨범은 잠금 카드 · 전체 앨범 배경 · 펼친 노치에서 음소거 HLS 루프로 살짝 움직여요. 재생 중일 때만 재생하고, 지원하지 않는 앨범은 정적 표지를 그대로 보여 줘요.",
                    isOn: $settings.animatedArtworkEnabled
                )
                HStack {
                    SettingsButton(title: "가사 새로고침", systemImage: "arrow.clockwise", enabled: engine.hasTrack) {
                        actions.refreshLyrics()
                    }
                    Spacer()
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "가사 소스", systemImage: "music.note.list")
                Picker("", selection: $settings.lyricsSource) {
                    ForEach(LyricsSource.allCases) { source in
                        Text(source.label).tag(source)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                if settings.lyricsSource == .appleMusic {
                    if appleMusic.isSignedIn {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.syncMint)
                            Text("Apple Music에 로그인됨 — 원본 음절별 가사를 써요")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                            Spacer()
                            SettingsButton(title: "로그아웃 · 토큰 삭제", systemImage: "rectangle.portrait.and.arrow.right") {
                                appleMusic.signOut()
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "person.crop.circle.badge.exclamationmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text("로그인 전이에요 — 그동안은 LRCLIB / NetEase로 자동 폴백해요")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.72))
                            Spacer()
                            SettingsButton(title: "Apple Music 로그인…", systemImage: "arrow.up.forward.app", prominent: true) {
                                AppleMusicSignInWindowController.shared.show()
                            }
                        }
                        SettingsNoteText("1회 로그인: 열리는 창(music.apple.com) 왼쪽 아래의 로그인을 눌러 Apple 계정 이메일·비밀번호·인증 코드를 입력하세요. 이 창에서는 Touch ID·패스키를 쓸 수 없어요. SyncNotch는 페이지가 심는 세션 토큰(media-user-token 쿠키)만 읽어 ~/.syncnotch/AppleMusic/session(권한 600)에 보관하며, Apple 계정 비밀번호는 절대 읽거나 저장하지 않아요.")
                    }
                    if let error = appleMusic.lastError {
                        SettingsNoteText("최근 상태: \(error)")
                    }
                    SettingsNoteText("정직한 안내: Apple Music 원본 가사(TTML 음절별 타임스탬프)는 Apple Music 구독이 필요하고, Apple Music 웹 플레이어(amp-api)를 비공식으로 이용해요. Apple이 방식을 바꾸면 멈출 수 있지만 그때도 LRCLIB / NetEase로 조용히 폴백해요. 로그아웃하거나 토큰이 만료되거나 곡이 카탈로그에 없어도 자동 폴백하고, '로그아웃 · 토큰 삭제'는 저장된 토큰과 웹 로그인 세션을 모두 지워요.")
                } else {
                    SettingsNoteText("기본 LRCLIB / NetEase 가사: 로그인 없이 누구나 쓸 수 있어요. Apple Music 음악 앱과 똑같은 음절별 원본 가사를 쓰고 싶다면 'Apple Music 원본'을 고르고 1회 로그인하세요.")
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "가사 싱크 방식", systemImage: "text.quote")
                SettingsNoteText("Apple Music 원본을 고르고 로그인하면 먼저 Apple Music TTML의 음절/단어 타임스탬프를 쓰고(카탈로그 곡 ID 매칭 → syllable-lyrics → lyrics), 쓸 수 없을 때만 LRCLIB → NetEase → iTunes 영문 제목 폴백 순서로 진짜 시간 동기화 가사(LRC)를 찾아요. 아티스트·길이만 맞고 제목이 다른 후보는 받지 않아 다른 곡 가사가 붙지 않고, 제목·길이가 정확히 맞는 후보를 우선해 라이브·리마스터 버전이 섞이지 않아요. 줄 타임스탬프만 있는 가사는 가짜 단어 타이밍을 만들지 않고, Enhanced LRC나 Apple Music TTML의 실제 음절/단어 타임스탬프가 있을 때만 음절·단어별로 강조해요.")
                SettingsNoteText("Apple Music 재생 위치는 1초마다 읽고, AppleScript 질의 왕복 시간의 중간 시각을 기준점(anchor)으로 삼아 그 사이를 20fps 로컬 타임라인으로 보간해요. 그래서 폴링 지연만큼 가사가 뒤처지지 않고, 탐색·일시정지는 즉시 반영돼요. 처음 실행하면 macOS가 'Music 제어' 권한을 물어요 — 허용을 눌러 주세요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "가사 싱크 미세 조정 (고급)", systemImage: "metronome")
                HStack(spacing: 10) {
                    Text("−3.0초")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                    Slider(value: $settings.lyricsOffsetSeconds, in: -3.0...3.0, step: 0.1)
                        .controlSize(.small)
                        .tint(Color.syncMint)
                    Text("+3.0초")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                    Text(String(format: "%+.1f초", settings.lyricsOffsetSeconds))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(settings.lyricsOffsetSeconds == 0 ? Color.white.opacity(0.55) : Color.syncMint)
                        .frame(width: 58, alignment: .trailing)
                    SettingsButton(title: "0.0초 초기화", systemImage: "arrow.uturn.backward", enabled: settings.lyricsOffsetSeconds != 0) {
                        settings.lyricsOffsetSeconds = 0.0
                    }
                }
                SettingsNoteText("보통은 그대로 두면 돼요(기본 0.0초 — 자동으로 노래에 맞춰요). 가사가 노래보다 살짝 빠르거나 늦을 때만 0.1초씩 조정하세요. 노치 가사 바·펼친 카드·라이브 가사 바탕화면에 똑같이 적용되고, 값을 키우면 가사가 그만큼 늦게 넘어가요.")
            }

            // v2.6.5 — 배경 보컬(백보컬) 표시 방식: 항상 표시 / 구간에만 표시
            SettingsCard {
                SettingsCardTitle(title: "배경 보컬(백보컬) 표시", systemImage: "quote.bubble")
                Picker("", selection: $settings.backingVocalDisplayMode) {
                    ForEach(BackingVocalDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                ForEach(BackingVocalDisplayMode.allCases) { mode in
                    Text("\(mode.label) — \(mode.detail)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
                SettingsNoteText("Apple Music 원본 가사(TTML)의 배경 보컬(x-bg)을 어떻게 보여 줄지 골라요. '항상 표시'는 본줄이 보이는 동안 늘 본줄 아래에 함께 보이고, '구간에만 표시'는 배경 보컬이 실제로 나오는 구간에만 페이드 인/아웃으로 나타났다가 사라져요. 음절 타임스탬프가 없는 배경 보컬은 그 줄이 활성일 때만 보여요. 라이브 가사 바탕화면과 잠금화면 전체 앨범 배경 가사에 똑같이 적용돼요.")
            }
        }
    }
}

// MARK: - 스펙트럼 & 색상

struct SpectrumSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var spectrum: SpectrumEngine
    @ObservedObject var edgeGlow: EdgeGlowController

    private var palette: NotchPalette {
        resolvedPalette(settings: settings, engine: engine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsCardTitle(title: "스펙트럼", systemImage: "waveform")
                SettingsToggleRow(title: "스펙트럼 표시", subtitle: "접힌 노치 오른쪽의 작은 6캡슐과, 펼친 카드 오른쪽의 6캡슐 스펙트럼을 보여 줘요.", isOn: $settings.spectrumEnabled)
                SettingsToggleRow(
                    title: "실시간 시스템 오디오 반응",
                    subtitle: "ScreenCaptureKit 오디오 전용 스트림으로 실제 소리를 받아 FFT 6밴드로 분석해요. 켤 때 macOS가 '시스템 오디오 녹음' 권한을 물어요. 권한이 없으면 Apple Music 재생 상태에 맞춘 부드러운 애니메이션으로 자동 대체돼요.",
                    isOn: Binding(
                        get: { settings.realAudioEnabled },
                        set: { newValue in
                            settings.realAudioEnabled = newValue
                            spectrum.setRealAudio(enabled: newValue)
                        }
                    )
                )
                HStack(spacing: 8) {
                    Circle()
                        .fill(spectrum.isRealCapturing ? Color.syncMint : Color.orange.opacity(0.85))
                        .frame(width: 7, height: 7)
                    Text(spectrum.statusMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Spacer()
                }
                if let error = spectrum.lastError {
                    SettingsNoteText("최근 오류: \(error)")
                }
                HStack(spacing: 8) {
                    SettingsButton(title: "권한 다시 확인", systemImage: "arrow.clockwise") {
                        Task { @MainActor in
                            await spectrum.startRealCapture()
                        }
                    }
                    SettingsButton(title: "화면 · 오디오 녹음 설정 열기", systemImage: "gearshape") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Spacer()
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "스펙트럼 색상", systemImage: "paintpalette.fill")
                Picker("", selection: $settings.colorMode) {
                    ForEach(SpectrumColorMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if settings.colorMode == .album {
                    SettingsNoteText("앨범 표지에서 어둡고 칙칙한 검정·회색을 뺀 선명한 두 색을 찾아 위→아래 그라데이션으로 써요. 표지가 바뀌면 색도 바로 따라 바뀌어요.")
                    HStack(spacing: 10) {
                        Text("지금 표지 팔레트")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(LinearGradient(colors: [engine.albumPalette.topColor, engine.albumPalette.bottomColor], startPoint: .top, endPoint: .bottom))
                            .frame(width: 56, height: 20)
                        Text("표지가 없으면 기본 화이트 그라데이션을 써요.")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.4))
                        Spacer()
                    }
                } else {
                    HStack(spacing: 10) {
                        ForEach(Array(NotchPalette.presetSwatches.enumerated()), id: \.offset) { pair in
                            let swatch = pair.element
                            let hexString = String(format: "%02X%02X%02X", (swatch.hex >> 16) & 0xFF, (swatch.hex >> 8) & 0xFF, swatch.hex & 0xFF)
                            Button {
                                settings.selectSwatch(swatch.hex)
                            } label: {
                                Circle()
                                    .fill(Color(hexValue: swatch.hex))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.white.opacity(settings.customColorHex.uppercased() == hexString ? 0.95 : 0.15), lineWidth: settings.customColorHex.uppercased() == hexString ? 2.5 : 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(swatch.name)
                        }
                        Spacer()
                        ColorPicker("직접 고르기", selection: Binding(get: { settings.customColor }, set: { settings.setCustomColor($0) }), supportsOpacity: false)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "미리보기", systemImage: "eye.fill")
                HStack(spacing: 16) {
                    SpectrumView(bars: spectrum.bars, palette: palette, barWidth: 4, spacing: 4, maxHeight: 46, minHeight: 6)
                        .frame(width: 50, height: 46)
                    Text("지금 스펙트럼과 선택한 색이 노치와 카드에 이대로 적용돼요.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "엣지 라이트 색상", systemImage: "light.max")
                SettingsToggleRow(
                    title: "엣지 라이트 (오디오 반응 · 기본 꺼짐)",
                    subtitle: "화면 가장자리에서 안쪽으로 빛이 부드럽게 번지고, 음악 에너지에 맞춰 밝아지거나 스윕이 빨라져요. 기본값에서는 빛이 배경화면 위(앱 창 뒤)에만 살아요.",
                    isOn: $settings.edgeGlowEnabled
                )
                Picker("", selection: $settings.edgeGlowColorMode) {
                    ForEach(SpectrumColorMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if settings.edgeGlowColorMode == .custom {
                    EdgeGlowCustomColorRow(settings: settings)
                } else {
                    SettingsNoteText("지금 재생 중인 앨범 표지에서 뽑은 두 색(위→아래)이 엣지 라이트에 그대로 쓰여요. 표지가 바뀌면 색도 따라 바뀌어요.")
                }
                EdgeGlowAdjustSliders(settings: settings)
                SettingsToggleRow(
                    title: "노치 둘레에도 빛 표시",
                    subtitle: "기본은 꺼짐 — 엣지 라이트가 배경화면 위에만 살고 어떤 앱 창 위에도 뜨지 않아요. 켜면 노치 알약 둘레에도 음악에 맞춰 부드러운 빛이 번져요.",
                    isOn: $settings.edgeGlowShowOnNotch
                )
                HStack(spacing: 8) {
                    Circle()
                        .fill(edgeGlow.isActive ? Color.syncMint : Color.white.opacity(0.3))
                        .frame(width: 7, height: 7)
                    Text(edgeGlow.statusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Spacer()
                }
            }
        }
    }
}

// MARK: - 음량 & 밝기

struct AudioSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var system: SystemControls
    @ObservedObject var notch: NotchController

    var body: some View {
        let volumeSymbol = SystemSymbol.volume(volume: system.volume, isMuted: system.isMuted)
        let brightnessSymbol = SystemSymbol.brightness(system.brightness)
        return VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsCardTitle(title: "시스템 음량", systemImage: "speaker.wave.2.fill")
                HStack(spacing: 12) {
                    Button {
                        system.toggleMute()
                    } label: {
                        Image(systemName: volumeSymbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(system.isMuted ? Color.orange : Color.white.opacity(0.9))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 26, height: 26)
                            .animation(.easeOut(duration: 0.18), value: volumeSymbol)
                    }
                    .buttonStyle(.plain)
                    NotchSlider(
                        value: system.volume,
                        range: 0...100,
                        trackHeight: 6.5,
                        fillColor: Color.white.opacity(0.88),
                        trackColor: Color.white.opacity(0.18),
                        onChanged: { system.setVolume($0) },
                        onEditingChanged: { system.setUserInteracting($0) }
                    )
                    Text("\(Int(system.volume.rounded()))%")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 40, alignment: .trailing)
                }
                SettingsNoteText("CoreAudio로 기본 출력 장치의 볼륨을 직접 바꿔요. 별도 권한이 필요 없고, 키보드 음량 키로 바꾼 값도 그대로 따라와요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "디스플레이 밝기", systemImage: "sun.max.fill")
                if system.brightnessAvailable {
                    HStack(spacing: 12) {
                        Image(systemName: brightnessSymbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hexValue: 0xFFD60A))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 26, height: 26)
                            .animation(.easeOut(duration: 0.18), value: brightnessSymbol)
                        NotchSlider(
                            value: system.brightness,
                            range: 0...100,
                            trackHeight: 6.5,
                            fillColor: Color.white.opacity(0.88),
                            trackColor: Color.white.opacity(0.18),
                            onChanged: { system.setBrightness($0) },
                            onEditingChanged: { system.setUserInteracting($0) }
                        )
                        Text("\(Int(system.brightness.rounded()))%")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 40, alignment: .trailing)
                    }
                    SettingsNoteText("DisplayServices(동적 로드)로 내장 디스플레이 밝기를 조절해요. 외부 모니터에서는 지원되지 않을 수 있어요.")
                } else {
                    SettingsNoteText("이 디스플레이에서는 밝기 조절을 지원하지 않아요. 내장 디스플레이(Apple Silicon 맥북)에서 사용할 수 있어요.")
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "노치 HUD", systemImage: "capsule.fill")
                SettingsToggleRow(title: "노치 음량·밝기 HUD", subtitle: "음량이나 밝기가 바뀌면 멈춰 있던 노치 내용이 먼저 쏙 접힌 뒤, 초슬림 대칭 알약이 펼쳐져 왼쪽에는 동적 아이콘, 오른쪽에는 숫자 %(설정 시), 하드웨어 노치 바로 아래에는 슬림 캡슐 진행 막대를 보여 주고 1.5초 뒤 다시 원래 노치로 돌아와요.", isOn: $settings.hudEnabled)
                VStack(alignment: .leading, spacing: 8) {
                    Text("HUD 스타일")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Picker("", selection: $settings.hudStyle) {
                        ForEach(HUDStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    SettingsNoteText(settings.hudStyle.detail)
                }
                SettingsToggleRow(title: "숫자 % 표시", subtitle: "끄면 HUD에서 퍼센트 숫자를 숨기고 진행 막대가 알약 너비를 더 넓게 채워요. 기본·인라인 두 스타일 모두에 적용해요.", isOn: $settings.hudShowPercent)
                HStack(spacing: 8) {
                    SettingsButton(title: "음량 HUD 미리보기", systemImage: "speaker.wave.2.fill") {
                        system.previewHUD(.volume, value: 55)
                    }
                    SettingsButton(title: "밝기 HUD 미리보기", systemImage: "sun.max.fill") {
                        system.previewHUD(.brightness, value: 70)
                    }
                    Spacer()
                }
                SettingsNoteText("HUD는 클릭을 가로채지 않고 노치가 접혀 있을 때만 떠요. macOS 기본 시스템 HUD를 끄거나 가리는 기능은 아니에요 — 미디어 키를 가로채는 데 손쉬운 사용 권한이 필요하고 macOS 보안 정책상 안 되는 경우가 있어서, 대신 바뀐 값에 맞춰 노치에서 조용히 보여 줘요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "연결 · 충전 노치 알림", systemImage: "airpodspro")
                SettingsToggleRow(title: "기기 연결 알림 (에어팟 · 블루투스 오디오)", subtitle: "에어팟·헤드폰·스피커가 기본 출력으로 연결되면 노치 알약이 넓어지며 왼쪽 아이콘+펄스 링, 오른쪽 기기 이름과 ‘연결됨’을 2.6초간 보여 줘요.", isOn: $settings.deviceNoticeEnabled)
                SettingsToggleRow(title: "충전 알림 (전원 연결)", subtitle: "전원을 꽂아 충전을 시작하면 노치 알약에 왼쪽 ‘충전 중’, 오른쪽 배터리 %와 미니 충전 링을 2.5초간 보여 줘요.", isOn: $settings.chargingNoticeEnabled)
                SettingsToggleRow(title: "집중 모드 알림 (Focus 켜짐 · 꺼짐)", subtitle: "macOS 집중 모드를 켜거나 끄면 노치에 그 집중 모드의 아이콘·색으로 왼쪽 아이콘, 오른쪽 ‘켜짐’/‘꺼짐’을 2.2초간 보여 줘요.", isOn: $settings.focusModeNoticeEnabled)
                HStack(spacing: 8) {
                    SettingsButton(title: "에어팟 연결 미리보기", systemImage: "airpodspro") {
                        notch.showDeviceConnect(DeviceConnectNotice(deviceName: "AirPods Pro", symbol: "airpodspro"))
                    }
                    SettingsButton(title: "충전 시작 미리보기", systemImage: "bolt.fill") {
                        notch.showCharging(ChargingNotice(percent: 82, isCharging: true, onAC: true))
                    }
                    Spacer()
                }
                HStack(spacing: 8) {
                    SettingsButton(title: "집중 모드 켜짐 미리보기", systemImage: "moon.fill") {
                        notch.showFocusModePreview(isOn: true)
                    }
                    SettingsButton(title: "집중 모드 꺼짐 미리보기", systemImage: "moon") {
                        notch.showFocusModePreview(isOn: false)
                    }
                    Spacer()
                }
                SettingsNoteText("CoreAudio와 IOKit.ps 공개 API만 사용해 감지해요(권한 없음). 집중 모드는 macOS 분산 알림과 ~/Library/DoNotDisturb/DB의 Assertions.json·ModeConfigurations.json을 읽어 모드 이름·아이콘·색을 가져와요(읽을 수 없으면 방해금지 보라 달 아이콘으로 표시). 노치가 접혀 있을 때만 나타나고 클릭을 가로채지 않아요.")
            }
        }
    }
}

// MARK: - 잠금화면

struct LockSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var locks: LockScreenManager
    let actions: SettingsActions
    /// v2.6.1 — 미리보기 카드에 지금 재생 중인 표지·곡명을 보여 주기 위해 전달(이 뷰는 구독하지 않는다).
    let engine: PlayerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsCardTitle(title: "잠금 화면 동작", systemImage: "lock.fill")
                Picker("", selection: $settings.lockScreenMode) {
                    ForEach(LockScreenMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                SettingsNoteText(settings.lockScreenMode.detail)
            }

            // v2.4.3 — 오답 흔들림 + 레드 플래시 · 키 입력 시 비밀번호 애니메이션 전환
            SettingsCard {
                SettingsCardTitle(title: "오답 흔들림 · 키 입력 감지", systemImage: "waveform.path")
                SettingsToggleRow(
                    title: "오답 흔들림 사용 (기본 켜짐)",
                    subtitle: "지문 인식이 틀리거나 비밀번호가 틀리면 노치 알약이 좌우로 활발하게 흔들리다가 0.5초 뒤 잦아들며 멈추고, 지문(또는 비밀번호 글리프) 연출이 애플 레드(#FF453A)로 꽉 차게 빛났다가 원래 기본색으로 돌아와요. 잠금 중일 때만 macOS 로그에서 Touch ID 불일치(APEventTouchIDNoMatch)·잘못된 비밀번호(INCORRECT password)를 잠깐 지켜보고, 잠금을 풀면 그 즉시 감시 프로세스를 종료해 배터리를 쓰지 않아요. 로그가 가려져 아무것도 오지 않아도 조용히 넘어가요.",
                    isOn: $settings.lockScreenAuthFailureShakeEnabled
                )
                HStack(spacing: 8) {
                    SettingsButton(title: "오답 흔들림 미리보기", systemImage: "iphone.radiowaves.left.and.right", prominent: true) {
                        actions.previewAuthFailure()
                    }
                    Spacer()
                }
                SettingsToggleRow(
                    title: "키 입력 시 비밀번호 애니메이션으로 전환 (기본 켜짐)",
                    subtitle: "잠금 중에 키보드로 아무 키나 누르면 노치 오른쪽 날개의 Touch ID 지문 소나가 비밀번호 마스크 글리프(@ → # → $ → %)로 부드럽게 바뀌어요. 잠금을 풀거나 12초 동안 키를 누르지 않으면 원래 기본 연출로 돌아와요.",
                    isOn: $settings.lockScreenAutoSwitchToPasswordOnType
                )
                SettingsNoteText("키 입력 감지는 '언제 키를 눌렀는지'(CGEventSource.secondsSinceLastEventType(.keyDown))만 잠금 중에 0.25초 간격으로 확인해요 — 무슨 키를 눌렀는지는 전혀 읽지 않고 저장하지도 않아요. 키보드 입력 가로채기나 추가 권한도 필요 없어요.")
                SettingsNoteText("오답 흔들림 곡선: dx(t) = 12.0 × exp(-6.2 × t) × sin(2π × 4.6 × t), t ∈ [0, 0.58]초 — 처음엔 활발하게 좌우로 움직이다가 지수가 감쇠하며 0으로 멈춰요. 미리보기는 맥을 잠그지 않고 약 2.5초간 잠금 연출을 보여 준 뒤 그 안에서 한 번 흔들려요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "잠금화면 재생 카드 (리퀴드 글래스)", systemImage: "play.rectangle.on.rectangle")
                SettingsToggleRow(
                    title: "잠금화면 재생 카드 (기본 켜짐)",
                    subtitle: "잠금 중 화면 아래에 아이폰(iOS 26) 잠금 화면처럼 맑은 리퀴드 글래스 재생 카드를 띄워요 — 54pt 앨범 표지 · 곡명/가수 · 흰색 6바 스펙트럼 · 캡슐 진행 막대(드래그 탐색, 0:06 · -3:30) · ★ ◀◀ ❚❚/▶ ▶▶ AirPlay · 카드 안 음량 슬라이더. 앨범 표지를 누르면 잠금화면 전체가 앨범 배경으로 펼쳐져요. macOS의 움직이는 배경·시계는 그대로 두고 그 앞에 유리 카드만 떠요(배경화면 설정은 건드리지 않아요).",
                    isOn: $settings.lockScreenNowPlayingEnabled
                )
                SettingsToggleRow(
                    title: "카드 위에 싱크 가사 한 줄",
                    subtitle: "재생 카드 바로 위에 지금 구간의 싱크 가사를 흰색 한 줄로 살짝 띄워요(가사가 실제로 있을 때만, 줄이 바뀌면 부드럽게 페이드).",
                    isOn: $settings.lockScreenNowPlayingShowLyrics
                )
                VStack(alignment: .leading, spacing: 8) {
                    Text("카드 위치")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Picker("", selection: $settings.lockScreenCardPosition) {
                        ForEach(LockCardPosition.allCases) { pos in
                            Text(pos.label).tag(pos)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    SettingsNoteText(settings.lockScreenCardPosition.detail)
                }
                .opacity(settings.useCustomLockCardPosition ? 0.45 : 1)
                LockCardBottomOffsetSlider(settings: settings)
                    .opacity(settings.useCustomLockCardPosition ? 0.45 : 1)
                // v2.6.1 — 미리보기에서 직접 드래그 + 중앙 자석 스냅("그냥 예시 화면에서 직접 움직일수 있게" · "자동으로 딱 중앙에 놓아주는 그 선").
                LockCardCustomPositionEditor(settings: settings, engine: engine)
                HStack(spacing: 8) {
                    SettingsButton(title: "잠금화면 재생 카드 미리보기", systemImage: "play.rectangle.on.rectangle", prominent: true) {
                        actions.previewLockCard()
                    }
                    Spacer()
                }
                SettingsNoteText("실제 잠금 화면에서는 노치와 같은 비공개 SkyLight space(레벨 400)에 이 카드만 따로 붙이고, 잠금 해제 즉시 페이드아웃 → space 분리 → 창 내림으로 데스크톱에 남지 않아요. 재생 중이거나 일시정지된 곡이 있을 때만 표시되고, 미리보기는 맥을 잠그지 않고 약 3.2초간 카드만 보여 줘요. 카드 위치·아래 여유는 미리보기를 보는 중에 바꿔도 바로 움직여요. 카드 안 앨범 표지를 누르면 잠금화면 전체가 앨범 배경으로 펼쳐지고, 배경이나 앨범 표지를 다시 누르면 접혀요(잠금 해제 시 자동으로 접힘). v2.6.1 — 전체 배경은 Apple Music 풀스크린 잠금 레이아웃처럼 왼쪽에 큰 앨범 표지·곡명·컨트롤, 오른쪽에 실시간 싱크 가사를 띄우고 노치 알약은 그 위에 그대로 남아요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "이 기기의 지문 인식", systemImage: "touchid")
                SettingsInfoRow(
                    label: "Touch ID",
                    value: locks.biometricAvailable
                        ? "사용 가능 — 오른쪽에 Apple Duo풍 지문 스캔 펄스를 띄워요"
                        : "사용 안 함 — 오른쪽에 @ # $ % ^ & ! * 비밀번호 마스크 글리프가 흐르는 연출을 띄워요"
                )
                HStack(spacing: 8) {
                    SettingsButton(title: "다시 확인", systemImage: "arrow.clockwise") {
                        locks.refreshBiometric()
                    }
                    SettingsButton(title: "Touch ID 미리보기", systemImage: "touchid", prominent: true) {
                        actions.previewBiometric(.touchID)
                    }
                    SettingsButton(title: "비밀번호 미리보기", systemImage: "asterisk") {
                        actions.previewBiometric(.password)
                    }
                    Spacer()
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "연출 순서", systemImage: "sparkles")
                SettingsInfoRow(label: "잠금 중", value: "왼쪽 lock.fill · 오른쪽 지문 스캔 펄스(또는 비밀번호 마스크 글리프)")
                SettingsInfoRow(label: "잠금 해제", value: "lock.open.fill로 전환 + 다이나믹 아일랜드식 스케일 바운스 + 퍼지는 글로우 링")
                SettingsInfoRow(label: "마무리", value: "민트빛 checkmark.circle.fill 플래시 → 부드럽게 접혀서 평소 노치로 복귀")
            }

            SettingsCard {
                SettingsCardTitle(title: "솔직한 안내", systemImage: "info.circle.fill")
                SettingsNoteText("실제 잠금 화면에서는 jonnyoo/glance와 같은 방식으로 비공개 SkyLight(WindowServer) space를 알림 센터 잠금 화면 레벨(400)로 만들어 그 위에 노치 창을 올려요(dlopen 동적 로드라 실패해도 조용히 일반 창으로 폴백). 화면 잠금 이벤트는 com.apple.screenIsLocked/screenIsUnlocked 분산 알림과 CoreGraphics 세션 상태로 확인하고, 잠금 해제 즉시 space에서 분리해요.")
            }
        }
    }
}

// MARK: - 배경화면

struct WallpaperSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var wallpaper: WallpaperSyncController
    @ObservedObject var liveWallpaper: LiveLyricsWallpaperController
    @ObservedObject var edgeGlow: EdgeGlowController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsCardTitle(title: "정적 앨범 아트 배경화면", systemImage: "photo.on.rectangle.angled")
                SettingsToggleRow(
                    title: "앨범 아트 앰비언트 배경화면 (기본 꺼짐)",
                    subtitle: "노래가 바뀌면 앨범 표지를 화면에 꽉 차게(100% full-bleed) 블러·채도·대비 보정하고 어두운 앰비언트 스크림을 입혀 바탕화면에 적용해요. 처음 켤 때 원래 배경화면을 기억해 두었다가, 끄거나 앱을 종료하면 그대로 되돌려 놓아요.",
                    isOn: $settings.wallpaperSync
                )
                HStack(spacing: 8) {
                    Circle()
                        .fill(wallpaper.isActive ? Color.syncMint : Color.white.opacity(0.3))
                        .frame(width: 7, height: 7)
                    Text(wallpaper.statusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Spacer()
                }
                HStack(spacing: 8) {
                    SettingsButton(title: "지금 원래 배경화면으로 복원", systemImage: "arrow.uturn.backward", enabled: wallpaper.isActive) {
                        wallpaper.restoreOriginal()
                    }
                    Spacer()
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "라이브 가사 바탕화면", systemImage: "text.quote")
                SettingsToggleRow(
                    title: "라이브 가사 바탕화면 (기본 꺼짐)",
                    subtitle: "바탕화면 바로 위에 전체 화면 창을 깔아 왼쪽엔 큰 앨범 표지·곡 정보, 오른쪽엔 Apple Music 풀스크린 스타일의 실시간 싱크 가사를 띄워요. 다른 앱 창과 데스크톱 아이콘은 그대로 위에 있어 클릭도 정상이고, 잠금 중에는 자동으로 숨겨요.",
                    isOn: $settings.liveLyricsWallpaper
                )
                HStack(spacing: 8) {
                    Circle()
                        .fill(liveWallpaper.isActive ? Color.syncMint : Color.white.opacity(0.3))
                        .frame(width: 7, height: 7)
                    Text(liveWallpaper.statusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Spacer()
                }
                Picker("", selection: $settings.wallpaperBackgroundStyle) {
                    ForEach(WallpaperBackgroundStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                SettingsNoteText(settings.wallpaperBackgroundStyle.detail)
                if settings.wallpaperBackgroundStyle == .fluidMesh {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("색 메시 색감")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                        Picker("", selection: $settings.wallpaperMeshRichness) {
                            ForEach(WallpaperMeshRichness.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        SettingsNoteText(settings.wallpaperMeshRichness.detail)
                    }
                }
                SettingsToggleRow(
                    title: "흐르는 색 메시 움직임 (기본 켜짐)",
                    subtitle: "앨범 표지에서 뽑은 5가지 색(대표색 · 위 · 아래 · 왼쪽 · 오른쪽)이 큰 물방울처럼 천천히 소용돌이치며 뒤섞여 흐르는 색 메시 배경이에요. 끄면 지금 색 배치 그대로 멈춰요(정적).",
                    isOn: $settings.wallpaperMotionEnabled
                )
                SettingsToggleRow(
                    title: "물방울 파문 (기본 켜짐)",
                    subtitle: "저음(킥 · 베이스)이 올라올 때마다 앨범 표지 테두리에서 은은한 물방울 파문 링이 바깥으로 퍼지며 부드럽게 사라져요. v2.6.5부터는 화면 전체를 다시 그리던 Metal 왜곡 대신 순수 CoreAnimation 경량 링으로 그려 배경이 훨씬 부드러워요.",
                    isOn: $settings.wallpaperRippleEnabled
                )
                WallpaperRippleStrengthSlider(settings: settings)
                SettingsNoteText("라이브 가사 바탕화면은 원래 바탕화면 설정을 바꾸지 않아요(별도 창만 띄움). 정적 앨범 아트 배경화면과 따로 켜고 끌 수 있고, 끄거나 앱을 종료하면 창이 바로 사라져 원래 바탕화면이 그대로 보여요. 배터리 절약: 바탕화면이 다른 앱 창에 완전히 가려지면 색 메시·파문 애니메이션을 0 fps로 멈추고, 일시정지·잠금·화면 잠자기 중에도 멈춰요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "엣지 라이트 (오디오 반응 · 기본 꺼짐)", systemImage: "light.max")
                SettingsToggleRow(
                    title: "화면 가장자리 엣지 라이트",
                    subtitle: "화면 네 변에서 안쪽으로 스며드는 부드러운 빛이 실시간 음악 에너지(서브베이스·전체 음량)에 맞춰 밝아지고, 회전하는 색 스윕이 빨라지거나 느려져요. 하드한 선 없이 빛으로만 번지고, 기본값에서는 배경화면 위(모든 앱 창 뒤)에만 살아요. 클릭 통과 창이라 다른 앱 조작을 막지 않아요.",
                    isOn: $settings.edgeGlowEnabled
                )
                // v2.7.0 — 엣지 스타일: 기본(사방 은은한 빛) / 유성 체이스(시작점→끝부분, 소리에 맞춰 빨라졌다 느려짐).
                Picker("", selection: $settings.edgeGlowStyle) {
                    ForEach(EdgeGlowStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                SettingsNoteText(settings.edgeGlowStyle.detail)
                Picker("", selection: $settings.edgeGlowColorMode) {
                    ForEach(SpectrumColorMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if settings.edgeGlowColorMode == .custom {
                    EdgeGlowCustomColorRow(settings: settings)
                } else {
                    SettingsNoteText("앨범 표지 색 자동 — 지금 표지에서 뽑은 두 색이 위→아래 그라데이션으로 엣지에 흘러요. 표지가 바뀌면 엣지 색도 바로 따라 바뀌어요.")
                }
                EdgeGlowAdjustSliders(settings: settings)
                SettingsToggleRow(
                    title: "노치 둘레에도 빛 표시",
                    subtitle: "기본은 꺼짐 — 엣지 라이트가 배경화면 위에만 살고 어떤 앱 창 위에도 뜨지 않아요. 켜면 노치 알약 둘레에도 음악에 맞춰 부드러운 빛이 번져요.",
                    isOn: $settings.edgeGlowShowOnNotch
                )
                HStack(spacing: 8) {
                    Circle()
                        .fill(edgeGlow.isActive ? Color.syncMint : Color.white.opacity(0.3))
                        .frame(width: 7, height: 7)
                    Text(edgeGlow.statusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Spacer()
                }
                SettingsNoteText("라이브 가사 바탕화면과 함께 켜거나 따로 켤 수 있어요. 잠금 중·화면 잠자기 중에는 자동으로 숨겨요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "바탕화면 & 잠금화면", systemImage: "lock.display")
                SettingsInfoRow(label: "정적 배경화면", value: "NSWorkspace.setDesktopImageURL로 바로 바뀌어요. 화면마다 원래 배경화면 URL을 안정적인 디스플레이 UUID로 기억해 둬요.")
                SettingsInfoRow(label: "라이브 가사 창", value: "배경화면 바로 위·데스크톱 아이콘 바로 아래 레벨의 클릭 통과 창이라 아이콘과 앱 창을 가리지 않아요. 가사 줄이 바뀔 때만 다시 그려 CPU를 적게 써요.")
                SettingsInfoRow(label: "엣지 라이트", value: "화면 네 변의 빛은 배경화면 레벨(desktopWindow + 2)의 클릭 통과 창에 그려 일반 앱 창 뒤·배경화면 위에만 살아요(앱 창 위에는 뜨지 않아요). 노치 알약 둘레 랩 글로우는 기본 꺼짐이고, 설정에서 직접 켰을 때만 노치 패널 안에 부드럽게 번져요.")
                SettingsInfoRow(label: "잠금화면", value: "macOS는 잠금화면 배경도 보통 같은 바탕화면 이미지를 따라가요. 라이브 가사 창·엣지 창은 잠금 중·화면 잠자기 중에는 숨겨요.")
                SettingsNoteText("생성된 이미지는 ~/Library/Caches/SyncNotch/wallpapers/에만 쓰이고 오래된 파일은 자동으로 지워요.")
            }
        }
    }
}

// MARK: - 일반

struct GeneralSectionView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var login: LaunchAtLoginManager
    @ObservedObject var keyboardClean: KeyboardCleanController
    @ObservedObject var updates: UpdateManager
    let actions: SettingsActions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            updateCard

            SettingsCard {
                SettingsCardTitle(title: "로그인 시 자동 실행", systemImage: "power.circle.fill")
                SettingsToggleRow(
                    title: "로그인 시 자동 실행",
                    subtitle: nil,
                    isOn: Binding(
                        get: { login.isEnabled },
                        set: { login.setEnabled($0) }
                    )
                )
                HStack(spacing: 8) {
                    Circle()
                        .fill(login.isEnabled ? Color.syncMint : Color.white.opacity(0.3))
                        .frame(width: 7, height: 7)
                    Text(login.statusDescription)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                if let note = login.statusNote {
                    SettingsNoteText("✓ \(note)")
                }
                HStack(spacing: 8) {
                    if login.needsApproval {
                        SettingsButton(title: "로그인 항목 설정 열기", systemImage: "gearshape", prominent: true) {
                            login.openLoginItemsSettings()
                        }
                    }
                    SettingsButton(title: "상태 새로고침", systemImage: "arrow.clockwise") {
                        login.refresh()
                    }
                    Spacer()
                }
                SettingsNoteText("SMAppService.mainApp(macOS 13+)으로 시스템 로그인 항목 등록을 먼저 시도하고, 서명 없는 ad-hoc 빌드에서 macOS가 거부하거나 승인 대기로 끝나면 ~/Library/LaunchAgents/com.chojab.syncnotch.plist 방식으로 자동 등록해요. 앱을 /Applications 폴더에 두면 가장 안정적이에요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "노치 & 메뉴 막대", systemImage: "menubar.rectangle")
                SettingsToggleRow(title: "메뉴 막대 아이콘 표시", subtitle: "기본은 꺼짐 — SyncNotch는 Dock과 이 설정 창이 있는 일반 앱으로 동작해요. 켜면 메뉴 막대에서도 빠르게 켜고 끌 수 있어요.", isOn: $settings.menuBarIcon)
                SettingsToggleRow(title: "노치 표시", subtitle: "맥북 노치 앱 자체를 보여 주거나 완전히 숨겨요.", isOn: $settings.showNotch)
                SettingsToggleRow(title: "호버하면 펼치기", subtitle: "노치에 마우스를 올리면 다이나믹 아일랜드처럼 펼쳐져요.", isOn: $settings.expandOnHover)
                // v2.5.5 — 키보드 입력 소스(한/영) 전환을 노치에 잠깐 표시 (권한 0 · Carbon TIS)
                SettingsToggleRow(
                    title: "키보드 입력 소스(한/영) 표시 (기본 켜짐)",
                    subtitle: "한/영 키로 입력 소스를 바꾸면 노치 알약이 약 1.1초 동안 노치 높이 그대로 넓어져, 왼쪽엔 하늘빛 지구본(globe) · 오른쪽엔 짧은 이름(두벌 · ABC)을 보여 줘요. 권한이 전혀 필요 없고, 앱을 켤 때의 첫 이벤트는 무시하고 실제로 바뀔 때만 반짝여요.",
                    isOn: $settings.showInputSourceIndicator
                )
                // v2.5.2 — 노치 상단 이음새: 부드러운 역라운드(기본) ↔ 기존 직각
                VStack(alignment: .leading, spacing: 8) {
                    Text("노치 상단 이음새")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Picker("", selection: $settings.notchTopCornerStyle) {
                        ForEach(NotchTopCornerStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    SettingsNoteText(settings.notchTopCornerStyle.detail)
                }
            }

            // v2.5.4 — 강한 트랙패드 햅틱 (MultitouchSupport Force Touch 액추에이터)
            // v2.6.0 — 2~4ms 단발 임펄스의 짧고 또렷한 클릭 · 기본 0.45 · 범위 0.15…0.85
            SettingsCard {
                SettingsCardTitle(title: "트랙패드 햅틱", systemImage: "hand.tap.fill")
                SettingsToggleRow(
                    title: "강한 햅틱 (짧고 또렷한 2~4ms 클릭)",
                    subtitle: "노치에 마우스를 올릴 때·세게 클릭할 때·진행 막대 감도가 바뀔 때 트랙패드 액추에이터를 2~4ms 단발 임펄스로 한 번 톡 울려요. 끄면 순정 촉각(.alignment)으로 돌아가요.",
                    isOn: $settings.strongHapticsEnabled
                )
                HapticStrengthSlider(settings: settings)
                HStack(spacing: 8) {
                    SettingsButton(title: "햅틱 테스트", systemImage: "hand.tap.fill", prominent: true) {
                        // 호버(0.85×) → 잠시 뒤 포스 클릭(1.0×)을 바로 느껴 본다.
                        StrongHapticEngine.shared.thump(kind: .hover)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            StrongHapticEngine.shared.thump(kind: .forceClick)
                        }
                    }
                    Spacer()
                }
                SettingsNoteText("v2.6.0 — 12~18ms 사인파 묶음이 ‘드르륵’ 소리로 들리던 것을 2~4ms 단발 임펄스로 바꿨어요: 호버 0.85×·3ms · 미세 틱 0.70×·2ms · 포스 클릭 1.0×·4ms. 기본 세기는 0.45이고 슬라이더·저장 범위는 0.15…0.85예요(예전 기본값 1.0은 자동으로 0.45로 이전). 모터 출력은 항상 0.85 이하로 클램프되고, Force Touch 트랙패드가 없거나 액추에이터를 열지 못하면 자동으로 순정 촉각(.alignment)으로 대체해요.")
            }

            // v2.4.3 — 노치 세게 클릭(Force Click) 동작 선택
            SettingsCard {
                SettingsCardTitle(title: "노치 세게 클릭 (Force Click)", systemImage: "hand.tap.fill")
                Picker("", selection: $settings.notchForceClickAction) {
                    ForEach(NotchForceClickAction.allCases) { action in
                        Text(action.label).tag(action)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                SettingsNoteText(settings.notchForceClickAction.detail)
                SettingsNoteText("트랙패드에서 노치 알약(또는 펼친 카드) 위를 세게 누르면 압력 단계가 1 → 2로 넘어가는 순간 한 번만 촉각 틱(.generic)과 함께 위 동작을 실행해요. 펼친 노치·잠금화면 카드의 진행 막대 위에서 세게 누르면 이 동작 대신 0.25× 정밀 미세 탐색(‘정밀 0.25×’)으로 전환돼요.")
            }

            SettingsCard {
                SettingsCardTitle(title: "키보드 청소 잠금", systemImage: "keyboard")
                SettingsNoteText("전체 화면 어두운 오버레이로 키보드 입력을 막아요. 해제는 버튼 1.6초 길게 누르기, Esc 1.5초 길게 누르기, 또는 Cmd+⌥+Esc(항상 허용).")
                HStack(spacing: 8) {
                    Circle()
                        .fill(keyboardClean.accessibilityTrusted ? Color.syncMint : Color.orange.opacity(0.85))
                        .frame(width: 7, height: 7)
                    Text(keyboardClean.accessibilityTrusted ? "손쉬운 사용 권한 있음 — 완전 잠금(Cmd+Tab 등 단축키까지 차단) 사용 가능" : "손쉬운 사용 권한 없음 — 맨 키 입력만 차단 (오버레이 키 윈도우 방식)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                HStack(spacing: 8) {
                    SettingsButton(title: "키보드 청소 잠금 시작", systemImage: "keyboard", prominent: true) {
                        actions.startKeyboardClean()
                    }
                    if !keyboardClean.accessibilityTrusted {
                        SettingsButton(title: "권한 요청", systemImage: "hand.raised.fill") {
                            keyboardClean.requestAccessibility()
                        }
                        SettingsButton(title: "설정 열기", systemImage: "gearshape") {
                            keyboardClean.openAccessibilitySettings()
                        }
                    }
                    Spacer()
                }
            }

            SettingsCard {
                SettingsCardTitle(title: "앱", systemImage: "info.circle.fill")
                SettingsInfoRow(label: "버전", value: "\(Constants.appVersion) · \(Constants.bundleIdentifier)")
                SettingsInfoRow(label: "데이터", value: "~/.syncnotch/ (가사·표지 캐시, 로그)")
                SettingsInfoRow(label: "만든 사람", value: "준우 · SyncNotch")
                HStack(spacing: 8) {
                    SettingsButton(title: "SyncNotch 종료", systemImage: "power") {
                        actions.quit()
                    }
                    Spacer()
                }
            }
        }
    }
    // MARK: - v2.3 인앱 업데이트 카드

    private var updateCard: some View {
        SettingsCard {
            SettingsCardTitle(title: "앱 업데이트", systemImage: "arrow.down.circle.fill")
            SettingsToggleRow(title: "앱을 켤 때 새 버전 자동 확인",
                              subtitle: "GitHub Releases(chojab0/SyncNotch)의 최신 릴리스를 조용히 한 번 확인해 새 버전이 있으면 여기에 알려 줘요.",
                              isOn: $settings.autoCheckUpdates)
            HStack(spacing: 8) {
                Circle()
                    .fill(updates.hasUpdate ? Color.syncMint : (updates.isBusy ? Color.orange : Color.white.opacity(0.3)))
                    .frame(width: 7, height: 7)
                Text(updates.statusText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                SettingsButton(title: "지금 확인", systemImage: "arrow.clockwise", enabled: !updates.isBusy) {
                    Task { @MainActor in await updates.check(manual: true) }
                }
            }

            switch updates.phase {
            case .available:
                if let release = updates.release {
                    updateBanner(release)
                }
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Color.syncMint)
                    Text("내려받는 중… \(Int((progress * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                }
            case .extracting:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("압축을 푸는 중…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                }
            case .installing:
                Text("업데이트를 설치하는 중… 잠시 뒤 앱이 새 버전으로 다시 열려요.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.syncMint)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let message):
                Text(message)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.orange.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
            default:
                EmptyView()
            }

            SettingsNoteText("'지금 업데이트'를 누르면 릴리스의 SyncNotch.zip을 ~/Library/Caches/SyncNotch/updates/에 내려받아 /usr/bin/ditto로 풀고, 앱이 종료된 뒤 지금 앱 위치의 SyncNotch.app을 새 버전으로 바꿔 xattr -cr 후 다시 열어요. 앱이 /Applications처럼 쓸 수 있는 폴더에 있어야 하고, 다운로드·네트워크·권한 오류는 여기에 그대로 표시해요.")
            SettingsNoteText("v2.5.2 — 키체인에 코드 서명 인증서 'SyncNotch Local'이 있으면 새 버전을 설치한 직후 자동으로 그 인증서로 다시 서명해요. 서명이 업데이트마다 같아져 화면 및 시스템 오디오 녹음·전체 디스크 접근 권한(TCC)이 초기화되지 않아요. 인증서가 없으면 아무 팝업 없이 받은 그대로(ad-hoc) 열어요.")
        }
    }

    private func updateBanner(_ release: UpdateRelease) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.syncMint)
                Text(release.tag)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.syncMint)
                Text(release.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                Spacer()
                if let size = release.zipSize {
                    Text(String(format: "%.1fMB", Double(size) / 1_048_576.0))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            Text(release.notesSnippet)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(4)
            HStack(spacing: 8) {
                SettingsButton(title: "지금 업데이트", systemImage: "arrow.down.circle.fill", prominent: true) {
                    updates.installUpdate()
                }
                SettingsButton(title: "GitHub 릴리스 열기", systemImage: "safari") {
                    if let url = URL(string: release.htmlURL) { NSWorkspace.shared.open(url) }
                }
                Spacer()
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.syncMint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.syncMint.opacity(0.28), lineWidth: 1)
        )
    }
}

/// 엣지 라이트 직접 지정 색 — 프리셋 스와치 + ColorPicker (스펙트럼 직접 지정 색과 같은 팔레트를 쓴다).
struct EdgeGlowCustomColorRow: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(NotchPalette.presetSwatches.enumerated()), id: \.offset) { pair in
                let swatch = pair.element
                let hexString = String(format: "%02X%02X%02X", (swatch.hex >> 16) & 0xFF, (swatch.hex >> 8) & 0xFF, swatch.hex & 0xFF)
                Button {
                    settings.selectSwatch(swatch.hex)
                } label: {
                    Circle()
                        .fill(Color(hexValue: swatch.hex))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(settings.customColorHex.uppercased() == hexString ? 0.95 : 0.15), lineWidth: settings.customColorHex.uppercased() == hexString ? 2.5 : 1)
                        )
                }
                .buttonStyle(.plain)
                .help(swatch.name)
            }
            Spacer()
            ColorPicker("직접 고르기", selection: Binding(get: { settings.customColor }, set: { settings.setCustomColor($0) }), supportsOpacity: false)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}

/// 햅틱 세기 슬라이더 (v2.6.0 — 0.15…0.85, 기본 0.45, 상한 0.85 고정).
struct HapticStrengthSlider: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        HStack(spacing: 10) {
            Text("햅틱 강도")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 78, alignment: .leading)
            Slider(value: $settings.hapticStrength, in: StrongHapticEngine.minStrength...StrongHapticEngine.maxStrength, step: 0.05)
                .controlSize(.small)
                .tint(Color.syncMint)
            Text(String(format: "%.2fx", settings.hapticStrength))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 46, alignment: .trailing)
            SettingsButton(title: "기본 0.45", systemImage: "arrow.uturn.backward", enabled: abs(settings.hapticStrength - StrongHapticEngine.defaultStrength) > 0.001) {
                settings.hapticStrength = StrongHapticEngine.defaultStrength
            }
        }
        .opacity(settings.strongHapticsEnabled ? 1 : 0.45)
    }
}

// MARK: - v2.6.1 잠금화면 카드 드래그 위치 + 자석 중앙 스냅

/// 설정 → 잠금화면: **16:10 미니 잠금화면 미리보기** 위에서 리퀴드 글래스 카드를 손가락으로 직접 끌어 위치를 정한다.
/// - 좌우·위아래 어디로든 드래그(12:50 바로 아래 높이까지), 처음 드래그하는 순간 `useCustomLockCardPosition`이 자동으로 켜져
///   실제 잠금 화면 카드도 그 좌표에 그대로 그려진다.
/// - **자석 중앙 스냅**: 가로 `x = 0.5` 또는 세로 `y = 0.5`에서 ±0.025 안으로 들어오면 딱 `0.5`에 붙고,
///   1pt 청록/부루(#0A84FF) 안내선이 반짝이며 강한 햅틱(`.scrubTick`)이 **한 번** 울린다.
struct LockCardCustomPositionEditor: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine

    /// v2.6.3 — 드래그 시작 시 "포인터가 카드 중심에서 얼마나 떨어져 있었는지"(캔버스 좌표).
    /// 카드가 움직여도 같은 오프셋을 유지해 포인터에 1:1로 붙어 다닌다(피드백 루프 제거).
    @State private var grabOffset: CGSize = .zero
    @State private var dragging = false
    @State private var snappedX = false
    @State private var snappedY = false
    @State private var showGuideX = false
    @State private var showGuideY = false
    @State private var guideHoldX: DispatchWorkItem?
    @State private var guideHoldY: DispatchWorkItem?

    private static let aspect: CGFloat = 16.0 / 10.0
    private static let guideColor = Color(hexValue: 0x0A84FF)
    /// v2.6.3 — 고정된 16:10 미리보기 캔버스의 좌표 공간 이름. 카드 안이 아니라 이 좌표계로 드래그를 읽는다.
    private static let canvasSpace: String = "lockCardPreviewCanvas"
    /// v2.6.3 — 카드가 캔버스 가장자리에 닿지 않도록 남기는 안쪽 여유(pt).
    private static let edgeMargin: CGFloat = 5

    private var isResetDisabled: Bool {
        !settings.useCustomLockCardPosition
            && abs(settings.lockCardPosX - LockCardCustomPosition.defaultX) < 0.0005
            && abs(settings.lockCardPosY - LockCardCustomPosition.defaultY) < 0.0005
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("드래그로 위치 정하기")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Spacer(minLength: 8)
                Text(String(format: "X %.2f · Y %.2f", settings.lockCardPosX, settings.lockCardPosY))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
            previewCanvas
            HStack(spacing: 8) {
                SettingsNoteText(settings.useCustomLockCardPosition
                    ? "카드를 끌어 원하는 자리에 두세요. 가로·세로 중앙에서 ±8pt 안으로 오면 자석처럼 딱 중앙에 붙어요(안내선 + 햅틱 한 번)."
                    : "아직 기본 위치예요. 위 미리보기의 카드를 한 번이라도 끌면 그 자리가 실제 잠금 화면 카드 위치가 돼요.")
                Spacer(minLength: 4)
                SettingsButton(title: "위치 초기화", systemImage: "arrow.uturn.backward", enabled: !isResetDisabled) {
                    snappedX = false
                    snappedY = false
                    withAnimation(.easeOut(duration: 0.18)) {
                        showGuideX = false
                        showGuideY = false
                    }
                    settings.resetLockCardCustomPosition()
                }
            }
        }
    }

    // MARK: 16:10 캔버스

    /// 16:10 비율을 스스로 유지하는 캔버스 — `Color.clear`가 폭을 채우고 높이를 비율로 정한다.
    private var previewCanvas: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .aspectRatio(Self.aspect, contentMode: .fit)
            .overlay(
                GeometryReader { geo in
                    let size = geo.size
                    ZStack(alignment: .topLeading) {
                        wallpaper(size: size)
                        notchPill(size: size)
                        clockSilhouette(size: size)
                        passwordHint(size: size)

                        // 자석 중앙 안내선 — 1pt 시안/부루 글로우
                        if showGuideX {
                            Rectangle()
                                .fill(Self.guideColor)
                                .frame(width: 1, height: size.height)
                                .shadow(color: Self.guideColor.opacity(0.95), radius: 5)
                                .position(x: size.width * 0.5, y: size.height / 2)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                        if showGuideY {
                            Rectangle()
                                .fill(Self.guideColor)
                                .frame(width: size.width, height: 1)
                                .shadow(color: Self.guideColor.opacity(0.95), radius: 5)
                                .position(x: size.width / 2, y: size.height * 0.5)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }

                        miniCard(size: size)
                            .frame(width: cardWidth(size), height: cardHeight(size))
                            .scaleEffect(dragging ? 1.035 : 1.0)
                            .shadow(color: Color.black.opacity(dragging ? 0.42 : 0.28),
                                    radius: dragging ? 14 : 8, x: 0, y: dragging ? 8 : 4)
                            .gesture(dragGesture(size: size))
                            .animation(.easeOut(duration: 0.12), value: dragging)
                            .position(x: size.width * CGFloat(settings.lockCardPosX),
                                      y: size.height * CGFloat(settings.lockCardPosY))
                    }
                    .frame(width: size.width, height: size.height)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            // v2.6.3 — 움직이지 않는 16:10 캔버스가 기준 좌표계. 카드 드래그는 이 좌표계로 읽는다.
            .coordinateSpace(.named(Self.canvasSpace))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 8)
    }

    private func cardWidth(_ size: CGSize) -> CGFloat {
        // 실제 비율: 1512pt 화면에서 카드 412pt → 화면 폭의 약 27%.
        size.width * 0.2725
    }

    private func cardHeight(_ size: CGSize) -> CGFloat {
        cardWidth(size) * (LockCardLayout.height / LockCardLayout.width)
    }

    // MARK: 미니 잠금화면 배경

    private func wallpaper(size: CGSize) -> some View {
        ZStack {
            LinearGradient(colors: [Color(hexValue: 0x8FD3FF), Color(hexValue: 0x3D7DFF), Color(hexValue: 0x1B2A8F), Color(hexValue: 0x120B3F)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
            RadialGradient(colors: [Color(hexValue: 0xFFE9A8).opacity(0.55), Color.clear],
                           center: UnitPoint(x: 0.08, y: 0.22), startRadius: 2, endRadius: size.width * 0.42)
            RadialGradient(colors: [Color(hexValue: 0x63C8FF).opacity(0.55), Color.clear],
                           center: UnitPoint(x: 0.78, y: 0.48), startRadius: 2, endRadius: size.width * 0.55)
            LinearGradient(colors: [Color.black.opacity(0.0), Color.black.opacity(0.28)],
                           startPoint: .center, endPoint: .bottom)
        }
        .frame(width: size.width, height: size.height)
    }

    private func notchPill(size: CGSize) -> some View {
        let w = size.width * 0.108
        let h = size.height * 0.040
        return UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: h * 0.42,
                                      bottomTrailingRadius: h * 0.42, topTrailingRadius: 0,
                                      style: .continuous)
            .fill(Color.black)
            .frame(width: w, height: h)
            .position(x: size.width / 2, y: h / 2)
            .allowsHitTesting(false)
    }

    private func clockSilhouette(size: CGSize) -> some View {
        VStack(spacing: max(1, size.height * 0.012)) {
            Text("1월 2일 (토)")
                .font(.system(size: max(6, size.width * 0.018), weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))
            Text("12:50")
                .font(.system(size: max(16, size.width * 0.075), weight: .bold))
                .foregroundStyle(.white.opacity(0.62))
        }
        .position(x: size.width / 2, y: size.height * 0.17)
        .allowsHitTesting(false)
    }

    private func passwordHint(size: CGSize) -> some View {
        VStack(spacing: max(2, size.height * 0.008)) {
            Circle()
                .fill(Color.white.opacity(0.22))
                .frame(width: max(8, size.width * 0.03), height: max(8, size.width * 0.03))
            Text("Touch ID 또는 암호 입력")
                .font(.system(size: max(5.5, size.width * 0.016), weight: .medium))
                .foregroundStyle(.white.opacity(0.42))
        }
        .position(x: size.width / 2, y: size.height * 0.92)
        .allowsHitTesting(false)
    }

    // MARK: 미니 리퀴드 글래스 카드

    private func miniCard(size: CGSize) -> some View {
        let w = cardWidth(size)
        let h = cardHeight(size)
        let artSide = h * 0.40
        let corner = h * 0.15
        return VStack(alignment: .leading, spacing: h * 0.09) {
            HStack(spacing: w * 0.035) {
                miniArtwork(side: artSide, corner: artSide * 0.22)
                VStack(alignment: .leading, spacing: h * 0.016) {
                    Text(engine.hasTrack ? engine.displayTitle : "첫사랑은 안녕히")
                        .font(.system(size: max(6, h * 0.115), weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.96))
                        .lineLimit(1)
                    Text(engine.hasTrack ? engine.displayArtist : "잔나비")
                        .font(.system(size: max(5.5, h * 0.095), weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            // 진행 막대 + 시간 실루엣
            HStack(spacing: w * 0.025) {
                Text("0:23")
                    .font(.system(size: max(4.5, h * 0.072), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.66))
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.24))
                    .frame(height: max(1.5, h * 0.032))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.78))
                                .frame(width: max(2, g.size.width * 0.36))
                        }
                    }
                    .frame(height: max(1.5, h * 0.032))
                Text("-2:42")
                    .font(.system(size: max(4.5, h * 0.072), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.66))
            }
            // 미니 컨트롤 (◀◀  ❚❚  ▶▶)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Image(systemName: "backward.fill")
                    .font(.system(size: max(6, h * 0.115), weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.95))
                Spacer(minLength: 0)
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: max(7, h * 0.15), weight: .bold))
                    .foregroundStyle(Color.white)
                Spacer(minLength: 0)
                Image(systemName: "forward.fill")
                    .font(.system(size: max(6, h * 0.115), weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.95))
                Spacer(minLength: 0)
            }
            .frame(height: h * 0.19)
        }
        .padding(.horizontal, w * 0.05)
        .padding(.vertical, h * 0.085)
        .frame(width: w, height: h, alignment: .top)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color.white.opacity(dragging ? 0.24 : 0.18))
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .opacity(0.55)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .stroke(Color.white.opacity(dragging ? 0.60 : 0.36), lineWidth: max(0.6, h * 0.012))
        )
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onHover { inside in
            if inside { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
        }
    }

    @ViewBuilder private func miniArtwork(side: CGFloat, corner: CGFloat) -> some View {
        if let art = engine.artwork {
            Image(nsImage: art)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        } else {
            ZStack {
                LinearGradient(colors: [Color(hexValue: 0xF5E56B), Color(hexValue: 0x5DBB63)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: max(6, side * 0.42), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
    }

    // MARK: 드래그 + 자석 스냅 (v2.6.3 — 고정 캔버스 좌표계 · 그랩 오프셋 · 1:1 추적)

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.canvasSpace))
            .onChanged { value in
                let cw = cardWidth(size)
                let ch = cardHeight(size)
                // 카드가 잘리지 않게: 중심은 캔버스 안쪽 [반 카드 + 여유, 캔버스 - 반 카드 - 여유] 범위로만 움직인다.
                let minCX = cw / 2 + Self.edgeMargin
                let maxCX = max(minCX, size.width - cw / 2 - Self.edgeMargin)
                let minCY = ch / 2 + Self.edgeMargin
                let maxCY = max(minCY, size.height - ch / 2 - Self.edgeMargin)

                if !dragging {
                    // 드래그 시작: 포인터가 카드 중심에서 얼마나 떨어진 곳을 잡았는지(고정 캔버스 좌표)를 한 번만 기록.
                    let center = CGPoint(x: size.width * CGFloat(settings.lockCardPosX),
                                         y: size.height * CGFloat(settings.lockCardPosY))
                    grabOffset = CGSize(width: value.startLocation.x - center.x,
                                        height: value.startLocation.y - center.y)
                    dragging = true
                    NSCursor.closedHand.set()
                }

                // 포인터 - 잡은 오프셋 = 카드 중심이 있어야 할 자리(캔버스 좌표).
                let rawX = value.location.x - grabOffset.width
                let rawY = value.location.y - grabOffset.height
                let centerX = min(maxCX, max(minCX, rawX))
                let centerY = min(maxCY, max(minCY, rawY))

                var nx = Double(centerX / max(size.width, 1))
                var ny = Double(centerY / max(size.height, 1))
                nx = min(LockCardCustomPosition.maxX, max(LockCardCustomPosition.minX, nx))
                ny = min(LockCardCustomPosition.maxY, max(LockCardCustomPosition.minY, ny))

                let wasX = snappedX
                let wasY = snappedY
                let inX = abs(nx - LockCardCustomPosition.center) <= LockCardCustomPosition.snapRadius
                let inY = abs(ny - LockCardCustomPosition.center) <= LockCardCustomPosition.snapRadius
                if inX { nx = LockCardCustomPosition.center }
                if inY { ny = LockCardCustomPosition.center }
                snappedX = inX
                snappedY = inY
                // 자석 구역에 **새로 들어온** 순간 딱 한 번 부드러운 틱 햅틱.
                if (inX && !wasX) || (inY && !wasY) {
                    StrongHapticEngine.shared.thump(kind: .scrubTick)
                }

                // 처음 드래그하는 순간 사용자 지정 위치 사용을 자동으로 켜고, 실제 잠금 카드도 그 자리에.
                // v2.6.3 — 드래그 중에는 애니메이션 없이 값을 바로 반영해 포인터에 지연 없이 따라붙게 한다.
                if !settings.useCustomLockCardPosition { settings.useCustomLockCardPosition = true }
                if settings.lockCardPosX != nx { settings.lockCardPosX = nx }
                if settings.lockCardPosY != ny { settings.lockCardPosY = ny }

                withAnimation(.easeOut(duration: 0.10)) {
                    showGuideX = inX
                    showGuideY = inY
                }
            }
            .onEnded { _ in
                dragging = false
                grabOffset = .zero
                NSCursor.arrow.set()
                // 안내선은 스냅된 상태에서 잠깐 더 머물다 부드럽게 사라진다.
                holdGuidesAfterRelease()
            }
    }

    private func holdGuidesAfterRelease() {
        guideHoldX?.cancel()
        guideHoldY?.cancel()
        if showGuideX {
            let work = DispatchWorkItem {
                withAnimation(.easeOut(duration: 0.28)) { showGuideX = false }
            }
            guideHoldX = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.70, execute: work)
        }
        if showGuideY {
            let work = DispatchWorkItem {
                withAnimation(.easeOut(duration: 0.28)) { showGuideY = false }
            }
            guideHoldY = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.70, execute: work)
        }
    }
}

/// 잠금화면 재생 카드 아래 여유 슬라이더 (v2.4.2 — 24…240pt, 기본 64pt).
struct LockCardBottomOffsetSlider: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        HStack(spacing: 10) {
            Text("아래 여유")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 78, alignment: .leading)
            Slider(value: $settings.lockScreenCardBottomOffset, in: 24...240, step: 1)
                .controlSize(.small)
                .tint(Color.syncMint)
            Text(String(format: "%.0fpt", settings.lockScreenCardBottomOffset))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 46, alignment: .trailing)
            SettingsButton(title: "기본 64pt", systemImage: "arrow.uturn.backward", enabled: abs(settings.lockScreenCardBottomOffset - 64) > 0.5) {
                settings.lockScreenCardBottomOffset = 64
            }
        }
    }
}

/// 라이브 가사 바탕화면 물결 왜곡 강도 슬라이더 (v2.4.0 — 0.2…2.0x, 기본 1.2x).
struct WallpaperRippleStrengthSlider: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        HStack(spacing: 10) {
            Text("물결 강도")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 78, alignment: .leading)
            Slider(value: $settings.wallpaperRippleStrength, in: 0.2...2.0)
                .controlSize(.small)
                .tint(Color.syncMint)
            Text(String(format: "%.2fx", settings.wallpaperRippleStrength))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 46, alignment: .trailing)
            SettingsButton(title: "기본 1.20x", systemImage: "arrow.uturn.backward", enabled: abs(settings.wallpaperRippleStrength - 1.2) > 0.001) {
                settings.wallpaperRippleStrength = 1.2
            }
        }
        .opacity(settings.wallpaperRippleEnabled ? 1 : 0.45)
    }
}

/// 엣지 라이트 조절 슬라이더 (v2.3): 두께 4…48pt · 강도 0.2…1.5x · 번짐 6…48pt.
struct EdgeGlowAdjustSliders: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sliderRow(title: "두께", value: $settings.edgeGlowThickness, range: 4...48, format: "%.0fpt")
            sliderRow(title: "강도 · 밝기", value: $settings.edgeGlowIntensity, range: 0.2...1.5, format: "%.2fx")
            sliderRow(title: "번짐", value: $settings.edgeGlowBlur, range: 6...48, format: "%.0fpt")
            HStack(spacing: 8) {
                SettingsButton(title: "기본값으로 (20pt · 1.00x · 20pt)", systemImage: "arrow.uturn.backward") {
                    settings.edgeGlowThickness = 20
                    settings.edgeGlowIntensity = 1.0
                    settings.edgeGlowBlur = 20
                }
                Spacer()
            }
        }
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 78, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
                .tint(Color.syncMint)
            Text(String(format: format, value.wrappedValue))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 54, alignment: .trailing)
        }
    }
}
