import Foundation
import AppKit

/// 앨범 표지에서 칙칙한 검정·회색을 피하고 선명한 대표 색 2개(위→아래 그라데이션)를 뽑아낸다.
enum AlbumPaletteExtractor {

    static func palette(from image: NSImage) -> NotchPalette {
        // v2.6.8 — `cgImage(forProposedRect:)`가 nil을 돌려주는 표현(벡터·블록 기반 등)까지 커버하는 공용 추출기.
        guard let cg = extractCGImage(from: image) else { return .defaultPalette }
        return palette(from: cg)
    }

    // MARK: - v2.6.8 rock-solid 이미지 → 픽셀 추출

    /// v2.6.8 — 어떤 NSImage 표현(비트맵 · JPEG/HEIC/TIFF · 벡터/PDF · 블록 기반)이든 CGImage를 확실히 얻는다.
    /// ① `cgImage(forProposedRect:)` → ② TIFF → `NSBitmapImageRep.cgImage` → ③ 64×64 sRGB 컨텍스트에 직접 렌더.
    static func extractCGImage(from image: NSImage) -> CGImage? {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { return cg }
        if let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let cg = rep.cgImage {
            return cg
        }
        return renderCGImage(from: image, side: 64)
    }

    /// v2.6.8 — NSImage를 sRGB 비트맵 컨텍스트에 직접 그려 CGImage로 만든다.
    static func renderCGImage(from image: NSImage, side: Int = 64) -> CGImage? {
        let w = max(8, side)
        let h = max(8, side)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = ns
        let size = (image.size.width > 0 && image.size.height > 0) ? image.size : NSSize(width: w, height: h)
        image.draw(in: NSRect(x: 0, y: 0, width: w, height: h),
                   from: NSRect(origin: .zero, size: size),
                   operation: .copy, fraction: 1.0)
        NSGraphicsContext.current = previous
        return ctx.makeImage()
    }

