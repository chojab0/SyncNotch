import Foundation
import AppKit
import Combine

/// GitHub Releases(`chojab0/SyncNotch`)의 최신 릴리스 정보.
struct UpdateRelease: Equatable {
    var version: String      // "2.4.0" (숫자만)
    var tag: String          // "v2.4.0"
    var title: String
    var notes: String
    var htmlURL: String
    var zipURL: String
    var zipName: String
    var zipSize: Int?

    /// 설정 화면에 보여 줄 짧은 릴리스 노트 (앞부분만).
    var notesSnippet: String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "릴리스 노트가 없어요." }
        if trimmed.count <= 180 { return trimmed }
        return String(trimmed.prefix(180)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

enum UpdateError: LocalizedError {
    case network(String)
    /// 타임아웃·연결 끊김처럼 잠시 뒤 다시 해 보면 될 수 있는 네트워크 오류 (v2.3.3 자동 재시도 대상).
    case transientNetwork(String)
    case http(Int)
    case badResponse
    case noAsset
    case unzipFailed(String)
    case missingApp
    case notWritable(String)
    case launchFailed(String)
    case busy

    var errorDescription: String? {
        switch self {
        case .network(let message): return message
        case .transientNetwork(let message): return message
        case .http(let code): return "서버가 HTTP \(code)로 응답했어요."
        case .badResponse: return "릴리스 정보 형식이 예상과 달라요."
        case .noAsset: return "릴리스에 .zip 업데이트 파일이 없어요."
        case .unzipFailed(let message): return "압축을 풀지 못했어요: \(message)"
        case .missingApp: return "압축 안에 SyncNotch.app이 없어요."
        case .notWritable(let path): return path
        case .launchFailed(let message): return "업데이트 스크립트를 실행하지 못했어요: \(message)"
        case .busy: return "이미 다른 작업이 진행 중이에요."
        }
    }
}

/// 업데이터 네트워크 타임아웃·재시도 정책 (v2.3.3).
/// - 한국에서 GitHub CDN(`objects.githubusercontent.com`)이 느릴 때 30초 타임아웃으로 실패하던 문제를 고쳤다.
/// - 확인(메타데이터)은 30초, zip 다운로드는 120초, 전체 리소스 한도는 600초까지 기다린다.
/// - 타임아웃·연결 끊김 같은 **일시적** 오류는 1.5초 쉬었다가 최대 2번까지 자동으로 다시 시도한다.
enum UpdateNetworkPolicy {
    static let checkRequestTimeout: TimeInterval = 30
    static let checkResourceTimeout: TimeInterval = 120
    static let downloadRequestTimeout: TimeInterval = 120
    static let downloadResourceTimeout: TimeInterval = 600
    static let maxRetries = 2
    static let retryBackoff: TimeInterval = 1.5

    /// 타임아웃·연결 끊김·DNS·일시적 HTTP 오류처럼 재시도해 볼 가치가 있는 오류인지.
    static func isTransient(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                 .dnsLookupFailed, .notConnectedToInternet, .internationalRoamingOff,
                 .dataNotAllowed, .callIsActive, .secureConnectionFailed,
                 .backgroundSessionWasDisconnected, .cannotLoadFromNetwork, .resourceUnavailable,
                 .badServerResponse:
                return true
            default:
                return false
            }
        }
        if let updateError = error as? UpdateError {
            switch updateError {
            case .transientNetwork:
                return true
            case .http(let code):
                return code == 408 || code == 429 || (500...599).contains(code)
            default:
                return false
            }
        }
        return false
    }
}

