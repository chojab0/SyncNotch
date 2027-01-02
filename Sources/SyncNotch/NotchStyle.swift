import SwiftUI
import AppKit
import Combine

// MARK: - 색

extension Color {
    static let syncMint = Color(red: 0.204, green: 0.961, blue: 0.647)   // #34F5A5

    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.init(hexValue: UInt32(value & 0xFFFFFF))
    }

    init(hexValue: UInt32) {
        let r = Double((hexValue >> 16) & 0xFF) / 255.0
        let g = Double((hexValue >> 8) & 0xFF) / 255.0
        let b = Double(hexValue & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

extension NotchPalette {
    var topColor: Color { Color(nsColor: top) }
    var bottomColor: Color { Color(nsColor: bottom) }
    var accentColor: Color { Color(nsColor: accent) }
}

/// 설정(색상 모드)에 따라 최종 팔레트를 고른다.
@MainActor
func resolvedPalette(settings: SettingsStore, engine: PlayerEngine) -> NotchPalette {
    if settings.colorMode == .custom {
        return NotchPalette.from(hexString: settings.customColorHex)
    }
    return engine.albumPalette
}

func formatClock(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", total / 60, total % 60)
}

// MARK: - 모션 (v2.2: 모든 노치 상태 전환이 하나의 연속 스프링으로 이어진다)

/// 접힘 ↔ 펼침 ↔ HUD/연결/충전 ↔ 잠금/해제까지 — 노치의 모든 상태 전환에 같은 스프링을 쓴다.
enum NotchMotion {
    /// 커질 때(펼침 · 보조 알약 등장): 살짝 탄성 있는 다이나믹 아일랜드 스프링.
    static let expand = Animation.spring(response: 0.42, dampingFraction: 0.68)
    /// 줄어들 때(접힘 · 보조 알약 퇴장): v2.6.2 — "인 아웃 그거 해야지" — 가속 후 부드럽게 감속하는 크리스프한 ease-in-out 커브.
    static let collapse = Animation.spring(response: 0.36, dampingFraction: 0.78)
    /// v2.6.2 — 접기 1단계에서 펼친 카드 내용이 알약이 좁혀지는 동안 먼저 빠르게 사라지는 ease-out (날개 복귀와 박자를 맞춘다).
    static let collapseContentFade = Animation.easeOut(duration: 0.15)
    /// 잠금 해제 → 컴팩트 노치: 접힘과 같은 스프링으로 끊김 없이 이어진다.
    static let seamless = Animation.spring(response: 0.32, dampingFraction: 0.96)
    /// 펼침 시작 직전, 접힌 날개의 작은 앨범 아트·스펙트럼을 순식간에 집어넣는 ease-in (v2.3)
    static let wingRecede = Animation.easeIn(duration: 0.075)
    /// v2.6.0 — 펼치기 1단계: 컴팩트 날개 내용(아트·스펙트럼 또는 타이머 링·시간)이 가운데로 오므라들며 사라지는 ease-in (~0.11초).
    /// 이 동작이 끝난 뒤에야 펼친 카드가 바깥으로 피어난다 ("노치가 안쪽으로 사라짐 >> 펼쳐짐").
    static let wingTuck = Animation.timingCurve(0.55, 0.0, 1.0, 0.45, duration: 0.12)
    /// v2.6.0 — 접기 2단계: 카드가 notchWidth까지 닫힌 뒤 컴팩트 날개 내용이 바깥으로 미끄러져 나오는 스프링 (~0.12초).
    static let wingReveal = Animation.spring(response: 0.32, dampingFraction: 0.68)
    /// v2.6.0 — 펼치기 1단계(날개 오므라들기) 지속 시간(초).
    static let wingTuckDuration: Double = 0.12
    /// v2.6.0 — 접기 1단계: 펼친 카드가 notchWidth까지 닫히는 `collapse` 스프링이 정착할 때까지 기다리는 시간(초).
    /// 이 시간 뒤에야 컴팩트 날개 내용이 다시 나타난다 ("노치가 없어짐 >> 노치가 표시됨").
    static let collapseSettleDelay: Double = 0.22
    /// v2.6.0 — 접기 2단계 날개 등장 스프링이 끝난 뒤 `.visible`로 정리하기까지의 시간(초).
    static let wingRevealSettleDelay: Double = 0.20
    /// 펼칠 때만 7.5pt → 0pt로 걷히는 초점 모션 블러 (v2.5.4 — 120Hz에서도 눈에 보이도록 7.5pt · 0.28초 ease-out)
    static let expandFocusBlur = Animation.easeOut(duration: 0.28)
    /// 펼침 시작 후 날개 내용이 다시 드러나기까지의 짧은 지연(초)
    static let wingRecedeDelay: Double = 0.075
    /// 펼친 카드가 자리를 잡을 무렵 아트·스펙트럼이 드러나기까지의 지연(초)
    static let wingRevealDelay: Double = 0.12
    /// 펼침 시작 순간의 모션 블러 반경(pt) — 접힐 때는 항상 0pt (v2.5.4: 3 → 7.5pt, 펼침 시작과 동시에 즉시 적용)
    static let expandBlurRadius: CGFloat = 7.5
    /// HUD 내용 교체(음량 ↔ 밝기) — 알약 폭을 흔들지 않고 아이콘·숫자만 조용히 바꾸는 전환 (v2.3)
    /// v2.6.1 — HUD 내용 교체·진행 막대가 음량/밝기 키 연타를 즉각 따라가는 초고속 스프링("상태바가 좀 느리게 작동하고 부드럽게 움직이지가 않음").
    /// easeOut 0.14 → 응답 0.14 · 감쇠 0.90 스프링: 거의 바로 붙되 끝에서 살짝만 부드럽게 정착한다.
    static let hudContentSwap = Animation.spring(response: 0.14, dampingFraction: 0.90)
    /// v2.6.1 — HUD 진행 막대 채움(`toast.level`) 전용 스프링.
    static let hudBar = Animation.spring(response: 0.14, dampingFraction: 0.90)
}

// MARK: - 모양

// MARK: v2.5.2 노치 상단 이음새 (부드러운 역라운드 · 기존 직각)

/// 노치 실루엣의 위 좌우 모서리를 화면 위 베젤로 오목하게 이어 주는 **역라운드(concave fillet) 이음새**의 반지름.
/// boringNotch · 아이폰 다이나믹 아일랜드처럼 노치 윗면이 베젤에 자연스럽게 녹아들어 "이음새"가 사라져 보인다.
enum NotchEar {
    /// 컴팩트 · 보조 알약(HUD · 연결 · 충전) · 타이머 날개 · 잠금 알약 — 한 줄(노치 높이 안팎).
    static let compactRadius: CGFloat = 7
    /// 펼친 카드 · 알람(울림) 카드 — 큰 카드.
    static let expandedRadius: CGFloat = 13

    /// 지금 상태의 역라운드 반지름. `roundTop`(노치 없는 디스플레이의 떠 있는 알약)이거나 `straight`면 0(기존 직각).
    static func radius(style: NotchTopCornerStyle, isWideCard: Bool, roundTop: Bool) -> CGFloat {
        guard !roundTop, style == .smooth else { return 0 }
        return isWideCard ? expandedRadius : compactRadius
    }
}

/// 베젤에 flush인 노치 실루엣 경로를 만든다.
/// - `rect`는 **이음새(귀)까지 포함한 전체 실루엣** 영역이다 — 알약 몸통은 좌우로 `topEarRadius`만큼 안쪽이다.
///   (`topEarRadius == 0`이면 rect 전체가 몸통 = 기존 모양 그대로)
enum NotchSilhouettePath {
    /// - Parameters:
    ///   - bottomRadius: 아래 두 모서리 반지름.
    ///   - topEarRadius: 위 좌우 모서리의 오목한 역라운드 반지름(0이면 위는 직각).
    ///   - circularBottom: true면 아래 모서리를 변에 정확히 접하는 원호로(컴팩트), false면 이차곡선으로(펼친 카드).
    static func path(in rect: CGRect, bottomRadius: CGFloat, topEarRadius: CGFloat, circularBottom: Bool) -> Path {
        let ear = max(0, min(topEarRadius, min(rect.width / 2 - 0.5, rect.height / 2)))
        let bodyMinX = rect.minX + ear
        let bodyMaxX = rect.maxX - ear
        let bodyWidth = max(0, bodyMaxX - bodyMinX)
        let r = max(0, min(bottomRadius, min(bodyWidth, rect.height) / 2))
        let hasEar = ear > 0.01

        var p = Path()
        if hasEar {
            // 위 베젤과 만나는 바깥 끝에서 시작 → 오목한 필렛을 그리며 몸통 왼쪽 변으로 내려간다.
            // (시작점의 접선은 수평, 끝점의 접선은 수직 → 베젤과 몸통 변 모두에 매끄럽게 접한다)
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: bodyMinX, y: rect.minY + ear),
                           control: CGPoint(x: bodyMinX, y: rect.minY))
        } else {
            p.move(to: CGPoint(x: bodyMinX, y: rect.minY))
        }

        if r > 0.01 && circularBottom {
            // v2.4.3 — 아래 두 모서리를 두 변에 정확히 접하는 원호로 그려 더 둥글고 매끄러운 연속 곡률을 만든다.
            p.addArc(tangent1End: CGPoint(x: bodyMinX, y: rect.maxY),
                     tangent2End: CGPoint(x: bodyMaxX, y: rect.maxY), radius: r)
            p.addArc(tangent1End: CGPoint(x: bodyMaxX, y: rect.maxY),
                     tangent2End: CGPoint(x: bodyMaxX, y: rect.minY), radius: r)
        } else if r > 0.01 {
            p.addLine(to: CGPoint(x: bodyMinX, y: rect.maxY - r))
            p.addQuadCurve(to: CGPoint(x: bodyMinX + r, y: rect.maxY),
                           control: CGPoint(x: bodyMinX, y: rect.maxY))
            p.addLine(to: CGPoint(x: bodyMaxX - r, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: bodyMaxX, y: rect.maxY - r),
                           control: CGPoint(x: bodyMaxX, y: rect.maxY))
        } else {
            p.addLine(to: CGPoint(x: bodyMinX, y: rect.maxY))
            p.addLine(to: CGPoint(x: bodyMaxX, y: rect.maxY))
        }

        if hasEar {
            // 오른쪽 몸통 변을 타고 올라와 베젤 쪽 바깥 끝으로 오목하게 휘어 마무리한다.
            p.addLine(to: CGPoint(x: bodyMaxX, y: rect.minY + ear))
            p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                           control: CGPoint(x: bodyMaxX, y: rect.minY))
        }
        p.closeSubpath()
        return p
    }
}

