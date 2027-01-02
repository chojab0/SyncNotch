import Foundation
import AppKit
import WebKit
import Combine

/// Apple Music 원본 가사(TTML)의 음절/단어 단위 타임스탬프 한 조각.
/// 같은 단어의 음절들은 뒤에 공백이 붙지 않고(`followedBySpace == false`), 단어가 끝나면 공백이 붙는다.
struct AppleMusicTimedWord: Equatable {
    let begin: Double
    let end: Double
    let text: String
    var followedBySpace: Bool
}

/// Apple Music TTML의 한 줄 (`<p begin end>` + `<span begin end>` 음절/단어들).
struct AppleMusicTimedLine: Equatable {
    let begin: Double
    let end: Double
    let text: String
    /// 줄 단위 타임스탬프만 있을 때는 비어 있다.
    let words: [AppleMusicTimedWord]
    /// v2.6.4 — 배경 보컬(`ttm:role="x-bg"`) 텍스트 — 본줄 아래 작은 글씨로 함께 표시한다.
    var bgText: String = ""
    /// v2.6.4 — 배경 보컬의 음절/단어 타임스탬프.
    var bgWords: [AppleMusicTimedWord] = []
    /// v2.6.6 — 이 줄을 부르는 보컬 에이전트(`ttm:agent`, 보통 "v1"/"v2" …). 없으면 "".
    var agent: String = ""
    /// v2.6.6 — Apple Music 듀엣/대창: 보조 보컬(리드가 아닌 v2·v3 …) 줄이면 오른쪽 정렬.
    var isRightAligned: Bool = false
}

/// Apple Music 웹 플레이어가 내려주는 TTML 가사를 읽는다.
/// - `<p begin end>` 한 줄, 그 안에 `<span begin end>`가 단어/음절마다 하나씩 온다.
/// - `ttm:role="x-bg"`(배경 보컬)는 v2.6.4부터 **건너뛰지 않고** 그 줄의 `bgText`/`bgWords`로 모은다 —
///   본줄 아래 작은 글씨로 카라오케 채움과 함께 표시된다.
/// - `ttm:role="x-translation"`(번역) · `x-roman`(발음)은 계속 건너뛴다.
/// (adrielakak/GravityNotch의 AppleLyricsTTMLParser 흐름을 그대로 따른다)
final class AppleMusicTTMLParser: NSObject, XMLParserDelegate {
    private var lines: [AppleMusicTimedLine] = []
    private var inParagraph = false
    private var paragraphBegin = 0.0
    private var paragraphEnd = 0.0
    private var paragraphText = ""
    private var words: [AppleMusicTimedWord] = []
    private var spans: [(begin: Double?, end: Double?)] = []
    private var spanText = ""
    private var skippedDepth = 0
    // v2.6.4 — 배경 보컬(x-bg) 수집 상태
    private var bgDepth = 0
    private var bgText = ""
    private var bgWords: [AppleMusicTimedWord] = []
    private var bgSpans: [(begin: Double?, end: Double?)] = []
    private var bgSpanText = ""
    private var bgWrapperTime: (begin: Double?, end: Double?)?
    private var paragraphIsBg = false
    // v2.6.6 — 보컬 에이전트(ttm:agent) 추적: head 선언(xml:id → type) · <div> 상속값 · 현재 <p>의 에이전트
    private var agentTypes: [String: String] = [:]
    private var divAgent = ""
    private var paragraphAgent = ""

    static func parse(_ ttml: String) -> [AppleMusicTimedLine] {
        guard let data = ttml.data(using: .utf8) else { return [] }
        let delegate = AppleMusicTTMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse() else { return [] }
        // 시간순 안정 정렬 (타이밍이 없는 줄은 0으로 유지하며 원래 순서 보존)
        let ordered = delegate.lines.enumerated()
            .sorted { ($0.element.begin, $0.offset) < ($1.element.begin, $1.offset) }
            .map(\.element)
        // v2.6.6 — 듀엣/대창 곡이면 보조 보컬 줄을 오른쪽 정렬로 표시한다.
        return applyDuetAlignment(to: ordered, agentTypes: delegate.agentTypes)
    }

