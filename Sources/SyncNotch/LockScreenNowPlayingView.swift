import SwiftUI
import AppKit
import QuartzCore
import Combine

/// 잠금화면 리퀴드 글래스 재생 카드 (v2.4.2 — 애플 iOS 26 정품 Liquid Glass · 4행 레이아웃) 레이아웃 상수.
/// 아이폰(iOS 26) 잠금화면 '지금 재생 중' 카드를 실측해 1:1 값으로 잡았다(폭 412pt · 높이 198pt · 모서리 28pt).
/// 컨트롤러의 SkyLight 창 프레임과 SwiftUI 카드 크기가 이 값을 함께 쓴다.
enum LockCardLayout {
    /// 카드 폭 (412pt).
    static let width: CGFloat = 412
    /// 카드 높이 — 표지 행 54 + 진행 줄 16 + 컨트롤 44 + 음량 18 + 여백(위 14 · 아래 17).
    static let height: CGFloat = 198
    /// 리퀴드 글래스 라운드 모서리 (.continuous).
    static let cornerRadius: CGFloat = 28
    /// 화면 아래에서 카드 아래 모서리까지의 여유 (56–68pt — 노치·시계·비밀번호 칸과 겹치지 않음).
    static let bottomMargin: CGFloat = 64
    /// 카드 위에 뜨는 싱크 가사 영역 높이(최대 2줄) · 카드와의 간격 (v2.6.5 — 10~12pt).
    static let lyricHeight: CGFloat = 42
    static let lyricGap: CGFloat = 11
    /// 창 가장자리의 투명 여유 — 창 그림자와 가사가 잘리지 않게.
    static let shadowPadding: CGFloat = 36

    // MARK: - 행 배치 (v2.4.2 · iOS 26 실측)
    /// 카드 좌우 안쪽 여백 — 표지·컨트롤 줄의 기준선.
    static let horizontalPadding: CGFloat = 14
    static let topPadding: CGFloat = 14
    static let bottomPadding: CGFloat = 17
    /// 표지 행(54) 아래 → 진행 줄까지.
    static let row1Gap: CGFloat = 14
    static let progressRowHeight: CGFloat = 16
    /// 진행 줄 → 컨트롤 줄까지.
    static let row2Gap: CGFloat = 10.8
    static let controlsRowHeight: CGFloat = 44
    /// 컨트롤 줄 → 음량 줄까지.
    static let row3Gap: CGFloat = 10.2
    static let volumeRowHeight: CGFloat = 18

    static let artworkSize: CGFloat = 54
    static let artworkCornerRadius: CGFloat = 11
    static let progressBarHeight: CGFloat = 7
    static let volumeBarHeight: CGFloat = 7

    /// v2.4.2: 카드를 왼쪽/오른쪽 아래에 둘 때 화면 가장자리에서 띄우는 가로 여백.
    static let sideMargin: CGFloat = 48

    static var windowWidth: CGFloat { width + shadowPadding * 2 }
    static var windowHeight: CGFloat { shadowPadding * 2 + lyricHeight + lyricGap + height }

    /// 화면 좌표(origin 아래-왼쪽) 기준 창 프레임.
    /// - `position`: 왼쪽 아래(`leading`) · 가운데 아래(`center`, 기본) · 오른쪽 아래(`trailing`)
    /// - `bottomOffset`: 화면 아래에서 카드 아래 모서리까지의 여유(기본 64pt — 설정에서 24…240pt로 조절)
    static func windowFrame(screenFrame: CGRect,
                            position: LockCardPosition = .center,
                            bottomOffset: CGFloat = LockCardLayout.bottomMargin) -> CGRect {
        let x: CGFloat
        switch position {
        case .center:
            x = screenFrame.midX - windowWidth / 2
        case .leading:
            // 카드 왼쪽 모서리가 화면 왼쪽 가장자리에서 sideMargin(48pt).
            x = screenFrame.minX + sideMargin - shadowPadding
        case .trailing:
            // 카드 오른쪽 모서리가 화면 오른쪽 가장자리에서 sideMargin(48pt).
            x = screenFrame.maxX - sideMargin - width - shadowPadding
        }
        return CGRect(x: x,
                      y: screenFrame.minY + bottomOffset - shadowPadding,
                      width: windowWidth,
                      height: windowHeight)
    }

    /// v2.6.1 — 설정 → 잠금화면 미리보기에서 드래그로 정한 사용자 지정 위치(정규화 0…1).
    /// - `posX`: 카드 중심의 가로 위치 (0 = 화면 왼쪽 끝, 1 = 오른쪽 끝)
    /// - `posY`: 카드 중심의 세로 위치 (0 = 화면 맨 위, 1 = 맨 아래 — 위에서 아래로 측정)
    /// - 카드가 화면 밖으로 잘리지 않도록 중심을 안전 범위(양쪽 sideMargin · 위아래 8pt)로 클램프한다.
    static func customWindowFrame(screenFrame: CGRect, posX: Double, posY: Double) -> CGRect {
        let nx = CGFloat(min(1.0, max(0.0, posX)))
        let ny = CGFloat(min(1.0, max(0.0, posY)))
        let minCenterX = screenFrame.minX + sideMargin + width / 2
        let maxCenterX = screenFrame.maxX - sideMargin - width / 2
        let rawCenterX = screenFrame.minX + nx * screenFrame.width
        let centerX: CGFloat = minCenterX <= maxCenterX ? min(max(rawCenterX, minCenterX), maxCenterX) : screenFrame.midX
        let minCenterY = screenFrame.minY + height / 2 + 8
        let maxCenterY = screenFrame.maxY - height / 2 - 8
        let rawCenterY = screenFrame.maxY - ny * screenFrame.height
        let centerY: CGFloat = minCenterY <= maxCenterY ? min(max(rawCenterY, minCenterY), maxCenterY) : screenFrame.midY
        return CGRect(x: centerX - windowWidth / 2,
                      y: centerY - height / 2 - shadowPadding,
                      width: windowWidth,
                      height: windowHeight)
    }
}

/// v2.6.1 — 잠금화면 재생 카드 사용자 지정 위치(드래그 + 자석 중앙 스냅) 범위.
enum LockCardCustomPosition {
    static let minX: Double = 0.08
    static let maxX: Double = 0.92
    static let minY: Double = 0.12
    static let maxY: Double = 0.88
    static let defaultX: Double = 0.5
    static let defaultY: Double = 0.76
    /// 중앙 스냅 자석 반경 — 중심 0.5에서 ±0.025 안으로 들어오면 딱 중앙에 붙는다(16:10 미리보기에서 ±8~11pt).
    static let snapRadius: Double = 0.025
    static let center: Double = 0.5
}

/// 카드 등장/퇴장 모션.
enum LockCardMotion {
    /// 잠금 · 미리보기 등장 — 살짝 탄성 있는 스프링.
    static let enter = Animation.spring(response: 0.44, dampingFraction: 0.80)
    /// 잠금 해제 — crisp fade-out (0.22초 뒤 창을 내리고 space에서 분리).
    static let exit = Animation.easeIn(duration: 0.22)
}