/// 인앱 원클릭 업데이터.
/// - 앱을 켤 때 조용히 한 번 GitHub Releases의 `latest`를 확인한다 (설정 토글, 기본 켬).
/// - 새 버전이 있고 `.zip` 에셋이 있으면 설정 → 일반에 배너를 띄우고,
///   **지금 업데이트**를 누르면 `~/Library/Caches/SyncNotch/updates/`에 내려받아
///   `/usr/bin/ditto -xk`로 풀고, 앱이 종료된 뒤 새 번들을 설치·ad-hoc 정리(`xattr -cr`)·재실행하는
///   작은 `/bin/sh` 스크립트를 붙여 실행한 뒤 스스로 종료한다.
@MainActor
final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case downloading(Double)   // 0...1
        case extracting
        case installing
        case failed(String)
    }

    static let releasesAPI = URL(string: "https://api.github.com/repos/chojab0/SyncNotch/releases/latest")!

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var release: UpdateRelease?
    @Published private(set) var lastChecked: Date?

    private var activeDownloader: UpdateDownloader?
    private var checkInFlight = false

    private let logger = AppLogger.shared

    private init() {}

    /// 현재 앱 버전 (Info.plist의 CFBundleShortVersionString → 없으면 Constants).
    var currentVersion: String {
        if let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return v
        }
        return Constants.appVersion
    }

    /// 새 버전이 있고 지금 설치할 수 있는 상태인지 (사이드바 점 표시용 — 다운로드·설치 중에도 유지).
    var hasUpdate: Bool {
        guard release != nil else { return false }
        switch phase {
        case .available, .downloading, .extracting, .installing: return true
        default: return false
        }
    }

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .extracting, .installing: return true
        default: return false
        }
    }

    var canInstall: Bool {
        if case .available = phase { return true }
        return false
    }

    var statusText: String {
        switch phase {
        case .idle: return "아직 확인하지 않았어요."
        case .checking: return "새 버전을 확인하는 중…"
        case .upToDate: return "최신 버전(v\(currentVersion))을 쓰고 있어요."
        case .available:
            return "새 버전 \(release?.tag ?? "")이 나왔어요."
        case .downloading(let p):
            return "내려받는 중… \(Int((p * 100).rounded()))%"
        case .extracting: return "압축을 푸는 중…"
        case .installing: return "업데이트를 설치하는 중… 잠시 뒤 앱이 다시 열려요."
        case .failed(let message): return message
        }
    }

    /// 앱 실행 시 조용히 한 번 확인한다 (설정이 켜져 있을 때만).
    func autoCheckOnLaunchIfEnabled() {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: SettingsKey.autoCheckUpdates) as? Bool ?? true
        guard enabled else { return }
        Task { @MainActor [weak self] in
            await self?.check(manual: false)
        }
    }

    /// 최신 릴리스를 확인한다. `manual == true`면 사용자가 직접 누른 것이라 오류·최신 상태를 그대로 보여 준다.
    func check(manual: Bool) async {
        guard !checkInFlight else { return }
        if isBusy && !manual { return }
        checkInFlight = true
        defer { checkInFlight = false }
        phase = .checking
        lastChecked = Date()

        var request = URLRequest(url: Self.releasesAPI)
        request.timeoutInterval = UpdateNetworkPolicy.checkRequestTimeout
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SyncNotch/\(currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = UpdateNetworkPolicy.checkRequestTimeout
        config.timeoutIntervalForResource = UpdateNetworkPolicy.checkResourceTimeout
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let data: Data = try await Self.withRetry(logger: logger, label: "업데이트 확인") {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else { throw UpdateError.http(status) }
                return data
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw UpdateError.badResponse
            }
            let tag = (json["tag_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { throw UpdateError.badResponse }
            let remoteVersion = Self.numericVersion(tag)
            let title = json["name"] as? String ?? tag
            let notes = json["body"] as? String ?? ""
            let htmlURL = json["html_url"] as? String ?? "https://github.com/chojab0/SyncNotch/releases"
            let assets = json["assets"] as? [[String: Any]] ?? []
            var zips: [(name: String, url: String, size: Int?)] = []
            for asset in assets {
                guard let name = asset["name"] as? String,
                      let urlString = asset["browser_download_url"] as? String,
                      name.lowercased().hasSuffix(".zip"),
                      HTTP.isValidHTTPURL(urlString) != nil else { continue }
                let size = (asset["size"] as? NSNumber)?.intValue
                zips.append((name, urlString, size))
            }
            let pickedZip = zips.first(where: { $0.name.lowercased() == "syncnotch.zip" }) ?? zips.first

            if Self.isNewer(remoteVersion, than: currentVersion) {
                guard let zip = pickedZip else {
                    release = nil
                    phase = .failed("새 버전 \(tag)이 있지만 업데이트 파일(.zip)이 없어요.")
                    logger.log("[Update] 새 버전 \(tag) 발견 — .zip 에셋 없음")
                    return
                }
                let info = UpdateRelease(version: remoteVersion, tag: tag, title: title, notes: notes,
                                         htmlURL: htmlURL, zipURL: zip.url, zipName: zip.name, zipSize: zip.size)
                release = info
                phase = .available
                logger.log("[Update] 새 버전 \(tag) 발견 (현재 v\(currentVersion)) — \(zip.name)")
            } else {
                release = nil
                phase = .upToDate
                if manual { logger.log("[Update] 최신 버전 확인 (v\(currentVersion))") }
            }
        } catch {
            let message: String
            if let updateError = error as? UpdateError {
                message = updateError.errorDescription ?? "업데이트 확인 실패"
            } else {
                message = "업데이트를 확인하지 못했어요: \(error.localizedDescription)"
            }
            release = nil
            phase = .failed(message)
            logger.log("[Update] 확인 실패: \(message)")
        }
    }

    /// **지금 업데이트**: 내려받기 → 압축 해제 → 업데이터 스크립트 실행 → 앱 종료.
    func installUpdate() {
        guard let release = release else { return }
        guard case .available = phase else { return }
        phase = .downloading(0)
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let zipURL = try await self.download(release)
                try await self.extractAndInstall(zipURL: zipURL)
            } catch {
                let message: String
                if let updateError = error as? UpdateError {
                    message = updateError.errorDescription ?? "업데이트 실패"
                } else {
                    message = error.localizedDescription
                }
                self.phase = .failed("업데이트하지 못했어요: \(message)")
                self.logger.log("[Update] 설치 실패: \(message)")
            }
        }
    }

    // MARK: - 다운로드

    /// 일시적 오류(타임아웃·연결 끊김 등)면 1.5초 쉬었다가 최대 2번까지 다시 시도한다.
    static func withRetry<T>(logger: AppLogger, label: String,
                             operation: () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            do {
                return try await operation()
            } catch {
                if attempt < UpdateNetworkPolicy.maxRetries, UpdateNetworkPolicy.isTransient(error), !Task.isCancelled {
                    attempt += 1
                    logger.log("[Update] \(label) 일시적 오류(\(error.localizedDescription)) — \(UpdateNetworkPolicy.retryBackoff)초 뒤 재시도 \(attempt)/\(UpdateNetworkPolicy.maxRetries)")
                    try? await Task.sleep(nanoseconds: UInt64(UpdateNetworkPolicy.retryBackoff * 1_000_000_000))
                    continue
                }
                throw error
            }
        }
    }

    private func download(_ release: UpdateRelease) async throws -> URL {
        guard let url = URL(string: release.zipURL) else { throw UpdateError.noAsset }
        let updatesDir = Constants.updatesDirectory
        try FileManager.default.createDirectory(at: updatesDir, withIntermediateDirectories: true)
        let destination = updatesDir.appendingPathComponent("SyncNotch-update.zip")
        try? FileManager.default.removeItem(at: destination)

        var attempt = 0
        while true {
            let downloader = UpdateDownloader(destination: destination) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self = self, case .downloading = self.phase else { return }
                    self.phase = .downloading(progress)
                }
            }
            activeDownloader = downloader
            logger.log("[Update] 다운로드 시작: \(release.zipName) (\(release.zipURL))")
            do {
                let fileURL = try await downloader.start(from: url)
                activeDownloader = nil
                phase = .downloading(1.0)
                logger.log("[Update] 다운로드 완료: \(fileURL.path)")
                return fileURL
            } catch {
                activeDownloader = nil
                if attempt < UpdateNetworkPolicy.maxRetries, UpdateNetworkPolicy.isTransient(error), !Task.isCancelled {
                    attempt += 1
                    phase = .downloading(0)
                    try? FileManager.default.removeItem(at: destination)
                    logger.log("[Update] 다운로드 일시적 오류(\(error.localizedDescription)) — \(UpdateNetworkPolicy.retryBackoff)초 뒤 재시도 \(attempt)/\(UpdateNetworkPolicy.maxRetries)")
                    try? await Task.sleep(nanoseconds: UInt64(UpdateNetworkPolicy.retryBackoff * 1_000_000_000))
                    continue
                }
                throw error
            }
        }
    }

    // MARK: - 압축 해제 & 설치 스크립트

    private func extractAndInstall(zipURL: URL) async throws {
        phase = .extracting
        let fm = FileManager.default
        let updatesDir = Constants.updatesDirectory
        let extractDir = updatesDir.appendingPathComponent("extracted", isDirectory: true)
        try? fm.removeItem(at: extractDir)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        // /usr/bin/ditto -xk — macOS 기본 도구로 리소스 포크·서명을 보존하며 압축을 푼다.
        let zipPath = zipURL.path
        let extractPath = extractDir.path
        let result: (Int32, String) = try await Task.detached(priority: .userInitiated) { () -> (Int32, String) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-xk", zipPath, extractPath]
            let errPipe = Pipe()
            process.standardError = errPipe
            process.standardOutput = Pipe()
            try process.run()
            process.waitUntilExit()
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (process.terminationStatus, text)
        }.value
        let dittoStatus = result.0
        let dittoError = result.1
        guard dittoStatus == 0 else {
            throw UpdateError.unzipFailed(dittoError.isEmpty ? "ditto 종료 코드 \(dittoStatus)" : dittoError)
        }

        guard let newAppURL = Self.findApp(in: extractDir) else { throw UpdateError.missingApp }

        // 설치 대상: 지금 실행 중인 앱 번들 경로 그 자체 (예: /Applications/SyncNotch.app)
        let destURL = Bundle.main.bundleURL
        if destURL.path.contains("/AppTranslocation/") {
            throw UpdateError.notWritable("macOS가 임시 위치에서 실행 중이에요. SyncNotch.app을 /Applications 폴더로 옮긴 뒤 다시 시도해 주세요.")
        }
        let destParent = destURL.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: destParent.path) else {
            throw UpdateError.notWritable("설치 폴더(\(destParent.path))에 쓸 수 없어요. 앱을 /Applications로 옮긴 뒤 다시 시도해 주세요.")
        }

        let scriptURL = updatesDir.appendingPathComponent("update.sh")
        let logURL = Constants.logDirectory.appendingPathComponent("update.log")
        try Self.updaterScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        // 현재 프로세스가 종료되면 이어서 실행될 작은 /bin/sh 스크립트를 nohup으로 띄운다.
        let updater = Process()
        updater.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        updater.arguments = [
            "/bin/sh", scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            newAppURL.path,
            destURL.path,
            updatesDir.path,
            logURL.path
        ]
        updater.standardInput = FileHandle.nullDevice
        updater.standardOutput = FileHandle.nullDevice
        updater.standardError = FileHandle.nullDevice
        do {
            try updater.run()
        } catch {
            throw UpdateError.launchFailed(error.localizedDescription)
        }

        phase = .installing
        logger.log("[Update] 업데이터 스크립트 실행 — \(release?.tag ?? "") → \(destURL.path)")
        // 스크립트가 PID를 붙잡을 시간을 아주 조금 준 뒤 앱을 종료한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            NSApp.terminate(nil)
        }
    }

    /// 압축을 푼 폴더에서 SyncNotch.app을 찾는다 (루트 우선, 없으면 한 단계 아래까지).
    static func findApp(in directory: URL) -> URL? {
        let fm = FileManager.default
        let direct = directory.appendingPathComponent("SyncNotch.app")
        if fm.fileExists(atPath: direct.path) { return direct }
        if let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if let app = items.first(where: { $0.pathExtension == "app" }) { return app }
        }
        return nil
    }

    // MARK: - 버전 비교

    /// "v2.4.0" → "2.4.0"
    static func numericVersion(_ tag: String) -> String {
        var text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        return text
    }

    /// semantic version 비교: remote가 current보다 새 버전이면 true.
    static func isNewer(_ remote: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int] {
            numericVersion(version)
                .split(separator: "-").first.map(String.init)?
                .split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 } ?? []
        }
        let r = parts(remote)
        let c = parts(current)
        guard !r.isEmpty else { return false }
        let count = max(r.count, c.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let cv = i < c.count ? c[i] : 0
            if rv != cv { return rv > cv }
        }
        return false
    }

    // MARK: - 업데이터 스크립트

    /// 앱 종료 후 실행되는 /bin/sh 스크립트.
    /// $1=이전 PID, $2=새 SyncNotch.app, $3=설치 대상, $4=임시 폴더, $5=로그 파일.
    static let updaterScript = """
    #!/bin/sh
    # SyncNotch 인앱 업데이트 스크립트 — 앱이 완전히 종료된 뒤 새 번들을 설치하고 다시 연다.
    OLD_PID="$1"
    SRC="$2"
    DEST="$3"
    TMP="$4"
    LOG="$5"
    exec >> "$LOG" 2>&1
    echo "[update] 시작 $(date) — pid=$OLD_PID → $DEST"

    # v2.5.2 — 자동 재서명: 사용자 키체인에 'SyncNotch Local' 코드 서명 인증서가 있으면
    # 새 번들도 같은 인증서로 다시 서명한다. 서명이 업데이트마다 같아져
    # TCC 권한(화면 및 시스템 오디오 녹음 · 전체 디스크 접근 권한)이 초기화되지 않는다.
    # 인증서가 없으면 아무것도 하지 않고 조용히 넘어간다(팝업·오류 없음).
    resign_with_local_identity() {
      if /usr/bin/security find-identity -v -p codesigning 2>/dev/null | /usr/bin/grep -q '"SyncNotch Local"'; then
        if /usr/bin/codesign --force --deep --sign "SyncNotch Local" "$1" 2>/dev/null; then
          echo "[update] 'SyncNotch Local' 인증서로 재서명 완료 — 권한 유지"
        else
          echo "[update] 'SyncNotch Local' 재서명 실패 — 받은 서명 그대로 엽니다"
        fi
      else
        echo "[update] 'SyncNotch Local' 인증서 없음 — ad-hoc 번들 그대로 엽니다"
      fi
    }

    # 1) 앱이 완전히 종료될 때까지 기다린다 (약 0.8초 먼저 기다린 뒤 최대 20초 확인)
    /bin/sleep 0.8
    i=0
    while /bin/kill -0 "$OLD_PID" 2>/dev/null; do
      i=$((i + 1))
      if [ "$i" -ge 200 ]; then break; fi
      /bin/sleep 0.1
    done

    # 2) 이전 앱을 백업한 뒤 새 앱으로 교체한다
    BACKUP="$TMP/backup.app"
    /bin/rm -rf "$BACKUP"
    if [ -d "$DEST" ]; then
      /usr/bin/ditto "$DEST" "$BACKUP" || true
    fi
    /bin/rm -rf "$DEST"
    if /usr/bin/ditto "$SRC" "$DEST"; then
      /usr/bin/xattr -cr "$DEST"
      echo "[update] 새 버전 설치 완료 → $DEST"
      resign_with_local_identity "$DEST"
      /usr/bin/open "$DEST"
    else
      echo "[update] 복사 실패 — 이전 버전을 되돌린다"
      /bin/rm -rf "$DEST"
      if [ -d "$BACKUP" ]; then
        /usr/bin/ditto "$BACKUP" "$DEST"
        /usr/bin/xattr -cr "$DEST"
        resign_with_local_identity "$DEST"
        /usr/bin/open "$DEST"
      fi
    fi

    # 3) 임시 파일 정리 (스크립트 자신 포함)
    /bin/rm -rf "$TMP/extracted" "$TMP/SyncNotch-update.zip" "$BACKUP"
    /bin/rm -f "$0"
    /bin/rmdir "$TMP" 2>/dev/null || true
    echo "[update] 끝 $(date)"
    """
}

