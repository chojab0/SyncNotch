//
//  WaterRipple.metal
//  SyncNotch v2.5.5 — 진짜 픽셀 색 굴절 + RGB 크로마틱 분산 물결 (layerEffect).
//
//  블러 앰비언트 배경 레이어(또는 흐르는 색 메시)에만 적용된다(앨범 표지·제목·가사는 그 위에서 항상 선명).
//  라운드 사각형 SDF(sdRoundedBox)로 앨범 표지의 실제 위치·크기·모서리 반경을 따라가며,
//  저음 온셋마다 떨어지는 물방울이 바깥으로 퍼져 나가면서 배경 픽셀을 방사형으로 굴절시킨다.
//  최대 4개의 파문(ages.xyzw)을 동시에 합성한다.
//
//  v2.5.5 — "그리고 이거 왜곡이 그림자만 있는게 아니라 진짜로 색깔이 왜곡되면 좋겠음":
//   · 그림자·어두운 링·무거운 흰 테두리(스페큘러 림 0.22)를 전부 제거했다.
//   · 확장하는 파문 밴드(링 폭 ~52pt) 전체에서 UV를 실제로 밀어낸다:
//       disp = normal * sin(phase) * band * fade * decay * 26pt * strength
//     → 기본 강도(1.2)에서 최대 약 31pt(26~34pt 범위)가 파문 마루·골에서 배경 픽셀을 바깥·안쪽으로 휘게 한다.
//   · 진짜 프리즘 분산: R은 disp×1.18, G는 disp×1.00, B는 disp×0.82 위치에서 샘플한다.
//     빨강과 파랑이 파동 법선 방향으로 서로 어긋나며 파문 가장자리에 무지개빛 색 분산이 생긴다.
//   · 샘플 좌표는 항상 화면 안(0.5 … viewSize-0.5)으로 클램프해 가장자리 검은 테두리가 없다.
//   · 스페큘러는 아주 옅은 유리 광택(≤ 0.04)만 남기고, 밝기를 깎는 음수 항은 전혀 없다.
//
//  SwiftUI 쪽 호출: WaterRippleShader.swift
//    .layerEffect(shader, maxSampleOffset: CGSize(width: 72, height: 72))
//
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

constant float kRippleWaveSpeed  = 255.0f;   // pt/s — 물결 마루가 퍼져 나가는 속도
constant float kRippleWaveFreq   = 0.110f;   // rad/pt — 파장 약 57pt (링 폭 52pt와 어울리는 유기적 굴절)
constant float kRippleRingWidth  = 52.0f;    // pt — 파문 밴드(링) 폭
constant float kRippleMaxDisp    = 26.0f;    // pt — strength 1.0에서의 최대 픽셀 변위 (기본 1.2 → 약 31pt)
constant float kRippleMaxOffset  = 60.0f;    // pt — 한 픽셀이 원본을 샘플하는 최대 거리 (×1.18 = 70.8pt < maxSampleOffset 72)
constant float kRippleDispRed    = 1.18f;    // R 채널 변위 배율 (프리즘 크로마틱 분산)
constant float kRippleDispGreen  = 1.00f;    // G 채널 변위 배율
constant float kRippleDispBlue   = 0.82f;    // B 채널 변위 배율
constant float kRippleSheenMax   = 0.04f;    // 스페큘러 광택 상한 — 아주 옅은 유리 광택만 남긴다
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
    float strength)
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

    // 강도 0.2…2.0 — 기본 1.2에서 최대 약 31pt 굴절.
    float gain = clamp(strength, 0.0f, 2.0f);
    float2 rel = position - center;

    // 앨범 표지 테두리(라운드 사각형 SDF)에서 바깥으로 향하는 법선 — 파문이 밀려나가는 방향.
    float d = snSdRoundedBox(rel, halfSize, cornerRadius);
    float dx = snSdRoundedBox(rel + float2(kRippleSdfEps, 0.0f), halfSize, cornerRadius) - d;
    float dy = snSdRoundedBox(rel + float2(0.0f, kRippleSdfEps), halfSize, cornerRadius) - d;
    float2 grad = float2(dx, dy);
    float gLen = length(grad);
    grad = (gLen > 1e-4f) ? (grad / gLen) : float2(0.0f);

    float2 offset = float2(0.0f);
    float sheenAcc = 0.0f;

    for (int i = 0; i < 4; ++i) {
        float age = ageArr[i];
        if (age <= 0.0f || age >= lifetime) { continue; }

        float life01 = age / lifetime;
        float fade = snRippleFade(age, lifetime);
        float decay = exp(-1.05f * age);

        float radius = kRippleWaveSpeed * age;
        // 링 폭 ~52pt: 시간이 지나며 조금 넓어지는 매끄러운 가우시안 밴드.
        float sigma = kRippleRingWidth * (0.42f + 0.14f * life01);

        float signedDist = d - radius;
        float band = exp(-(signedDist * signedDist) / (2.0f * sigma * sigma));
        float phase = signedDist * kRippleWaveFreq;

        // 파문 마루(+)/골(−)이 지나는 띠 안에서 배경 픽셀을 바깥·안쪽으로 실제로 밀어낸다.
        float wave = sin(phase) * band * fade * decay;
        offset += grad * (wave * kRippleMaxDisp * gain);

        // 아주 옅은 유리 광택용 값 (그림자·어두운 링 없음 — 밝기만 최대 0.04 더한다).
        sheenAcc += max(cos(phase), 0.0f) * band * fade * decay;
    }

    float offLen = length(offset);
    if (offLen > kRippleMaxOffset) {
        offset *= kRippleMaxOffset / offLen;
    }

    // 샘플 좌표는 항상 화면 안으로 클램프 — 가장자리 검은 테두리 없음.
    float2 lo = float2(0.5f);
    float2 hi = max(float2(0.5f), viewSize - 0.5f);

    // 진짜 프리즘 분산: R은 변위를 1.18배, G는 1.00배, B는 0.82배 받은 위치에서 샘플한다.
    half4 colR = layer.sample(clamp(position + offset * kRippleDispRed, lo, hi));
    half4 colG = layer.sample(clamp(position + offset * kRippleDispGreen, lo, hi));
    half4 colB = layer.sample(clamp(position + offset * kRippleDispBlue, lo, hi));

    float alpha = float(colG.a);
    float3 rgb = float3(float(colR.r), float(colG.g), float(colB.b));

    // 스페큘러는 아주 옅게(≤ 0.04)만 — 밝기를 깎는 음수 항은 없다.
    float sheen = min(kRippleSheenMax, clamp(sheenAcc, 0.0f, 1.0f) * 0.028f * gain);
    float3 pearl = mix(float3(1.0f), tint, 0.20f);
    rgb += pearl * sheen;

    rgb = clamp(rgb, float3(0.0f), float3(alpha));
    return half4(half3(rgb), half(alpha));
}