/// 잠금화면 리퀴드 글래스 Now Playing 카드 (v2.4.2 — 정품 Apple Liquid Glass · iOS 26 4행 레이아웃).
/// - macOS 26+ 에서는 진짜 Apple Liquid Glass API(`NSGlassEffectView` · v2.6.0: 순수 `.clear` 스타일)를 쓴다.
///   짙은 스크림·틴트 박스를 걷어내 배경화면 색이 유리를 통해 밝고 선명하게 굴절된다.
///   macOS 14~15 에서는 `NSVisualEffectView(.hudWindow)` 폴백(기존 룩)으로 내려간다.
/// - 행 1: 54pt 둥근 앨범 표지(cornerRadius 11) · 굵은 흰색 곡 제목 · 흰색 70% 가수 · 작은 흰색 6바 스펙트럼
/// - 행 2: 캡슐 진행 막대(드래그 탐색 가능) · 앞에 경과(`0:06`) · 뒤에 남은 시간(`-3:30`)
/// - 행 3: ★ · ◀◀ · ❚❚/▶(더 큰 가운데 컨트롤) · ▶▶ · AirPlay — `PlayerEngine` 명령에 바로 연결
/// - 행 4: 카드 안 음량 슬라이더 — `SystemControls`(CoreAudio) 시스템 음량에 실시간 연결 · 드래그 조절
/// - 카드 위: 설정이 켜져 있고 가사가 있으면 현재 구간 싱크 가사 한 줄(유리 바깥, 카드는 100% 순수하게).
struct LockScreenNowPlayingView: View {
    @ObservedObject var controller: LockScreenNowPlayingController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var spectrum: SpectrumEngine
    @ObservedObject var system: SystemControls
    /// v2.6.4 — 20fps 재생 위치 전용 클럭(PlayerEngine 전체 재계산 없이 진행 막대만 갱신).
    @ObservedObject var clock: PlaybackClock

    /// 진행 막대를 드래그하는 동안의 위치 비율(0…1) — nil이면 실제 재생 위치를 따른다.
    @State private var scrubFraction: CGFloat?
    /// 음량 막대를 드래그하는 동안의 값(0…1) — nil이면 시스템 음량을 따른다.
    @State private var volumeFraction: CGFloat?

    private var palette: NotchPalette {
        resolvedPalette(settings: settings, engine: engine)
    }

    /// 참고 화면처럼 카드 오른쪽 위 스펙트럼은 색 없이 은은한 흰색 6바.
    private static let whiteSpectrumPalette = NotchPalette(
        top: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        bottom: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        accent: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    )

    /// v2.6.5 — 카드 바로 위에 둥둥 뜨는 현재 가사 한 줄.
    /// 표시 조건: 설정 ON · 곡 있음 · 가사 있음 · **재생 중** · 전체 앨범 배경 아님 · 현재 줄 있음.
    private var floatingLyric: (index: Int, line: LyricLine, nextTime: Double)? {
        guard settings.lockScreenNowPlayingShowLyrics,
              engine.hasTrack, engine.isPlaying, !engine.lyrics.isEmpty,
              !controller.isFullArtExpanded,
              let idx = engine.currentLineIndex,
              idx >= 0, idx < engine.lyrics.count else { return nil }
        let line = engine.lyrics[idx]
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let nextTime = idx + 1 < engine.lyrics.count ? engine.lyrics[idx + 1].time : line.time + 6.0
        return (idx, line, nextTime)
    }

    /// 줄이 바뀌면(또는 곡이 바뀌면) 크로스페이드가 트리거되도록 하는 키.
    private var lyricKey: String? {
        guard let item = floatingLyric else { return nil }
        return "\(engine.snapshot.trackKey)|\(item.index)|\(item.line.text)"
    }

    private var duration: Double { max(0, engine.snapshot.duration) }

