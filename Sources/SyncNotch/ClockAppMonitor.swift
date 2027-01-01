import Foundation
import AppKit
import Combine
import SQLite3

/// macOS 시계(Clock.app)에서 돌고 있는 타이머 한 개 (v2.5.0).
struct ClockAppTimerInfo: Equatable {
    var id: String
    var title: String?
    var duration: TimeInterval
    /// 실행 중일 때 깨질 시각(끝나는 시각). 일시정지·울림 중에는 nil.
    var endDate: Date?
    /// 일시정지 중 남은 시간.
    var pausedRemaining: TimeInterval?
    /// 시계 앱에서 00:00이 되어 울리는 중 (ZSTATE 4).
    var isFiring: Bool
    var lastModified: Date?
    var firedDate: Date?

    var isPaused: Bool { pausedRemaining != nil }
    var isRunning: Bool { !isPaused && !isFiring }
    var isActive: Bool { isPaused || isRunning || isFiring }

    var displayTitle: String {
        if let t = title, !t.isEmpty { return t }
        return "타이머"
    }

    func remaining(at date: Date = Date()) -> TimeInterval {
        if let p = pausedRemaining { return max(0, p) }
        if isFiring { return 0 }
        return max(0, endDate?.timeIntervalSince(date) ?? 0)
    }

    func progress(at date: Date = Date()) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: date) / duration))
    }
}

/// macOS 시계(Clock.app) 스톱워치 상태 (v2.5.0).
struct ClockAppStopwatchInfo: Equatable {
    enum State: Int, Equatable {
        case stopped = 0
        case paused = 1
        case running = 2
    }

    var state: State
    var startDate: Date?
    var offset: TimeInterval
    var previousLapsTotal: TimeInterval

    var isActive: Bool { state != .stopped }
    var isRunning: Bool { state == .running && startDate != nil }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        let run = isRunning ? max(0, date.timeIntervalSince(startDate!)) : 0
        return max(0, previousLapsTotal + offset + run)
    }
}

/// v2.5.0 — macOS **시계(Clock.app) 타이머 · 스톱워치 실시간 감지**.
///
/// 시계 앱 타이머는 공개 API가 없고 `mobiletimerd`의 Core Data 저장소에만 남는다.
/// 그래서 `~/Library/Group Containers/group.com.apple.mobiletimerd/local.sqlite`의 `ZMTCDTIMER`를
/// **읽기 전용**으로 읽고(상태 2 = 일시정지, 3 = 실행, 4 = 울림), 스톱워치는 `com.apple.mobiletimerd`
/// 환경설정의 `MTStopwatches`를 읽는다. 스톱워치 형식은 Apple 비공개라 예상과 다르면 조용히 무시한다.
///
/// - **1초마다 폴링하지만 파일 mtime·크기 서명이 그대로면 SQLite를 아예 열지 않는다** → 시계 앱을
///   안 쓰는 동안 CPU 0%.
/// - 전체 디스크 접근 권한이 없거나 macOS가 스키마를 바꿔도 크래시·오류 spam 없이
///   `전체 디스크 접근 권한 필요` / `시계 앱 형식이 바뀌어 읽지 못함` 상태만 조용히 표시한다.
@MainActor
final class ClockAppMonitor: ObservableObject {

    enum Status: Equatable {
        case checking
        case disabled
        case connected
        case noAccess
        case schemaChanged

        var text: String {
            switch self {
            case .checking: return "확인 중…"
            case .disabled: return "연동 꺼짐"
            case .connected: return "연동됨"
            case .noAccess: return "전체 디스크 접근 권한 필요"
            case .schemaChanged: return "시계 앱 형식이 바뀌어 읽지 못함"
            }
        }

        var needsFullDiskAccess: Bool { self == .noAccess }
    }

    /// 지금 노치에 보여 줄 시계 앱 타이머 (울림 중이면 울리는 타이머 우선).
    @Published private(set) var timer: ClockAppTimerInfo?
    /// 지금 노치에 보여 줄 시계 앱 스톱워치.
    @Published private(set) var stopwatch: ClockAppStopwatchInfo?
    @Published private(set) var status: Status = .checking
    @Published private(set) var lastError: String?

