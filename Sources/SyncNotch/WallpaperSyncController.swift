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

    private func screenKey(_ screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return "display-\(number)"
    }

    // MARK: - 동기화 진입점

    /// 재생 곡/아트/설정이 바뀔 때마다 호출된다.
    func sync(enabled: Bool, trackKey: String, artwork: NSImage?, palette: NotchPalette) {
        if !enabled {
            if isActive || !lastKey.isEmpty {
                restoreOriginal()
            }
            lastKey = ""
            lastGeneratedTrack = ""
            statusText = "꺼짐"
            return
        }
        guard !trackKey.isEmpty else {
            statusText = "노래를 재생하면 앨범 아트로 바탕화면을 바꿔요."
            return
        }
        if trackKey == lastKey && isActive { return }

        lastKey = trackKey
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
            let key = screenKey(screen)
            if let current = NSWorkspace.shared.desktopImageURL(for: screen) {
                let isOurs = current.path.hasPrefix(dir.path)
                if !isOurs && originals[key] == nil {
                    originals[key] = current.path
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
        let originals = loadOriginals()
        if !originals.isEmpty {
            for screen in NSScreen.screens {
                let key = screenKey(screen)
                if let path = originals[key], FileManager.default.fileExists(atPath: path) {
                    let url = URL(fileURLWithPath: path)
                    try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
                }
            }
        }
        saveOriginals([:])
        isActive = false
        statusText = "원래 배경화면으로 복원했어요."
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
        if isActive {
            restoreOriginal()
        }
    }
}

/// CoreImage로 앨범 아트를 화면 해상도의 흐릿한 앰비언트 배경으로 렌더링한다.
enum WallpaperRenderer {

    static func generate(artwork: NSImage?, palette: NotchPalette, pixelSize: CGSize, dir: URL, key: String) -> URL? {
        let cg: CGImage?
        if let artwork = artwork, let artCG = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            cg = renderBlurred(artwork: artCG, pixelSize: pixelSize)
        } else {
            cg = renderGradient(palette: palette, pixelSize: pixelSize)
        }
        guard let outCG = cg else { return nil }

        let hash = String(LyricsCache.stableHash(key).prefix(10))
        let stamp = Int(Date().timeIntervalSince1970)
        let url = dir.appendingPathComponent("ambient-\(hash)-\(stamp).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, outCG, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return url
    }

    private static func renderBlurred(artwork: CGImage, pixelSize: CGSize) -> CGImage? {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var image = CIImage(cgImage: artwork)
        let w = max(pixelSize.width, 64)
        let h = max(pixelSize.height, 64)
        // 화면을 가득 채우도록 확대 + 가장자리 여유
        let sx = w / max(image.extent.width, 1)
        let sy = h / max(image.extent.height, 1)
        let scale = max(sx, sy) * 1.35
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let tx = (w - image.extent.width) / 2 - image.extent.origin.x
        let ty = (h - image.extent.height) / 2 - image.extent.origin.y
        image = image.transformed(by: CGAffineTransform(translationX: tx, y: ty))
        image = image.clampedToExtent()

        // 부드러운 대형 가우시안 블러 (화면 너비의 ~4.5%, 최소 60px)
        let radius = max(60, Float(min(w, h)) * 0.045)
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(image, forKey: kCIInputImageKey)
            blur.setValue(radius, forKey: kCIInputRadiusKey)
            if let out = blur.outputImage { image = out }
        }
        // 색감 보정: 채도 살짝 + 어둡게 (아이콘·글자 가독성)
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(image, forKey: kCIInputImageKey)
            controls.setValue(1.12, forKey: kCIInputSaturationKey)
            controls.setValue(-0.08, forKey: kCIInputBrightnessKey)
            controls.setValue(1.0, forKey: kCIInputContrastKey)
            if let out = controls.outputImage { image = out }
        }
        // 비네트
        if let vignette = CIFilter(name: "CIVignette") {
            vignette.setValue(image, forKey: kCIInputImageKey)
            vignette.setValue(0.9, forKey: kCIInputIntensityKey)
            vignette.setValue(2.0, forKey: kCIInputRadiusKey)
            if let out = vignette.outputImage { image = out }
        }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        return context.createCGImage(image, from: rect)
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
        return ctx.makeImage()
    }
}
