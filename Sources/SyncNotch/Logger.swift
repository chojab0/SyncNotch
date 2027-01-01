import Foundation

/// ~/.syncnotch/logs/app.log 에 짧은 진단 로그를 남긴다.
final class AppLogger {
    static let shared = AppLogger()

    private let queue = DispatchQueue(label: "com.chojab.syncnotch.log")
    private let logURL: URL
    private let formatter: DateFormatter
    private let maxFileSize = 512 * 1024

    private init() {
        logURL = Constants.logDirectory.appendingPathComponent("app.log")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter = f

        if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? NSNumber, size.intValue > maxFileSize {
            try? FileManager.default.removeItem(at: logURL)
        }
    }

    func log(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: self.logURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: self.logURL)
            }
        }
    }
}