    /// 처음으로 시계 앱 타이머를 감지한 시각 (타이머 자체 수정 시각이 없을 때 비교용).
    private(set) var detectedAt: Date = Date()
    /// 시계 앱 스톱워치 상태가 마지막으로 바뀐 시각.
    private(set) var stopwatchActivityAt: Date = .distantPast

    private weak var settings: SettingsStore?
    private var isEnabled = true
    private var pollTimer: Timer?
    private var lastDatabaseSignature = ""
    private var lastPrefsSignature = ""
    private var isReadingDatabase = false
    private var dismissedFiringKey = ""
    private var lastLoggedStatus: Status?

    // MARK: - 수명

    func configure(settings: SettingsStore) {
        self.settings = settings
        setEnabled(settings.clockAppSyncEnabled)
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled || pollTimer == nil else { return }
        isEnabled = enabled
        if enabled {
            status = .checking
            lastError = nil
            lastDatabaseSignature = ""
            lastPrefsSignature = ""
            start()
        } else {
            stop()
            timer = nil
            stopwatch = nil
            status = .disabled
            lastError = nil
        }
    }

    func start() {
        guard isEnabled, pollTimer == nil else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.poll(force: false)
            }
        }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
        poll(force: true)
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func forceRefresh() {
        guard isEnabled else { return }
        lastDatabaseSignature = ""
        lastPrefsSignature = ""
        poll(force: true)
    }

    /// 시계 앱에서 울리는 타이머 배너를 이 앱에서만 잠깐 숨긴다(시계 앱 자체는 그대로).
    func dismissRinging() {
        guard let t = timer, t.isFiring else { return }
        dismissedFiringKey = Self.firingKey(for: t)
        timer = nil
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openClockApp() {
        let url = URL(fileURLWithPath: "/System/Applications/Clock.app")
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        } else if let fallback = URL(string: "clock://") {
            NSWorkspace.shared.open(fallback)
        }
    }

    // MARK: - 폴링 (mtime 서명이 바뀐 파일만 읽는다)

    private func poll(force: Bool) {
        guard isEnabled else { return }

        // 1) 시계 앱 타이머 DB — local.sqlite + WAL 두 파일의 서명만 먼저 확인
        let dbPath = Self.existingDatabasePath()
        let dbSignature = dbPath.map { Self.signature(of: $0) } ?? "missing"
        if force || dbSignature != lastDatabaseSignature {
            lastDatabaseSignature = dbSignature
            if let path = dbPath {
                if !isReadingDatabase {
                    isReadingDatabase = true
                    DispatchQueue.global(qos: .utility).async { [weak self] in
                        let result = Self.readDatabase(atPath: path)
                        Task { @MainActor [weak self] in
                            guard let self = self else { return }
                            self.isReadingDatabase = false
                            self.apply(result)
                        }
                    }
                } else {
                    // 읽는 중에 파일이 또 바뀌었다 — 다음 폴링에서 다시 읽도록 서명을 비운다.
                    lastDatabaseSignature = ""
                }
            } else {
                apply(Self.probeWithoutDatabase())
            }
        }

        // 2) 스톱워치 환경설정 — plist 서명이 바뀐 경우에만 디코딩
        let prefsSignature = Self.signature(of: ClockAppPaths.preferencesPath)
        if force || prefsSignature != lastPrefsSignature {
            lastPrefsSignature = prefsSignature
            applyStopwatch(Self.readStopwatchFromPreferences())
        }
    }

    private func apply(_ result: ClockReadResult) {
        switch result {
        case .success(let timers):
            status = .connected
            lastError = nil
            applyTimers(timers)
        case .missing:
            status = .connected
            lastError = nil
            applyTimers([])
        case .noAccess:
            setStatusOnce(.noAccess, error: nil)
            if timer != nil { timer = nil }
        case .schemaChanged(let message):
            setStatusOnce(.schemaChanged, error: message)
            if timer != nil { timer = nil }
        }
    }

    private func setStatusOnce(_ newStatus: Status, error: String?) {
        lastError = error
        if status != newStatus || lastLoggedStatus != newStatus {
            status = newStatus
            lastLoggedStatus = newStatus
            switch newStatus {
            case .noAccess:
                AppLogger.shared.log("시계 앱 연동: 전체 디스크 접근 권한이 필요해요")
            case .schemaChanged:
                AppLogger.shared.log("시계 앱 연동: 형식이 바뀌어 읽지 못했어요 (\(error ?? "-"))")
            case .connected:
                AppLogger.shared.log("시계 앱 연동: 연결됨")
            default:
                break
            }
        } else {
            status = newStatus
        }
    }

    private func applyTimers(_ timers: [ClockAppTimerInfo]) {
        // 시계 앱에서 정리되면(울림이 끝나면) 로컬 무시 키도 해제.
        if !timers.contains(where: { $0.isFiring }) {
            dismissedFiringKey = ""
        }
        let visible = timers.filter { info in
            info.isFiring ? Self.firingKey(for: info) != dismissedFiringKey : true
        }
        let best = Self.pickBest(from: visible)
        if let best = best, timer == nil {
            detectedAt = Date()
        }
        if best != timer {
            timer = best
        }
    }

    private func applyStopwatch(_ info: ClockAppStopwatchInfo?) {
        let visible: ClockAppStopwatchInfo? = {
            guard let info = info, info.isActive else { return nil }
            return info
        }()
        if visible != stopwatch {
            if let new = visible, (stopwatch == nil || stopwatch?.state != new.state || stopwatch?.startDate != new.startDate) {
                stopwatchActivityAt = Date()
            }
            stopwatch = visible
        }
    }

    private static func firingKey(for info: ClockAppTimerInfo) -> String {
        let fire = info.firedDate?.timeIntervalSinceReferenceDate ?? 0
        let end = info.endDate?.timeIntervalSinceReferenceDate ?? 0
        return "\(info.id)|\(fire)|\(end)"
    }

    private static func pickBest(from timers: [ClockAppTimerInfo]) -> ClockAppTimerInfo? {
        if let firing = timers.filter({ $0.isFiring }).sorted(by: {
            ($0.firedDate ?? .distantPast) > ($1.firedDate ?? .distantPast)
        }).first { return firing }
        if let running = timers.filter({ $0.isRunning }).sorted(by: {
            ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast)
        }).first { return running }
        if let paused = timers.filter({ $0.isPaused }).sorted(by: {
            ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast)
        }).first { return paused }
        return nil
    }

    // MARK: - 파일 서명 · 경로 (nonisolated — 백그라운드에서도 호출)

    nonisolated private static func existingDatabasePath() -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: ClockAppPaths.databasePath) { return ClockAppPaths.databasePath }
        if fm.fileExists(atPath: ClockAppPaths.fallbackDatabasePath) { return ClockAppPaths.fallbackDatabasePath }
        return nil
    }

    /// 파일 + `-wal` 의 크기·수정 시각을 한 줄 문자열로. 파일이 그대로면 이 함수만 돌고 SQLite는 열지 않는다.
    nonisolated private static func signature(of path: String) -> String {
        var parts: [String] = []
        for p in [path, path + "-wal"] {
            var st = stat()
            if stat(p, &st) == 0 {
                parts.append("\(st.st_size):\(st.st_mtimespec.tv_sec):\(st.st_mtimespec.tv_nsec)")
            } else {
                parts.append("x")
            }
        }
        return parts.joined(separator: "|")
    }

    // MARK: - SQLite 읽기

    nonisolated private static func probeWithoutDatabase() -> ClockReadResult {
        // DB 파일이 아직 없다 — 컨테이너 폴더에 접근 가능한지만 확인한다.
        let dir = (ClockAppPaths.databasePath as NSString).deletingLastPathComponent
        errno = 0
        let fd = open(dir, O_RDONLY)
        if fd >= 0 {
            close(fd)
            return .missing
        }
        if errno == EPERM || errno == EACCES { return .noAccess }
        return .missing
    }

    nonisolated private static func readDatabase(atPath path: String) -> ClockReadResult {
        // 1) 읽기 권한 먼저 확인 — TCC가 막으면 open이 EPERM/EACCES를 준다.
        errno = 0
        let fd = open(path, O_RDONLY)
        if fd >= 0 {
            close(fd)
        } else if errno == EPERM || errno == EACCES {
            return .noAccess
        } else if errno == ENOENT {
            return .missing
        } else {
            return .schemaChanged("파일을 열지 못했어요 (errno \(errno))")
        }

        // 2) SQLite 읽기 전용으로 열기 (WAL의 최신 내용도 보이도록 URI mode=ro)
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let uri = "file:\(encoded)?mode=ro"
        let opened = sqlite3_open_v2(uri, &db, flags, nil)
        guard opened == SQLITE_OK, let db = db else {
            let denied = opened == SQLITE_AUTH || opened == SQLITE_PERM || errno == EPERM || errno == EACCES
            sqlite3_close(db)
            return denied ? .noAccess : .schemaChanged("DB를 열지 못했어요 (\(opened))")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)

        // 3) 활성 행만 (SELECT * 라서 컬럼이 추가·변경돼도 이름으로 찾는다)
        let sql = "SELECT * FROM ZMTCDTIMER WHERE ZSTATE IN (2, 3, 4)"
        var stmt: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepared == SQLITE_OK, let stmt = stmt else {
            let denied = prepared == SQLITE_AUTH || prepared == SQLITE_PERM
            let message = String(cString: sqlite3_errmsg(db))
            return denied ? .noAccess : .schemaChanged(message)
        }
        defer { sqlite3_finalize(stmt) }

        var idx: [String: Int32] = [:]
        let count = sqlite3_column_count(stmt)
        for i in 0..<count {
            if let name = sqlite3_column_name(stmt, i) {
                idx[String(cString: name).uppercased()] = i
            }
        }
        guard let stateIdx = idx["ZSTATE"] else {
            return .schemaChanged("ZSTATE 컬럼이 없어요")
        }

        var timers: [ClockAppTimerInfo] = []
        let now = Date()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let state = Int(sqlite3_column_int(stmt, stateIdx))
            guard state == 2 || state == 3 || state == 4 else { continue }

            let pk = idx["Z_PK"].map { sqlite3_column_int64(stmt, $0) } ?? 0
            let duration = idx["ZDURATION"].map { sqlite3_column_double(stmt, $0) } ?? 0
            let modified: Date? = idx["ZLASTMODIFIEDDATE"].flatMap { i in
                sqlite3_column_type(stmt, i) == SQLITE_NULL
                    ? nil
                    : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, i))
            }
            let fired: Date? = idx["ZFIREDDATE"].flatMap { i in
                sqlite3_column_type(stmt, i) == SQLITE_NULL
                    ? nil
                    : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, i))
            }
            var title = idx["ZTITLE"].flatMap { i -> String? in
                guard let c = sqlite3_column_text(stmt, i) else { return nil }
                return String(cString: c)
            }
            if title == "CURRENT_TIMER" || title?.isEmpty == true { title = nil }
            let fireArchive = idx["ZFIRETIME"].flatMap { blob(stmt, $0) }.flatMap { ArchiveFields($0) }
            let id: String = idx["ZMTID"].flatMap { blob(stmt, $0) }.map { data in
                data.map { String(format: "%02x", $0) }.joined()
            } ?? "pk\(pk)"

            var info = ClockAppTimerInfo(id: id,
                                         title: title,
                                         duration: max(0, duration),
                                         endDate: nil,
                                         pausedRemaining: nil,
                                         isFiring: state == 4,
                                         lastModified: modified,
                                         firedDate: fired)
            switch state {
            case 2:
                info.pausedRemaining = max(0, fireArchive?.interval ?? duration)
            case 3, 4:
                if let date = fireArchive?.date {
                    info.endDate = date
                } else if let modified = modified {
                    info.endDate = modified.addingTimeInterval(fireArchive?.interval ?? duration)
                }
            default:
                break
            }
            // 시계 앱이 아직 정리하지 않은, 이미 끝난 실행 타이머 행은 건너뛴다.
            if state == 3, let end = info.endDate, end < now.addingTimeInterval(-2) { continue }
            timers.append(info)
        }
        return .success(timers)
    }

    nonisolated private static func blob(_ statement: OpaquePointer?, _ column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
        let length = Int(sqlite3_column_bytes(statement, column))
        guard length > 0 else { return nil }
        return Data(bytes: bytes, count: length)
    }

    // MARK: - 스톱워치 환경설정 (CFPreferences — 읽기 전용)

    nonisolated private static func readStopwatchFromPreferences() -> ClockAppStopwatchInfo? {
        let domain = "com.apple.mobiletimerd" as CFString
        let key = "MTStopwatches" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(key, domain) else { return nil }
        guard let root = value as? [String: Any],
              let entries = root["MTStopwatches"] as? [Any] else { return nil }

        var decoded: [ClockAppStopwatchInfo] = []
        for entry in entries {
            guard let wrapper = entry as? [String: Any],
                  let fields = wrapper["$MTStopwatch"] as? [String: Any] else { continue }
            guard let rawState = (fields["MTStopwatchState"] as? NSNumber)?.intValue,
                  let state = ClockAppStopwatchInfo.State(rawValue: rawState) else { continue }
            let offset = (fields["MTStopwatchOffset"] as? NSNumber)?.doubleValue ?? 0
            let previous = (fields["MTStopwatchPreviousLapsTotalInterval"] as? NSNumber)?.doubleValue ?? 0
            let startDate = fields["MTStopwatchStartDate"] as? Date
            if state == .running && startDate == nil { continue }
            decoded.append(ClockAppStopwatchInfo(state: state,
                                                 startDate: startDate,
                                                 offset: max(0, offset),
                                                 previousLapsTotal: max(0, previous)))
        }
        return decoded.first(where: { $0.state == .running })
            ?? decoded.first(where: { $0.state == .paused })
            ?? decoded.first
    }
}