    private var liveProgress: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(clock.position / duration, 0), 1))
    }

    /// 표시용 진행 비율 / 위치 — 드래그 중이면 손가락을 따라간다.
    private var shownFraction: CGFloat { scrubFraction ?? liveProgress }
    private var shownPosition: Double {
        if let f = scrubFraction { return Double(f) * duration }
        return clock.position
    }

    /// 표시용 음량(0…100) — 드래그 중이면 드래그 값을 따른다.
    private var volumeValue: Double {
        if let f = volumeFraction { return Double(f) * 100 }
        return system.isMuted ? 0 : system.volume
    }

    var body: some View {
        VStack(spacing: 0) {
            lyricLine
                .frame(width: LockCardLayout.width, height: LockCardLayout.lyricHeight, alignment: .bottom)
                .padding(.bottom, LockCardLayout.lyricGap)
            card
        }
        .padding(LockCardLayout.shadowPadding)
        .frame(width: LockCardLayout.windowWidth, height: LockCardLayout.windowHeight, alignment: .bottom)
        .opacity(controller.presented ? 1 : 0)
        .scaleEffect(controller.presented ? 1 : 0.92, anchor: .bottom)
        .animation(controller.presented ? LockCardMotion.enter : LockCardMotion.exit, value: controller.presented)
    }

    // MARK: - 카드 위 싱크 가사 한 줄 (유리 바깥 — 카드는 순수하게)

    /// v2.6.5 — 리퀴드 글래스 카드 **바로 위 10~12pt**에 둥둥 뜨는 현재 가사 한 줄.
    /// - 밝은/어두운 배경화면 모두에서 읽히는 선명한 흰색 + 진한 드롭 섀도.
    /// - 최대 2줄까지 부드럽게 감기고 좌우 16pt 여유가 있어 절대 잘리지 않는다.
    /// - 줄이 바뀌면 크로스페이드, 단어 타임스탬프가 있으면 음절별 카라오케 채움.
    /// - 가사 없음 · 일시정지 · 전체 앨범 배경으로 펼침 상태에서는 숨김.
    private var lyricLine: some View {
        ZStack {
            if let item = floatingLyric {
                LockCardLyricLine(line: item.line,
                                  nextLineTime: item.nextTime,
                                  clock: clock)
                    .id(lyricKey ?? "")
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.easeInOut(duration: 0.30), value: lyricKey)
    }

    // MARK: - 정품 리퀴드 글래스 카드 (4행)

    private var card: some View {
        cardContent
            .frame(width: LockCardLayout.width, height: LockCardLayout.height)
            .background(glassBackdrop)
    }

    private var cardContent: some View {
        VStack(spacing: 0) {
            topRow
            Color.clear.frame(height: LockCardLayout.row1Gap)
            progressRow
                .padding(.horizontal, 6.5)
            Color.clear.frame(height: LockCardLayout.row2Gap)
            controlsRow
            Color.clear.frame(height: LockCardLayout.row3Gap)
            volumeRow
        }
        .padding(.horizontal, LockCardLayout.horizontalPadding)
        .padding(.top, LockCardLayout.topPadding)
        .padding(.bottom, LockCardLayout.bottomPadding)
    }

    /// macOS 26+ → 정품 Apple Liquid Glass(`NSGlassEffectView`).
    /// macOS 14~15 → 기존 `NSVisualEffectView(.hudWindow)` 유리(폴백).
    @ViewBuilder private var glassBackdrop: some View {
        if #available(macOS 26.0, *) {
            NativeGlassCardBackdrop(cornerRadius: LockCardLayout.cornerRadius)
        } else {
            LegacyGlassCardBackdrop(palette: palette, cornerRadius: LockCardLayout.cornerRadius)
        }
    }

    // MARK: - 행 1: 앨범 표지 · 제목/가수 · 흰색 6바 스펙트럼

    private var topRow: some View {
        HStack(alignment: .center, spacing: 13.5) {
            // v2.4.2: 앨범 표지를 누르면 잠금화면 전체가 앨범 배경으로 펼쳐진다(다시 누르면 접힘).
            Button(action: { controller.toggleFullArt() }) {
                artworkView
                    .frame(width: LockCardLayout.artworkSize, height: LockCardLayout.artworkSize)
                    .clipShape(RoundedRectangle(cornerRadius: LockCardLayout.artworkCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: LockCardLayout.artworkCornerRadius, style: .continuous)
                            .stroke(Color.white.opacity(controller.isFullArtExpanded ? 0.42 : 0.16), lineWidth: 0.6)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: LockCardLayout.artworkCornerRadius, style: .continuous))
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.93, haloSize: 62))
            .accessibilityLabel(controller.isFullArtExpanded ? "전체 앨범 배경 접기" : "전체 앨범 배경 펼치기")

            VStack(alignment: .leading, spacing: 1.5) {
                Text(engine.displayTitle)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.white.opacity(engine.hasTrack ? 1.0 : 0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(engine.displayArtist)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 작은 은은한 흰색 6바 스펙트럼 (참고 화면과 같은 점·캡슐 모양)
            SpectrumView(bars: spectrum.bars,
                         palette: Self.whiteSpectrumPalette,
                         barWidth: 2,
                         spacing: 1.7,
                         maxHeight: 11,
                         minHeight: 2)
                .frame(width: 22, height: 14)
                .padding(.trailing, 10)
                .opacity((engine.hasTrack ? 1.0 : 0.35) * 0.42)
        }
        .frame(height: LockCardLayout.artworkSize)
    }

    @ViewBuilder private var artworkView: some View {
        if let art = engine.artwork {
            ZStack {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                // v2.6.3 — Apple Music 움직이는 앨범 표지(지원 앨범 · 재생 중 · 설정 ON일 때만 정적 표지 위에 페이드 인).
                AnimatedArtworkOverlay(
                    title: engine.snapshot.name,
                    artist: engine.snapshot.artist,
                    album: engine.snapshot.album,
                    isPlaying: engine.isPlaying,
                    isActive: controller.presented && !controller.isFullArtExpanded,
                    enabled: settings.animatedArtworkEnabled
                )
            }
        } else {
            ZStack {
                LinearGradient(colors: [palette.accentColor.opacity(0.60), Color.white.opacity(0.10)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.78))
            }
        }
    }

    // MARK: - 행 2: 캡슐 진행 막대(드래그 탐색) · 경과 · 남은 시간

    private var progressRow: some View {
        HStack(spacing: 9) {
            Text(formatClock(shownPosition))
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.70))
                .frame(minWidth: 25, alignment: .leading)

            LockCapsuleBar(
                fraction: shownFraction,
                height: LockCardLayout.progressBarHeight,
                dragGrowth: 1.3,
                scrubDuration: duration,
                onDragChanged: { f in
                    scrubFraction = f
                },
                onDragEnded: { f in
                    if duration > 0 { engine.seek(to: Double(f) * duration) }
                    scrubFraction = nil
                }
            )
            .frame(height: LockCardLayout.progressRowHeight)

            Text("-\(formatClock(max(0, duration - shownPosition)))")
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.70))
                .frame(minWidth: 31, alignment: .trailing)
        }
        .frame(height: LockCardLayout.progressRowHeight)
    }

    // MARK: - 행 3: ★ · ◀◀ · ❚❚/▶ · ▶▶ · AirPlay (균등 배치 5개)

    private var controlsRow: some View {
        HStack(spacing: 41) {
            // ★ 즐겨찾기 — v2.7.0: 다이나믹 아일랜드/리퀴드 글래스 모노크롬 컨트롤 — 활성이면 순수 흰색, 아니면 옅은 흰색.
            Button(action: { engine.toggleLoved() }) {
                Image(systemName: "star.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(engine.isLoved ? Color.white : Color.white.opacity(0.55))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 50))

            // ◀◀ 이전 곡
            Button(action: { engine.previousTrack() }) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 52))

            // ❚❚ / ▶ 재생·일시정지 — 더 큰 가운데 컨트롤 (원형 배경 없이 또렷한 흰색 글리프)
            Button(action: { engine.togglePlayPause() }) {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 35, weight: .bold))
                    .foregroundStyle(Color.white)
                    .contentTransition(.symbolEffect(.replace))
                    .offset(x: engine.isPlaying ? 0 : 1.5)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.86, haloSize: 60))

            // ▶▶ 다음 곡
            Button(action: { engine.nextTrack() }) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 52))

            // AirPlay / 오디오 출력 — 전체 앨범 컨트롤 바와 같은 공용 버튼(v2.6.2)
            LockCardAirPlayButton(height: LockCardLayout.controlsRowHeight)
        }
        .frame(height: LockCardLayout.controlsRowHeight)
    }

    // MARK: - 행 4: 카드 안 음량 슬라이더 (시스템 CoreAudio 음량 직결)

    private var volumeRow: some View {
        HStack(spacing: 11) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.42))
                .frame(width: 13, height: LockCardLayout.volumeRowHeight)

            LockCapsuleBar(
                fraction: CGFloat(min(max(volumeValue, 0), 100) / 100),
                height: LockCardLayout.volumeBarHeight,
                dragGrowth: 1.3,
                onDragBegan: { system.setUserInteracting(true) },
                onDragChanged: { f in
                    volumeFraction = f
                    system.setVolume(Double(f) * 100)
                },
                onDragEnded: { f in
                    system.setVolume(Double(f) * 100)
                    volumeFraction = nil
                    system.setUserInteracting(false)
                }
            )
            .frame(height: LockCardLayout.volumeRowHeight)

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 16.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.46))
                .frame(width: 21, height: LockCardLayout.volumeRowHeight)
        }
        .frame(height: LockCardLayout.volumeRowHeight)
    }

}

// MARK: - 캡슐 막대 (진행 막대 · 음량 막대 공용 · 드래그 가능)

/// 유리 카드 안의 캡슐형 막대 한 줄 (v2.4.2).
/// - 반투명 흰색 트랙 + 또렷한 흰색 채움, 누르고 드래그하면 손가락을 따라 값이 바뀐다.
/// - 드래그 중에는 iOS 슬라이더처럼 살짝 두꺼워진다(`dragGrowth`).
private struct LockCapsuleBar: View {
    var fraction: CGFloat
    var height: CGFloat = 7
    var trackOpacity: Double = 0.20
    var fillOpacity: Double = 0.72
    var dragGrowth: CGFloat = 1.3
    /// v2.4.3 — 값이 있으면 진행 막대용 iOS 스타일 미세 탐색(수직 거리·Force Click 감도) + 시간 툴팁을 켠다.
    /// nil이면 일반 슬라이더(음량 등) — 누른 지점으로 바로 이동하고 드래그를 그대로 따라간다.
    var scrubDuration: Double? = nil
    var onDragBegan: () -> Void = {}
    var onDragChanged: (CGFloat) -> Void = { _ in }
    var onDragEnded: (CGFloat) -> Void = { _ in }