/// URLSession 다운로드 델리게이트로 진행률(0...1)을 알려 주는 작은 다운로더.
/// `~/Library/Caches/SyncNotch/updates/`로 zip을 옮겨 두고 그 경로를 돌려준다.
final class UpdateDownloader: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let onProgress: (Double) -> Void
    private var session: URLSession?
    private var continuation: CheckedContinuation<URL, Error>?
    private var finished = false

    init(destination: URL, onProgress: @escaping (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
        super.init()
    }

    func start(from url: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = UpdateNetworkPolicy.downloadRequestTimeout
        config.timeoutIntervalForResource = UpdateNetworkPolicy.downloadResourceTimeout
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        self.session = session
        defer {
            session.finishTasksAndInvalidate()
            self.session = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            var request = URLRequest(url: url)
            request.timeoutInterval = UpdateNetworkPolicy.downloadRequestTimeout
            request.setValue("SyncNotch/\(Constants.appVersion) (macOS)", forHTTPHeaderField: "User-Agent")
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(progress)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            complete(.failure(UpdateError.http(http.statusCode)))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            complete(.success(destination))
        } catch {
            complete(.failure(UpdateError.network("내려받은 파일을 저장하지 못했어요: \(error.localizedDescription)")))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error, !finished else { return }
        let message = "다운로드 실패: \(error.localizedDescription)"
        if UpdateNetworkPolicy.isTransient(error) {
            complete(.failure(UpdateError.transientNetwork(message)))
        } else {
            complete(.failure(UpdateError.network(message)))
        }
    }

    private func complete(_ result: Result<URL, Error>) {
        guard !finished, let continuation = continuation else { return }
        finished = true
        self.continuation = nil
        continuation.resume(with: result)
    }
}