    /// v2.6.8 — NSImage를 지정 크기 RGBA(프리멀티플라이드) 버퍼에 **직접 그린다**.
    /// `cgImage`를 아예 만들 수 없는 표현이어도 AppKit의 그리기 자체는 되므로, 이 경로면 픽셀을 반드시 얻는다.
    static func drawRGBA(from image: NSImage, width: Int, height: Int) -> [UInt8]? {
        let w = max(1, width)
        let h = max(1, height)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = ns
            let size = (image.size.width > 0 && image.size.height > 0) ? image.size : NSSize(width: w, height: h)
            image.draw(in: NSRect(x: 0, y: 0, width: w, height: h),
                       from: NSRect(origin: .zero, size: size),
                       operation: .copy, fraction: 1.0)
            NSGraphicsContext.current = previous
            return true
        }
        return ok ? pixels : nil
    }

    static func palette(from cg: CGImage) -> NotchPalette {
        let w = 28
        let h = 28
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return .defaultPalette
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var weights = [Double](repeating: 0, count: 12)
        var sumsR = [Double](repeating: 0, count: 12)
        var sumsG = [Double](repeating: 0, count: 12)
        var sumsB = [Double](repeating: 0, count: 12)

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let maxc = max(r, g, b)
            let minc = min(r, g, b)
            let v = maxc
            let d = maxc - minc
            let s = maxc <= 0 ? 0 : d / maxc
            // 어둡고 칙칙한 픽셀(검정·회색·그림자)은 건너뛴다.
            if v < 0.18 || s < 0.12 { continue }

            var hue: Double = 0
            if d > 0.0001 {
                if maxc == r {
                    hue = ((g - b) / d).truncatingRemainder(dividingBy: 6)
                } else if maxc == g {
                    hue = (b - r) / d + 2
                } else {
                    hue = (r - g) / d + 4
                }
                hue /= 6
                if hue < 0 { hue += 1 }
            } else {
                continue
            }
            let bin = min(11, max(0, Int(hue * 12)))
            let weight = (0.35 + s) * (0.3 + v)
            weights[bin] += weight
            sumsR[bin] += r * weight
            sumsG[bin] += g * weight
            sumsB[bin] += b * weight
        }

        let order = (0..<12).sorted { weights[$0] > weights[$1] }
        guard let best = order.first, weights[best] > 0.5 else { return .defaultPalette }
        let primary = avgColor(bin: best, weights: weights, sumsR: sumsR, sumsG: sumsG, sumsB: sumsB)

        var secondaryBin: Int? = nil
        for cand in order.dropFirst() {
            if weights[cand] > 0.2 {
                var dist = abs(cand - best)
                dist = min(dist, 12 - dist)
                if dist >= 2 {
                    secondaryBin = cand
                    break
                }
            }
        }

        let accent = NSColor(srgbRed: CGFloat(primary.r), green: CGFloat(primary.g), blue: CGFloat(primary.b), alpha: 1)
        let top = boost(primary, brightness: 1.20, saturation: 1.18)
        let bottom: NSColor
        if let secBin = secondaryBin {
            let sec = avgColor(bin: secBin, weights: weights, sumsR: sumsR, sumsG: sumsG, sumsB: sumsB)
            bottom = boost(sec, brightness: 0.95, saturation: 1.05)
        } else {
            bottom = boost(primary, brightness: 0.72, saturation: 0.92)
        }
        return NotchPalette(top: top, bottom: bottom, accent: accent)
    }

    private static func avgColor(bin: Int, weights: [Double], sumsR: [Double], sumsG: [Double], sumsB: [Double]) -> (r: Double, g: Double, b: Double) {
        let w = max(weights[bin], 0.0001)
        return (sumsR[bin] / w, sumsG[bin] / w, sumsB[bin] / w)
    }

    private static func boost(_ c: (r: Double, g: Double, b: Double), brightness: Double, saturation: Double) -> NSColor {
        let base = NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
        guard let rgb = base.usingColorSpace(.sRGB) else { return base }
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let newS = min(1, max(0, s * CGFloat(saturation)))
        let newB = min(1, max(0.18, b * CGFloat(brightness)))
        let out = NSColor(hue: h, saturation: newS, brightness: newB, alpha: 1)
        return out.usingColorSpace(.sRGB) ?? out
    }
}

// MARK: - v2.4.0 흐르는 색 메시(fluid mesh)용 5색 팔레트

/// 앨범 표지에서 뽑은 5가지 색 — 흐르는 색 메시(fluid mesh) 배경용.
/// - v2.4.0: `vibrant`(가장 선명한 대표색) · `top` · `bottom` · `left` · `right`(표지 각 영역의 평균색).
/// - v2.4.1: 위·아래·왼·오른쪽 구역 평균을 버리고 **색상(Hue) 다양성 우선 양자화**로 뽑은
///   서로 다른 5색(대표색 + 색상환에서 뚜렷이 떨어진 강조색 + 밝기·채도 변주)을 담는다.
///   필드 이름은 v2.4.0 호출부 호환을 위해 그대로 유지한다.
struct AlbumMeshPalette: Equatable {
    var vibrant: NSColor
    var top: NSColor
    var bottom: NSColor
    var left: NSColor
    var right: NSColor

    var colors: [NSColor] { [vibrant, top, bottom, left, right] }

    /// v2.6.8 — 표지가 없거나 색을 찾지 못했을 때의 기본 색 메시 팔레트.
    /// 예전에는 보라(0.44, 0.26, 0.90) · 파랑 · 마젠타 분홍의 네온 폴백이어서, 표지는 초록·빨강·금색인데
    /// 배경만 보라로 보이는 사고가 났다. 이제는 **무채색 흑연(그래파이트) 톤**만 쓴다 — 어떤 경우에도
    /// 표지와 무관한 보라·분홍·파랑이 화면에 나타나지 않는다.
    static let fallback = AlbumMeshPalette(
        vibrant: NSColor(srgbRed: 0.30, green: 0.31, blue: 0.33, alpha: 1),
        top: NSColor(srgbRed: 0.20, green: 0.21, blue: 0.23, alpha: 1),
        bottom: NSColor(srgbRed: 0.36, green: 0.37, blue: 0.39, alpha: 1),
        left: NSColor(srgbRed: 0.25, green: 0.26, blue: 0.28, alpha: 1),
        right: NSColor(srgbRed: 0.33, green: 0.34, blue: 0.36, alpha: 1)
    )
}

