import Foundation
import AppKit

/// 앨범 아트를 메모리·디스크 캐시와 함께 불러온다.
/// 1순위: Music.app 현재 곡의 앨범 아트 원본(raw data)
/// 2순위: iTunes Search API의 600×600 앨범 커버(HTTPS)
final class ArtworkLoader {
    static let shared = ArtworkLoader()

    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "com.chojab.syncnotch.artwork")
    private let dir = Constants.artworkCacheDirectory

    private init() {
        cache.countLimit = 32
    }

    private func diskURL(trackKey: String) -> URL {
        let hash = String(LyricsCache.stableHash(trackKey).prefix(16))
        return dir.appendingPathComponent("\(hash).img")
    }

    func cachedImage(trackKey: String) -> NSImage? {
        if let img = cache.object(forKey: trackKey as NSString) { return img }
        let url = diskURL(trackKey: trackKey)
        if let data = try? Data(contentsOf: url), let img = NSImage(data: data) {
            cache.setObject(img, forKey: trackKey as NSString)
            return img
        }
        return nil
    }

    func store(_ image: NSImage, trackKey: String) {
        cache.setObject(image, forKey: trackKey as NSString)
        if let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: diskURL(trackKey: trackKey), options: .atomic)
        }
    }

    /// Music.app에서 현재 곡의 앨범 아트 원본 데이터를 읽는다.
    func loadLocalArtwork() async -> NSImage? {
        let scriptSource = """
        tell application "Music"
            try
                if (count of artworks of current track) > 0 then
                    return (raw data of artwork 1 of current track)
                end if
            end try
        end tell
        """
        let data: Data? = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            queue.async {
                var errorInfo: NSDictionary?
                guard let script = NSAppleScript(source: scriptSource) else {
                    continuation.resume(returning: nil)
                    return
                }
                let descriptor = script.executeAndReturnError(&errorInfo)
                if errorInfo != nil {
                    continuation.resume(returning: nil)
                    return
                }
                if let descriptor = descriptor, let d = descriptor.data, !d.isEmpty {
                    continuation.resume(returning: d)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
        guard let data = data, let image = NSImage(data: data), image.size.width > 4, image.size.height > 4 else {
            return nil
        }
        return image
    }

    /// iTunes 600×600 앨범 커버를 내려받는다.
    func loadRemoteArtwork(urlString: String) async -> NSImage? {
        guard let url = URL(string: urlString) else { return nil }
        guard let data = await HTTP.getData(url), let image = NSImage(data: data), image.size.width > 4 else {
            return nil
        }
        return image
    }
}