/// 접힌 노치: 위는 화면에 flush, 아래 두 모서리만 둥글다.
/// roundTop = true면 노치 없는 디스플레이용 알약(네 모서리 모두 둥글게).
/// v2.5.2 — `topEarRadius > 0`이면 위 좌우 모서리가 바깥 위쪽으로 오목하게 휘는 역라운드 이음새가 된다.
/// (이때 `path(in:)`의 rect는 좌우로 `topEarRadius`씩 넓은 **전체 실루엣** 영역이다)
struct CompactNotchShape: Shape {
    var bottomRadius: CGFloat = 12
    var roundTop: Bool = false
    var topEarRadius: CGFloat = 0

    private var effectiveEar: CGFloat { roundTop ? 0 : max(0, topEarRadius) }

    /// 아래 모서리 반지름과 위 역라운드 이음새를 함께 애니메이션 보간한다 (접힘 ↔ 펼침).
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, effectiveEar) }
        set { bottomRadius = newValue.first; topEarRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        if roundTop {
            let r = min(bottomRadius, min(rect.width, rect.height) / 2)
            return Path(roundedRect: rect, cornerRadius: r)
        }
        return NotchSilhouettePath.path(in: rect, bottomRadius: bottomRadius,
                                        topEarRadius: effectiveEar, circularBottom: true)
    }
}

