import Foundation
import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// 앨범 아트로 흐릿한 앰비언트 바탕화면을 만들어 바탕화면에 적용한다 (기본 OFF).
/// - 처음 바꾸기 전 원래 배경화면 URL을 화면별로 저장해 두고, 끄거나 앱을 종료하면 그대로 복원한다.
/// - macOS에서는 잠금화면 배경도 같은 이미지를 따라간다 (시스템이 별도 공간 사진 등으로 덮지 않은 경우).
@MainActor
final class WallpaperSyncController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var statusText = "꺼짐"
    @Published private(set) var lastGeneratedTrack = ""

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let dir = Constants.wallpaperDirectory
    private var currentFile: URL?
    private var lastKey: String = ""
    private var generation = 0
    private var workTask: Task<Void, Never>?

    // MARK: - 원래 배경화면 저장/복원

    private func loadOriginals() -> [String: String] {
        return (UserDefaults.standard.dictionary(forKey: Constants.wallpaperOriginalsKey) as? [String: String]) ?? [:]
    }

    private func saveOriginals(_ originals: [String: String]) {
        UserDefaults.standard.set(originals, forKey: Constants.wallpaperOriginalsKey)
    }

    /// 화면 번호(재부팅 시 바뀔 수 있음)보다 안정적인 디스플레이 UUID를 우선 키로 쓰고,
    /// 예전 버전이 저장한 "display-N" 키도 함께 찾을 수 있게 목록으로 돌려준다.
    private func screenKeys(_ screen: NSScreen) -> [String] {
        var keys: [String] = []
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if number != 0, let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() {
            let uuidString = CFUUIDCreateString(nil, uuid) as String
            keys.append("uuid-\(uuidString)")
        }
        keys.append("display-\(number)")
        return keys
    }

    private func currentDesktopIsOurs() -> Bool {
        for screen in NSScreen.screens {
            if let url = NSWorkspace.shared.desktopImageURL(for: screen), url.path.hasPrefix(dir.path) {
                return true
            }
        }
        return false
    }

    // MARK: - 동기화 진입점

    /// 재생 곡/아트/설정이 바뀔 때마다 호출된다.
    func sync(enabled: Bool, trackKey: String, artwork: NSImage?, palette: NotchPalette) {
        if !enabled {
            // 켜져 있던 상태이거나, 지난 실행에서 원래 배경화면이 저장된 채 남아 있거나,
            // 바탕화면이 우리가 만든 이미지로 남아 있으면 반드시 원래 배경화면으로 되돌린다.
            if isActive || !lastKey.isEmpty || !loadOriginals().isEmpty || currentDesktopIsOurs() {
                restoreOriginal()
            } else {
                statusText = "꺼짐"
            }
            lastKey = ""
            lastGeneratedTrack = ""
            return
        }
        guard !trackKey.isEmpty else {
            statusText = "노래를 재생하면 앨범 아트로 바탕화면을 바꿔요."
            return
        }
        // 같은 곡이라도 앨범 아트가 늦게 도착하면 다시 렌더링한다 (그라데이션 폴백에 머물지 않게).
        let artToken = artwork.map { ObjectIdentifier($0).hashValue } ?? 0
        let effectiveKey = "\(trackKey)|\(artToken)"
        if effectiveKey == lastKey && isActive { return }

        lastKey = effectiveKey
        generation += 1
        let gen = generation
        workTask?.cancel()
        statusText = "앨범 아트로 배경화면을 만드는 중…"

        let screens = NSScreen.screens
        let pixelSize = screens.map { screen -> CGSize in
            let scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : 2.0
            return CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
        }.first ?? CGSize(width: 3024, height: 1964)

        let paletteCopy = palette
        workTask = Task { [weak self] in
            let url = await Task.detached(priority: .utility) { () -> URL? in
                return WallpaperRenderer.generate(artwork: artwork, palette: paletteCopy, pixelSize: pixelSize, dir: Constants.wallpaperDirectory, key: trackKey)
            }.value
            guard let self = self else { return }
            if Task.isCancelled || gen != self.generation { return }
            if let url = url {
                self.apply(url: url, trackKey: trackKey)
            } else {
                self.statusText = "배경화면 이미지를 만들지 못했어요."
            }
        }
    }

    private func apply(url: URL, trackKey: String) {
        var originals = loadOriginals()
        var changed = false
        for screen in NSScreen.screens {
            let keys = screenKeys(screen)
            if let current = NSWorkspace.shared.desktopImageURL(for: screen) {
                let isOurs = current.path.hasPrefix(dir.path)
                if !isOurs && keys.allSatisfy({ originals[$0] == nil }) {
                    originals[keys[0]] = current.path
                    changed = true
                }
            }
            let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
                .imageScaling: NSNumber(value: NSImageScaling.scaleAxesIndependently.rawValue),
                .allowClipping: NSNumber(value: true)
            ]
            do {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            } catch {
                AppLogger.shared.log("바탕화면 적용 실패: \(error.localizedDescription)")
            }
        }
        if changed { saveOriginals(originals) }
        isActive = true
        currentFile = url
        lastGeneratedTrack = trackKey
        statusText = "앨범 아트 앰비언트 배경화면 적용 중"
        cleanupOldFiles(keeping: url)
    }

    /// 원래 배경화면으로 되돌린다. (토글 OFF 또는 앱 종료 때 호출)
    func restoreOriginal() {
        var originals = loadOriginals()
        var restoredAny = false
        for screen in NSScreen.screens {
            let keys = screenKeys(screen)
            let path = keys.compactMap({ originals[$0] }).first ?? originals["display-\((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0)"]
            if let path = path, FileManager.default.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path)
                do {
                    try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
                    restoredAny = true
                } catch {
                    AppLogger.shared.log("원래 배경화면 복원 실패: \(error.localizedDescription)")
                }
            }
        }
        // 혹시 남은 키가 있으면 지운다.
        if originals.isEmpty == false { originals.removeAll() }
        saveOriginals([:])
        isActive = false
        statusText = restoredAny ? "원래 배경화면으로 복원했어요." : "원래 배경화면 정보가 없어 복원하지 못했어요."
        if let file = currentFile {
            try? FileManager.default.removeItem(at: file)
            currentFile = nil
        }
    }

    private func cleanupOldFiles(keeping keep: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent != keep.lastPathComponent {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func shutdown() {
        workTask?.cancel()
        workTask = nil
        if isActive || !loadOriginals().isEmpty || currentDesktopIsOurs() {
            restoreOriginal()
        }
    }
}

/// CoreImage로 앨범 아트를 화면 해상도의 꽉 찬 앰비언트 배경으로 렌더링한다.
enum WallpaperRenderer {

    static func generate(artwork: NSImage?, palette: NotchPalette, pixelSize: CGSize, dir: URL, key: String) -> URL? {
        guard let outCG = ambientCGImage(artwork: artwork, palette: palette, pixelSize: pixelSize) else { return nil }

        let hash = String(LyricsCache.stableHash(key).prefix(10))
        let stamp = Int(Date().timeIntervalSince1970)
        let url = dir.appendingPathComponent("ambient-\(hash)-\(stamp).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return url
    }

    /// 화면 픽셀 크기의 꽉 찬(full-bleed) 앰비언트 배경 CGImage.
    /// 정적 배경화면과 라이브 가사 바탕화면이 같은 렌더러를 쓴다.
    static func ambientCGImage(artwork: NSImage?, palette: NotchPalette, pixelSize: CGSize) -> CGImage? {
        let size = CGSize(width: max(pixelSize.width, 64), height: max(pixelSize.height, 64))
        // v2.7.0 — `cgImage(forProposedRect:)`가 nil을 주는 표현(벡터·블록 기반 등)도 그릴 수 있게 공용 추출기를 쓴다.
        if let artwork = artwork, let artCG = AlbumPaletteExtractor.extractCGImage(from: artwork) {
            return renderBlurred(artwork: artCG, pixelSize: size)
        }
        return renderGradient(palette: palette, pixelSize: size)
    }

    private static func renderBlurred(artwork: CGImage, pixelSize: CGSize) -> CGImage? {
        let w = max(pixelSize.width, 64)
        let h = max(pixelSize.height, 64)
        let fullRect = CGRect(x: 0, y: 0, width: w, height: h)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var image = CIImage(cgImage: artwork)

        // 1) 빈 가장자리·검은 테두리가 생기지 않도록 화면을 100% 덮게 aspect-fill 스케일
        let iw = max(image.extent.width, 1)
        let ih = max(image.extent.height, 1)
        let scale = max(w / iw, h / ih)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        // 2) 정확히 화면 중앙에 오도록 이동한 뒤 화면 크기로 크롭
        let tx = (w - image.extent.width) / 2 - image.extent.origin.x
        let ty = (h - image.extent.height) / 2 - image.extent.origin.y
        image = image.transformed(by: CGAffineTransform(translationX: tx, y: ty))
        image = image.cropped(to: fullRect)

        // 3) 블러가 가장자리에서 투명/검게 번지지 않도록 clampedToExtent → 블러 → 다시 fullRect로 크롭
        image = image.clampedToExtent()
        let radius = Float(w) * 0.055
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(image, forKey: kCIInputImageKey)
            blur.setValue(radius, forKey: kCIInputRadiusKey)
            if let out = blur.outputImage {
                image = out.cropped(to: fullRect)
            }
        }

        // 4) Apple Music 풀스크린 앰비언트 느낌: 채도·대비를 올리고 살짝 어둡게
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(image, forKey: kCIInputImageKey)
            controls.setValue(1.35, forKey: kCIInputSaturationKey)
            controls.setValue(1.08, forKey: kCIInputContrastKey)
            controls.setValue(-0.08, forKey: kCIInputBrightnessKey)
            if let out = controls.outputImage {
                image = out.cropped(to: fullRect)
            }
        }

        guard let blurred = context.createCGImage(image, from: fullRect) else { return nil }
        return compositeScrim(over: blurred, pixelSize: CGSize(width: w, height: h))
    }

    private static func renderGradient(palette: NotchPalette, pixelSize: CGSize) -> CGImage? {
        let w = Int(max(pixelSize.width, 64))
        let h = Int(max(pixelSize.height, 64))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let top = palette.top.usingColorSpace(.sRGB) ?? palette.top
        let bottom = palette.bottom.usingColorSpace(.sRGB) ?? palette.bottom
        let colors = [top.cgColor, bottom.cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
        }
        guard let base = ctx.makeImage() else { return nil }
        return compositeScrim(over: base, pixelSize: CGSize(width: w, height: h))
    }

    /// 밝은 앨범 표지(베이지·흰색 등)도 무드 있게 가라앉도록 어두운 앰비언트 스크림을 입힌다.
    /// 세로 그라데이션(위 0.30 → 가운데 0.22 → 아래 0.40) + 가장자리 비네트(최대 0.32).
    private static func compositeScrim(over base: CGImage, pixelSize: CGSize) -> CGImage? {
        let w = Int(max(pixelSize.width, 64))
        let h = Int(max(pixelSize.height, 64))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return base }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.interpolationQuality = .high
        ctx.draw(base, in: full)

        func black(_ alpha: CGFloat) -> CGColor {
            CGColor(colorSpace: colorSpace, components: [0, 0, 0, alpha]) ?? CGColor(gray: 0, alpha: alpha)
        }

        // 세로 스크림 (CoreGraphics 원점은 아래-왼쪽: start=위 → end=아래)
        let verticalColors = [black(0.30), black(0.22), black(0.40)] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: verticalColors, locations: [0.0, 0.45, 1.0]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
        }
        // 가장자리 비네트: 가운데는 투명, 바깥으로 갈수록 짙어짐
        let radialColors = [black(0.0), black(0.0), black(0.32)] as CFArray
        if let radial = CGGradient(colorsSpace: colorSpace, colors: radialColors, locations: [0.0, 0.55, 1.0]) {
            let center = CGPoint(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
            let endRadius = max(CGFloat(w), CGFloat(h)) * 0.62
            ctx.drawRadialGradient(radial, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: endRadius,
                                   options: [.drawsAfterEndLocation])
        }
        return ctx.makeImage()
    }
}