extension AlbumPaletteExtractor {

    /// v2.4.1 — 표지 이미지에서 흐르는 색 메시용 5색을 뽑는다.
    /// v2.6.8 — `cgImage(forProposedRect:)` 하나만 믿지 않는다:
    /// ① CGImage 추출(3단 폴백) → 48×48 양자화 → 실패하면 ② NSImage를 직접 48×48 RGBA 버퍼에 그려
    /// 같은 양자화를 돌린다. 픽셀을 얻는 한 **절대 네온 폴백으로 떨어지지 않는다**.
    static func meshPalette(from image: NSImage) -> AlbumMeshPalette {
        let side = 48
        if let cg = extractCGImage(from: image) {
            let sampled = meshPalette(from: cg)
            if sampled != .fallback { return sampled }
        }
        if let pixels = drawRGBA(from: image, width: side, height: side) {
            let sampled = meshPalette(fromPixels: pixels, width: side, height: side)
            if sampled != .fallback { return sampled }
        }
        return .fallback
    }

    /// v2.4.1 — **색상 다양성 우선 양자화(hue-diverse vibrant color quantization)**.
    ///
    /// v2.4.0의 `위·아래·왼·오른쪽 구역 평균`은 넓은 배경색 하나(예: 잔나비 《전설》의 커다란 노란 배경)가
    /// 작은 고대비 강조색(파란 머리카락)을 통째로 삼켜버려, 5색이 거의 같은 단색 덩어리로 보였다.
    /// 그래서:
    /// 1. 표지를 **48×48 RGBA**로 다운샘플링한다.
    /// 2. 검정·흰색·저채도 픽셀은 뺀다. 선명한 픽셀이 거의 없으면(흑백 표지) → **중성 회색 팔레트**로 폴백.
    /// 3. **24개 색상(Hue) 버킷**에 `채도^1.3 × 선명도(vibrancy)` 가중치로 누적한다 —
    ///    작고 진한 강조색이 넓고 옅은 배경색을 뚫고 올라온다.
    /// 4. 무거운 버킷부터 **최소 색상 거리 Δhue ≥ 36°**를 지키며 최대 5색을 고르고,
    ///    남는 자리는 **RGB 거리 ≥ 0.22**인 보조 색 → 밝기·채도 변주로 채운다.
    static func meshPalette(from cg: CGImage) -> AlbumMeshPalette {
        let w = 48
        let h = 48
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        // v2.6.8 — 컨텍스트 생성이 실패해도 네온 폴백 대신 중립 회색조(빈 픽셀도 회색조로 귀결)를 돌려준다.
        guard drawn else { return grayscaleMeshPalette(fromLuminances: [0.5]) }
        return meshPalette(fromPixels: pixels, width: w, height: h)
    }