// MARK: - v2.5.5 고정 캔버스 알약 실루엣 (상단 들뜸 방지)

/// v2.5.5 — **절대 변하지 않는 패널 캔버스(rect)** 위에서 꼭대기를 `rect.minY`(화면 맨 위)에 못 박고
/// 그리는 노치 알약 실루엣. `width · height · bottomRadius · topEarRadius`를 `animatableData`로 보간해
/// 경로만 바꾸므로, 높이 스프링이 도는 모든 프레임에서 검은 알약 윗변이 화면 맨 위에 그대로 붙어 있다.
/// - 예전에는 `CompactNotchShape`를 `width × height` 프레임에 얹고 그 프레임 높이를 스프링으로 애니메이션했다.
///   표준 HUD처럼 높이가 바뀌는 순간 프레임·마스크·배경 레이어가 따로 보간되며 알약 윗변이 1~2프레임
///   아래로 처져 “상단 들뜸”으로 보였다. 이제 사각형 rect는 상수이고 경로만 애니메이션된다.
struct PillSilhouette: Shape {
    var width: CGFloat
    var height: CGFloat
    var bottomRadius: CGFloat
    var topEarRadius: CGFloat
    var roundTop: Bool = false

    private var effectiveEar: CGFloat { roundTop ? 0 : max(0, topEarRadius) }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(width, height), AnimatablePair(bottomRadius, topEarRadius)) }
        set {
            width = newValue.first.first
            height = newValue.first.second
            bottomRadius = newValue.second.first
            topEarRadius = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ear = effectiveEar
        let silhouetteWidth = max(1, width + ear * 2)
        let silhouetteHeight = max(1, height)
        // 항상 캔버스 윗변(rect.minY)에서 시작하고 가로 가운데 정렬 — 윗변이 움직일 수 없다.
        let r = CGRect(x: rect.midX - silhouetteWidth / 2, y: rect.minY, width: silhouetteWidth, height: silhouetteHeight)
        if roundTop {
            let radius = min(bottomRadius, min(r.width, r.height) / 2)
            return Path(roundedRect: r, cornerRadius: radius)
        }
        return NotchSilhouettePath.path(in: r, bottomRadius: bottomRadius,
                                        topEarRadius: ear, circularBottom: true)
    }
}