    @State private var dragging = false
    @State private var dragFraction: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var lastVerticalOffset: CGFloat = 0
    @State private var scrubTier: FineScrubTier = .normal

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let fine = scrubDuration != nil
            let shownFraction = (fine && dragging) ? dragFraction : fraction
            let clamped = min(max(shownFraction, 0), 1)
            let fillWidth: CGFloat = clamped <= 0 ? 0 : max(height, w * clamped)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(trackOpacity))
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(fillOpacity))
                    .frame(width: fillWidth)
            }
            .frame(width: w, height: height)
            .scaleEffect(y: dragging ? dragGrowth : 1.0, anchor: .center)
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !dragging {
                            dragging = true
                            onDragBegan()
                            dragFraction = min(max(value.location.x / w, 0), 1)
                            lastDragX = value.location.x
                            lastVerticalOffset = 0
                            scrubTier = (fine && ForceTouchMonitor.shared.pressureStage >= 2) ? .precision : .normal
                            if fine { ForceTouchMonitor.shared.scrubBarActive = true }
                            onDragChanged(fine ? dragFraction : min(max(value.location.x / w, 0), 1))
                            return
                        }
                        if fine {
                            // v2.4.3 — iOS 스타일 미세 탐색: 수직 거리(또는 Force Click)로 민감도를 낮춘다.
                            lastVerticalOffset = value.location.y - value.startLocation.y
                            let force = ForceTouchMonitor.shared.pressureStage >= 2
                            applyScrubTier(force ? .precision : FineScrubTier(verticalOffset: lastVerticalOffset))
                            let dx = value.location.x - lastDragX
                            lastDragX = value.location.x
                            dragFraction = min(max(dragFraction + (dx / w) * scrubTier.scale, 0), 1)
                            onDragChanged(dragFraction)
                        } else {
                            onDragChanged(min(max(value.location.x / w, 0), 1))
                        }
                    }
                    .onEnded { value in
                        if fine {
                            onDragEnded(dragFraction)
                            scrubTier = .normal
                            lastVerticalOffset = 0
                            ForceTouchMonitor.shared.scrubBarActive = false
                        } else {
                            onDragEnded(min(max(value.location.x / w, 0), 1))
                        }
                        dragging = false
                    }
            )
            .animation(.easeOut(duration: 0.12), value: dragging)
            .overlay(alignment: .topLeading) {
                if fine, let total = scrubDuration, dragging {
                    ScrubTimeTooltip(time: formatClock(Double(clamped) * max(0, total)), tier: scrubTier)
                        .position(x: tooltipCenterX(width: w, clamped: clamped), y: -13)
                        .allowsHitTesting(false)
                }
            }
            // Force Click(stage 2)은 포인터를 움직이지 않아도 즉시 정밀 0.25×로 전환한다.
            .onReceive(ForceTouchMonitor.shared.$pressureStage) { stage in
                guard dragging && fine else { return }
                applyScrubTier(stage >= 2 ? .precision : FineScrubTier(verticalOffset: lastVerticalOffset))
            }
        }
    }

    /// 감도 단계가 바뀌는 순간 한 번만 강한 트랙패드 햅틱 틱 (v2.5.4 — MultitouchSupport Force Touch 액추에이터, 실패 시 순정 .levelChange로 자동 대체).
    private func applyScrubTier(_ tier: FineScrubTier) {
        guard tier != scrubTier else { return }
        scrubTier = tier
        StrongHapticEngine.shared.thump(kind: .scrubTick)
    }

    private func tooltipCenterX(width w: CGFloat, clamped: CGFloat) -> CGFloat {
        let half: CGFloat = 44
        return min(max(w * clamped, half), max(half, w - half))
    }
}

// MARK: - macOS 26+ 정품 Apple Liquid Glass 배경

/// AppKit `NSGlassEffectView`(.clear) — macOS 26/27의 진짜 Liquid Glass API.
/// v2.6.0 — "잠금화면 이거 카드가 좀 뿌얛게 보여" / "순수 리퀴드 글라스 써줘":
/// 뿌연 프로스티드 `.regular` 대신 **결정처럼 맑은 `.clear` 스타일**을 쓴다.
@available(macOS 26.0, *)
struct NativeLiquidGlassSurface: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .clear
        glass.cornerRadius = cornerRadius
        glass.tintColor = nil
        return glass
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
    }
}

/// v2.6.0 — macOS 26+ 카드 표면은 **100% 순수 Apple `NSGlassEffectView(.clear)` 그 자체**다.
/// 어두운 스크림·틴트·수동 흰 테두리·광택 오버레이를 모두 없앴다 — macOS Tahoe의 네이티브
/// Liquid Glass가 스스로 말하게 둔다("순수 리퀴드 글라스 써줘").
@available(macOS 26.0, *)
private struct NativeGlassCardBackdrop: View {
    var cornerRadius: CGFloat

    var body: some View {
        NativeLiquidGlassSurface(cornerRadius: cornerRadius)
    }
}

// MARK: - macOS 14~15 폴백 유리 (NSVisualEffectView .hudWindow)

/// macOS 26 미만 전용 폴백 — v2.4.0의 `NSVisualEffectView(.hudWindow)` 유리 + 옅은 다크 스크림
/// + 앨범 강조색 틴트 + 윗면 광택 + 모서리 스트로크.
private struct LegacyGlassCardBackdrop: View {
    var palette: NotchPalette
    var cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            LiquidGlassMaterialView(material: .hudWindow, cornerRadius: cornerRadius)

            // 아주 옅은 다크 스크림 — 어떤 배경화면 위에서도 흰 글자가 또렷하게
            LinearGradient(colors: [Color.black.opacity(0.30), Color.black.opacity(0.20)],
                           startPoint: .top, endPoint: .bottom)

            // 앨범 표지 강조색이 왼쪽 위에서 은은하게 번지는 틴트
            RadialGradient(gradient: Gradient(colors: [palette.accentColor.opacity(0.26),
                                                        palette.accentColor.opacity(0.05),
                                                        palette.accentColor.opacity(0.0)]),
                           center: .topLeading, startRadius: 8, endRadius: 380)

            // 유리 윗면 스페큘러 광택
            LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.03), Color.white.opacity(0.0)],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.62))
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                LinearGradient(colors: [Color.white.opacity(0.40), Color.white.opacity(0.14), Color.white.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1
            )
        )
        .overlay(
            shape.inset(by: 1.2)
                .stroke(
                    LinearGradient(colors: [Color.white.opacity(0.24), Color.white.opacity(0.05), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.42)),
                    lineWidth: 1
                )
        )
    }
}

// MARK: - AppKit 유리 재질 (NSVisualEffectView · macOS 14~15 폴백)

/// AppKit `NSVisualEffectView`를 감싸 진짜 macOS 유리 재질(뒤 배경화면을 흐리게 비추는 반투명)을 그린다.
/// `.active` 상태라 앱이 뒤에 있거나 잠금 화면 space 위에 있어도 항상 같은 유리에 비친다.
struct LiquidGlassMaterialView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var cornerRadius: CGFloat = LockCardLayout.cornerRadius

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        view.appearance = NSAppearance(named: .darkAqua)
        // SwiftUI 마스크와 별개로 AppKit 레이어 자체도 카드 모서리로 둥글게 잘라 둔다.
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material { view.material = material }
        if view.state != .active { view.state = .active }
        if view.blendingMode != .behindWindow { view.blendingMode = .behindWindow }
        if view.layer?.cornerRadius != cornerRadius { view.layer?.cornerRadius = cornerRadius }
    }
}

// MARK: - 잠금화면 전체 앨범 배경 (v2.6.1 — Apple Music 풀스크린 잠금 레이아웃: 왼쪽 큰 앨범 + 오른쪽 실시간 싱크 가사)

