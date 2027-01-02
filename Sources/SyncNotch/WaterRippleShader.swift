import Foundation
import SwiftUI
import CoreGraphics

/// v2.4.0 — 라이브 가사 바탕화면의 **진짜 물결 왜곡(Metal `layerEffect`)** 셰이더 래퍼.
///
/// v2.6.5 — **렌더링에서 퇴역**: 준우 실기기 확인에서 남은 프레임 드랍의 유일한 원인이던 `layerEffect` 파문
/// 스테이지를 제거하고, 파문은 `LiveLyricsWallpaperController`의 순수 CoreAnimation `CAShapeLayer` 링으로 대체했다.
/// 이 파일은 (1) 파문 수명(`lifetime`)·앨범 모서리 반경(`albumCornerRadius`) 상수와
/// (2) `WaterRipple.metal` → 번들 `default.metallib`의 `syncnotchWaterRipple` 심볼(CI 빌드 검증 항목)을 위해 유지한다.
///
/// - `WaterRipple.metal`은 Xcode 빌드에서 앱 번들의 `Contents/Resources/default.metallib`로 컴파일된다.
/// - SwiftUI의 `ShaderLibrary.default`(앱 번들 기본 Metal 라이브러리)에서 `syncnotchWaterRipple` 함수를
///   찾아 `layerEffect`로 적용한다.
/// - v2.4.0: 기본 굴절 변위를 v2.3.3의 약 2.4배로 키우고, 강도(`strength` 0.2…2.0, 기본 1.2)를
///   셰이더 인자로 넘겨 설정 슬라이더로 조절할 수 있다.
/// - v2.4.4: 최대 변위가 64pt로 커져 `maxSampleOffset`을 72×72pt로 넓혔다(진주빛 유리 스페큘러 림 + 크로마틱 분산 2.6pt).
/// - v2.5.5: 그림자·무거운 흰 테두리 없이 **진짜 픽셀 색 굴절** — 파문 밴드(~52pt) 전체에서 UV를 최대로
///   약 31pt(기본 1.2) 밀고, R/G/B를 각각 변위×1.18 / ×1.00 / ×0.82 위치에서 샘플하는 프리즘 분산을 한다.
///   `maxSampleOffset` 72pt는 60pt × 1.18 = 70.8pt를 담을 수 있어 그대로 72×72pt다.
/// - v2.6.0: 프리즘 크로마틱 분산(3회 샘플)을 **완전히 제거**하고 beatpaper풍의 깨끗한
///   **단일 샘플 방사형 사인파 물결**(`sin(freq·local) · 가우시안 포락선 · 감쇠`)로 교체했다.
///   스페큘러는 양의 파동 마루에만 `+0.12 · crest`(어두운 그림자 링 없음). 최대 변위 26pt(기본 1.2)로
///   `maxSampleOffset` 72pt 안에 여유 있게 들어온다. 파문이 없을 때는 `layerEffect` 자체를 건너뛴다.
/// - `default.metallib`이 번들에 없거나(비정상 실행 환경) 좌표가 아직 준비되지 않았으면 `nil`을 돌려주고,
///   화면은 효과 없이 원본 배경을 그대로 그린다 — 앱이 크래시하지 않는다.
enum WaterRippleShader {
    /// `WaterRipple.metal`의 `[[ stitchable ]]` 함수 이름.
    static let functionName = "syncnotchWaterRipple"
    /// 파문 하나의 수명(초) — `LiveWallpaperRippleModel`의 drop.duration과 같다.
    static let lifetime: Double = 1.65
    /// v2.6.0 — 단일 샘플 방사형 사인파 물결: 최대 변위 26pt × 2.0(강도 상한) = 52pt를 담을 수 있는 72×72pt 여유.
    static let maxSampleOffset = CGSize(width: 72, height: 72)
    /// v2.6.1 — 렌더 배율이 반영된 최대 샘플 오프셋. `layerEffect`를 0.5× 레이어에 걸면 레이어 좌표 기준으로 36×36pt.
    static func scaledMaxSampleOffset(renderScale: CGFloat) -> CGSize {
        let rs = max(0.05, min(1.0, renderScale))
        return CGSize(width: maxSampleOffset.width * rs, height: maxSampleOffset.height * rs)
    }
    /// 앨범 표지 모서리 반경 — 라이브 가사 바탕화면의 앨범 클립 모양(26pt)과 같다.
    static let albumCornerRadius: Double = 26
    /// 물결 강도 기본값 · 범위 (설정 슬라이더 `wallpaperRippleStrength`와 같은 값).
    static let defaultStrength: Double = 1.2
    static let strengthRange: ClosedRange<Double> = 0.2...2.0

    /// 컴파일된 Metal 기본 라이브러리가 앱 번들 안에 실제로 있는지 (런타임 가드).
    static let isAvailable: Bool = {
        Bundle.main.url(forResource: "default", withExtension: "metallib") != nil
    }()

    /// 현재 시각 기준 파문 나이를 계산해 `layerEffect`용 `Shader`를 만든다.
    /// 파문이 없거나 앨범 프레임이 아직 측정되지 않았으면 nil.
    /// v2.6.1 — `renderScale`: `layerEffect`가 걸리는 레이어의 배율(1.0 = 풀사이즈, 0.5 = 0.5× 저해상도 레이어).
    /// 배율을 넘겨 주면 셰이더의 pt 상수(파장·링 폭·변위·최대 오프셋)를 레이어 단위로 맞춰
    /// 업스케일 뒤에도 시각적 크기·파장·속도가 풀사이즈와 똑같이 보인다.
    static func makeShader(now: TimeInterval,
                           drops: [LiveWallpaperRippleModel.Drop],
                           viewSize: CGSize,
                           albumFrame: CGRect,
                           tint: SIMD3<Float>,
                           strength: Double,
                           renderScale: CGFloat = 1.0) -> Shader? {
        guard isAvailable, viewSize.width > 1, viewSize.height > 1,
              albumFrame.width > 1, albumFrame.height > 1 else { return nil }
        let rs = max(0.05, min(1.0, renderScale))
        // 최신 파문 최대 4개 — 각 파문의 나이(초)를 float4로 넘긴다(비활성 슬롯은 -1).
        var ages = SIMD4<Float>(-1, -1, -1, -1)
        for (index, drop) in drops.suffix(4).enumerated() {
            ages[index] = Float(now - drop.born)
        }
        let clampedStrength = Float(min(strengthRange.upperBound, max(strengthRange.lowerBound, strength)))
        let arguments: [Shader.Argument] = [
            .float2(Float(viewSize.width) * Float(rs), Float(viewSize.height) * Float(rs)),
            .float2(Float(albumFrame.midX) * Float(rs), Float(albumFrame.midY) * Float(rs)),
            .float2(Float(albumFrame.width * 0.5) * Float(rs), Float(albumFrame.height * 0.5) * Float(rs)),
            .float(Float(albumCornerRadius) * Float(rs)),
            .float4(ages.x, ages.y, ages.z, ages.w),
            .float(lifetime),
            .float3(tint.x, tint.y, tint.z),
            .float(clampedStrength),
            .float(Float(rs))
        ]
        let function = ShaderFunction(library: .default, name: functionName)
        return Shader(function: function, arguments: arguments)
    }
}
