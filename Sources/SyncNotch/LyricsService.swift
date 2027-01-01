import Foundation

/// 가사 조회 전체 흐름 (윈도우 포크 LRCLibClient + NetEaseLyricsClient + iTunes 영문명 폴백 이식).
///
///  0차  (설정에서 Apple Music 원본을 고르고 로그인했을 때만) Apple Music TTML 음절/단어 가사
///          → 로그인 전 · 토큰 만료 · 카탈로그에 없는 곡이면 아래 LRCLIB/NetEase로 조용히 폴백
///  1차  LRCLIB  https://lrclib.net/api/search?q=제목 아티스트
///          → 결과마다 제목 유사도·아티스트 유사도·길이(±5초)·버전 태그를 검사해 오매칭 차단
///          → 실패 시 주 아티스트만으로 한 번 더
///  2차  NetEase Cloud Music (music.163.com) 검색 + LRC 가사 (한글↔영문 아티스트 허용: 잔나비 ↔ JANNABI)
///  3차  iTunes로 찾은 US 영문 제목/아티스트로 LRCLIB·NetEase 재시도 (예: 첫사랑은 안녕히- → Just Kids)
///
/// 결과는 ~/.syncnotch/cache/ 에 저장된다.
final class LyricsService {
    static let shared = LyricsService()

    struct Resolved: Sendable {
        var lyrics: [LyricLine]
        var source: String
    }

    private let cache = LyricsCache.shared
    private let logger = AppLogger.shared

    private static let lrcLibSearchBase = "https://lrclib.net/api/search"
    private static let netEaseSearchBase = "https://music.163.com/api/search/get"
    private static let netEaseLyricBase = "https://music.163.com/api/song/lyric"
    private static let netEaseHeaders: [String: String] = [
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
        "Referer": "https://music.163.com/"
    ]

    private static let durationToleranceSeconds = 5.0
    private static let titleMatchThreshold = 0.85
    /// 제목·길이가 모두 정확히 맞는 후보에 주는 가산점 기준(±2초).
    private static let exactDurationToleranceSeconds = 2.0

    private init() {}

    // MARK: - 진입점

    func resolve(track: TrackInfo, source: LyricsSource = .lrclib) async -> LyricsOutcome {
        let title = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let durationSeconds: Int? = track.duration > 0 ? Int(track.duration.rounded()) : nil
        if title.isEmpty { return LyricsOutcome() }

        // iTunes 카탈로그(버튼 링크 + 영문 제목)를 가사 검색과 동시에 진행한다.
        async let catalogTask = ITunesCatalog.resolve(title: title, artist: artist, durationSeconds: durationSeconds)

        var outcome = LyricsOutcome()
        let catalog: CatalogInfo?
        let localized: Resolved?

        if source == .appleMusic {
            // 0차: Apple Music 원본(음절별 TTML). 카탈로그의 곡 ID가 필요해 카탈로그를 먼저 받는다.
            catalog = await catalogTask
            outcome.artworkURL = catalog?.artworkURL
            outcome.alternateTitle = catalog?.usTitle
            outcome.alternateArtist = catalog?.usArtist
            if let appleLines = await appleMusicLyrics(title: title, artist: artist, album: track.album,
                                                       duration: track.duration, catalog: catalog) {
                outcome.lyrics = appleLines
                outcome.source = "Apple Music · 음절별"
                return outcome
            }
            logger.log("[Apple Music] 원본 가사 사용 불가 → LRCLIB·NetEase 폴백: \(title) - \(artist)")
            localized = await searchLocalized(title: title, artist: artist, durationSeconds: durationSeconds)
        } else {
            localized = await searchLocalized(title: title, artist: artist, durationSeconds: durationSeconds)
            catalog = await catalogTask
            outcome.artworkURL = catalog?.artworkURL
            outcome.alternateTitle = catalog?.usTitle
            outcome.alternateArtist = catalog?.usArtist
        }

        if let localized = localized {
            outcome.lyrics = localized.lyrics
            outcome.source = localized.source
            return outcome
        }

        // 3차: US 영문 제목/아티스트 폴백
        guard let catalogInfo = catalog, catalogInfo.found,
              catalogInfo.usTitle != nil || catalogInfo.usArtist != nil else {
            return outcome
        }

        logger.log("[LRCLIB] 한글/원어 이름으로 가사를 못 찾음. iTunes 영문 이름으로 재시도: \(title) - \(artist) → \(catalogInfo.usTitle ?? "-") / \(catalogInfo.usArtist ?? "-")")
        if let alternate = await searchAlternate(title: title, artist: artist,
                                                 alternateTitle: catalogInfo.usTitle,
                                                 alternateArtist: catalogInfo.usArtist,
                                                 durationSeconds: durationSeconds) {
            outcome.lyrics = alternate.lyrics
            outcome.source = alternate.source
        }
        return outcome
    }