/// 펼친 노치: 위는 화면에 flush, 아래 모서리가 크게 둥근 다이나믹 아일랜드 모양.
/// v2.5.2 — `topEarRadius > 0`이면 위 좌우 모서리가 바깥 위쪽으로 오목하게 휘는 역라운드 이음새가 된다.
struct ExpandedNotchShape: Shape {
    var bottomRadius: CGFloat = 30
    var roundTop: Bool = false
    var topEarRadius: CGFloat = 0

    private var effectiveEar: CGFloat { roundTop ? 0 : max(0, topEarRadius) }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, effectiveEar) }
        set { bottomRadius = newValue.first; topEarRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        if roundTop {
            let r = min(bottomRadius, min(rect.width, rect.height) / 2)
            return Path(roundedRect: rect, cornerRadius: r)
        }
        return NotchSilhouettePath.path(in: rect, bottomRadius: bottomRadius,
                                        topEarRadius: effectiveEar, circularBottom: false)
    }
}

// MARK: - 버튼 스타일 (Apple 풍 눌림 + 스프링 바운스)

struct AppleBounceButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.84
    var haloSize: CGFloat = 36
    var haloOpacity: Double = 0.14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .background(
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? haloOpacity : 0))
                    .frame(width: haloSize, height: haloSize)
            )
            .animation(.spring(response: 0.28, dampingFraction: 0.58), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

// MARK: - 두께가 변하는 캡슐 슬라이더 (iOS/macOS 진행 막대 느낌)

// MARK: - v2.4.3 iOS 스타일 미세 탐색(Fine Scrubbing)

/// 진행 막대를 드래그할 때의 민감도 단계.
/// - 세로 거리: `< 24pt → 1.0×` · `24…60pt → 0.5×` · `> 60pt → 0.25×`
/// - 진행 막대 위에서 Force Click(`stage == 2`)이면 즉시 `.precision`(정밀 0.25×)으로 고정된다.
enum FineScrubTier: Equatable {
    case normal
    case fine
    case ultraFine
    case precision

    init(verticalOffset: CGFloat) {
        let d = abs(verticalOffset)
        if d > 60 { self = .ultraFine }
        else if d >= 24 { self = .fine }
        else { self = .normal }
    }

    var scale: CGFloat {
        switch self {
        case .normal: return 1.0
        case .fine: return 0.5
        case .ultraFine, .precision: return 0.25
        }
    }

    /// 툴팁에 붙는 배율 표시 — 1.0×는 표시하지 않는다.
    var label: String? {
        switch self {
        case .normal: return nil
        case .fine: return "0.5×"
        case .ultraFine: return "0.25×"
        case .precision: return "정밀 0.25×"
        }
    }
}

/// 스크럽 중 드래그 지점 위에 뜨는 시간 툴팁 (`1:23` 또는 `1:23 · 0.25×` / `1:23 · 정밀 0.25×`).
struct ScrubTimeTooltip: View {
    let time: String
    let tier: FineScrubTier

    private var label: String {
        if let scale = tier.label { return "\(time) · \(scale)" }
        return time
    }

    var body: some View {
        Text(label)
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.86))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 0.7)
            )
            .fixedSize()
            .shadow(color: Color.black.opacity(0.35), radius: 4, x: 0, y: 2)
    }
}

