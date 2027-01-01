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
    /// 카드 위에 뜨는 싱크 가사 한 줄 높이 · 카드와의 간격.
    static let lyricHeight: CGFloat = 22
    static let lyricGap: CGFloat = 10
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
}

/// 카드 등장/퇴장 모션.
enum LockCardMotion {
    /// 잠금 · 미리보기 등장 — 살짝 탄성 있는 스프링.
    static let enter = Animation.spring(response: 0.44, dampingFraction: 0.80)
    /// 잠금 해제 — crisp fade-out (0.22초 뒤 창을 내리고 space에서 분리).
    static let exit = Animation.easeIn(duration: 0.22)
}

/// 잠금화면 리퀴드 글래스 Now Playing 카드 (v2.4.2 — 정품 Apple Liquid Glass · iOS 26 4행 레이아웃).
/// - macOS 26+ 에서는 진짜 Apple Liquid Glass API(`NSGlassEffectView` · `.regular`)를 쓴다.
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

    /// 카드 위 싱크 가사 한 줄 — 설정 ON · 실제 가사가 있을 때만.
    private var lyricText: String {
        guard settings.lockScreenNowPlayingShowLyrics, engine.hasTrack, !engine.lyrics.isEmpty else { return "" }
        return engine.barText
    }

    private var duration: Double { max(0, engine.snapshot.duration) }

    private var liveProgress: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(engine.position / duration, 0), 1))
    }

    /// 표시용 진행 비율 / 위치 — 드래그 중이면 손가락을 따라간다.
    private var shownFraction: CGFloat { scrubFraction ?? liveProgress }
    private var shownPosition: Double {
        if let f = scrubFraction { return Double(f) * duration }
        return engine.position
    }

    /// 표시용 음량(0…100) — 드래그 중이면 드래그 값을 따른다.
    private var volumeValue: Double {
        if let f = volumeFraction { return Double(f) * 100 }
        return system.isMuted ? 0 : system.volume
    }

    var body: some View {
        VStack(spacing: 0) {
            lyricLine
                .frame(width: LockCardLayout.width, height: LockCardLayout.lyricHeight, alignment: .center)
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

    private var lyricLine: some View {
        ZStack {
            if !lyricText.isEmpty {
                Text(lyricText)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.96))
                    .shadow(color: Color.black.opacity(0.55), radius: 6, x: 0, y: 1)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .id(lyricText)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .animation(.easeInOut(duration: 0.28), value: lyricText)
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
            Image(nsImage: art)
                .resizable()
                .aspectRatio(contentMode: .fill)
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
            // ★ 즐겨찾기 — 평소엔 참고 화면처럼 회색 단색 별, 좋아요면 노란 별
            Button(action: { engine.toggleLoved() }) {
                Image(systemName: "star.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(engine.isLoved ? Color(hexValue: 0xFFD60A) : Color.white.opacity(0.56))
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

            // AirPlay / 오디오 출력 — 기존 노치 카드의 airplayaudio 버튼과 같은 동작
            Button(action: openAirPlayPicker) {
                Image(systemName: "airplayaudio")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.56))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 50))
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

    // MARK: - Actions

    /// AirPlay/오디오 출력 선택기 — 기존 노치 카드(`NotchExpandedView`)의 airplayaudio 버튼과 동일하게
    /// 사운드 설정의 출력 패널을 연다.
    private func openAirPlayPicker() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound") {
            NSWorkspace.shared.open(url)
        }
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

/// AppKit `NSGlassEffectView`(.regular) — macOS 26의 진짜 Liquid Glass API.
/// 실제 배경화면을 굴절·블러해 iOS 26 잠금화면 '지금 재생 중' 카드처럼 밝고 맑게 비친다.
@available(macOS 26.0, *)
struct NativeLiquidGlassSurface: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = cornerRadius
        glass.tintColor = nil
        return glass
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
    }
}

/// macOS 26+ 카드 표면 — 정품 유리 위에 아주 옅은 가독성 그라데이션 + 윗면 스페큘러 광택
/// + 선명한 헤어라인 스페큘러 엣지(0.8pt)만 얹는다. 짙은 스크림·틴트 박스는 없다.
@available(macOS 26.0, *)
private struct NativeGlassCardBackdrop: View {
    var cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            NativeLiquidGlassSurface(cornerRadius: cornerRadius)

