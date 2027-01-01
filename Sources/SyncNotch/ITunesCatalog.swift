import Foundation

/// iTunes Search/Lookup API로 찾은 곡 정보. 디스크 캐시(cache/catalog)에 그대로 저장된다.
struct CatalogInfo: Codable, Equatable, Sendable {
    var found: Bool = false
    var trackId: Int64? = nil
    var usTitle: String? = nil       // US 스토어프런트 영문 제목 (예: "Just Kids")
    var usArtist: String? = nil      // US 스토어프런트 영문 아티스트 (예: "JANNABI")
    var usURL: String? = nil         // US Apple Music 링크
    var localizedURL: String? = nil  // KR Apple Music 링크 (버튼 'Apple Music에서 듣기'용)
    var artistURL: String? = nil     // 아티스트 페이지 (버튼 자리가 비었을 때 '아티스트 보기'용)
    var artworkURL: String? = nil    // 고화질 앨범 커버 URL (600x600bb)
}

/// iTunes Search API 결과 한 곡.
struct ITunesTrack: Equatable, Sendable {
    var trackId: Int64
    var trackName: String
    var artistName: String
    var durationMs: Double
    var trackViewURL: String?
    var artistViewURL: String?
    var artworkURL: String?
}

/// 3차 US 영문 제목 폴백 + Apple Music 버튼 링크 확보:
///  1) `https://itunes.apple.com/search?term=<제목 아티스트>&country=kr` → 곡 ID(trackId)
///  2) `https://itunes.apple.com/lookup?id=<곡 ID>&country=us&entity=song` → 영문 제목/아티스트
///  3) (KR 검색이 비면) `country=us` 검색 → 그래도 없으면 아티스트명만으로 US 검색 후
///     같은 아티스트 + 길이 ±2.5초인 곡을 찾는다 (예: "첫사랑은 안녕히-" → "Just Kids").
enum ITunesCatalog {

    private static let lookupBase = "https://itunes.apple.com/lookup"
    private static let searchBase = "https://itunes.apple.com/search"

