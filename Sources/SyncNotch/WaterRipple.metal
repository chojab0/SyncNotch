//
//  WaterRipple.metal
//  SyncNotch v2.6.0 — beatpaper풍 깨끗한 단일 샘플 물결 왜곡 (layerEffect).
//
//  블러 앰비언트 배경 레이어(또는 흐르는 색 메시)에만 적용된다(앨범 표지·제목·가사는 그 위에서 항상 선명).
//  라운드 사각형 SDF(sdRoundedBox)로 앨범 표지의 실제 위치·크기·모서리 반경을 따라가며,
//  저음 온셋마다 떨어지는 물방울이 바깥으로 퍼져 나가면서 배경을 방사형으로 부드럽게 굴절시킨다.
//  최대 4개의 파문(ages.xyzw)을 동시에 합성한다.
//
//  v2.6.0 — "그리고 왜곡을 이렇게 하라는게 아닌데" / "beatpaper에서 나오는 왜곡":
//   · Beatpaper는 클로즈드 소스라 셰이더 원문은 없지만, 그 느낌은 고전적인 **깨끗한 단일 샘플
//     방사형 사인파 물결(motionRipple 스타일)**이다.
//   · v2.5.5의 R/G/B 프리즘 크로마틱 분산(1.18 / 1.00 / 0.82 × 3회 샘플)은 지저분한 무지개
//     색테두리와 3배 GPU 비용을 만들었다 → **완전히 제거**.
//   · 이제 모든 픽셀은 **단 한 번** `layer.sample(clamp(pos + wave * dir, ...))`만 한다:
//       local  = sdRoundedBox(p) - radius          (0 = 퍼져 나가는 파문 마루 중심선)
//       env    = exp(-(local²) / (2σ²))            (매끄러운 가우시안 포락선, 링 폭 ~46pt)
//       wave   = sin(k * local) * env * fade * exp(-decay * age)
//       disp   = dir * wave * maxDisp * strength
//   · 스페큘러는 **양의 파동 마루(crest)에서만** `+0.12 * crest`로 은은하게 유리 빛을 더한다 —
//     음수 감쇠·어두운 그림자 링은 전혀 없다.
//   · 샘플 좌표는 항상 화면 안(0.5 … viewSize-0.5)으로 클램프해 가장자리 검은 테두리가 없다.
//   · SwiftUI 쪽에서 파문이 하나도 없을 때(`ripples.isEmpty`)는 `layerEffect` 자체를 통째로 건너뛰어
//     평소 재생 중에는 Metal 셰이더 비용이 0이다.
//
//  SwiftUI 쪽 호출: WaterRippleShader.swift
//    .layerEffect(shader, maxSampleOffset: CGSize(width: 72, height: 72))
//
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

constant float kRippleWaveSpeed  = 235.0f;   // pt/s — 물결 마루가 퍼져 나가는 속도
constant float kRippleWaveFreq   = 0.086f;   // rad/pt — 파장 약 73pt (부드럽게 출렁이는 사인파)
constant float kRippleRingWidth  = 46.0f;    // pt — 가우시안 포락선 폭
constant float kRippleMaxDisp    = 22.0f;    // pt — strength 1.0 기준 최대 변위 (기본 1.2 → 약 26pt)
constant float kRippleMaxOffset  = 48.0f;    // pt — 한 픽셀이 원본을 샘플하는 최대 거리 (maxSampleOffset 72 안)
constant float kRippleDecay      = 1.15f;    // 1/s — 파문이 퍼지며 잦아드는 감쇠
constant float kRippleSpecular   = 0.12f;    // 양의 마루에만 더하는 옅은 유리 스페큘러 상한
constant float kRippleSdfEps     = 1.5f;

// 라운드 사각형 부호 거리 함수: p = 중심 기준 좌표, halfExtents = 반폭/반높이, cornerRadius = 모서리 반경.
// 앨범 밖은 +, 안쪽은 -.
static inline float snSdRoundedBox(float2 p, float2 halfExtents, float cornerRadius) {
    float2 q = abs(p) - halfExtents + cornerRadius;
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - cornerRadius;
}

// 파문 수명 곡선: 아주 짧게 나타났다가 끝 무렵 부드럽게 사라진다.
static inline float snRippleFade(float age, float lifetime) {
    float fadeIn = smoothstep(0.0f, 0.12f, age);
    float fadeOut = 1.0f - smoothstep(lifetime * 0.70f, lifetime, age);
    return fadeIn * fadeOut;
}