            // 아주 옅은 가독성 그라데이션 — 유리를 어둡게 덮지 않고 흰 글자만 살짝 받쳐 준다
            LinearGradient(colors: [Color.black.opacity(0.10), Color.black.opacity(0.04)],
                           startPoint: .top, endPoint: .bottom)
                .clipShape(shape)

            // 유리 윗면 스페큘러 광택
            LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.0)],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.28))
                .clipShape(shape)

            // 선명한 헤어라인 스페큘러 엣지
            shape.strokeBorder(
                LinearGradient(colors: [Color.white.opacity(0.34), Color.white.opacity(0.12), Color.white.opacity(0.07)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.8
            )

            // 안쪽 상단 모서리의 얇은 스페큘러 하이라이트 헤어라인
            shape.inset(by: 1.0)
                .stroke(
                    LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.04), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.40)),
                    lineWidth: 1
                )
        }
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

// MARK: - 잠금화면 전체 앨범 배경 (v2.4.2 — 카드 안 앨범 표지를 누르면 펼쳐짐)

/// 잠금화면 전체를 덮는 앨범 배경 — 카드 창 **바로 아래**에 깔리는 전용 SkyLight 창의 내용.
/// - 화면 전체: 현재 앨범 표지를 크게 블러·어둡게 깐 앰비언트 배경(하드 엣지·검은 띠 없이 꽉 채움).
/// - 카드 영역 위: 또렷한 큰 앨범 표지(둥근 모서리 + 부드러운 그림자)가 가운데에 떠오른다.
/// - 배경 아무 곳이나 누르거나 카드의 앨범 표지를 다시 누르면 부드럽게 접힌다.
struct LockFullArtBackdropView: View {
    @ObservedObject var controller: LockScreenNowPlayingController
    @ObservedObject var engine: PlayerEngine
    let screenSize: CGSize
    /// 카드 영역(아래 여유 + 카드 높이 + 가사 줄 + 여유) — 앨범은 이 위의 빈 공간 가운데에 놓인다.
    let bottomInset: CGFloat

    @State private var appeared = false

    private var palette: NotchPalette { engine.albumPalette }

    /// 카드 영역 위에 들어갈 수 있는 크기에서 정한 큰 앨범 한 변(최대 460pt).
    private var artSide: CGFloat {
        let available = max(120, screenSize.height - bottomInset - 36)
        return min(screenSize.width * 0.62, available * 0.86, 460)
    }

    var body: some View {
        ZStack {
            ambientFill
            artwork
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .contentShape(Rectangle())
        .onTapGesture { controller.setFullArtExpanded(false) }
        .onAppear {
            withAnimation(.spring(response: 0.46, dampingFraction: 0.82)) { appeared = true }
        }
    }

    /// 화면 전체 앰비언트 — 앨범 표지를 꽉 채워 크게 블러하고 살짝 어둡게 깐다.
    @ViewBuilder private var ambientFill: some View {
        ZStack {
            if let art = engine.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: screenSize.width, height: screenSize.height)
                    .blur(radius: 64, opaque: true)
                    .scaleEffect(1.18)
                    .saturation(1.32)
                    .brightness(-0.10)
            } else {
                LinearGradient(colors: [palette.accentColor.opacity(0.85), Color.black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }

            // 가독성용 어두운 스크림 — 위는 살짝, 아래(카드·시계 자리)는 더 어둡게
            LinearGradient(colors: [Color.black.opacity(0.20), Color.black.opacity(0.32), Color.black.opacity(0.48)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .clipped()
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 1.04)
    }

    @ViewBuilder private var artwork: some View {
        Group {
            if let art = engine.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [palette.accentColor, Color.black.opacity(0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: max(28, artSide * 0.32), weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.75))
                }
            }
        }
        .frame(width: artSide, height: artSide)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 40, x: 0, y: 24)
        .scaleEffect(appeared ? 1 : 0.88)
        .opacity(appeared ? 1 : 0)
        // 카드 영역 위의 빈 공간 가운데에 놓는다.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, bottomInset)
    }
}
