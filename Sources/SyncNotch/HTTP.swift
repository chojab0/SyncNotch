import Foundation

/// 가사·iTunes API용 가벼운 HTTP GET 도우미.
enum HTTP {

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["User-Agent": "SyncNotch/1.0 (macOS)"]
        return URLSession(configuration: config)
    }()

    /// URL 쿼리 값 인코딩 (RFC 3986 비예약 문자만 그대로 둔다).
    static func encodeQueryValue(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// GET 요청. 2xx가 아니거나 오류면 nil.
    static func getData(_ url: URL, headers: [String: String]? = nil) async -> Data? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        if let headers = headers {
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                AppLogger.shared.log("HTTP \(http.statusCode) \(url.host ?? "")\(url.path)")
                return nil
            }
            return data
        } catch {
            if (error as? CancellationError) != nil || Task.isCancelled { return nil }
            AppLogger.shared.log("요청 실패 \(url.host ?? ""): \(error.localizedDescription)")
            return nil
        }
    }

    static func getJSON(_ url: URL, headers: [String: String]? = nil) async -> Any? {
        guard let data = await getData(url, headers: headers) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    static func isValidHTTPURL(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else { return nil }
        return raw
    }
}
