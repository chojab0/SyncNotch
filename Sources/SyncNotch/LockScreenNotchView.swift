import SwiftUI

/// 잠금 화면에서 노치에 뜨는 연출.
/// 왼쪽: lock.fill → (해제) lock.open.fill, 오른쪽: Touch ID 지문 스캔 펄스 또는 비밀번호 마스크 글리프.
/// 해제 순간 글로우 링 + 다이나믹 아일랜드식 스케일 바운스 + 민트 체크 플래시.
struct LockScreenNotchView: View {
    let presentation: LockScreenManager.LockPresentation
    let metrics: NotchMetrics
    let palette: NotchPalette

    private var stage: LockScreenManager.LockPresentation.Stage { presentation.stage }
    private var tint: Color { Color.syncMint }

    var body: some View {
        let m = metrics
        let shape = CompactNotchShape(bottomRadius: m.hasNotch ? 12 : m.notchHeight / 2, roundTop: !m.hasNotch)
        ZStack(alignment: .top) {
            // 해제 순간 퍼지는 글로우 링
            shape
                .stroke(tint, lineWidth: 2)
                .frame(width: m.compactWidth, height: m.notchHeight)
                .scaleEffect(1.0 + ringProgress * 0.10)
                .opacity(ringOpacity)
                .blur(radius: 0.4)

            shape
                .fill(Color.black)
                .frame(width: m.compactWidth, height: m.notchHeight)

            HStack(spacing: 0) {
                // 왼쪽: 잠금 아이콘
                ZStack {
                    Image(systemName: stage == .locked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(stage == .locked ? Color.white.opacity(0.92) : tint)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: stage)
                }
                .frame(width: m.wingWidth, height: m.notchHeight)

                Spacer(minLength: 0)

                // 오른쪽: Touch ID 지문 스캔 또는 비밀번호 마스크 글리프 → 해제 순간 체크 플래시
                ZStack {
                    if stage == .flash {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(tint)
                            .symbolEffect(.bounce, value: stage)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else if presentation.biometric {
                        TouchIDPulseView(active: stage == .locked, tint: tint)
                            .transition(.opacity)
                    } else {
                        PasswordMaskField(active: stage == .locked)
                            .transition(.opacity)
                    }
                }
                .frame(width: m.wingWidth + 4, height: m.notchHeight)
                .animation(.spring(response: 0.32, dampingFraction: 0.62), value: stage)
            }
            .frame(width: m.compactWidth, height: m.notchHeight)
        }
        .frame(width: m.compactWidth, height: m.notchHeight, alignment: .top)
        .scaleEffect(stage == .unlocking ? 1.05 : (stage == .flash ? 1.03 : 1.0), anchor: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.55), value: stage)
        .onAppear {
            if stage == .unlocking { startRing() }
        }
        .onChange(of: stage) { _, newValue in
            if newValue == .unlocking {
                startRing()
            } else if newValue == .locked {
                ringProgress = 1.0
                ringOpacity = 0.0
            }
        }
    }

    @State private var ringProgress: CGFloat = 1.0
    @State private var ringOpacity: Double = 0.0

    private func startRing() {
        ringProgress = 0.0
        ringOpacity = 0.95
        withAnimation(.easeOut(duration: 0.70)) {
            ringProgress = 1.0
            ringOpacity = 0.0
        }
    }
}

/// Apple Duo에서 영감을 받은 지문 인식 스캔 펄스 (동심원이 은은하게 퍼져 나간다).
struct TouchIDPulseView: View {
    let active: Bool
    let tint: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<2, id: \.self) { i in
                    let phase = (t * 0.72 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0)
                    Circle()
                        .stroke(tint.opacity((1.0 - phase) * 0.55), lineWidth: 1.3)
                        .frame(width: 15, height: 15)
                        .scaleEffect(1.0 + CGFloat(phase) * 1.15)
                }
                Circle()
                    .fill(tint.opacity(0.16))
                    .frame(width: 24, height: 24)
                    .blur(radius: 4)
                Image(systemName: "touchid")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.95))
            }
        }
    }
}

/// Touch ID가 없는(비밀번호 모드) 기기를 위한 연출:
/// `@ # $ % ^ & ! *` 글리프가 슬롯을 하나씩 번갈아 가며 부드럽게 페이드 인/아웃한다.
struct PasswordMaskField: View {
    let active: Bool
    private let glyphs = ["@", "#", "$", "%", "^", "&", "!", "*"]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.42)) { timeline in
            let step = Int(timeline.date.timeIntervalSinceReferenceDate / 0.42)
            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { slot in
                    let updated = latestUpdateStep(slot: slot, current: step)
                    let cycle = updated / 4
                    let glyph = glyphs[abs(cycle * 5 + slot * 3 + 1) % glyphs.count]
                    Text(glyph)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(active ? (slot == step % 4 ? 0.95 : 0.42) : 0.12))
                        .frame(width: 8)
                        .contentTransition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.34), value: step)
        }
    }

    private func latestUpdateStep(slot: Int, current: Int) -> Int {
        let diff = ((current - slot) % 4 + 4) % 4
        return current - diff
    }
}