/// 가로 슬라이더 + 진행 막대 공용.
/// v2.4.3 — `timeTooltip: true`를 주면(iOS 음악 재생 막대처럼) 시간 툴팁과 미세 탐색이 켜진다:
/// 드래그 중 세로로 멀어지거나 Force Click하면 감도가 1.0× → 0.5× → 0.25×로 낮아져
/// 긴 곡도 초 단위로 세밀하게 고를 수 있다. 실제 탐색(seek)은 놀 때(onEditingChanged(false)) 한 번만 커밋한다.
struct NotchSlider: View {
    var value: Double
    var range: ClosedRange<Double>
    var trackHeight: CGFloat = 6.5
    var fillColor: Color = Color.white.opacity(0.58)
    var trackColor: Color = Color.white.opacity(0.22)
    var growsOnHover: Bool = true
    /// v2.4.3 — 진행 막대(초 단위)에만 켜는 시간 툴팁 + 미세 탐색.
    var timeTooltip: Bool = false
    var onChanged: (Double) -> Void
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragging = false
    @State private var hovering = false
    // v2.4.3 — 미세 탐색 상태
    @State private var dragFraction: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var lastVerticalOffset: CGFloat = 0
    @State private var scrubTier: FineScrubTier = .normal

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        return CGFloat((clamped - range.lowerBound) / span)
    }

    private var currentHeight: CGFloat {
        guard growsOnHover else { return trackHeight }
        return (hovering || dragging) ? trackHeight + 2.5 : trackHeight
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackColor)
                    .frame(height: currentHeight)
                Capsule(style: .continuous)
                    .fill(fillColor)
                    .frame(width: max(currentHeight, w * fraction), height: currentHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                            dragFraction = min(max(g.location.x / w, 0), 1)
                            lastDragX = g.location.x
                            lastVerticalOffset = 0
                            scrubTier = (timeTooltip && ForceTouchMonitor.shared.pressureStage >= 2) ? .precision : .normal
                            if timeTooltip { ForceTouchMonitor.shared.scrubBarActive = true }
                        } else if timeTooltip {
                            // v2.4.3 — iOS 스타일 미세 탐색: 수직 거리(또는 Force Click)로 민감도를 낮춘다.
                            lastVerticalOffset = g.location.y - g.startLocation.y
                            let force = ForceTouchMonitor.shared.pressureStage >= 2
                            applyScrubTier(force ? .precision : FineScrubTier(verticalOffset: lastVerticalOffset))
                            let dx = g.location.x - lastDragX
                            lastDragX = g.location.x
                            dragFraction = min(max(dragFraction + (dx / w) * scrubTier.scale, 0), 1)
                        } else {
                            dragFraction = min(max(g.location.x / w, 0), 1)
                        }
                        let f: CGFloat = timeTooltip ? dragFraction : min(max(g.location.x / w, 0), 1)
                        let v = range.lowerBound + Double(f) * (range.upperBound - range.lowerBound)
                        onChanged(v)
                    }
                    .onEnded { _ in
                        if timeTooltip { ForceTouchMonitor.shared.scrubBarActive = false }
                        dragging = false
                        scrubTier = .normal
                        lastVerticalOffset = 0
                        onEditingChanged(false)
                    }
            )
            .animation(.spring(response: 0.26, dampingFraction: 0.72), value: currentHeight)
            .overlay(alignment: .topLeading) {
                if timeTooltip && dragging {
                    ScrubTimeTooltip(time: formatClock(value), tier: scrubTier)
                        .position(x: tooltipCenterX(width: w), y: -13)
                        .allowsHitTesting(false)
                }
            }
            // Force Click(stage 2)은 포인터를 움직이지 않아도 즉시 정밀 0.25×로 전환한다.
            .onReceive(ForceTouchMonitor.shared.$pressureStage) { stage in
                guard dragging && timeTooltip else { return }
                applyScrubTier(stage >= 2 ? .precision : FineScrubTier(verticalOffset: lastVerticalOffset))
            }
        }
        .frame(height: max(trackHeight + 4, 14))
    }

    /// 감도 단계가 바뀌는 순간 한 번만 강한 트랙패드 햅틱 틱 (v2.5.4 — MultitouchSupport Force Touch 액추에이터, 실패 시 순정 .levelChange로 자동 대체).
    private func applyScrubTier(_ tier: FineScrubTier) {
        guard tier != scrubTier else { return }
        scrubTier = tier
        StrongHapticEngine.shared.thump(kind: .scrubTick)
    }

    private func tooltipCenterX(width w: CGFloat) -> CGFloat {
        let x = w * min(max(timeTooltip ? dragFraction : fraction, 0), 1)
        let half: CGFloat = 44
        return min(max(x, half), max(half, w - half))
    }
}

// MARK: - 스펙트럼 (6개 캡슐 막대, 위→아래 팔레트 그라데이션)

struct SpectrumView: View {
    let bars: [Double]
    let palette: NotchPalette
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 3
    var maxHeight: CGFloat = 32
    var minHeight: CGFloat = 5

    private let weights: [Double] = [0.88, 0.96, 1.0, 1.0, 0.96, 0.88]

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            ForEach(0..<6, id: \.self) { i in
                let v = i < bars.count ? bars[i] : 0.1
                let frac = min(1.0, max(0.0, v * weights[i] + 0.05))
                let h = minHeight + CGFloat(frac) * (maxHeight - minHeight)
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(colors: [palette.topColor, palette.bottomColor],
                                       startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: barWidth, height: h)
                    .frame(height: maxHeight, alignment: .center)
            }
        }
        .frame(height: maxHeight)
        // 바 높이는 30fps로 갱신되므로 전환을 짧게(0.055s) 유지해 박자에 즉각 반응하게 한다.
        .animation(.easeOut(duration: 0.055), value: bars)
    }
}