    /// v2.6.6 — Apple Music 웹 플레이어의 듀엣 표시 그대로:
    ///  · 보컬 에이전트(`ttm:agent`)가 둘 이상인 곡만 "듀엣"으로 본다 — 솔로곡(v1 하나)은 전부 왼쪽 유지.
    ///  · 첫 번째/리드 에이전트(보통 `v1`)는 왼쪽, 그 밖의 개인 보컬(`v2`, `v3` …) 줄은 오른쪽 정렬.
    ///  · 합창/그룹 에이전트(`type="group"` 또는 `v1000`·`v2000`처럼 번호 ≥ 1000)와 에이전트가 없는 줄은 왼쪽 유지.
    static func applyDuetAlignment(to lines: [AppleMusicTimedLine],
                                   agentTypes: [String: String]) -> [AppleMusicTimedLine] {
        func isGroupAgent(_ agent: String) -> Bool {
            if let type = agentTypes[agent], type.lowercased() == "group" { return true }
            let digits = agent.drop { !$0.isNumber }
            if let number = Int(digits), number >= 1000 { return true }
            return false
        }
        var vocalAgents: [String] = []
        for line in lines where !line.agent.isEmpty && !isGroupAgent(line.agent) {
            if !vocalAgents.contains(line.agent) { vocalAgents.append(line.agent) }
        }
        guard vocalAgents.count >= 2 else { return lines }
        let primary = vocalAgents.contains("v1") ? "v1" : vocalAgents[0]
        return lines.map { line in
            var copy = line
            copy.isRightAligned = !line.agent.isEmpty && line.agent != primary && !isGroupAgent(line.agent)
            return copy
        }
    }

    /// "1:02.345", "0:01:02.345", "62.345" 또는 "62.345s" → 초
    static func seconds(_ value: String?) -> Double? {
        guard var text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasSuffix("s") { text.removeLast() }
        var total = 0.0
        for part in text.split(separator: ":") {
            guard let number = Double(part) else { return nil }
            total = total * 60 + number
        }
        return total
    }