/// v2.6.1 — 잠금화면 전체 앨범 배경의 화면 모델.
/// `PlayerEngine`을 화면 전체가 20fps로 구독하지 않도록, 곡·표지·가사·활성 줄·재생 상태가
/// 실제로 바뀔 때만 @Published 값을 갱신한다. 20fps 카라오케 재생 헤드와 진행 막대는
/// 각각 `playhead` · `progress`만 구독한다.
@MainActor
final class FullArtLockModel: ObservableObject {
    @Published var artwork: NSImage?
    /// v2.6.3 — 움직이는 앨범 표지(editorialVideo) 조회에 쓰는 앨범명 · 설정 값.
    @Published var album: String = ""
    @Published var animatedArtworkEnabled = true
    /// v2.6.5 — Apple Music 배경 보컬(x-bg) 표시 방식 — 항상 표시 / 구간에만 표시.
    @Published var backingVocalMode: BackingVocalDisplayMode = .always
    @Published var title: String = ""
    @Published var artist: String = ""
    @Published var hasTrack = false
    @Published var isPlaying = false
    @Published var isLoved = false
    @Published var lines: [LyricLine] = []
    @Published var activeIndex: Int? = nil
    @Published var isLoadingLyrics = false
    @Published var palette: NotchPalette = .defaultPalette
    /// 현재 곡 키 — 곡이 바뀔 때 가사 목록을 처음부터 다시 시작하도록 뷰 `.id(...)`에 쓴다.
    var trackKey: String = ""
    /// 카라오케 단어별 채움용 재생 헤드(가사 오프셋 포함) — 활성 줄 뷰만 구독한다.
    let playhead = LiveLyricPlayhead()
    /// 진행 막대(경과·남은 시간·채움 비율) — 진행 줄 뷰만 구독한다.
    let progress = FullArtProgressModel()
    /// v2.6.5 — 지금 펼쳐진 간주 줄 인덱스(Apple Music 점 3개) — 가사 열 레이아웃이 구독한다.
    let interlude = LyricInterludeModel()
    /// v2.6.8 — '구간에만 표시'에서 지금 자리를 차지하는 배경 보컬 줄 인덱스 — 가사 열 레이아웃이 구독한다.
    let backingVocal = LyricBackingVocalModel()
}

/// v2.6.1 — 전체 앨범 배경 진행 막대 전용 모델(20fps 갱신이 화면 전체를 다시 그리지 않게 분리).
@MainActor
final class FullArtProgressModel: ObservableObject {
    @Published var fraction: CGFloat = 0
    @Published var elapsed: Double = 0
    @Published var duration: Double = 0
}

/// 잠금화면 전체를 덮는 앨범 배경 — 카드 창 **바로 아래**에 깔리는 전용 SkyLight 창의 내용 (v2.6.1).
/// - 화면 전체: 현재 앨범 표지를 크게 블러·어둡게 깐 앰비언트 배경.
/// - **왼쪽 열**: 큰 둥근 앨범 표지(~340–420pt · 누르면 바로 접힘) + 그 아래 곡명/가수 + 컴팩트 Liquid Glass 컨트롤 바.
/// - **오른쪽 열**: Apple Music 풀스크린 스타일의 크고 읽기 쉬운 **실시간 싱크 가사**(활성 줄 순수 흰색 + 살짝 큰 스케일,
///   주변 줄은 부드러운 반투명 흰색 · 스프링 스크롤 · 가사가 없으면 "♪ 가사가 없는 곡이에요").
/// - 배경 아무 곳이나 누르거나 큰 앨범 표지를 누르면 부드럽게 접힌다.
struct LockFullArtBackdropView: View {
    let controller: LockScreenNowPlayingController
    @ObservedObject var model: FullArtLockModel
    /// 컨트롤 동작(재생/이전/다음/좋아요/탐색)에만 쓰고 20fps 구독은 하지 않는다.
    let engine: PlayerEngine
    let screenSize: CGSize

    @State private var appeared = false

    // MARK: 기하 — 1512×982에서 앨범 약 408pt · 가사 열 약 800pt

    private var sidePadding: CGFloat { max(56, screenSize.width * 0.075) }
    private var columnGap: CGFloat { max(40, screenSize.width * 0.045) }
    private var topPadding: CGFloat { max(46, screenSize.height * 0.085) }
    private var bottomPadding: CGFloat { max(36, screenSize.height * 0.07) }
    private var contentHeight: CGFloat { max(200, screenSize.height - topPadding - bottomPadding) }

    /// 왼쪽 큰 앨범 한 변 — 1512×982에서 408pt, 작은 화면에서도 240pt 이상.
    private var artSide: CGFloat {
        min(420, max(240, min(screenSize.width * 0.27, contentHeight * 0.50)))
    }
    private var artCorner: CGFloat { max(18, artSide * 0.06) }
    private var lyricsWidth: CGFloat {
        max(220, screenSize.width - sidePadding * 2 - artSide - columnGap)
    }
    private var titleSize: CGFloat { min(30, max(20, artSide * 0.066)) }
    private var artistSize: CGFloat { max(13, titleSize * 0.66) }