    /// v2.6.8 — RGBA(프리멀티플라이드) 픽셀 버퍼에서 5색을 뽑는 본체. `meshPalette(from cg:)`와
    /// 직접 그리기(`drawRGBA`) 경로가 같은 양자화를 공유한다.
    static func meshPalette(fromPixels pixels: [UInt8], width: Int, height: Int) -> AlbumMeshPalette {
        let w = width
        let h = height
        guard w > 0, h > 0, pixels.count >= w * h * 4 else { return .fallback }

        let hueBins = 24
        var binW = [Double](repeating: 0, count: hueBins)
        var binR = [Double](repeating: 0, count: hueBins)
        var binG = [Double](repeating: 0, count: hueBins)
        var binB = [Double](repeating: 0, count: hueBins)
        var binCos = [Double](repeating: 0, count: hueBins)
        var binSin = [Double](repeating: 0, count: hueBins)
        // v2.5.5 — 중성(저채도) 픽셀 전용 버킷: 0 = 어두운 차콜(v < 0.30) · 1 = 중간 회색(0.30…0.68) · 2 = 밝은 실버·크림(≥ 0.68).
        // 예전에는 `pow(s, 1.3)` 가중치가 회색·실버·차콜·크림을 통째로 0으로 만들어, 보라+회색 표지에서
        // 보라가 5색을 독식하고 회색은 배경에 한 번도 나오지 않았다("앨범에 보라색 회색이 있는데 정작 배경은 보라색만 있다").
        let neutralChromaticThreshold = 0.16
        var neutralArea = [Double](repeating: 0, count: 3)
        var neutralW = [Double](repeating: 0, count: 3)
        var neutralR = [Double](repeating: 0, count: 3)
        var neutralG = [Double](repeating: 0, count: 3)
        var neutralB = [Double](repeating: 0, count: 3)
        var opaqueCount = 0.0
        var neutralPixels = 0.0
        var lums = [Double]()
        lums.reserveCapacity(w * h)
        var vibrantCount = 0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[i + 3]) / 255.0
            if alpha < 0.5 {
                lums.append(0)
                continue
            }
            opaqueCount += 1
            // premultipliedLast → 알파를 풀어 원래 RGB로
            let inv = 1.0 / max(alpha, 0.001)
            let r = min(1.0, Double(pixels[i]) / 255.0 * inv)
            let g = min(1.0, Double(pixels[i + 1]) / 255.0 * inv)
            let b = min(1.0, Double(pixels[i + 2]) / 255.0 * inv)
            let maxc = max(r, g, b)
            let minc = min(r, g, b)
            let v = maxc
            let d = maxc - minc
            let s = maxc <= 0 ? 0 : d / maxc
            lums.append(0.2126 * r + 0.7152 * g + 0.0722 * b)

            // v2.5.5 — 색이 있는 픽셀(채도 ≥ 0.16)만 24개 색상 버킷으로 보낸다.
            // 채도가 낮은 픽셀(회색·실버·차콜·크림·검정·흰색)은 버리지 않고 밝기 3단계 중성 버킷에 면적으로 쌓는다.
            let isChromatic = s >= neutralChromaticThreshold && v >= 0.16 && v <= 0.97
            if !isChromatic {
                let bucket: Int
                if v < 0.30 { bucket = 0 } else if v < 0.68 { bucket = 1 } else { bucket = 2 }
                // 가중 평균에서 검정에 가까운 픽셀은 덜 반영해, 회색·실버 같은 실제 중간 톤이 버킷 색을 이끌게 한다.
                let nw = 0.35 + v
                neutralArea[bucket] += 1
                neutralW[bucket] += nw
                neutralR[bucket] += r * nw
                neutralG[bucket] += g * nw
                neutralB[bucket] += b * nw
                neutralPixels += 1
                continue
            }

            var hue = 0.0
            if d > 0.0001 {
                if maxc == r {
                    hue = ((g - b) / d).truncatingRemainder(dividingBy: 6)
                } else if maxc == g {
                    hue = (b - r) / d + 2
                } else {
                    hue = (r - g) / d + 4
                }
                hue /= 6
                if hue < 0 { hue += 1 }
            } else {
                continue
            }
            vibrantCount += 1

