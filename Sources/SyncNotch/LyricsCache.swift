import Foundation

/// 디스크 캐시: ~/.syncnotch/cache/
///  - 가사: `아티스트 - 제목 [해시].json`
///  - iTunes 카탈로그(영문 제목·표지 URL): `cache/catalog/`
final class LyricsCache {
    static let shared = LyricsCache()

    private let dir = Constants.cacheDirectory
    private let catalogDir = Constants.catalogCacheDirectory

    private init() {}

    // MARK: - 해시/파일 이름

    /// FNV-1a 64비트 해시.
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    static func sanitize(_ text: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let replaced = text.components(separatedBy: bad).joined(separator: "_")
        let trimmed = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "_" }
        if trimmed.count > 60 { return String(trimmed.prefix(60)) }
        return trimmed
    }

    /// `variant`를 주면 같은 곡이라도 소스별로 다른 캐시 파일에 저장한다 (예: "apple" = Apple Music 원본 가사).
    private func fileName(title: String, artist: String, variant: String? = nil) -> String {
        var key = "\(artist)\u{1F}\(title)"
        var suffix = ""
        if let variant = variant, !variant.isEmpty {
            key += "\u{1F}\(variant)"
            suffix = " (\(Self.sanitize(variant)))"
        }
        let hash = String(Self.stableHash(key).prefix(8))
        return "\(Self.sanitize(artist)) - \(Self.sanitize(title))\(suffix) [\(hash)].json"
    }

    func lyricFileURL(title: String, artist: String, variant: String? = nil) -> URL {
        return dir.appendingPathComponent(fileName(title: title, artist: artist, variant: variant))
    }

    private func catalogFileURL(title: String, artist: String, durationSeconds: Int?) -> URL {
        let key = "\(artist)\u{1F}\(title)\u{1F}\(durationSeconds ?? 0)"
        let hash = String(Self.stableHash(key).prefix(8))
        return catalogDir.appendingPathComponent("\(Self.sanitize(artist)) - \(Self.sanitize(title)) [\(hash)].json")
    }

    // MARK: - 가사 캐시

    func loadLyrics(title: String, artist: String, variant: String? = nil) -> LyricResult? {
        let url = lyricFileURL(title: title, artist: artist, variant: variant)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let cached = try? JSONDecoder().decode(LyricResult.self, from: data) else {
            AppLogger.shared.log("가사 캐시를 읽지 못함: \(url.lastPathComponent)")
            return nil
        }
        guard cached.cacheVersion == Constants.cacheVersion,
              let lyrics = cached.lyrics, !lyrics.isEmpty else {
            return nil
        }
        return cached
    }

    @discardableResult
    func saveLyrics(title: String, artist: String, result: LyricResult, variant: String? = nil) -> Bool {
        guard let lyrics = result.lyrics, !lyrics.isEmpty else { return false }
        var stored = result
        stored.cacheVersion = Constants.cacheVersion
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(stored)
            try data.write(to: lyricFileURL(title: title, artist: artist, variant: variant), options: .atomic)
            return true
        } catch {
            AppLogger.shared.log("가사 캐시 저장 실패: \(error.localizedDescription)")
            return false
        }
    }

    func removeLyricsCache(title: String, artist: String, variant: String? = nil) {
        try? FileManager.default.removeItem(at: lyricFileURL(title: title, artist: artist, variant: variant))
    }

    // MARK: - iTunes 카탈로그 캐시

    func loadCatalog(title: String, artist: String, durationSeconds: Int?) -> CatalogInfo? {
        let url = catalogFileURL(title: title, artist: artist, durationSeconds: durationSeconds)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CatalogInfo.self, from: data)
    }

    @discardableResult
    func saveCatalog(title: String, artist: String, durationSeconds: Int?, info: CatalogInfo) -> Bool {
        do {
            try FileManager.default.createDirectory(at: catalogDir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(info)
            try data.write(to: catalogFileURL(title: title, artist: artist, durationSeconds: durationSeconds), options: .atomic)
            return true
        } catch {
            AppLogger.shared.log("카탈로그 캐시 저장 실패: \(error.localizedDescription)")
            return false
        }
    }
}
