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
    static let expand = Animation.spring(response: 0.35, dampingFraction: 0.72)
    /// 줄어들 때(접힘 · 보조 알약 퇴장): 실제 하드웨어 노치보다 좁아지지 않게 오버슈트 없이 정착.
    static let collapse = Animation.spring(response: 0.32, dampingFraction: 0.96)
    /// 잠금 해제 → 컴팩트 노치: 접힘과 같은 스프링으로 끊김 없이 이어진다.
    static let seamless = Animation.spring(response: 0.32, dampingFraction: 0.96)
    /// 펼침 시작 직전, 접힌 날개의 작은 앨범 아트·스펙트럼을 순식간에 집어넣는 ease-in (v2.3)
    static let wingRecede = Animation.easeIn(duration: 0.075)
    /// 펼칠 때만 3pt → 0pt로 걷히는 초점 모션 블러 (v2.3 · 0.14초 ease-out)
    static let expandFocusBlur = Animation.easeOut(duration: 0.14)
    /// 펼침 시작 후 날개 내용이 다시 드러나기까지의 짧은 지연(초)
    static let wingRecedeDelay: Double = 0.075
    /// 펼친 카드가 자리를 잡을 무렵 아트·스펙트럼이 드러나기까지의 지연(초)
    static let wingRevealDelay: Double = 0.12
    /// 펼침 시작 순간의 모션 블러 반경(pt) — 접힐 때는 항상 0pt
    static let expandBlurRadius: CGFloat = 3
    /// HUD 내용 교체(음량 ↔ 밝기) — 알약 폭을 흔들지 않고 아이콘·숫자만 조용히 바꾸는 전환 (v2.3)
    static let hudContentSwap = Animation.easeOut(duration: 0.14)
}

// MARK: - 모양

/// 접힌 노치: 위는 화면에 flush, 아래 두 모서리만 둥글다.
/// roundTop = true면 노치 없는 디스플레이용 알약(네 모서리 모두 둥글게).
struct CompactNotchShape: Shape {
    var bottomRadius: CGFloat = 12
    var roundTop: Bool = false

    /// 아래 모서리 반지름도 애니메이션 보간한다 (접힘 12 ↔ 펼침 32·26).
    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(bottomRadius, min(rect.width, rect.height) / 2)
        if roundTop {
            return Path(roundedRect: rect, cornerRadius: r)
        }
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // v2.4.3 — 아래 두 모서리를 이차곡선(모서리 가까이 붙는 얕은 곡선) 대신
        // 두 변에 정확히 접하는 원호로 그려 더 둥글고 매끄러운 연속 곡률을 만든다.
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                 tangent2End: CGPoint(x: rect.minX, y: rect.maxY),
                 radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                 tangent2End: CGPoint(x: rect.minX, y: rect.minY),
                 radius: r)
        p.closeSubpath()
        return p
    }
}

/// 펼친 노치: 위는 화면에 flush, 아래 모서리가 크게 둥근 다이나믹 아일랜드 모양.
struct ExpandedNotchShape: Shape {
    var bottomRadius: CGFloat = 30
    var roundTop: Bool = false

    func path(in rect: CGRect) -> Path {
        let r = min(bottomRadius, min(rect.width, rect.height) / 2)
        if roundTop {
            return Path(roundedRect: rect, cornerRadius: r)
        }
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY),
                       control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r),
                       control: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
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

    /// 감도 단계가 바뀌는 순간 한 번만 .alignment 촉각 틱.
    private func applyScrubTier(_ tier: FineScrubTier) {
        guard tier != scrubTier else { return }
        scrubTier = tier
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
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