            // 채도^1.3 × 선명도(밝고 진할수록) × 진한 색 가산 — 작은 고대비 강조색이 이긴다.
            let vibrancy = 0.45 + 0.55 * v
            let saturationPunch = 0.55 + 0.45 * smoothstep(0.14, 0.55, s)
            let wi = pow(s, 1.3) * vibrancy * saturationPunch
            let bin = min(hueBins - 1, max(0, Int(hue * Double(hueBins))))
            binW[bin] += wi
            binR[bin] += r * wi
            binG[bin] += g * wi
            binB[bin] += b * wi
            let angle = 2.0 * Double.pi * hue
            binCos[bin] += cos(angle) * wi
            binSin[bin] += sin(angle) * wi
        }

        let totalWeight = binW.reduce(0, +)
        let vibrantFraction = Double(vibrantCount) / Double(w * h)

        // v2.5.5 — 중성 영역이 표지의 12% 이상이면 5색 중 1~2자리를 중성색(회색·실버·차콜·크림) 몫으로 예약한다.
        // 면적 4% 이상이고 밝기가 뚜렷이 다른(Δv ≥ 0.14) 중성 버킷을 면적 순으로 고른다(예: 차콜 + 실버).
        var neutralPicks: [(r: Double, g: Double, b: Double, h: Double, s: Double, v: Double)] = []
        if opaqueCount > 0, neutralPixels / opaqueCount >= 0.12 {
            var neutralCandidates: [(r: Double, g: Double, b: Double, h: Double, s: Double, v: Double, fraction: Double)] = []
            for bucket in 0..<3 where neutralW[bucket] > 0 {
                let fraction = neutralArea[bucket] / opaqueCount
                guard fraction >= 0.04 else { continue }
                let nr = neutralR[bucket] / neutralW[bucket]
                let ng = neutralG[bucket] / neutralW[bucket]
                let nb = neutralB[bucket] / neutralW[bucket]
                let hsv = hsbComponents((r: nr, g: ng, b: nb))
                neutralCandidates.append((nr, ng, nb, hsv.h, hsv.s, hsv.v, fraction))
            }
            neutralCandidates.sort { $0.fraction > $1.fraction }
            for cand in neutralCandidates where neutralPicks.count < 2 {
                if neutralPicks.allSatisfy({ abs($0.v - cand.v) >= 0.14 }) {
                    neutralPicks.append((cand.r, cand.g, cand.b, cand.h, cand.s, cand.v))
                }
            }
        }
        // 중성 슬롯이 들어갈 자리만큼 색상 계열 슬롯을 줄인다 (항상 합쳐서 5색).
        let chromaticSlots = max(1, 5 - neutralPicks.count)

        // 흑백 표지(예: wave to earth 《0.1 flaws and all.》) → 중성 회색 톤 5단계.
        if vibrantFraction < 0.06 || totalWeight < 2.0 {
            return grayscaleMeshPalette(fromLuminances: lums)
        }

        // 버킷별 가중 평균 색 후보
        var candidates: [MeshColorCandidate] = []
        candidates.reserveCapacity(hueBins)
        for bin in 0..<hueBins where binW[bin] > 0 {
            let bw = binW[bin]
            let cr = binR[bin] / bw
            let cGreen = binG[bin] / bw
            let cb = binB[bin] / bw
            var hue = atan2(binSin[bin], binCos[bin]) / (2.0 * Double.pi)
            if hue < 0 { hue += 1 }
            candidates.append(MeshColorCandidate(r: cr, g: cGreen, b: cb, hue: hue, weight: bw))
        }
        candidates.sort { $0.weight > $1.weight }
        guard !candidates.isEmpty else {
            return grayscaleMeshPalette(fromLuminances: lums)
        }

        var selected: [MeshColorCandidate] = []
        var used = [Bool](repeating: false, count: candidates.count)

        // 1차 — 색상환에서 뚜렷이 떨어진 색만 (Δhue ≥ 36°)
        for (i, c) in candidates.enumerated() where selected.count < chromaticSlots {
            guard c.weight >= totalWeight * 0.02 else { continue }
            if selected.allSatisfy({ hueDistanceDegrees(c.hue, $0.hue) >= 36.0 }) {
                selected.append(c)
                used[i] = true
            }
        }

        // 2차 — 같은 색상 계열이라도 지각적 거리(RGB ≥ 0.22)가 큰 보조 색
        if selected.count < chromaticSlots {
            for (i, c) in candidates.enumerated() where selected.count < chromaticSlots {
                if used[i] || c.weight < totalWeight * 0.008 { continue }
                if selected.allSatisfy({ rgbDistance(c, $0) >= 0.22 }) {
                    selected.append(c)
                    used[i] = true
                }
            }
        }

        guard !selected.isEmpty else {
            return grayscaleMeshPalette(fromLuminances: lums)
        }

        // 3차 — 남는 자리는 밝기·채도 변주로 채워 항상 서로 다른 블롭이 되게 한다.
        var fills: [(r: Double, g: Double, b: Double, hue: Double)] = selected.map { (r: $0.r, g: $0.g, b: $0.b, hue: $0.hue) }
        let baseCount = fills.count
        var fillStep = 0
        while fills.count < chromaticSlots && fillStep < 40 {
            let base = fills[fillStep % baseCount]
            let mode = (fillStep / baseCount) % 3
            fillStep += 1
            let baseRGB = (r: base.r, g: base.g, b: base.b)
            let variant: (r: Double, g: Double, b: Double)
            switch mode {
            case 0:
                variant = adjustMeshColor(baseRGB, brightness: 1.22, saturation: 0.94)
            case 1:
                variant = adjustMeshColor(baseRGB, brightness: 0.72, saturation: 1.10)
            default:
                variant = adjustMeshColor(baseRGB, brightness: 1.08, saturation: 0.72)
            }
            let adjusted = (r: variant.r, g: variant.g, b: variant.b)
            if fills.allSatisfy({ rgbDistance(adjusted, ($0.r, $0.g, $0.b)) >= 0.10 }) {
                let hsv = hsbComponents(variant)
                fills.append((r: variant.r, g: variant.g, b: variant.b, hue: hsv.h))
            }
        }
        while fills.count < chromaticSlots {
            fills.append(fills[fills.count % baseCount])
        }

        // v2.4.1 — 추출된 색을 살짝만 보정해 어두운 배경 위에서도 색이 살아 있게(대표색은 조금 더).
        // v2.5.5 — 색이 있는 색만 채도·밝기를 살짝 올리고, 중성색은 실제 은은한 색조·밝기를 그대로 지킨다
        // (회색이 보라로 물들지 않고 실버·차콜·크림으로 빛나게).
        var chromaticOut: [NSColor] = []
        chromaticOut.reserveCapacity(chromaticSlots)
        for (i, c) in fills.prefix(chromaticSlots).enumerated() {
            let hsv = hsbComponents((r: c.r, g: c.g, b: c.b))
            let newV = min(1.0, max(0.22, hsv.v * (i == 0 ? 1.14 : 1.08)))
            let newS = min(1.0, max(0.0, hsv.s * (i == 0 ? 1.18 : 1.14)))
            let rgb = rgbComponents(hue: hsv.h, saturation: newS, brightness: newV)
            chromaticOut.append(NSColor(srgbRed: CGFloat(rgb.r), green: CGFloat(rgb.g), blue: CGFloat(rgb.b), alpha: 1))
        }
        var neutralOut: [NSColor] = []
        for n in neutralPicks {
            let sat = min(n.s, 0.15)
            let bri = min(0.96, max(0.20, n.v))
            let rgb = rgbComponents(hue: n.h, saturation: sat, brightness: bri)
            neutralOut.append(NSColor(srgbRed: CGFloat(rgb.r), green: CGFloat(rgb.g), blue: CGFloat(rgb.b), alpha: 1))
        }
        var out: [NSColor] = chromaticOut
        for (k, nc) in neutralOut.enumerated() {
            out.insert(nc, at: min(1 + k, out.count))
        }
        while out.count < 5 {
            out.append(chromaticOut[out.count % max(1, chromaticOut.count)])
        }
        while out.count > 5 {
            out.removeLast()
        }

        return AlbumMeshPalette(
            vibrant: out[0],
            top: out[1],
            bottom: out[2],
            left: out[3],
            right: out[4]
        )
    }

    // MARK: - 색 메시 양자화 도우미

    private struct MeshColorCandidate {
        let r: Double
        let g: Double
        let b: Double
        let hue: Double   // 0..1
        let weight: Double
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = min(1.0, max(0.0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    /// 두 색상(0..1)의 원형 거리(도).
    private static func hueDistanceDegrees(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b)
        return min(d, 1.0 - d) * 360.0
    }

    /// 두 RGB(0..1)의 유클리드 거리.
    private static func rgbDistance(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
        let dr = a.r - b.r
        let dg = a.g - b.g
        let db = a.b - b.b
        return (dr * dr + dg * dg + db * db).squareRoot()
    }

    private static func rgbDistance(_ a: MeshColorCandidate, _ b: MeshColorCandidate) -> Double {
        rgbDistance((a.r, a.g, a.b), (b.r, b.g, b.b))
    }

    private static func hsbComponents(_ c: (r: Double, g: Double, b: Double)) -> (h: Double, s: Double, v: Double) {
        let maxc = max(c.r, c.g, c.b)
        let minc = min(c.r, c.g, c.b)
        let d = maxc - minc
        let v = maxc
        let s = maxc <= 0 ? 0 : d / maxc
        guard d > 0.0001 else { return (0, s, v) }
        var h: Double
        if maxc == c.r {
            h = ((c.g - c.b) / d).truncatingRemainder(dividingBy: 6)
        } else if maxc == c.g {
            h = (c.b - c.r) / d + 2
        } else {
            h = (c.r - c.g) / d + 4
        }
        h /= 6
        if h < 0 { h += 1 }
        return (h, s, v)
    }

    private static func rgbComponents(hue: Double, saturation: Double, brightness: Double) -> (r: Double, g: Double, b: Double) {
        let h = ((hue.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0) * 6.0
        let s = min(1.0, max(0.0, saturation))
        let v = min(1.0, max(0.0, brightness))
        let i = Int(floor(h)) % 6
        let f = h - floor(h)
        let p = v * (1.0 - s)
        let q = v * (1.0 - s * f)
        let t = v * (1.0 - s * (1.0 - f))
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    private static func adjustMeshColor(_ c: (r: Double, g: Double, b: Double), brightness: Double, saturation: Double) -> (r: Double, g: Double, b: Double) {
        let hsv = hsbComponents(c)
        let v = min(1.0, max(0.16, hsv.v * brightness))
        let s = min(1.0, max(0.0, hsv.s * saturation))
        return rgbComponents(hue: hsv.h, saturation: s, brightness: v)
    }

    /// 흑백(또는 거의 무채색) 표지용 — 휘도 분포에서 뽑은 중성 회색 5단계.
    private static func grayscaleMeshPalette(fromLuminances lums: [Double]) -> AlbumMeshPalette {
        guard !lums.isEmpty else { return .fallback }
        let sorted = lums.sorted()
        func quantile(_ p: Double) -> Double {
            let idx = min(sorted.count - 1, max(0, Int(p * Double(sorted.count - 1))))
            return sorted[idx]
        }
        let lo = quantile(0.08)
        let hi = quantile(0.92)
        let span = max(0.05, hi - lo)
        let probs: [Double] = [0.85, 0.68, 0.52, 0.36, 0.22]
        let tones: [NSColor] = probs.map { p in
            let t = min(1.0, max(0.0, (quantile(p) - lo) / span))
            let g = 0.20 + 0.50 * t
            return NSColor(srgbRed: CGFloat(g), green: CGFloat(g), blue: CGFloat(g), alpha: 1)
        }
        return AlbumMeshPalette(
            vibrant: tones[0],
            top: tones[1],
            bottom: tones[2],
            left: tones[3],
            right: tones[4]
        )
    }
}