    /// Apple Music 원본 가사(캐시 우선). 로그인 전·실패·카탈로그에 없으면 nil.
    @MainActor
    private func appleMusicLyrics(title: String, artist: String, album: String, duration: Double,
                                  catalog: CatalogInfo?) async -> [LyricLine]? {
        let service = AppleMusicLyricsService.shared
        guard service.isSignedIn else { return nil }
        if let cached = cache.loadLyrics(title: title, artist: artist, variant: Constants.appleMusicCacheVariant),
           let lines = cached.lyrics, !lines.isEmpty {
            logger.log("[Apple Music] 로컬 캐시에서 원본 가사 불러옴: \(title) - \(artist)")
            return lines
        }
        let catalogID: String? = {
            guard let catalog = catalog, catalog.found, let trackId = catalog.trackId else { return nil }
            return String(trackId)
        }()
        guard let lines = await service.lyrics(title: title, artist: artist, album: album,
                                               duration: duration, catalogID: catalogID),
              !lines.isEmpty else { return nil }
        let durationSeconds: Int? = duration > 0 ? Int(duration.rounded()) : nil
        let result = LyricResult(lyrics: lines, duration: durationSeconds,
                                 source: "Apple Music · 음절별", cacheVersion: Constants.cacheVersion)
        cache.saveLyrics(title: title, artist: artist, result: result, variant: Constants.appleMusicCacheVariant)
        return lines
    }