    var body: some View {
        ZStack {
            ambientFill
            content
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .onAppear {
            withAnimation(.spring(response: 0.46, dampingFraction: 0.82)) { appeared = true }
        }
    }

    /// 화면 전체 앰비언트 — 앨범 표지를 꽉 채워 크게 블러하고 살짝 어둡게 깐다.
    /// 배경 아무 곳이나 누르면 바로 잠금 화면(암호 입력)으로 돌아온다.
    @ViewBuilder private var ambientFill: some View {
        ZStack {
            if let art = model.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: screenSize.width, height: screenSize.height)
                    .blur(radius: 64, opaque: true)
                    .scaleEffect(1.18)
                    .saturation(1.32)
                    .brightness(-0.10)
            } else {
                LinearGradient(colors: [model.palette.accentColor.opacity(0.85), Color.black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }

            // 가독성용 어두운 스크림 — 왼쪽 앨범과 오른쪽 가사가 또렷하게 보이도록
            LinearGradient(colors: [Color.black.opacity(0.22), Color.black.opacity(0.30), Color.black.opacity(0.42)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { controller.setFullArtExpanded(false) }
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 1.04)
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 0) {
            leftColumn
                .frame(width: artSide)
            Color.clear.frame(width: columnGap, height: 1)
            FullArtLyricsColumn(model: model, interlude: model.interlude, backingVocal: model.backingVocal)
                .frame(width: lyricsWidth, height: contentHeight)
        }
        .padding(.leading, sidePadding)
        .padding(.trailing, sidePadding)
        .padding(.top, topPadding)
        .padding(.bottom, bottomPadding)
        .frame(width: screenSize.width, height: screenSize.height, alignment: .center)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 16)
        .scaleEffect(appeared ? 1 : 0.97, anchor: .center)
    }

    // MARK: 왼쪽 열 — 큰 앨범 표지 + 곡명/가수 + 컴팩트 리퀴드 글래스 컨트롤 바

    private var leftColumn: some View {
        VStack(spacing: 0) {
            // 큰 앨범 표지 — 누르면 바로 잠금 화면으로(전체 배경 접힘)
            Button(action: { controller.setFullArtExpanded(false) }) {
                cover
                    .frame(width: artSide, height: artSide)
                    .clipShape(RoundedRectangle(cornerRadius: artCorner, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: artCorner, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.55),
                            radius: max(22, artSide * 0.11), x: 0, y: max(12, artSide * 0.06))
                    .contentShape(RoundedRectangle(cornerRadius: artCorner, style: .continuous))
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.97,
                                                haloSize: max(60, artSide * 0.30), haloOpacity: 0.08))
            .accessibilityLabel("전체 앨범 배경 접기")

            Color.clear.frame(height: max(18, artSide * 0.075))

            VStack(spacing: 4) {
                Text(model.hasTrack ? model.title : "지금 재생 중인 노래가 없어요")
                    .font(.system(size: titleSize, weight: .bold))
                    .foregroundStyle(Color.white.opacity(model.hasTrack ? 1.0 : 0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .truncationMode(.tail)
                Text(model.hasTrack ? model.artist : "Apple Music에서 노래를 재생해 보세요")
                    .font(.system(size: artistSize, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.66))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .truncationMode(.tail)
            }
            .frame(width: artSide)
            .shadow(color: Color.black.opacity(0.35), radius: 8, x: 0, y: 2)

            Color.clear.frame(height: max(16, artSide * 0.07))

            FullArtControlBar(engine: engine, model: model, width: artSide)
        }
        .frame(width: artSide)
    }

    @ViewBuilder private var cover: some View {
        if let art = model.artwork {
            ZStack {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                // v2.6.3 — Apple Music 움직이는 앨범 표지(지원 앨범 · 재생 중 · 설정 ON).
                AnimatedArtworkOverlay(
                    title: model.title,
                    artist: model.artist,
                    album: model.album,
                    isPlaying: model.isPlaying,
                    isActive: true,
                    enabled: model.animatedArtworkEnabled
                )
            }
        } else {
            ZStack {
                LinearGradient(colors: [model.palette.accentColor.opacity(0.62), Color.white.opacity(0.10)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: max(40, artSide * 0.20), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
        }
    }
}

// MARK: - AirPlay / 오디오 출력 공용 버튼 (v2.6.2 — 잠금 카드 · 전체 앨범 컨트롤 바 1:1 공유)

/// 기존 노치 카드(`NotchExpandedView`)의 airplayaudio 버튼과 동일하게 사운드 설정의 출력 패널을 연다.
/// 잠금 카드(`★ ◀◀ ❚❚ ▶▶ AirPlay`)와 전체 앨범 컨트롤 바가 **같은 버튼**을 써서 5칸 대칭을 맞춘다.
private struct LockCardAirPlayButton: View {
    var height: CGFloat = 44
    var halo: CGFloat = 50

    var body: some View {
        Button(action: openAirPlayOutputPicker) {
            Image(systemName: "airplayaudio")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.56))
                .frame(width: 44, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: halo))
        .accessibilityLabel("AirPlay 오디오 출력")
    }
}

/// AirPlay/오디오 출력 선택기 — 사운드 설정의 출력 패널을 연다.
private func openAirPlayOutputPicker() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
        NSWorkspace.shared.open(url)
    } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound") {
        NSWorkspace.shared.open(url)
    }
}

// MARK: - 왼쪽 열 컨트롤 바 (컴팩트 Liquid Glass)

/// v2.6.2 — 잠금 카드와 같은 **대칭 5칸** 컨트롤 바.
/// `★ · ◀◀ · ❚❚/▶ · ▶▶ · AirPlay` — 양쪽 끝 슬롯(★ · AirPlay)과 양옆 슬롯(◀◀ · ▶▶)이
/// 같은 폭(44pt)이라, 가운데 재생 버튼(54pt)의 중심이 컨트롤 바의 **정확히 50%** 에 온다.
/// 다섯 아이콘 모두 높이 46pt 프레임 안에서 세로 가운데 정렬된다.
private struct FullArtControlBar: View {
    let engine: PlayerEngine
    @ObservedObject var model: FullArtLockModel
    let width: CGFloat

    /// 다섯 버튼이 공유하는 세로 칸 높이 — 아이콘 세로 중심을 1pt도 어긋나지 않게 고정한다.
    private static let controlHeight: CGFloat = 46
    private static let horizontalPadding: CGFloat = 22
    /// 기본 슬롯 폭 (1512×982에서 artSide ≈ 408pt → 안쪽 364pt에 여유롭게 들어간다).
    private static let sideSlot: CGFloat = 44
    private static let centerSlot: CGFloat = 54

    /// 폭이 좁은 화면(artSide 240pt)에서도 넘치지 않도록 좌우 대칭을 유지한 채 슬롯을 균등하게 줄인다.
    private var slots: (side: CGFloat, center: CGFloat) {
        let inner = max(0, width - Self.horizontalPadding * 2)
        let full = Self.sideSlot * 4 + Self.centerSlot
        if inner >= full { return (Self.sideSlot, Self.centerSlot) }
        let side = floor(max(24, inner / (4 + Self.centerSlot / Self.sideSlot)))
        let center = max(28, min(Self.centerSlot, inner - side * 4))
        return (side, center)
    }

    var body: some View {
        let slot = slots
        VStack(spacing: 12) {
            FullArtProgressRow(engine: engine, progress: model.progress)
            HStack(alignment: .center, spacing: 0) {
                // 1) ★ 즐겨찾기 — 왼쪽 끝
                Button(action: { engine.toggleLoved() }) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 19, weight: .semibold))
                        // v2.7.0 — 즐겨찾기 별도 모노크롬 흰색(활성 흰색 · 비활성 옅은 흰색).
                        .foregroundStyle(model.isLoved ? Color.white : Color.white.opacity(0.55))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: slot.side, height: Self.controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 50))
                .accessibilityLabel(model.isLoved ? "즐겨찾기 해제" : "즐겨찾기")

                Spacer(minLength: 0)

                // 2) ◀◀ 이전 곡
                transportButton(system: "backward.fill", size: 22, width: slot.side, halo: 48) {
                    engine.previousTrack()
                }
                .accessibilityLabel("이전 곡")

                Spacer(minLength: 0)

                // 3) ❚❚ / ▶ 재생·일시정지 — 가운데 슬롯(정확히 50%)
                Button(action: { engine.togglePlayPause() }) {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 31, weight: .bold))
                        .foregroundStyle(Color.white)
                        .contentTransition(.symbolEffect(.replace))
                        .offset(x: model.isPlaying ? 0 : 1.5)
                        .frame(width: slot.center, height: Self.controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.86, haloSize: 66))
                .accessibilityLabel(model.isPlaying ? "일시정지" : "재생")

                Spacer(minLength: 0)

                // 4) ▶▶ 다음 곡
                transportButton(system: "forward.fill", size: 22, width: slot.side, halo: 48) {
                    engine.nextTrack()
                }
                .accessibilityLabel("다음 곡")

                Spacer(minLength: 0)

                // 5) AirPlay — 잠금 카드와 같은 공용 버튼(오른쪽 끝)
                LockCardAirPlayButton(height: Self.controlHeight, halo: 50)
            }
            .frame(height: Self.controlHeight)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 15)
        .frame(width: width)
        .background(glassBackdrop)
    }

    @ViewBuilder private var glassBackdrop: some View {
        if #available(macOS 26.0, *) {
            NativeGlassCardBackdrop(cornerRadius: 26)
        } else {
            LegacyGlassCardBackdrop(palette: model.palette, cornerRadius: 26)
        }
    }

    private func transportButton(system: String, size: CGFloat, width: CGFloat, halo: CGFloat,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: width, height: Self.controlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: halo))
    }
}