    /// 곡의 iTunes 카탈로그 정보를 (캐시 포함) 찾는다. 못 찾으면 found=false인 CatalogInfo를 돌려준다.
    static func resolve(title: String, artist: String, durationSeconds: Int?) async -> CatalogInfo? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }

        let cache = LyricsCache.shared
        if let cached = cache.loadCatalog(title: trimmedTitle, artist: trimmedArtist, durationSeconds: durationSeconds),
           !(cached.found && cached.artworkURL == nil) {
            return cached
        }

        var info: CatalogInfo? = nil
        let term = trimmedArtist.isEmpty ? trimmedTitle : "\(trimmedTitle) \(trimmedArtist)"

        // 1) KR 스토어프런트에서 한글 제목으로 검색 (한국에서 동작; KR 링크 + 곡 ID 확보)
        if let hit = await search(term: term, country: "kr", title: trimmedTitle, artist: trimmedArtist,
                                  durationSeconds: durationSeconds, artistOnly: false) {
            info = await buildInfo(trackId: hit.trackId, fallbackURL: hit.trackViewURL,
                                   artistViewURL: hit.artistViewURL, fallbackArtworkURL: hit.artworkURL)
        }

        // 2) US 스토어프런트에서 제목+아티스트로 검색
        if info == nil,
           let hit = await search(term: term, country: "us", title: trimmedTitle, artist: trimmedArtist,
                                  durationSeconds: durationSeconds, artistOnly: false) {
            info = await buildInfo(trackId: hit.trackId, fallbackURL: hit.trackViewURL,
                                   artistViewURL: hit.artistViewURL, fallbackArtworkURL: hit.artworkURL)
        }

        // 3) 아티스트명만으로 US 검색 → 같은 아티스트·같은 길이(±2.5초)인 곡
        if info == nil, !trimmedArtist.isEmpty,
           let hit = await search(term: trimmedArtist, country: "us", title: trimmedTitle, artist: trimmedArtist,
                                  durationSeconds: durationSeconds, artistOnly: true) {
            info = await buildInfo(trackId: hit.trackId, fallbackURL: hit.trackViewURL,
                                   artistViewURL: hit.artistViewURL, fallbackArtworkURL: hit.artworkURL)
        }

        let result = info ?? CatalogInfo(found: false)
        cache.saveCatalog(title: trimmedTitle, artist: trimmedArtist, durationSeconds: durationSeconds, info: result)
        return result
    }

    // MARK: - 검색

    private static func search(term: String, country: String, title: String, artist: String,
                               durationSeconds: Int?, artistOnly: Bool) async -> ITunesTrack? {
        let limit = artistOnly ? 200 : 25
        let urlString = "\(searchBase)?term=\(HTTP.encodeQueryValue(term))&country=\(country)&media=music&entity=song&limit=\(limit)"
        guard let url = URL(string: urlString) else { return nil }
        guard let root = await HTTP.getJSON(url) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return nil }

        var candidates: [ITunesTrack] = []
        for item in results {
            guard let trackIdNumber = item["trackId"] as? NSNumber else { continue }
            let trackName = item["trackName"] as? String ?? ""
            let artistName = item["artistName"] as? String ?? ""
            let durationMs = (item["trackTimeMillis"] as? NSNumber)?.doubleValue ?? 0
            candidates.append(ITunesTrack(
                trackId: trackIdNumber.int64Value,
                trackName: trackName,
                artistName: artistName,
                durationMs: durationMs,
                trackViewURL: item["trackViewUrl"] as? String,
                artistViewURL: item["artistViewUrl"] as? String,
                artworkURL: upgradeArtwork(item["artworkUrl100"] as? String)))
        }
        if candidates.isEmpty { return nil }

        let picked = pickBest(candidates, title: title, artist: artist, durationSeconds: durationSeconds, artistOnly: artistOnly)
        if let picked = picked {
            AppLogger.shared.log("[iTunes] \(country) 검색 '\(term)' → \(picked.trackName) / \(picked.artistName) (id \(picked.trackId), \(Int(picked.durationMs))ms)")
        }
        return picked
    }

    static func pickBest(_ candidates: [ITunesTrack], title: String, artist: String,
                         durationSeconds: Int?, artistOnly: Bool) -> ITunesTrack? {
        var best: ITunesTrack? = nil
        var bestScore = 0.0
        let queryAsksForVersion = LyricMatcher.hasVersionTag(title)

        for (rank, candidate) in candidates.enumerated() {
            var durationDiff: Double? = nil
            if let durationSeconds = durationSeconds, candidate.durationMs > 0 {
                let diff = abs(candidate.durationMs / 1000.0 - Double(durationSeconds))
                if artistOnly {
                    if diff > 2.5 { continue }
                } else if diff > 5.0 {
                    continue
                }
                durationDiff = diff
            }
            if artistOnly && durationDiff == nil { continue }
            if LyricMatcher.hasVersionTag(candidate.trackName) && !queryAsksForVersion { continue }

            if artistOnly {
                if artist.isEmpty { continue }
                // 한글 아티스트명(잔나비)과 영문 표기(JANNABI)처럼 문자권이 다르면 이름 유사도가 0이므로,
                // 그때는 같은 길이(±2.5초) 조건만으로 같은 곡으로 본다.
                let artistScore = LyricMatcher.artistSimilarity(artist, candidateArtists: [candidate.artistName])
                let scriptMismatch = LyricMatcher.isScriptMismatch(artist, candidate.artistName)
                if artistScore < 0.85 && !scriptMismatch { continue }
                let effectiveArtistScore = max(artistScore, scriptMismatch ? 0.85 : 0.0)
                let durationScore = max(0.0, 1.0 - (durationDiff ?? 2.5) / 2.5)
                let score = effectiveArtistScore * 0.5 + durationScore * 0.5 - Double(rank) * 0.0001
                if best == nil || score > bestScore {
                    best = candidate
                    bestScore = score
                }
                continue
            }

            let titleScore = LyricMatcher.titleSimilarity(title, candidate.trackName)
            let artistScore = artist.isEmpty ? 0 : LyricMatcher.artistSimilarity(artist, candidateArtists: [candidate.artistName])
            let titleExact = LyricMatcher.isExactTitle(title, candidate.trackName)
            let scriptMismatch = LyricMatcher.isScriptMismatch(artist, candidate.artistName)
            let closeDuration = durationDiff != nil && durationDiff! <= LyricMatcher.scriptMismatchDurationToleranceSeconds

            let acceptable = (titleScore >= 0.85 && artistScore >= 0.4)
                || (titleExact && rank <= 2)
                || (titleExact && scriptMismatch)
                || (artistScore >= 0.9 && titleScore >= 0.5)
                || (titleScore >= 0.85 && closeDuration && scriptMismatch)
            if !acceptable { continue }

            let durationScore = durationDiff == nil ? 0.75 : max(0.0, 1.0 - durationDiff! / 5.0)
            let score = titleScore * 0.40 + artistScore * 0.45 + durationScore * 0.15 - Double(rank) * 0.001
            if best == nil || score > bestScore {
                best = candidate
                bestScore = score
            }
        }
        return best
    }

    // MARK: - Lookup

    private static func lookup(id: Int64, country: String) async -> ITunesTrack? {
        let urlString = "\(lookupBase)?id=\(id)&country=\(country)&entity=song"
        guard let url = URL(string: urlString) else { return nil }
        guard let root = await HTTP.getJSON(url) as? [String: Any],
              let results = root["results"] as? [[String: Any]],
              let item = results.first else { return nil }
        guard let trackIdNumber = item["trackId"] as? NSNumber else { return nil }
        let trackName = item["trackName"] as? String ?? ""
        let artistName = item["artistName"] as? String ?? ""
        if trackName.isEmpty && artistName.isEmpty { return nil }
        return ITunesTrack(
            trackId: trackIdNumber.int64Value,
            trackName: trackName,
            artistName: artistName,
            durationMs: (item["trackTimeMillis"] as? NSNumber)?.doubleValue ?? 0,
            trackViewURL: item["trackViewUrl"] as? String,
            artistViewURL: item["artistViewUrl"] as? String,
            artworkURL: upgradeArtwork(item["artworkUrl100"] as? String))
    }

    /// 곡 ID로 US 영문 제목/아티스트와 KR·US 링크, 앨범 커버 URL을 모은다.
    private static func buildInfo(trackId: Int64, fallbackURL: String?, artistViewURL: String?,
                                  fallbackArtworkURL: String?) async -> CatalogInfo {
        var info = CatalogInfo(found: true)
        info.trackId = trackId

        if let us = await lookup(id: trackId, country: "us") {
            info.usTitle = us.trackName.isEmpty ? nil : us.trackName
            info.usArtist = us.artistName.isEmpty ? nil : us.artistName
            info.usURL = stripUO(us.trackViewURL)
            info.artistURL = stripUO(us.artistViewURL)
            info.artworkURL = us.artworkURL
        }
        if let kr = await lookup(id: trackId, country: "kr") {
            info.localizedURL = stripUO(kr.trackViewURL)
            if info.artworkURL == nil { info.artworkURL = kr.artworkURL }
        }
        if info.localizedURL == nil { info.localizedURL = stripUO(fallbackURL) ?? info.usURL }
        if info.artistURL == nil { info.artistURL = stripUO(artistViewURL) }
        if info.artworkURL == nil { info.artworkURL = fallbackArtworkURL }

        if info.usTitle == nil && info.usArtist == nil && info.localizedURL == nil && info.usURL == nil {
            return CatalogInfo(found: false)
        }
        AppLogger.shared.log("[iTunes] id \(trackId) → US: \(info.usTitle ?? "-") / \(info.usArtist ?? "-"), 표지: \(info.artworkURL != nil ? "OK" : "없음")")
        return info
    }

    /// iTunes `artworkUrl100`을 고화질(600x600bb) HTTPS URL로 바꾼다.
    static func upgradeArtwork(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        var url = raw
        if url.hasPrefix("http://") {
            url = "https://" + url.dropFirst("http://".count)
        }
        url = url.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        return HTTP.isValidHTTPURL(url)
    }

    /// iTunes 링크 끝의 `&uo=4` 추적 파라미터를 떼어 낸다.
    static func stripUO(_ url: String?) -> String? {
        guard let url = url else { return nil }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if let range = trimmed.range(of: "&uo=") {
            return String(trimmed[..<range.lowerBound])
        }
        if let range = trimmed.range(of: "?uo=") {
            return String(trimmed[..<range.lowerBound])
        }
        return trimmed
    }
}
