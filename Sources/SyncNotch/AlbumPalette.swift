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