/// 진행 막대 한 줄 — 20fps 재생 위치는 `progress`만 구독하고, 드래그 탐색은 기존 `LockCapsuleBar`를 그대로 쓴다.
/// v2.6.2 — 경과·남은 시간 라벨을 같은 폭(34pt)으로 잡아 진행 트랙이 컨트롤 바 안에서 좌우 대칭으로 놓이게 했다.
private struct FullArtProgressRow: View {
    let engine: PlayerEngine
    @ObservedObject var progress: FullArtProgressModel
    @State private var scrubFraction: CGFloat?

    private static let timeLabelWidth: CGFloat = 34

    private var duration: Double { max(0, progress.duration) }
    private var liveFraction: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(progress.elapsed / duration, 0), 1))
    }
    private var shownFraction: CGFloat { scrubFraction ?? liveFraction }
    private var shownPosition: Double {
        if let f = scrubFraction { return Double(f) * duration }
        return progress.elapsed
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(formatClock(shownPosition))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.72))
                .frame(width: Self.timeLabelWidth, alignment: .leading)

            LockCapsuleBar(
                fraction: shownFraction,
                height: 6,
                dragGrowth: 1.35,
                scrubDuration: duration,
                onDragChanged: { f in
                    scrubFraction = f
                },
                onDragEnded: { f in
                    if duration > 0 { engine.seek(to: Double(f) * duration) }
                    scrubFraction = nil
                }
            )
            .frame(height: 14)

            Text("-\(formatClock(max(0, duration - shownPosition)))")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.72))
                .frame(width: Self.timeLabelWidth, alignment: .trailing)
        }
    }
}

// MARK: - 오른쪽 열 — 실시간 싱크 가사

/// v2.6.1 — Apple Music 풀스크린 가사처럼 큰 글씨로 흐르는 싱크 가사 열.
/// - 활성 줄은 순수한 흰색 · 스케일 1.0, 주변 줄은 부드러운 반투명 흰색(0.46 → 0.26 → 0.14)으로 작아진다.
/// - 활성 줄이 놓이는 초점은 열의 세로 50% — 줄이 넘어가면 스프링이 아래 줄부터 살짝 늦게 따라 올라온다.
/// - 단어 타임스탬프가 있는 줄은 `LyricLineContent`가 노래방처럼 음절별로 밝아진다.
/// - 가사가 없으면 가운데에 `♪ 가사가 없는 곡이에요`를 정갈하게 보여 준다.
private struct FullArtLyricsColumn: View {
    @ObservedObject var model: FullArtLockModel
    /// v2.6.5 — 지금 펼쳐진 간주 줄 인덱스(점 3개) — 바뀔 때만 가사 열 레이아웃을 다시 계산한다.
    @ObservedObject var interlude: LyricInterludeModel
    /// v2.6.8 — '구간에만 표시'에서 지금 자리를 차지하는 배경 보컬 줄 인덱스 — 바뀔 때만 레이아웃을 다시 계산한다.
    @ObservedObject var backingVocal: LyricBackingVocalModel

    private struct LyricsLayout {
        var fontSize: CGFloat
        var lineHeight: CGFloat
        /// 각 줄의 최대 높이(간주 줄은 열렸을 때 높이 — 점 3개가 펼쳐질 목표 높이).
        var rowHeights: [CGFloat]
        /// v2.6.5 — 지금 상태의 실제 높이(접힌 간주 줄 = 0) — 스크롤 앵커 계산에 쓴다.
        var rowEffHeights: [CGFloat]
        var rowTops: [CGFloat]

        func centerY(of index: Int) -> CGFloat {
            guard index >= 0, index < rowEffHeights.count else { return 0 }
            return rowTops[index] + rowEffHeights[index] / 2
        }
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = max(geo.size.height, 1)
            if model.lines.isEmpty {
                emptyState(width: width)
                    .frame(width: width, height: height, alignment: .center)
            } else {
                lyricsBody(width: width, height: height)
            }
        }
    }

    @ViewBuilder private func emptyState(width: CGFloat) -> some View {
        let fontSize = max(20, min(30, width * 0.045))
        if model.hasTrack && model.isLoadingLyrics {
            Text("가사를 불러오는 중…")
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            Text("♪ 가사가 없는 곡이에요")
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.74))
                .shadow(color: Color.black.opacity(0.35), radius: 10, x: 0, y: 2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func lyricsBody(width: CGFloat, height: CGFloat) -> some View {
        let count = model.lines.count
        let baseSize: CGFloat = max(24, min(42, width * 0.050))
        // v2.6.5 — 활성 줄이 오른쪽 클립 경계를 넘지 않도록 줄 폭의 6%를 안쪽 여유로 비워 둔다.
        let trailingInset = LyricLineContent.trailingBreathInset(forWidth: width)
        let layout = makeLayout(lines: model.lines, baseSize: baseSize, columnWidth: width - trailingInset,
                                openInterlude: interlude.openIndex,
                                backingVocalMode: model.backingVocalMode,
                                visibleBackingIndices: backingVocal.visibleIndices)
        let current = min(max(model.activeIndex ?? 0, 0), max(0, count - 1))
        let anchorY = height * 0.5
        let scrollCenter = layout.centerY(of: current)
        let rowYOffset = anchorY - scrollCenter

        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    let rel = i - current
                    let isActive = rel == 0
                    let distance = abs(rel)
                    if distance <= 9 {
                        let delay = Double(min(max(0, rel), 5)) * 0.028
                        let rowOpacity: Double = isActive ? 1.0
                            : (rel < 0 ? (distance == 1 ? 0.46 : (distance == 2 ? 0.26 : 0.14))
                                       : (distance == 1 ? 0.40 : 0.18))
                        let rowScale: CGFloat = isActive ? 1.0 : (distance == 1 ? 0.945 : 0.90)
                        // v2.6.6 — Apple Music 듀엣: 보조 보컬(v2 등) 줄은 오른쪽 정렬 · 축소 앵커도 오른쪽.
                        let rightAligned = model.lines[i].isRightAligned == true
                        // v2.6.5 — 간주 줄(`♪`)이면 실제 무음 구간을 넘겨 Apple Music 스타일 점 3개 연출을 맡긴다.
                        let interlude = LyricDisplayList.interludeWindow(at: i, in: model.lines)
                        FullArtLyricRow(line: model.lines[i],
                                        isActive: isActive,
                                        fontSize: layout.fontSize,
                                        rowHeight: layout.rowHeights[i],
                                        width: width,
                                        trailingInset: trailingInset,
                                        backingVocalMode: model.backingVocalMode,
                                        interludeStart: interlude?.start,
                                        interludeEnd: interlude?.end,
                                        interludeState: self.interlude,
                                        interludeIndex: i,
                                        playhead: model.playhead,
                                        nextTime: i + 1 < count ? model.lines[i + 1].time : model.lines[i].time + 6.0,
                                        backingVocalState: backingVocal)
                            .scaleEffect(rowScale, anchor: rightAligned ? .trailing : .leading)
                            .opacity(rowOpacity)
                            .offset(y: rowYOffset)
                            .animation(.spring(response: 0.52, dampingFraction: 0.86).delay(delay), value: current)
                            // v2.6.8 — 배경 보컬 자리 열림/접힘에 따라 앵커·행 높이가 부드럽게 따라간다.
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
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .mask {
            LinearGradient(stops: [
                .init(color: Color.white.opacity(0.0), location: 0.0),
                .init(color: Color.white.opacity(1.0), location: 0.16),
                .init(color: Color.white.opacity(1.0), location: 0.84),
                .init(color: Color.white.opacity(0.0), location: 1.0)
            ], startPoint: .top, endPoint: .bottom)
        }
    }

    /// 가장 긴 줄도 두 줄 안에 들어오도록 폰트 크기를 조금 낮추고, 줄마다 실제 높이(1줄/2줄)를 재어 스크롤 오프셋을 정확히 맞춘다.
    /// v2.6.5 — `openInterlude`: 지금 펼쳐져 있는 간주 줄 인덱스(없으면 nil). 닫힌 간주 줄은 0 높이로 접힌다.
    /// v2.6.8 — `backingVocalMode` · `visibleBackingIndices`: '구간에만 표시'에서는 구간 밖 배경 보컬 몫을 행 높이에서 뺀다.
    private func makeLayout(lines: [LyricLine], baseSize: CGFloat, columnWidth: CGFloat,
                            openInterlude: Int? = nil,
                            backingVocalMode: BackingVocalDisplayMode = .always,
                            visibleBackingIndices: Set<Int> = []) -> LyricsLayout {
        let width = max(120, columnWidth)
        func nsFont(_ size: CGFloat) -> NSFont { NSFont.systemFont(ofSize: size, weight: .bold) }
        func singleLineWidth(_ text: String, _ size: CGFloat) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: nsFont(size)]).width
        }
        let cleaned = lines.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var fontSize = baseSize
        if let longest = cleaned.map({ singleLineWidth($0, baseSize) }).max(), longest > width * 1.9 {
            fontSize = max(22, floor(baseSize * width * 1.9 / longest))
        }
        let font = nsFont(fontSize)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        // v2.6.4 — 배경 보컬(x-bg)이 있는 줄은 그 아래 작은 글씨 높이만큼 행 높이를 늘린다.
        // v2.7.0 — 배경 보컬 크기를 Apple Music처럼 본줄의 약 58%로 줄인다.
        let bgMeasureFont = NSFont.systemFont(ofSize: fontSize * 0.58, weight: .semibold)
        let bgLineHeight = ceil(bgMeasureFont.ascender - bgMeasureFont.descender + bgMeasureFont.leading)
        let rowGap = fontSize * 0.58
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
            // v2.7.2 — 간주 줄은 가사 줄보다 훨씬 낮은 '끼운 높이'만 차지한다(잠금화면 전체 화면 가사도 같은 규칙).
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
                            rowEffHeights: effHeights, rowTops: tops)
    }
}