    /// 캐시를 지우고 가사를 다시 찾는다 ("가사 새로고침" 버튼 · 가사 소스 변경용).
    func reload(track: TrackInfo, source: LyricsSource = .lrclib) async -> LyricsOutcome {
        let title = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            cache.removeLyricsCache(title: title, artist: artist)
            if source == .appleMusic {
                cache.removeLyricsCache(title: title, artist: artist, variant: Constants.appleMusicCacheVariant)
            }
        }
        return await resolve(track: track, source: source)
    }

    // MARK: - 1·2차: 원어(한글) 이름으로 검색

    private func searchLocalized(title: String, artist: String, durationSeconds: Int?) async -> Resolved? {
        if let result = await searchAndCacheLRCLIB(cacheTitle: title, cacheArtist: artist,
                                                   queryTitle: title, queryArtist: artist,
                                                   matchTitles: [title], matchArtists: [artist],
                                                   durationSeconds: durationSeconds) {
            return result
        }

        // 아티스트가 여러 명이면 주 아티스트만으로 한 번 더 시도
        let primaryArtist = LyricMatcher.primaryArtist(artist)
        if !primaryArtist.isEmpty && primaryArtist != artist {
            logger.log("[LRCLIB] 전체 아티스트 검색 실패. 주 아티스트로 재시도: \(primaryArtist)")
            if let result = await searchAndCacheLRCLIB(cacheTitle: title, cacheArtist: artist,
                                                       queryTitle: title, queryArtist: primaryArtist,
                                                       matchTitles: [title], matchArtists: [primaryArtist],
                                                       durationSeconds: durationSeconds) {
                return result
            }
        }

        // 2차: NetEase Cloud Music
        logger.log("[LRCLIB] 동기화 가사 없음 → NetEase 폴백: \(title) - \(artist)")
        if let netEase = await netEaseGet(title: title, artist: artist, durationSeconds: durationSeconds,
                                          matchTitles: [title], matchArtists: [artist]) {
            cache.saveLyrics(title: title, artist: artist, result: netEase)
            if let lines = netEase.lyrics, !lines.isEmpty {
                logger.log("[NetEase] \(title) - \(artist) 가사 사용 (\(lines.count)줄)")
                return Resolved(lyrics: lines, source: netEase.source ?? "NetEase")
            }
        }
        return nil
    }

    // MARK: - 3차: 영문 이름으로 재시도

    private func searchAlternate(title: String, artist: String, alternateTitle: String?, alternateArtist: String?,
                                 durationSeconds: Int?) async -> Resolved? {
        let matchTitles = buildMatchNames([title, alternateTitle])
        let matchArtists = buildMatchNames([artist, alternateArtist])
        let queries = buildAlternateQueries(title: title, artist: artist, alternateTitle: alternateTitle, alternateArtist: alternateArtist)

        for query in queries {
            if let result = await searchAndCacheLRCLIB(cacheTitle: title, cacheArtist: artist,
                                                       queryTitle: query.title, queryArtist: query.artist,
                                                       matchTitles: matchTitles, matchArtists: matchArtists,
                                                       durationSeconds: durationSeconds) {
                return result
            }

            let queryPrimaryArtist = LyricMatcher.primaryArtist(query.artist)
            if !queryPrimaryArtist.isEmpty && queryPrimaryArtist != query.artist {
                if let result = await searchAndCacheLRCLIB(cacheTitle: title, cacheArtist: artist,
                                                           queryTitle: query.title, queryArtist: queryPrimaryArtist,
                                                           matchTitles: matchTitles, matchArtists: matchArtists,
                                                           durationSeconds: durationSeconds) {
                    return result
                }
            }

            logger.log("[LRCLIB] 대체 이름으로도 없음 → NetEase 폴백: \(query.title) - \(query.artist)")
            if let netEase = await netEaseGet(title: query.title, artist: query.artist, durationSeconds: durationSeconds,
                                              matchTitles: matchTitles, matchArtists: matchArtists) {
                cache.saveLyrics(title: title, artist: artist, result: netEase)
                if let lines = netEase.lyrics, !lines.isEmpty {
                    logger.log("[NetEase] \(query.title) - \(query.artist) 가사 사용 (\(lines.count)줄)")
                    return Resolved(lyrics: lines, source: netEase.source ?? "NetEase")
                }
            }
        }
        return nil
    }

    // MARK: - LRCLIB

    private func searchAndCacheLRCLIB(cacheTitle: String, cacheArtist: String,
                                      queryTitle: String, queryArtist: String,
                                      matchTitles: [String?], matchArtists: [String?],
                                      durationSeconds: Int?) async -> Resolved? {
        // 캐시 먼저 (원어 이름 기준 파일에 저장)
        if let cached = cache.loadLyrics(title: cacheTitle, artist: cacheArtist),
           let lyrics = cached.lyrics, !lyrics.isEmpty {
            logger.log("[LRCLIB] 로컬 캐시에서 가사 불러옴 (\(cached.source ?? "unknown")): \(cacheTitle) - \(cacheArtist)")
            return Resolved(lyrics: lyrics, source: cached.source ?? "LRCLIB")
        }

        let query = HTTP.encodeQueryValue("\(queryTitle) \(queryArtist)")
        guard let url = URL(string: "\(Self.lrcLibSearchBase)?q=\(query)") else { return nil }
        guard let results = await HTTP.getJSON(url) as? [[String: Any]], !results.isEmpty else { return nil }

        guard let match = pickBestMatchLRCLIB(results, matchTitles: matchTitles, matchArtists: matchArtists,
                                              durationSeconds: durationSeconds) else {
            logger.log("[LRCLIB] 재생 중인 곡과 맞는 결과 없음: \(queryTitle) - \(queryArtist)")
            return nil
        }

        let parsed = LrcParser.parse(match.syncedLyrics)
        if parsed.isEmpty {
            logger.log("[LRCLIB] 매칭된 결과에 쓸 수 있는 동기화 가사 줄이 없음: \(queryTitle) - \(queryArtist)")
            return nil
        }

        logger.log("[LRCLIB] 매칭 \"\(match.trackName)\" by \(match.artistName) (score \(String(format: "%.2f", match.score))) ← \(queryTitle) - \(queryArtist)")
        let result = LyricResult(lyrics: parsed, duration: match.duration, source: "LRCLIB", cacheVersion: Constants.cacheVersion)
        cache.saveLyrics(title: cacheTitle, artist: cacheArtist, result: result)
        return Resolved(lyrics: parsed, source: "LRCLIB")
    }

    struct LrcLibMatch {
        var syncedLyrics: String
        var duration: Int?
        var trackName: String
        var artistName: String
        var score: Double
    }

    func pickBestMatchLRCLIB(_ results: [[String: Any]], matchTitles: [String?], matchArtists: [String?], durationSeconds: Int?) -> LrcLibMatch? {
        var best: LrcLibMatch? = nil
        var rank = 0
        let queryAsksForVersion = matchTitles.compactMap { $0 }.contains { LyricMatcher.hasVersionTag($0) }

        for item in results {
            let currentRank = rank
            rank += 1

            guard let synced = item["syncedLyrics"] as? String,
                  !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            let trackName = item["trackName"] as? String ?? ""
            let artistName = item["artistName"] as? String ?? ""
            var apiDuration: Int? = nil
            if let durationNumber = item["duration"] as? NSNumber {
                apiDuration = Int(durationNumber.doubleValue.rounded())
            }

            var durationDiff: Double? = nil
            if let durationSeconds = durationSeconds, let apiDuration = apiDuration {
                let diff = abs(Double(apiDuration) - Double(durationSeconds))
                if diff > Self.durationToleranceSeconds { continue }
                durationDiff = diff
            }

            // 라이브/반주/커버 버전은 제목이 요청하지 않은 한 제외
            if LyricMatcher.hasVersionTag(trackName) && !queryAsksForVersion { continue }

            let titleScore = LyricMatcher.bestTitleSimilarity(titles: matchTitles, candidateTitle: trackName)
            let artistScore = LyricMatcher.bestArtistSimilarity(artists: matchArtists, candidateArtists: [artistName])
            let titleExact = matchTitles.contains { LyricMatcher.isExactTitle($0, trackName) }
            let titleGenuine = LyricMatcher.isGenuineTitleMatch(titles: matchTitles, candidateTitle: trackName)
            let closeDuration = durationDiff != nil && durationDiff! <= LyricMatcher.scriptMismatchDurationToleranceSeconds
            let exactDuration = durationDiff != nil && durationDiff! <= Self.exactDurationToleranceSeconds
            let scriptMismatch = matchArtists.contains { LyricMatcher.isScriptMismatch($0, artistName) }

            // 제목이 진짜로 같아야 한다. 아티스트·길이만 맞고 제목이 다른 후보(같은 아티스트의 다른 곡)는
            // 어떤 경우에도 받지 않는다 — 틀린 가사보다 "가사가 없어요"가 낫다.
            let acceptable = (titleGenuine && artistScore >= 0.4)
                || (titleExact && currentRank <= 2)
                || (titleExact && scriptMismatch)
                || (titleScore >= 0.92 && scriptMismatch && closeDuration)
            if !acceptable { continue }

            let durationScore = durationDiff == nil ? 0.75 : max(0.0, 1.0 - durationDiff! / Self.durationToleranceSeconds)
            // 제목 정확 + 길이 정확(±2초) 후보를 우선하고, Enhanced LRC(단어별 타임스탬프)가 있는 후보를 살짝 더 쳐 준다.
            let exactBonus = (titleExact ? 0.03 : 0.0) + (exactDuration ? 0.06 : 0.0)
            let wordSyncBonus = LyricMatcher.hasWordTimestamps(synced) ? 0.02 : 0.0
            let score = titleScore * 0.40 + artistScore * 0.45 + durationScore * 0.15 + exactBonus + wordSyncBonus - Double(currentRank) * 0.001

            if best == nil || score > best!.score {
                best = LrcLibMatch(syncedLyrics: synced, duration: apiDuration,
                                   trackName: trackName, artistName: artistName, score: score)
            }
        }
        return best
    }

    // MARK: - NetEase

    struct NetEaseSong {
        var id: Int64
        var name: String
        var artists: [String]
        var aliases: [String]
        var durationMs: Double
    }

    private func netEaseGet(title: String, artist: String, durationSeconds: Int?,
                            matchTitles: [String?]?, matchArtists: [String?]?) async -> LyricResult? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty { return nil }
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = trimmedArtist.isEmpty ? trimmedTitle : "\(trimmedTitle) \(trimmedArtist)"

        let searchURLString = "\(Self.netEaseSearchBase)?s=\(HTTP.encodeQueryValue(query))&type=1&limit=10&offset=0"
        guard let searchURL = URL(string: searchURLString) else { return nil }
        guard let root = await HTTP.getJSON(searchURL, headers: Self.netEaseHeaders) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else { return nil }

        let acceptedTitles: [String?] = (matchTitles?.isEmpty == false) ? matchTitles! : [trimmedTitle as String?]
        let acceptedArtists: [String?] = (matchArtists?.isEmpty == false) ? matchArtists! : [trimmedArtist as String?]

        guard let match = pickBestMatchNetEase(songs, matchTitles: acceptedTitles, matchArtists: acceptedArtists,
                                               durationSeconds: durationSeconds) else {
            logger.log("[NetEase] 맞는 곡 없음: \(title) - \(artist)")
            return nil
        }
        logger.log("[NetEase] 매칭 \"\(match.name)\" by \(match.artists.joined(separator: ", ")) (\(String(format: "%.1f", match.durationMs / 1000.0))s) ← \(title) - \(artist)")

        // 가사 가져오기
        let lyricURLString = "\(Self.netEaseLyricBase)?os=pc&id=\(match.id)&lv=-1&kv=-1&tv=-1"
        guard let lyricURL = URL(string: lyricURLString) else { return nil }
        guard let lyricRoot = await HTTP.getJSON(lyricURL, headers: Self.netEaseHeaders) as? [String: Any] else { return nil }

        if let code = (lyricRoot["code"] as? NSNumber)?.intValue, code != 200 { return nil }
        if (lyricRoot["nolyric"] as? Bool) == true || (lyricRoot["uncollected"] as? Bool) == true || (lyricRoot["pureMusic"] as? Bool) == true {
            return nil
        }
        guard let lrc = lyricRoot["lrc"] as? [String: Any],
              let lyricText = lrc["lyric"] as? String,
              !lyricText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let lines = LrcParser.parse(lyricText)
        if lines.isEmpty { return nil }

        let duration: Int? = match.durationMs > 0 ? Int((match.durationMs / 1000.0).rounded()) : nil
        return LyricResult(lyrics: lines, duration: duration, source: "NetEase", cacheVersion: Constants.cacheVersion)
    }

    func pickBestMatchNetEase(_ songs: [[String: Any]], matchTitles: [String?], matchArtists: [String?], durationSeconds: Int?) -> NetEaseSong? {
        var best: NetEaseSong? = nil
        var bestScore = 0.0
        var rank = 0
        let queryAsksForVersion = matchTitles.compactMap { $0 }.contains { LyricMatcher.hasVersionTag($0) }

        for song in songs {
            let currentRank = rank
            rank += 1
            guard let candidate = parseNetEaseSong(song) else { continue }

            var durationDiff: Double? = nil
            if let durationSeconds = durationSeconds, candidate.durationMs > 0 {
                let diff = abs(candidate.durationMs / 1000.0 - Double(durationSeconds))
                if diff > 10.0 { continue }
                durationDiff = diff
            }

            if LyricMatcher.hasVersionTag(candidate.name) && !queryAsksForVersion { continue }

            let titleScore = LyricMatcher.bestTitleSimilarity(titles: matchTitles, candidateTitle: candidate.name, candidateAliases: candidate.aliases)
            let artistScore = LyricMatcher.bestArtistSimilarity(artists: matchArtists, candidateArtists: candidate.artists)
            let titleExact = matchTitles.contains { LyricMatcher.isExactTitle($0, candidate.name) }
            let titleGenuine = LyricMatcher.isGenuineTitleMatch(titles: matchTitles, candidateTitle: candidate.name, candidateAliases: candidate.aliases)
            let closeDuration = durationDiff != nil && durationDiff! <= LyricMatcher.scriptMismatchDurationToleranceSeconds
            let exactDuration = durationDiff != nil && durationDiff! <= Self.exactDurationToleranceSeconds
            let scriptMismatch = matchArtists.contains { artist in
                candidate.artists.contains { LyricMatcher.isScriptMismatch(artist, $0) }
            }

            // 제목이 진짜로 같아야 한다. 예전의 "아티스트만 같으면 상위 2개 허용" 규칙 때문에
            // 고백극장(잔나비)에 JUNGLE(잔나비) 가사가 붙었다 — 그 규칙을 완전히 제거했다.
            let acceptable = (titleGenuine && artistScore >= 0.4)
                || (titleExact && currentRank <= 2)
                || (titleExact && scriptMismatch)
                || (titleScore >= 0.92 && scriptMismatch && closeDuration)
            if !acceptable { continue }

            let durationScore = durationDiff == nil ? 0.75 : max(0.0, 1.0 - durationDiff! / 10.0)
            // 제목 정확 + 길이 정확(±2초) 후보를 우선한다 — 같은 곡의 라이브·리마스터·방송 버전 대신 정확한 스튜디오 버전을 고른다.
            let exactBonus = (titleExact ? 0.03 : 0.0) + (exactDuration ? 0.06 : 0.0)
            let score = titleScore * 0.40 + artistScore * 0.45 + durationScore * 0.15 + exactBonus - Double(currentRank) * 0.001

            if best == nil || score > bestScore {
                best = candidate
                bestScore = score
            }
        }
        return best
    }

    private func parseNetEaseSong(_ song: [String: Any]) -> NetEaseSong? {
        guard let idNumber = song["id"] as? NSNumber else { return nil }
        let name = song["name"] as? String ?? ""
        var artists: [String] = []
        if let artistArray = song["artists"] as? [[String: Any]] {
            for artist in artistArray {
                if let artistName = artist["name"] as? String,
                   !artistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    artists.append(artistName)
                }
            }
        }
        var aliases: [String] = []
        for field in ["alias", "transNames"] {
            if let aliasArray = song[field] as? [Any] {
                for alias in aliasArray {
                    if let text = alias as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        aliases.append(text)
                    }
                }
            }
        }
        let durationMs = (song["duration"] as? NSNumber)?.doubleValue ?? 0
        return NetEaseSong(id: idNumber.int64Value, name: name, artists: artists, aliases: aliases, durationMs: durationMs)
    }

    // MARK: - 이름 후보/쿼리 조합

    func sameName(_ first: String?, _ second: String?) -> Bool {
        return LyricMatcher.normalize(first) == LyricMatcher.normalize(second)
    }

    func buildMatchNames(_ names: [String?]) -> [String?] {
        var result: [String?] = []
        for name in names {
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { continue }
            if result.contains(where: { sameName($0, name) }) { continue }
            result.append(name)
        }
        return result
    }

    /// 대체 쿼리: (영문 제목, 영문 아티스트), (영문 제목, 원래 아티스트), (원래 제목, 영문 아티스트).
    /// 원래 이름으로 이미 검색한 조합은 건너뛴다.
    func buildAlternateQueries(title: String, artist: String, alternateTitle: String?, alternateArtist: String?) -> [(title: String, artist: String)] {
        var queries: [(title: String, artist: String)] = []
        let primaryArtist = LyricMatcher.primaryArtist(artist)

        func add(_ queryTitle: String?, _ queryArtist: String?) {
            guard let queryTitle = queryTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !queryTitle.isEmpty,
                  let queryArtist = queryArtist?.trimmingCharacters(in: .whitespacesAndNewlines), !queryArtist.isEmpty else { return }
            if sameName(queryTitle, title) && (sameName(queryArtist, artist) || sameName(queryArtist, primaryArtist)) { return }
            for existing in queries where sameName(existing.title, queryTitle) && sameName(existing.artist, queryArtist) { return }
            queries.append((title: queryTitle, artist: queryArtist))
        }

        if let alternateTitle = alternateTitle, let alternateArtist = alternateArtist { add(alternateTitle, alternateArtist) }
        if let alternateTitle = alternateTitle { add(alternateTitle, artist) }
        if let alternateArtist = alternateArtist { add(title, alternateArtist) }
        return queries
    }
}
