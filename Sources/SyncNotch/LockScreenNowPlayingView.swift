import SwiftUI
import AppKit
import QuartzCore

/// 잠금화면 리퀴드 글래스 재생 카드 (v2.4.0) 레이아웃 상수.
/// 컨트롤러의 SkyLight 창 프레임과 SwiftUI 카드 크기가 이 값을 함께 쓴다.
enum LockCardLayout {
    /// 카드 폭 (~390–430pt).
    static let width: CGFloat = 412
    /// 카드 높이 (표지 행 52 + 진행 막대 26 + 컨트롤 44 + 여백).
    static let height: CGFloat = 184
    /// 리퀴드 글래스 라운드 모서리.
    static let cornerRadius: CGFloat = 24
    /// 화면 아래에서 카드 아래 모서리까지의 여유 (56–68pt — 노치·시계·비밀번호 칸과 겹치지 않음).
    static let bottomMargin: CGFloat = 64
    /// 카드 위에 뜨는 싱크 가사 한 줄 높이 · 카드와의 간격.
    static let lyricHeight: CGFloat = 22
    static let lyricGap: CGFloat = 10
    /// 창 가장자리의 투명 여유 — 창 그림자와 가사가 잘리지 않게.
    static let shadowPadding: CGFloat = 36

    static var windowWidth: CGFloat { width + shadowPadding * 2 }
    static var windowHeight: CGFloat { shadowPadding * 2 + lyricHeight + lyricGap + height }