private struct FullArtLyricRow: View {
    let line: LyricLine
    let isActive: Bool
    let fontSize: CGFloat
    let rowHeight: CGFloat
    let width: CGFloat
    let trailingInset: CGFloat
    let backingVocalMode: BackingVocalDisplayMode
    let interludeStart: Double?
    let interludeEnd: Double?
    let interludeState: LyricInterludeModel?
    let interludeIndex: Int
    let playhead: LiveLyricPlayhead
    let nextTime: Double
    /// v2.6.8 — '구간에만 표시' 배경 보컬 자리 표시 공용 상태(가사 열 레이아웃과 공유).
    var backingVocalState: LyricBackingVocalModel? = nil

    var body: some View {
        let raw = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words: [LyricWord]? = (line.words?.isEmpty == false) ? line.words : nil
        // v2.6.4 — Apple Music 배경 보컬(x-bg): 본줄 아래 작은 글씨·카라오케 채움.
        let bgWords: [LyricWord]? = (line.bgWords?.isEmpty == false) ? line.bgWords : nil
        // v2.6.5 — 행 높이 프레임은 `LyricLineContent` 안으로 옮겼다(간주 줄이 0 ↔ rowHeight로 접히고 열린다).
        // v2.6.6 — Apple Music 듀엣: 보조 보컬(v2 등) 줄은 오른쪽 정렬.
        let rightAligned = line.isRightAligned == true
        return LyricLineContent(text: raw, fontSize: fontSize, words: words, lineEnd: nextTime,
                                isActive: isActive, playhead: playhead,
                                bgText: line.bgText, bgWords: bgWords,
                                backingVocalMode: backingVocalMode,
                                trailingInset: trailingInset,
                                rowHeight: rowHeight,
                                interludeStart: interludeStart, interludeEnd: interludeEnd,
                                interludeState: interludeState, interludeIndex: interludeIndex,
                                isRightAligned: rightAligned,
                                backingVocalState: backingVocalState)
            .frame(width: width, alignment: rightAligned ? .trailing : .leading)
    }
}

// MARK: - v2.6.5 잠금화면 카드 위에 둥둥 뜨는 현재 가사 한 줄

/// v2.6.5 — 컴팩트 잠금화면 재생 카드 **바로 위 10~12pt**에 떠 있는 현재 가사 한 줄.
/// - 선명한 흰색 15pt semibold + 진한 드롭 섀도 — 밝은 배경화면·어두운 배경화면 모두에서 또렷하게 읽힌다.
/// - 최대 2줄까지 자연스럽게 감기고 좌우 16pt 여유가 있어 클립 경계에서 글자가 잘리지 않는다.
/// - 단어 타임스탬프가 있으면 `clock.lyricPosition`(가사 오프셋 포함 · 20fps)으로 음절별로 차오른다.
/// - 간주(`♪`) 줄은 Apple Music 스타일 점 세 개(`• • •`)로 조용히 보여 준다.
private struct LockCardLyricLine: View {
    let line: LyricLine
    let nextLineTime: Double
    @ObservedObject var clock: PlaybackClock

    @State private var fills: [Double] = []

    private var isInterlude: Bool {
        line.text.trimmingCharacters(in: .whitespacesAndNewlines) == LyricDisplayList.interludeText
    }
    private var words: [LyricWord]? {
        guard let w = line.words, !w.isEmpty else { return nil }
        return w
    }

    private static func eased(_ p: Double) -> Double {
        let c = min(1.0, max(0.0, p))
        return 1.0 - pow(1.0 - c, 1.7)
    }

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
                end = max(word.time + 0.3, min(nextLineTime, word.time + 0.9))
            }
            let span = max(0.05, end - word.time)
            result.append(Self.eased((t - word.time) / span))
        }
        return result
    }

    var body: some View {
        Group {
            if isInterlude {
                Text("•  •  •")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .shadow(color: Color.black.opacity(0.60), radius: 6, x: 0, y: 1)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if let words {
                karaokeText(words: words)
            } else {
                Text(line.text)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.96))
                    .shadow(color: Color.black.opacity(0.60), radius: 6, x: 0, y: 1)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, 16)
        .onReceive(clock.$lyricPosition) { t in
            guard let words else { return }
            let next = computeFills(at: t, words: words)
            if next != fills { fills = next }
        }
        .onAppear {
            if let words {
                fills = computeFills(at: clock.lyricPosition, words: words)
            }
        }
    }

    private func karaokeText(words: [LyricWord]) -> some View {
        let activeFills: [Double] = fills.count == words.count
            ? fills
            : computeFills(at: clock.lyricPosition, words: words)
        var combined = Text("")
        for (i, word) in words.enumerated() {
            let p = i < activeFills.count ? activeFills[i] : 1.0
            combined = combined + Text(word.text).foregroundStyle(Color.white.opacity(0.40 + 0.60 * p))
        }
        return combined
            .font(.system(size: 15, weight: .semibold))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.82)
            .frame(maxWidth: .infinity, alignment: .center)
            .shadow(color: Color.black.opacity(0.60), radius: 6, x: 0, y: 1)
    }
}
