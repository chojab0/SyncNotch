//
//  WaterRipple.metal
//  SyncNotch v2.4.0 — 라이브 가사 바탕화면의 진짜 물결 왜곡(layerEffect).
//
//  블러 앰비언트 배경 레이어(또는 흐르는 색 메시)에만 적용된다(앨범 표지·제목·가사는 그 위에서 항상 선명).
//  라운드 사각형 SDF(sdRoundedBox)로 앨범 표지의 실제 위치·크기·모서리 반경을 따라가며,
//  저음 온셋마다 떨어지는 물방울이 바깥으로 퍼져 나가면서 배경 픽셀을 방사형으로 굴절시킨다.
//  최대 4개의 파문(ages.xyzw)을 동시에 합성한다.
//
//  v2.4.0 — "더 물결답게":
//   · 기본 굴절 변위 2.4배(11.5pt → 28pt), 강도(strength 0.2…2.0)로 조절
//   · 조금 더 넓고 유기적인 물결 밴드(sigma 24+16 → 34+24)
//   · 본 파문 뒤를 따라오는 두 번째 조화 파문(secondary trailing harmonic)으로 물결이 겹겹이 출렁임
//   · 코스틱/스페큘러 마루 밝기를 ±15~19%로 살짝 올리되 하드한 선은 그대로 없음
//
//  v2.4.3 — "그림자 같아 저퀄" 수정 (맑은 물결 업그레이드):
//   · 어두운 그림자 골 완전 제거: 밝기 감소(음수 bright)를 없애고, 코스틱은 아주 옅은
//     스페큘러 마루 하이라이트(+3~6%)만 남겼다 (어두운 초록 줄무늬 없음).
//   · 순수한 광학 굴절: 매끄러운 가우시안 엔벨로프로 배경 색과 가사가 맑은 물처럼 부드럽게 휜다.
//   · 크로마틱 분산: 마루(crest)에서만 파동 법선 방향으로 R/G/B를 ~1.6pt × waveStrength
//     어긋나게 샘플해 액정 유리 같은 미세한 무지개 광택을 준다.
//
//  v2.4.4 — "물결 왜곡 안 돼는데" 수정 (맑고 또렷한 유리 물결):
//   · v2.4.3에서 그림자 골을 없앤 뒤에는 매끄러운 그라데이션 위 +3~6% 하이라이트만으로는
//     파문이 사실상 보이지 않았다. 어두운 그림자 골은 여전히 0(음수 밝기 없음).
//   · 본 파문을 더 좁고(시그마 20 + 18·life01) 강하게(최대 38pt) 만들어 마루가 선명한 유리 링처럼 퍼진다.
//     바로 뒤를 따라오는 두 번째 조화 파문도 더 좁게 붙여 겹겹이 출렁인다.
//   · 마루에 밝고 깨끗한 진주빛 유리 스페큘러 림을 더한다:
//       spec = pow(max(cos(phase), 0), 2.5) · band · fade · decay
//       color += mix(white, tint, 0.25) · spec · 0.22 · gain
//     (탁한 초록 그림자 막대 없이 실제 유리·물이 빛을 받는 느낌)
//   · 마루 크로마틱 분산을 2.6pt × gain × crestAmount로 키워 유리 가장자리의 무지개 빛이 또렷하다.
//   · 최대 변위를 64pt로 키우고 maxSampleOffset을 72로 넉넉히 잡아 어떤 파형에서도 잘리지 않는다.
//
//  SwiftUI 쪽 호출: WaterRippleShader.swift
//    .layerEffect(shader, maxSampleOffset: CGSize(width: 72, height: 72))
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