    private func resetParagraphState() {
        paragraphText = ""
        words = []
        spans = []
        spanText = ""
        bgText = ""
        bgWords = []
        bgSpans = []
        bgSpanText = ""
        bgWrapperTime = nil
        bgDepth = 0
        paragraphAgent = ""
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let role = attributeDict["ttm:role"] ?? attributeDict["role"] ?? ""
        let isBg = role == "x-bg"
        let hidden = role == "x-translation" || role == "x-roman"

        if skippedDepth > 0 || (hidden && name != "p") {
            skippedDepth += 1
            return
        }
        // v2.6.4 — 배경 보컬(x-bg) span 안쪽: 건너뛰지 않고 bgWords/bgText로 모은다.
        if bgDepth > 0 {
            bgDepth += 1
            if name == "span" {
                bgSpans.append((Self.seconds(attributeDict["begin"]), Self.seconds(attributeDict["end"])))
                bgSpanText = ""
            }
            return
        }
        if isBg && name == "span" && inParagraph {
            bgDepth = 1
            bgWrapperTime = (Self.seconds(attributeDict["begin"]), Self.seconds(attributeDict["end"]))
            bgSpanText = ""
            return
        }
        // v2.6.6 — head의 <ttm:agent type="person" xml:id="v1"/> 선언: 에이전트 종류(person/group/other)를 기억한다.
        if name == "agent" {
            let id = attributeDict["xml:id"] ?? attributeDict["id"] ?? ""
            if !id.isEmpty {
                agentTypes[id] = attributeDict["type"] ?? ""
            }
            return
        }
        switch name {
        case "div":
            // v2.6.6 — <div ttm:agent="v1">처럼 상위에만 적힌 에이전트는 자식 <p>가 물려받는다.
            divAgent = attributeDict["ttm:agent"] ?? attributeDict["agent"] ?? ""
        case "p":
            inParagraph = true
            paragraphBegin = Self.seconds(attributeDict["begin"]) ?? 0
            paragraphEnd = Self.seconds(attributeDict["end"]) ?? paragraphBegin
            resetParagraphState()
            paragraphIsBg = isBg
            paragraphAgent = attributeDict["ttm:agent"] ?? attributeDict["agent"] ?? divAgent
        case "span" where inParagraph:
            spans.append((Self.seconds(attributeDict["begin"]), Self.seconds(attributeDict["end"])))
            spanText = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inParagraph, skippedDepth == 0 else { return }
        if bgDepth > 0 {
            if bgSpans.isEmpty {
                // x-bg 래퍼 바로 아래 글자(자식 span 사이나 직접 텍스트)
                bgText += string
                if !bgWords.isEmpty, string.contains(where: \.isWhitespace) {
                    bgWords[bgWords.count - 1].followedBySpace = true
                }
            } else {
                bgSpanText += string
            }
            return
        }
        if spans.isEmpty {
            paragraphText += string
            if !words.isEmpty, string.contains(where: \.isWhitespace) {
                words[words.count - 1].followedBySpace = true
            }
        } else {
            spanText += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        if skippedDepth > 0 {
            skippedDepth -= 1
            return
        }
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if bgDepth > 0 {
            bgDepth -= 1
            if name == "span", !bgSpans.isEmpty {
                let span = bgSpans.removeLast()
                let text = bgSpanText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, let begin = span.begin {
                    bgWords.append(AppleMusicTimedWord(
                        begin: begin,
                        end: span.end ?? begin,
                        text: text,
                        followedBySpace: bgSpanText.last?.isWhitespace ?? false
                    ))
                }
                bgSpanText = ""
            } else if bgDepth == 0 {
                // x-bg 래퍼 span 종료 — 자식 span이 없이 래퍼에 바로 텍스트가 있던 경우엔 래퍼 시각으로 단어 하나를 만든다.
                let trimmed = bgText.trimmingCharacters(in: .whitespacesAndNewlines)
                if bgWords.isEmpty, !trimmed.isEmpty, let wrapper = bgWrapperTime, let begin = wrapper.begin {
                    bgWords.append(AppleMusicTimedWord(begin: begin, end: wrapper.end ?? begin,
                                                       text: trimmed, followedBySpace: false))
                }
                bgWrapperTime = nil
            }
            return
        }
        switch name {
        case "span" where inParagraph && !spans.isEmpty:
            let span = spans.removeLast()
            let text = spanText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, let begin = span.begin {
                words.append(AppleMusicTimedWord(
                    begin: begin,
                    end: span.end ?? begin,
                    text: text,
                    followedBySpace: spanText.last?.isWhitespace ?? false
                ))
            }
            spanText = ""
        case "p" where inParagraph:
            inParagraph = false
            let text: String
            if words.isEmpty {
                text = paragraphText.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                text = words.enumerated().map { index, word in
                    word.text + (word.followedBySpace && index < words.count - 1 ? " " : "")
                }.joined()
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if paragraphIsBg {
                // 문단 전체가 배경 보컬인 TTML 변형 — 직전 본줄의 배경 보컬로 붙인다.
                paragraphIsBg = false
                if let last = lines.last {
                    let mergedText = last.bgText.isEmpty ? text : (last.bgText + " " + text)
                    var mergedWords = last.bgWords
                    if !words.isEmpty {
                        mergedWords.append(contentsOf: words)
                    } else if mergedWords.isEmpty {
                        mergedWords = []
                    }
                    lines[lines.count - 1] = AppleMusicTimedLine(begin: last.begin, end: last.end,
                                                                 text: last.text, words: last.words,
                                                                 bgText: mergedText, bgWords: mergedWords,
                                                                 agent: last.agent)
                } else {
                    lines.append(AppleMusicTimedLine(begin: paragraphBegin, end: max(paragraphEnd, paragraphBegin),
                                                     text: text, words: words, agent: paragraphAgent))
                }
                return
            }
            let bgJoined = Self.joinedText(bgWords, fallback: bgText)
            lines.append(AppleMusicTimedLine(begin: paragraphBegin, end: max(paragraphEnd, paragraphBegin),
                                             text: text, words: words,
                                             bgText: bgJoined, bgWords: bgWords,
                                             agent: paragraphAgent))
        case "div":
            divAgent = ""
        default:
            break
        }
    }

    /// 단어 목록을 공백 규칙대로 이어 붙인 텍스트(단어가 없으면 원문 텍스트).
    private static func joinedText(_ words: [AppleMusicTimedWord], fallback: String) -> String {
        if words.isEmpty { return fallback.trimmingCharacters(in: .whitespacesAndNewlines) }
        return words.enumerated().map { index, word in
            word.text + (word.followedBySpace && index < words.count - 1 ? " " : "")
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Apple Music 웹 플레이어가 쓰는 방식 그대로 가사를 가져온다:
///  · 카탈로그용 공개 웹 토큰(music.apple.com 스크립트의 AMPWebPlay JWT)
///  · 로그인한 사용자의 세션 토큰(`media-user-token` 쿠키 → `Media-User-Token` 헤더)
///  · `/v1/catalog/{storefront}/songs/{id}/syllable-lyrics` → `/lyrics` 순서로 요청해 TTML 파싱
/// 비공식 경로라서 로그인 전·토큰 만료·카탈로그에 없는 곡이면 조용히 nil을 돌려주고
/// SyncNotch는 기존 LRCLIB/NetEase로 폴백한다.
@MainActor
final class AppleMusicLyricsService: ObservableObject {
    static let shared = AppleMusicLyricsService()

    /// Apple Music 원본 가사를 쓸 수 있는 상태인지 (세션 토큰이 저장되어 있는지).
    @Published private(set) var isSignedIn: Bool = false
    /// 마지막 실패 이유 (설정 화면 안내용, 성공하면 nil).
    @Published private(set) var lastError: String?

    /// 로그인/로그아웃으로 세션이 바뀌면 호출 (PlayerEngine이 가사를 다시 불러온다).
    var onSessionChange: (() -> Void)?

    /// 마지막으로 Apple이 거절한 세션 토큰 — 로그인 창이 같은 낡은 쿠키를 다시 잡지 않게 한다.
    private(set) var rejectedUserToken: String?

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let webTokenDefaultsKey = "SyncNotch.appleMusicWebToken"
    private static let sessionFileURL: URL = {
        let dir = Constants.dataDirectory.appendingPathComponent("AppleMusic", isDirectory: true)
        return dir.appendingPathComponent("session")
    }()

    private var webToken: String?
    private var storefront: String?

    private enum ServiceError: Error {
        case unauthorized
        case notFound
        case http(Int)
        case noWebToken
    }

    private init() {
        webToken = UserDefaults.standard.string(forKey: Self.webTokenDefaultsKey)
        isSignedIn = Self.readUserToken() != nil
    }

    // MARK: - 세션

    func refreshSignInState() {
        isSignedIn = Self.readUserToken() != nil
    }

    private func currentUserToken() -> String? {
        Self.readUserToken()
    }

    func storeUserToken(_ token: String) {
        Self.writeUserToken(token)
        rejectedUserToken = nil
        storefront = nil
        lastError = nil
        isSignedIn = true
        AppLogger.shared.log("[Apple Music] 세션 토큰 저장 완료 (media-user-token)")
        onSessionChange?()
    }

    /// 로그아웃: 저장된 세션 토큰과 (기본값) 웹 로그인 쿠키까지 지운다.
    func signOut(forgetWebSession: Bool = true) {
        Self.deleteUserToken()
        storefront = nil
        isSignedIn = false
        lastError = nil
        if forgetWebSession {
            AppleMusicSignInWindowController.removeWebSession()
        }
        AppLogger.shared.log("[Apple Music] 로그아웃 — 저장된 세션 토큰 삭제")
        onSessionChange?()
    }

    /// Apple Music이 세션을 거절했을 때: 토큰만 지우고 웹 세션은 남겨 다음 로그인에서 인증 코드를 건너뛰게 한다.
    private func handleUnauthorized(_ token: String) {
        rejectedUserToken = token
        Self.deleteUserToken()
        storefront = nil
        isSignedIn = false
        lastError = "Apple Music 세션이 만료됐어요. 다시 로그인하면 이어서 원본 가사를 써요."
        AppLogger.shared.log("[Apple Music] 세션 거절(401/403) — 저장된 토큰 삭제, LRCLIB로 폴백")
    }

    // MARK: - 가사

    /// 재생 중인 곡의 Apple Music 원본 가사(TTML)를 SyncNotch의 단어/음절 타임스탬프 모델로 돌려준다.
    /// 로그인 전이거나 곡을 못 찾거나 실패하면 nil (호출한 쪽이 LRCLIB/NetEase로 폴백).
    func lyrics(title: String, artist: String, album: String, duration: Double, catalogID: String? = nil) async -> [LyricLine]? {
        guard let userToken = currentUserToken() else { return nil }
        do {
            let storefront = try await currentStorefront(userToken: userToken)
            if let catalogID, try await catalogSong(catalogID, isTitled: title, storefront: storefront) {
                if let lines = try await fetchLyrics(songID: catalogID, storefront: storefront, userToken: userToken) {
                    lastError = nil
                    return Self.convert(lines)
                }
                AppLogger.shared.log("[Apple Music] 재생 중인 곡(id \(catalogID))에 원본 가사 없음 → 폴백")
                return nil
            }
            guard let songID = try await findSong(title: title, artist: artist, album: album,
                                                  duration: duration, storefront: storefront) else {
                AppLogger.shared.log("[Apple Music] 카탈로그에서 곡을 못 찾음: \(title) - \(artist) → 폴백")
                return nil
            }
            guard let lines = try await fetchLyrics(songID: songID, storefront: storefront, userToken: userToken) else {
                return nil
            }
            lastError = nil
            return Self.convert(lines)
        } catch ServiceError.unauthorized {
            handleUnauthorized(userToken)
        } catch {
            AppLogger.shared.log("[Apple Music] 가사 조회 실패: \(error) → 폴백")
            lastError = "Apple Music 원본 가사를 불러오지 못했어요. LRCLIB/NetEase로 대신 표시해요."
        }
        return nil
    }

    /// TTML 결과를 SyncNotch의 `LyricLine` 목록으로 바꾼다.
    /// 음절/단어마다 실제 타임스탬프가 있으면 `LyricWord`(뒤에 공백이 붙는 음절은 공백 포함)로 넣어
    /// 노치 펼친 카드의 단어 강조와 라이브 가사 바탕화면의 `KaraokeLineText`가 그대로 음절 싱크를 그린다.
    static func convert(_ timed: [AppleMusicTimedLine]) -> [LyricLine] {
        var out: [LyricLine] = []
        for line in timed {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            // Apple TTML이 간주 자리에 따로 넣어 주는 음표-only 문단("♪" 등)은 버린다 —
            // 간주 표시는 LyricDisplayList가 실제 무음 간격(>=10초)을 보고 하나만 만든다.
            if LrcParser.isNoteOnly(text) { continue }
            let lineEnd: Double? = line.end > line.begin ? line.end : nil
            let mainWords = convertWords(line.words)
            // v2.6.4 — 배경 보컬(ttm:role="x-bg")을 본줄 아래 표시할 수 있게 함께 옮긴다.
            let bgWords = convertWords(line.bgWords)
            let bgTextTrimmed = line.bgText.trimmingCharacters(in: .whitespacesAndNewlines)
            let bgTextFinal: String? = bgTextTrimmed.isEmpty ? nil : bgTextTrimmed
            let bgWordsFinal: [LyricWord]? = bgWords.isEmpty ? nil : bgWords
            out.append(LyricLine(time: line.begin, text: text,
                                 words: mainWords.isEmpty ? nil : mainWords,
                                 end: lineEnd,
                                 bgText: bgTextFinal, bgWords: bgWordsFinal,
                                 isRightAligned: line.isRightAligned ? true : nil))
        }
        return out
    }

    /// TTML 음절/단어 목록을 `LyricWord`로 — TTML 원본의 단어별 종료 시각(end)을 그대로 보존한다
    /// (길게 끄는 음·단어 사이 쉼을 초 단위 균등 진행이 아니라 실제 구간으로 채운다).
    private static func convertWords(_ source: [AppleMusicTimedWord]) -> [LyricWord] {
        var words: [LyricWord] = []
        for (index, word) in source.enumerated() {
            let piece = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            let suffix = (word.followedBySpace && index < source.count - 1) ? " " : ""
            let wordEnd: Double? = (word.end > word.begin + 0.001) ? word.end : nil
            words.append(LyricWord(time: word.begin, text: piece + suffix, end: wordEnd))
        }
        return words
    }

    private func fetchLyrics(songID: String, storefront: String, userToken: String) async throws -> [AppleMusicTimedLine]? {
        for kind in ["syllable-lyrics", "lyrics"] {
            do {
                let data = try await request("/v1/catalog/\(storefront)/songs/\(songID)/\(kind)", userToken: userToken)
                if let ttml = Self.ttml(in: data) {
                    let lines = AppleMusicTTMLParser.parse(ttml)
                    if !lines.isEmpty {
                        let wordTimed = lines.contains { !$0.words.isEmpty }
                        AppLogger.shared.log("[Apple Music] 원본 가사 \(lines.count)줄 · \(kind) · 음절/단어 타이밍 \(wordTimed ? "있음" : "없음") · \(ttml.count)자 TTML")
                        return lines
                    }
                }
            } catch ServiceError.notFound {
                continue
            }
        }
        return nil
    }

    private static func ttml(in data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]],
              let attributes = items.first?["attributes"] as? [String: Any] else { return nil }
        return (attributes["ttml"] as? String) ?? (attributes["ttmlLocalizations"] as? String)
    }

    private func currentStorefront(userToken: String) async throws -> String {
        if let storefront { return storefront }
        let data = try await request("/v1/me/storefront", userToken: userToken)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = (json["data"] as? [[String: Any]])?.first?["id"] as? String else {
            throw ServiceError.notFound
        }
        storefront = id
        AppLogger.shared.log("[Apple Music] 스토어프런트: \(id)")
        return id
    }

    /// 로컬 파일에서 온 곡 ID는 카탈로그 ID가 아닐 수 있어, 곡 이름이 같을 때만 그 ID를 믿는다.
    private func catalogSong(_ id: String, isTitled title: String, storefront: String) async throws -> Bool {
        let data: Data
        do {
            data = try await request("/v1/catalog/\(storefront)/songs/\(id)", userToken: nil)
        } catch ServiceError.notFound {
            return false
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let attributes = (json["data"] as? [[String: Any]])?.first?["attributes"] as? [String: Any],
              let name = attributes["name"] as? String else { return false }
        let wanted = Self.normalized(title)
        let found = Self.normalized(name)
        return !found.isEmpty && (found == wanted || found.contains(wanted) || wanted.contains(found))
    }

    /// 카탈로그 검색으로 재생 중인 버전(제목·앨범·길이)을 찾는다. 다른 버전(리믹스·라이브)이 섞이지 않게 점수로 고른다.
    private func findSong(title: String, artist: String, album: String, duration: Double, storefront: String) async throws -> String? {
        let baseTitle = Self.searchable(title)
        let baseArtist = Self.searchable(artist)
        let terms = [
            "\(baseTitle) \(baseArtist)",
            "\(Self.withoutApostrophes(baseTitle)) \(Self.withoutApostrophes(baseArtist))",
            Self.withoutApostrophes(baseTitle)
        ]
        var best: (id: String, score: Double)?
        var searched: Set<String> = []
        for term in terms where searched.insert(term).inserted {
            let data: Data
            do {
                data = try await request(
                    "/v1/catalog/\(storefront)/search",
                    query: [
                        URLQueryItem(name: "term", value: term),
                        URLQueryItem(name: "types", value: "songs"),
                        URLQueryItem(name: "limit", value: "25")
                    ],
                    userToken: nil
                )
            } catch {
                continue
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [String: Any],
                  let songs = (results["songs"] as? [String: Any])?["data"] as? [[String: Any]] else { continue }
            for song in songs {
                guard let id = song["id"] as? String,
                      let attributes = song["attributes"] as? [String: Any],
                      let score = Self.score(attributes, title: title, artist: artist, album: album, duration: duration)
                else { continue }
                if best == nil || score > best!.score { best = (id, score) }
            }
            if let best, best.score >= 4 { break }
        }
        return best?.id
    }

    private static func score(_ attributes: [String: Any], title: String, artist: String, album: String, duration: Double) -> Double? {
        guard attributes["hasLyrics"] as? Bool != false else { return nil }
        let rawName = attributes["name"] as? String ?? ""
        let name = normalized(rawName)
        let wantedTitle = normalized(title)
        let songArtist = normalized(attributes["artistName"] as? String ?? "")
        let wantedArtist = normalized(artist)
        let titleMatches = name == wantedTitle || name.contains(wantedTitle) || wantedTitle.contains(name)
        let artistMatches = wantedArtist.isEmpty || songArtist.contains(wantedArtist) || wantedArtist.contains(songArtist)
        guard titleMatches, artistMatches, !name.isEmpty else { return nil }

        var score = name == wantedTitle ? 1.0 : 0.0
        if fullyNormalized(rawName) == fullyNormalized(title) { score += 2 }
        let wantedAlbum = fullyNormalized(album)
        if !wantedAlbum.isEmpty, fullyNormalized(attributes["albumName"] as? String ?? "") == wantedAlbum { score += 1 }
        if attributes["hasTimeSyncedLyrics"] as? Bool == true { score += 1 }
        if duration > 0, let millis = attributes["durationInMillis"] as? Double {
            score -= min(4, abs(millis / 1000 - duration) / 3)
        }
        return score
    }

    private static func withoutApostrophes(_ text: String) -> String {
        text.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
    }

    private static func fullyNormalized(_ text: String) -> String {
        withoutApostrophes(text)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func searchable(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func normalized(_ text: String) -> String {
        searchable(text)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - v2.6.3 움직이는 앨범 표지(editorialVideo) 조회 브리지

    /// AnimatedArtworkService 전용 — 로그인한 사용자의 스토어프런트 ID(로그인 전이면 nil).
    func animatedArtworkStorefront() async -> String? {
        guard let userToken = currentUserToken() else { return nil }
        return try? await currentStorefront(userToken: userToken)
    }

    /// AnimatedArtworkService 전용 — `{storefront}`를 치환해 카탈로그 API를 인증 요청으로 호출한다.
    func animatedArtworkCatalogData(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        guard let userToken = currentUserToken() else { throw ServiceError.unauthorized }
        let storefront = try await currentStorefront(userToken: userToken)
        let resolved = path.replacingOccurrences(of: "{storefront}", with: storefront)
        return try await request(resolved, query: query, userToken: userToken)
    }

    // MARK: - 요청

    private func request(_ path: String, query: [URLQueryItem] = [], userToken: String?, retryWithNewToken: Bool = true) async throws -> Data {
        let token = try await currentWebToken()
        guard var components = URLComponents(string: "https://amp-api.music.apple.com" + path) else { throw ServiceError.notFound }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw ServiceError.notFound }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let userToken { request.setValue(userToken, forHTTPHeaderField: "Media-User-Token") }
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return data
        case 401 where retryWithNewToken:
            // 웹 토큰이 회전됐을 수 있으니 한 번만 새로 받아 재시도한다.
            webToken = nil
            UserDefaults.standard.removeObject(forKey: Self.webTokenDefaultsKey)
            return try await self.request(path, query: query, userToken: userToken, retryWithNewToken: false)
        case 401, 403:
            // 카탈로그 검색은 세션 없이 보낸다 — 거기서의 거절은 로그인 상태와 무관하다.
            throw userToken != nil ? ServiceError.unauthorized : ServiceError.http(status)
        case 404:
            throw ServiceError.notFound
        default:
            throw ServiceError.http(status)
        }
    }

    /// music.apple.com 스크립트에서 웹 플레이어의 공개 카탈로그 토큰(AMPWebPlay JWT)을 읽어 만료 전까지 캐시한다.
    private func currentWebToken() async throws -> String {
        if let webToken, !Self.isExpired(webToken) { return webToken }
        let html = try await fetchText("https://music.apple.com/")
        let scripts = Self.matches(of: #"/assets/index[^"']*\.js"#, in: html)
        for script in Set(scripts) {
            guard let js = try? await fetchText("https://music.apple.com" + script),
                  let token = Self.webPlayerToken(in: js) else { continue }
            webToken = token
            UserDefaults.standard.set(token, forKey: Self.webTokenDefaultsKey)
            return token
        }
        throw ServiceError.noWebToken
    }

    private func fetchText(_ address: String) async throws -> String {
        guard let url = URL(string: address) else { throw ServiceError.notFound }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ServiceError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func webPlayerToken(in js: String) -> String? {
        matches(of: #"eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, in: js).first { token in
            guard let claims = claims(of: token) else { return false }
            return claims["iss"] as? String == "AMPWebPlay" && !isExpired(token)
        }
    }

    private static func claims(of token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func isExpired(_ token: String) -> Bool {
        guard let expiry = claims(of: token)?["exp"] as? Double else { return true }
        return Date(timeIntervalSince1970: expiry) < Date().addingTimeInterval(3600)
    }

    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    // MARK: - 세션 토큰 저장 (~/.syncnotch/AppleMusic/session · 폴더 700 · 파일 600)

    private static func readUserToken() -> String? {
        if let data = try? Data(contentsOf: sessionFileURL),
           let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !token.isEmpty {
            return token
        }
        return nil
    }

    private static func writeUserToken(_ token: String) {
        let fm = FileManager.default
        let url = sessionFileURL
        let folder = url.deletingLastPathComponent()
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try? fm.removeItem(at: url)
        // 최종 권한으로 바로 만들기 때문에 토큰이 다른 사용자에게 잠깐이라도 읽히지 않는다.
        fm.createFile(atPath: url.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
    }

    private static func deleteUserToken() {
        try? FileManager.default.removeItem(at: sessionFileURL)
    }
}

/// 실제 music.apple.com 페이지를 띄우는 1회 로그인 창.
/// 사용자가 Apple 계정으로 로그인하면 페이지가 심는 `media-user-token` 세션 쿠키만 읽어
/// (Apple 계정 비밀번호는 절대 읽거나 저장하지 않는다) 0600 파일에 보관하고 창을 닫는다.
/// 쿠키는 이 창 전용 데이터 저장소에만 있어 Apple이 이 Mac을 기억하고 다음 로그인 때 인증 코드를 건너뛴다.
@MainActor
final class AppleMusicSignInWindowController: NSObject, NSWindowDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    static let shared = AppleMusicSignInWindowController()

    private static let dataStoreID = UUID(uuidString: "6D1B5C7A-3E2F-4A8B-9C10-5F4E3D2C1B0A")!

    /// 로그아웃하면 Apple Music 웹 세션 쿠키까지 잊는다.
    static func removeWebSession() {
        WKWebsiteDataStore.remove(forIdentifier: dataStoreID) { _ in }
    }

    private var window: NSWindow?
    private var webView: WKWebView?
    private var popupWindows: [NSWindow] = []
    private var cookieStore: WKHTTPCookieStore?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        // Apple 로그인 창은 클릭 직후가 아니라 스크립트가 준비된 뒤 열린다.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1060, height: 760), configuration: configuration)
        webView.customUserAgent = AppleMusicLyricsService.userAgent
        webView.uiDelegate = self
        let store = configuration.websiteDataStore.httpCookieStore
        store.add(self)
        cookieStore = store

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 760),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Apple Music 로그인 — SyncNotch (세션 토큰만 저장해요)"
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        self.webView = webView

        if let url = URL(string: "https://music.apple.com/") {
            webView.load(URLRequest(url: url))
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// WebKit은 옵저버를 메인 스레드에서 부른다.
    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        MainActor.assumeIsolated {
            cookieStore.getAllCookies { cookies in
                guard let token = cookies.first(where: {
                    $0.name.lowercased() == "media-user-token" && !$0.value.isEmpty
                })?.value else { return }
                Task { @MainActor in
                    guard self.window != nil, token != AppleMusicLyricsService.shared.rejectedUserToken else { return }
                    AppleMusicLyricsService.shared.storeUserToken(token)
                    self.window?.close()
                }
            }
        }
    }

    /// Apple 로그인은 팝업으로 열린다 — 같은 세션을 공유하는 진짜 창을 만들어 준다.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
        popup.customUserAgent = AppleMusicLyricsService.userAgent
        popup.uiDelegate = self
        let popupWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        popupWindow.title = "Apple Music 로그인"
        popupWindow.contentView = popup
        popupWindow.isReleasedWhenClosed = false
        popupWindow.center()
        popupWindow.makeKeyAndOrderFront(nil)
        popupWindows.append(popupWindow)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let popupWindow = popupWindows.first(where: { $0.contentView === webView }) {
            popupWindow.close()
            popupWindows.removeAll { $0 === popupWindow }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        cookieStore?.remove(self)
        cookieStore = nil
        for popup in popupWindows { popup.close() }
        popupWindows.removeAll()
        webView = nil
        window = nil
    }
}