    /// 화면 좌표(origin 아래-왼쪽) 기준 창 프레임 — 화면 아래 가운데.
    static func windowFrame(screenFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.midX - windowWidth / 2,
               y: screenFrame.minY + bottomMargin - shadowPadding,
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

/// 잠금화면 리퀴드 글래스 Now Playing 카드 (v2.4.0).
/// - 아이폰 잠금 화면처럼 화면 아래 가운데에 반투명 유리 카드가 떠오른다.
/// - macOS 27의 움직이는 배경·시계는 그대로 두고 그 앞에 카드만 얹는다(배경화면 토글과 무관).
/// - 행 1: 52pt 앨범 표지 · 흰색 곡 제목 · 회색 가수 · 작은 6바 스펙트럼
/// - 행 2: 캡슐 진행 막대 · 경과(`0:58`) · 남은 시간(`-3:04`)
/// - 행 3: ◀◀ · ❚❚/▶ · ▶▶ · 즐겨찾기 별 — `PlayerEngine` 명령에 바로 연결, Apple 바운스 눌림 피드백
/// - 카드 위: 설정이 켜져 있고 가사가 있으면 현재 구간 싱크 가사 한 줄(흰색, 부드러운 페이드).
struct LockScreenNowPlayingView: View {
    @ObservedObject var controller: LockScreenNowPlayingController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: PlayerEngine
    @ObservedObject var spectrum: SpectrumEngine

    private var palette: NotchPalette {
        resolvedPalette(settings: settings, engine: engine)
    }

    /// 카드 위 싱크 가사 한 줄 — 설정 ON · 실제 가사가 있을 때만.
    private var lyricText: String {
        guard settings.lockScreenNowPlayingShowLyrics, engine.hasTrack, !engine.lyrics.isEmpty else { return "" }
        return engine.barText
    }

    private var progress: CGFloat {
        let total = engine.snapshot.duration
        guard total > 0 else { return 0 }
        return CGFloat(min(max(engine.position / total, 0), 1))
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

    // MARK: - 카드 위 싱크 가사 한 줄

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

    // MARK: - 리퀴드 글래스 카드

    private var card: some View {
        VStack(spacing: 0) {
            topRow
            Spacer(minLength: 10)
            progressRow
            Spacer(minLength: 10)
            controlsRow
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 15)
        .frame(width: LockCardLayout.width, height: LockCardLayout.height)
        .background(glassBackground)
    }

    /// Apple Liquid Glass — 진짜 macOS 유리 재질(뒤 배경화면을 흐리게 비춤) + 옅은 다크 스크림 + 앨범 강조색 틴트
    /// + 유리 윗면 스페큘러 광택 + 얇은 흰색 모서리 스트로크 + 안쪽 상단 하이라이트 헤어라인.
    private var glassBackground: some View {
        let shape = RoundedRectangle(cornerRadius: LockCardLayout.cornerRadius, style: .continuous)
        return ZStack {
            LiquidGlassMaterialView(material: .hudWindow)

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
            // 안쪽 상단 모서리의 얇은 스페큘러 하이라이트 (Color.white.opacity(0.24) 헤어라인)
            shape.inset(by: 1.2)
                .stroke(
                    LinearGradient(colors: [Color.white.opacity(0.24), Color.white.opacity(0.05), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.42)),
                    lineWidth: 1
                )
        )
    }

    // MARK: - 행 1: 앨범 표지 · 제목/가수 · 스펙트럼

    private var topRow: some View {
        HStack(alignment: .center, spacing: 14) {
            artworkView
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.7)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(engine.displayTitle)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(engine.hasTrack ? 1.0 : 0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(engine.displayArtist)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.56))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 작은 실시간 6바 스펙트럼 (앨범 색 · 직접 지정 색 설정을 그대로 따른다)
            SpectrumView(bars: spectrum.bars, palette: palette, barWidth: 3, spacing: 2.6, maxHeight: 28, minHeight: 4)
                .frame(width: 32, height: 28)
                .opacity(engine.hasTrack ? 1.0 : 0.28)
        }
        .frame(height: 52)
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

    // MARK: - 행 2: 캡슐 진행 막대 · 경과 · 남은 시간

    private var progressRow: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.22))
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.92))
                        .frame(width: max(6, geo.size.width * progress))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: 6)

            HStack(spacing: 8) {
                Text(formatClock(engine.position))
                Spacer(minLength: 0)
                Text("-\(formatClock(max(0, engine.snapshot.duration - engine.position)))")
            }
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.62))
        }
    }

    // MARK: - 행 3: 이전 · 재생/일시정지 · 다음 · 즐겨찾기

    private var controlsRow: some View {
        ZStack {
            HStack(spacing: 34) {
                Button(action: { engine.previousTrack() }) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 46))

                Button(action: { engine.togglePlayPause() }) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.16))
                        Circle()
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(Color.white)
                            .contentTransition(.symbolEffect(.replace))
                            .offset(x: engine.isPlaying ? 0 : 1.5)
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.86, haloSize: 56))

                Button(action: { engine.nextTrack() }) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 46))
            }

            HStack {
                Spacer(minLength: 0)
                Button(action: { engine.toggleLoved() }) {
                    Image(systemName: engine.isLoved ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(engine.isLoved ? Color(hexValue: 0xFFD60A) : Color.white.opacity(0.66))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AppleBounceButtonStyle(pressedScale: 0.84, haloSize: 40))
            }
        }
        .frame(height: 44)
    }
}

// MARK: - AppKit 유리 재질 (NSVisualEffectView)

/// AppKit `NSVisualEffectView`를 감싸 진짜 macOS 유리 재질(뒤 배경화면을 흐리게 비추는 반투명)을 그린다.
/// `.active` 상태라 앱이 뒤에 있거나 잠금 화면 space 위에 있어도 항상 같은 유리에 비친다.
struct LiquidGlassMaterialView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        view.appearance = NSAppearance(named: .darkAqua)
        // SwiftUI 마스크와 별개로 AppKit 레이어 자체도 카드 모서리로 둥글게 잘라 둔다.
        view.wantsLayer = true
        view.layer?.cornerRadius = LockCardLayout.cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material { view.material = material }
        if view.state != .active { view.state = .active }
        if view.blendingMode != .behindWindow { view.blendingMode = .behindWindow }
    }
}
