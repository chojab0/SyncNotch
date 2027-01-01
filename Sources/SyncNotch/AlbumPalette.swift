import Foundation
import AppKit

/// 앨범 표지에서 칙칙한 검정·회색을 피하고 선명한 대표 색 2개(위→아래 그라데이션)를 뽑아낸다.
enum AlbumPaletteExtractor {

    static func palette(from image: NSImage) -> NotchPalette {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .defaultPalette }
        return palette(from: cg)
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
/// `vibrant`(가장 선명한 대표색) · `top` · `bottom` · `left` · `right`(표지 각 영역의 평균색).
struct AlbumMeshPalette: Equatable {
    var vibrant: NSColor
    var top: NSColor
    var bottom: NSColor
    var left: NSColor
    var right: NSColor

    var colors: [NSColor] { [vibrant, top, bottom, left, right] }

    /// 표지가 없거나 색을 찾지 못했을 때의 기본 색 메시 팔레트 — 보라·파랑·분홍·청록·주황.
    static let fallback = AlbumMeshPalette(
        vibrant: NSColor(srgbRed: 0.44, green: 0.26, blue: 0.90, alpha: 1),
        top: NSColor(srgbRed: 0.12, green: 0.42, blue: 0.80, alpha: 1),
        bottom: NSColor(srgbRed: 0.86, green: 0.24, blue: 0.54, alpha: 1),
        left: NSColor(srgbRed: 0.14, green: 0.68, blue: 0.62, alpha: 1),
        right: NSColor(srgbRed: 0.93, green: 0.46, blue: 0.22, alpha: 1)
    )
}

extension AlbumPaletteExtractor {

    /// 표지 이미지에서 흐르는 색 메시용 5색을 뽑는다.
    static func meshPalette(from image: NSImage) -> AlbumMeshPalette {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .fallback }
        return meshPalette(from: cg)
    }

    /// 표지를 28×28로 다운샘플링해 ①가장 선명한 대표색(채도·밝기 가중)과
    /// ②위 · ③아래 · ④왼쪽 · ⑤오른쪽 영역의 평균색을 뽑는다. 어둡고 칙칙한 픽셀은 건너뛰고,
    /// 각 색은 채도·밝기를 살짝 보정해 어두운 배경 위에서도 색이 살아 있게 한다.
    static func meshPalette(from cg: CGImage) -> AlbumMeshPalette {
        let w = 28
        let h = 28
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return .fallback
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let fallback = AlbumMeshPalette.fallback
        let vibrant = vividColor(pixels: pixels, w: w, h: h).map { boost($0, brightness: 1.14, saturation: 1.24) }
        let top = regionColor(pixels: pixels, w: w, h: h, cols: 0...(w - 1), rows: 0...(h / 3 - 1))
            .map { boostColor($0, brightness: 1.10, saturation: 1.20) }
        let bottom = regionColor(pixels: pixels, w: w, h: h, cols: 0...(w - 1), rows: (h - h / 3)...(h - 1))
            .map { boostColor($0, brightness: 1.04, saturation: 1.18) }
        let left = regionColor(pixels: pixels, w: w, h: h, cols: 0...(w / 3 - 1), rows: 0...(h - 1))
            .map { boostColor($0, brightness: 1.08, saturation: 1.22) }
        let right = regionColor(pixels: pixels, w: w, h: h, cols: (w - w / 3)...(w - 1), rows: 0...(h - 1))
            .map { boostColor($0, brightness: 1.08, saturation: 1.22) }

        return AlbumMeshPalette(
            vibrant: vibrant ?? fallback.vibrant,
            top: top ?? fallback.top,
            bottom: bottom ?? fallback.bottom,
            left: left ?? fallback.left,
            right: right ?? fallback.right
        )
    }

    /// 모든 픽셀 중 가장 선명한(채도² × 밝기 가중) 색의 가중 평균.
    private static func vividColor(pixels: [UInt8], w: Int, h: Int) -> (r: Double, g: Double, b: Double)? {
        var weight = 0.0
        var sr = 0.0, sg = 0.0, sb = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let maxc = max(r, g, b)
            let minc = min(r, g, b)
            let v = maxc
            let d = maxc - minc
            let s = maxc <= 0 ? 0 : d / maxc
            if v < 0.18 || s < 0.14 { continue }
            let wi = pow(s, 1.6) * v
            weight += wi
            sr += r * wi
            sg += g * wi
            sb += b * wi
        }
        guard weight > 0.2 else { return nil }
        return (sr / weight, sg / weight, sb / weight)
    }

    /// 지정한 영역(픽셀 좌표)에서 어둡고 칙칙한 픽셀을 뺀 가중 평균색. 색이 거의 없으면 밝기 가중 전체 평균으로 대체.
    private static func regionColor(pixels: [UInt8], w: Int, h: Int,
                                    cols: ClosedRange<Int>, rows: ClosedRange<Int>) -> (r: Double, g: Double, b: Double)? {
        var cw = 0.0, cr = 0.0, cg = 0.0, cb = 0.0
        var aw = 0.0, ar = 0.0, ag = 0.0, ab = 0.0
        for y in rows {
            for x in cols {
                let i = (y * w + x) * 4
                let r = Double(pixels[i]) / 255.0
                let g = Double(pixels[i + 1]) / 255.0
                let b = Double(pixels[i + 2]) / 255.0
                let maxc = max(r, g, b)
                let minc = min(r, g, b)
                let v = maxc
                let d = maxc - minc
                let s = maxc <= 0 ? 0 : d / maxc
                let awi = 0.12 + v
                aw += awi
                ar += r * awi
                ag += g * awi
                ab += b * awi
                if v < 0.16 || s < 0.10 { continue }
                let wi = (0.35 + s) * (0.3 + v)
                cw += wi
                cr += r * wi
                cg += g * wi
                cb += b * wi
            }
        }
        if cw > 0.25 { return (cr / cw, cg / cw, cb / cw) }
        if aw > 0 { return (ar / aw, ag / aw, ab / aw) }
        return nil
    }

    private static func boostColor(_ c: (r: Double, g: Double, b: Double), brightness: Double, saturation: Double) -> NSColor {
        boost(c, brightness: brightness, saturation: saturation)
    }
}