constant float kRippleWaveSpeed = 255.0f;   // pt/s — 물결 마루가 퍼져 나가는 속도
constant float kRippleWaveFreq  = 0.096f;   // rad/pt — 파장 약 65pt (조금 더 긴 유기적 물결)
constant float kRippleWaveFreq2 = 0.168f;   // rad/pt — 뒤따라오는 두 번째 조화 파문의 파장 약 37pt
constant float kRippleMaxAmp    = 38.0f;    // pt — 최대 굴절 변위 (v2.4.4: 28 → 38pt, 더 또렷한 유리 파문)
constant float kRippleMaxOffset = 64.0f;    // pt — 한 픽셀이 원본을 샘플하는 최대 거리(maxSampleOffset 72보다 작게)
constant float kRippleSdfEps    = 1.5f;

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

    // 강도 0.2…2.0 — 기본 1.2에서 v2.3.3보다 확실히 크게 출렁인다.
    float gain = clamp(strength, 0.0f, 2.0f);

    float2 rel = position - center;
    float2 offset = float2(0.0f);
    float crest = 0.0f;
    // v2.4.3 — 크로마틱 분산 방향(파동 법선)을 모으는 누적 벡터
    float2 normalAcc = float2(0.0f);
    // v2.4.4 — 마루마다 밝은 진주빛 유리 스페큘러 림을 모으는 누적값
    float specAcc = 0.0f;

    for (int i = 0; i < 4; ++i) {
        float age = ageArr[i];
        if (age <= 0.0f || age >= lifetime) { continue; }

        float life01 = age / lifetime;
        float fade = snRippleFade(age, lifetime);
        float decay = exp(-1.05f * age);
        float amp = kRippleMaxAmp * gain * fade * decay;

        float radius = kRippleWaveSpeed * age;
        // v2.4.4: 더 좁고(date) 선명한 유리 물결 링 — 매끄러운 배경 위에서도 또렷하게 읽힌다.
        float sigma = 20.0f + 18.0f * life01;

        float d = snSdRoundedBox(rel, halfSize, cornerRadius);

        // SDF 그래디언트(바깥으로 향하는 법선) — 유한 차분으로 구한다.
        float dx = snSdRoundedBox(rel + float2(kRippleSdfEps, 0.0f), halfSize, cornerRadius) - d;
        float dy = snSdRoundedBox(rel + float2(0.0f, kRippleSdfEps), halfSize, cornerRadius) - d;
        float2 grad = float2(dx, dy);
        float gLen = length(grad);
        grad = (gLen > 1e-4f) ? (grad / gLen) : float2(0.0f);

        float signedDist = d - radius;
        float band = exp(-(signedDist * signedDist) / (2.0f * sigma * sigma));
        float phase = signedDist * kRippleWaveFreq;

        // 본 물결: sin 위상으로 번갈아 밀고 당기며, 가우시안 밴드가 마루 주변만 움직인다.
        offset += grad * (sin(phase) * band * amp);
        crest += cos(phase) * band * fade * decay;
        normalAcc += grad * (max(cos(phase), 0.0f) * band * fade * decay);
        specAcc += pow(max(cos(phase), 0.0f), 2.5f) * band * fade * decay;

        // v2.4.4: 본 파문 바로 뒤(앨범 쪽)를 바짝 따라오는 두 번째 조화 파문 — 겹겹이 출렁인다.
        float signedDist2 = signedDist + 18.0f;
        float sigma2 = sigma * 0.70f;
        float band2 = exp(-(signedDist2 * signedDist2) / (2.0f * sigma2 * sigma2));
        float phase2 = signedDist2 * kRippleWaveFreq2;
        float amp2 = amp * 0.45f;
        offset += grad * (sin(phase2) * band2 * amp2);
        crest += cos(phase2) * band2 * fade * decay * 0.45f;
        normalAcc += grad * (max(cos(phase2), 0.0f) * band2 * fade * decay * 0.45f);
        specAcc += pow(max(cos(phase2), 0.0f), 2.5f) * band2 * fade * decay * 0.45f;
    }

    float offLen = length(offset);
    if (offLen > kRippleMaxOffset) {
        offset *= kRippleMaxOffset / offLen;
    }

    // v2.4.3 — 마루(crest) 양만 사용해 어두운 그림자 골을 완전히 제거한다.
    float crestPos = max(crest, 0.0f);
    float crestAmount = clamp(crestPos, 0.0f, 1.0f);
    float2 normal = (length(normalAcc) > 1e-4f) ? normalize(normalAcc) : float2(0.0f);

    float2 lo = float2(0.5f);
    float2 hi = max(float2(0.5f), viewSize - 0.5f);
    float2 sampleCenter = clamp(position + offset, lo, hi);
    half4 colCenter = layer.sample(sampleCenter);
    half4 col = colCenter;

    // v2.4.4 — 크로마틱 분산: 마루에서만 파동 법선 방향으로 R/G/B를 2.6pt × gain × crestAmount 어긋나게 샘플.
    float dispersion = 2.6f * gain * crestAmount;
    if (dispersion > 0.05f) {
        float2 d = normal * dispersion;
        half4 cR = layer.sample(clamp(sampleCenter + d, lo, hi));
        half4 cB = layer.sample(clamp(sampleCenter - d, lo, hi));
        col = half4(cR.r, colCenter.g, cB.b, colCenter.a);
    }

    float alpha = float(colCenter.a);
    // v2.4.4 — 어두운 그림자 골(음수 밝기)은 0. 대신 마루에 밝고 깨끗한 진주빛 유리 스페큘러 림을 더한다.
    // 맑은 유리·물이 빛을 받아 반짝이는 느낌 — 탁한 초록 그림자 막대 없음.
    float spec = specAcc;
    float3 pearl = mix(float3(1.0f), tint, 0.25f);
    float3 rgb = float3(col.rgb) + pearl * (spec * 0.22f * gain);
    rgb = clamp(rgb, float3(0.0f), float3(alpha));
    return half4(half3(rgb), col.a);
}