/// 시계 앱 내부 파일 경로 (nonisolated — 백그라운드 읽기에서도 그대로 쓴다).
enum ClockAppPaths {
    static let databasePath = NSHomeDirectory() + "/Library/Group Containers/group.com.apple.mobiletimerd/local.sqlite"
    static let fallbackDatabasePath = NSHomeDirectory() + "/Library/Group Containers/group.com.apple.clock/local.sqlite"
    static let preferencesPath = NSHomeDirectory() + "/Library/Preferences/com.apple.mobiletimerd.plist"
}

/// 시계 앱 DB 읽기 결과.
enum ClockReadResult {
    case success([ClockAppTimerInfo])
    case missing
    case noAccess
    case schemaChanged(String)
}

/// NSKeyedArchiver 아카이브(MTTimerDate 등)에서 날짜·간격만 안전하게 꺼낸다.
/// Apple 비공개 클래스가 바뀌어도 여기서 nil을 돌려줄 뿐 절대 실패하지 않는다.
struct ArchiveFields {
    var className: String?
    var interval: TimeInterval?
    var date: Date?

    init?(_ data: Data) {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let objects = plist["$objects"] as? [Any],
              let top = plist["$top"] as? [String: Any],
              let rootIndex = Self.uid(top["root"]),
              rootIndex >= 0, rootIndex < objects.count,
              let root = objects[rootIndex] as? [String: Any] else { return nil }

        if let classIndex = Self.uid(root["$class"]), classIndex >= 0, classIndex < objects.count,
           let cls = objects[classIndex] as? [String: Any] {
            className = cls["$classname"] as? String
        }

        for (key, value) in root where key != "$class" {
            var resolved: Any = value
            if let index = Self.uid(value), index >= 0, index < objects.count {
                resolved = objects[index]
            }
            let lower = key.lowercased()
            if lower.contains("interval"), let number = resolved as? NSNumber {
                interval = number.doubleValue
            } else if let dict = resolved as? [String: Any], let time = (dict["NS.time"] as? NSNumber)?.doubleValue {
                date = Date(timeIntervalSinceReferenceDate: time)
            } else if let dateValue = resolved as? Date {
                date = dateValue
            }
        }
    }

    /// CFKeyedArchiverUID는 공개 타입이 없어 설명 문자열에서 정수 값을 읽는다 (NSNumber는 제외).
    private static func uid(_ value: Any?) -> Int? {
        guard let value = value else { return nil }
        if value is NSNumber || value is Date || value is String { return nil }
        let description = String(describing: value)
        guard description.contains("KeyedArchiverUID") || description.contains("value = ") else { return nil }
        guard let range = description.range(of: "value = ") else { return nil }
        let digits = description[range.upperBound...].prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }
}