[[ stitchable ]] half4 syncnotchWaterRipple(
    float2 position,
    SwiftUI::Layer layer,
    float2 viewSize,
    float2 center,
    float2 halfSize,
    float cornerRadius,
    float4 ages,
    float lifetime,
    float3 tint,
    float strength,
    float scale)
{
    float ageArr[4] = { ages.x, ages.y, ages.z, ages.w };

    bool anyActive = false;
    for (int i = 0; i < 4; ++i) {
        float age = ageArr[i];
        if (age > 0.0f && age < lifetime) {
            anyActive = true;
            break;
        }
    }
    if (!anyActive) {
        return layer.sample(position);
    }

    // v2.6.1 — 렌더 배율(rs): layerEffect를 0.5× 저해상도 레이어에 걸 때 1.0 대신 0.5가 온다.
    // 이 레이어의 좌표 1단위는 화면의 1/rs pt이므로, pt 상수(파장·링 폭·변위·최대 오프셋)를 rs로 맞춰
    // 업스케일 후에도 시각적 파장·속도·크기가 풀사이즈와 정확히 같게 보인다.
    float rs = clamp(scale, 0.05f, 1.0f);

    // 강도 0.2…2.0 — 기본 1.2에서 최대 약 26pt 굴절.
    float gain = clamp(strength, 0.0f, 2.0f);
    float2 rel = position - center;

    // 앨범 표지 테두리(라운드 사각형 SDF)에서 바깥으로 향하는 법선 — 파문이 밀려나가는 방향.
    float d = snSdRoundedBox(rel, halfSize, cornerRadius);
    float dx = snSdRoundedBox(rel + float2(kRippleSdfEps, 0.0f), halfSize, cornerRadius) - d;
    float dy = snSdRoundedBox(rel + float2(0.0f, kRippleSdfEps), halfSize, cornerRadius) - d;
    float2 dir = float2(dx, dy);
    float gLen = length(dir);
    dir = (gLen > 1e-4f) ? (dir / gLen) : float2(0.0f);

    float2 offset = float2(0.0f);
    float crestAcc = 0.0f;

    for (int i = 0; i < 4; ++i) {
        float age = ageArr[i];
        if (age <= 0.0f || age >= lifetime) { continue; }

        float life01 = age / lifetime;
        float fade = snRippleFade(age, lifetime);
        float decay = exp(-kRippleDecay * age);
        float radius = kRippleWaveSpeed * rs * age;
        // 시간이 지나며 조금 넓어지는 매끄러운 가우시안 포락선 (링 폭 ~46pt).
        float sigma = kRippleRingWidth * rs * (0.55f + 0.22f * life01);

        float local = d - radius;                                   // 0 = 퍼져 나가는 파문 마루 중심선
        float env = exp(-(local * local) / (2.0f * sigma * sigma)); // 가우시안 포락선
        float waveArg = (kRippleWaveFreq / rs) * local;
        float wave = sin(waveArg) * env * fade * decay;             // sin(freq·local) · env · 수명 감쇠

        offset += dir * (wave * kRippleMaxDisp * rs * gain);

        // 스페큘러는 양의 파동 마루(crest)에서만 — sin > 0 인 구간만 밝아지고 음수 구간은 아무것도 더하지 않는다.
        crestAcc += max(sin(waveArg), 0.0f) * env * fade * decay;
    }

    float offLen = length(offset);
    float maxOffset = kRippleMaxOffset * rs;
    if (offLen > maxOffset) {
        offset *= maxOffset / offLen;
    }

    // 샘플 좌표는 항상 화면 안으로 클램프 — 가장자리 검은 테두리 없음.
    float2 lo = float2(0.5f);
    float2 hi = max(float2(0.5f), viewSize - 0.5f);

    // 깨끗한 단일 샘플 — 크로마틱 분산 없이 한 번만 샘플한다.
    half4 col = layer.sample(clamp(position + offset, lo, hi));
    float alpha = float(col.a);
    float3 rgb = float3(col.rgb);

    // 옅은 유리 스페큘러: 양의 마루에서만 최대 +0.12 · 음수 감쇠(어두운 그림자 링) 0.
    float crest = clamp(crestAcc, 0.0f, 1.0f);
    float3 pearl = mix(float3(1.0f), tint, 0.25f);
    rgb += pearl * (kRippleSpecular * crest * min(gain, 1.5f));

    rgb = clamp(rgb, float3(0.0f), float3(alpha));
    return half4(half3(rgb), half(alpha));
}
