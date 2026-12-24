import Foundation

enum WDError: LocalizedError {
    case message(String)
    case unsupportedRoute(String)
    var errorDescription: String? {
        switch self { case .message(let m), .unsupportedRoute(let m): return m }
    }
}

/// HTTP client for WebDriverAgent (the automation endpoint Poki launches on the phone).
/// Works with the session-less `/wda/*` routes and the legacy `/screenshot` route.
final class WDAClient {
    static let loopback = "http://127.0.0.1:8100"
    let baseURL: String
    private let session: URLSession

    init(baseURL: String) {
        self.baseURL = baseURL
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 40
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    private func url(_ path: String) -> URL? {
        var b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty { b = Self.loopback }
        if !b.lowercased().hasPrefix("http") { b = "http://" + b }
        while b.hasSuffix("/") { b.removeLast() }
        return URL(string: b + path)
    }

    private func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Any {
        guard let u = url(path) else { throw WDError.message("bad wda url") }
        var req = URLRequest(url: u)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, resp) = try await session.data(for: req)
        let http = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return try Self.decode(data, http: http)
    }

    // A W3C response has a value envelope without a JSON Wire status.
    static func decode(_ data: Data, http: Int) throws -> Any {
        let obj = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        let envelope = obj as? [String: Any]
        let value = envelope?["value"] ?? obj
        let payload = value as? [String: Any]
        let status = envelope?["status"] as? Int ?? 0
        let error = (payload?["error"] as? String) ?? (envelope?["error"] as? String) ?? ""
        let message = (payload?["message"] as? String) ?? (envelope?["message"] as? String)
        let reason = message ?? (!error.isEmpty ? error : (status != 0 ? "WDA \(status)" : "HTTP \(http)"))
        if error == "unknown command" || error == "unknown method" || status == 9 ||
            ((http == 404 || http == 405) && error.isEmpty && status == 0) {
            throw WDError.unsupportedRoute(reason)
        }
        guard (200..<300).contains(http), status == 0, error.isEmpty else {
            throw WDError.message(reason)
        }
        if http == 204 { return NSNull() }
        guard let result = value else { throw WDError.message("WDA 返回的数据无法解析") }
        return result
    }

    func status() async -> (ok: Bool, info: String) {
        do {
            let v = try await send("GET", "/status")
            guard let d = v as? [String: Any] else { throw WDError.message("WDA 状态格式不正确") }
            let ready = (d["ready"] as? Bool) ?? ((d["state"] as? String) == "success")
            let osv = (d["os"] as? [String: Any])?["version"] as? String ?? ""
            if ready { return (true, osv.isEmpty ? "自动化已就绪（WDA 在线）" : "自动化已就绪 · iOS \(osv)") }
            let msg = (d["message"] as? String) ?? (d["state"] as? String) ?? ""
            return (false, "端点在线但未就绪\(msg.isEmpty ? "" : "：" + msg)")
        } catch {
            return (false, Self.friendly(error, baseURL: baseURL))
        }
    }

    static func friendly(_ error: Error, baseURL: String) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost:
                return "无法连接 \(baseURL)。请检查地址并确认 WDA Runner 正在运行。"
            case NSURLErrorNotConnectedToInternet:
                return "网络不可用"
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                return "被 ATS 拦截：请使用 http://127.0.0.1:8100"
            default:
                break
            }
        }
        return error.localizedDescription
    }

    func screenshot() async throws -> Data {
        let v = try await send("GET", "/screenshot")
        let b64 = v as? String ?? ""
        guard let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !d.isEmpty else {
            throw WDError.message("截图为空")
        }
        return d
    }

    func tap(x: Double, y: Double) async throws {
        do {
            _ = try await send("POST", "/wda/tap", ["x": x, "y": y])
        } catch WDError.unsupportedRoute(_) {
            // A timeout does not tell us whether the original tap was delivered.
            _ = try await send("POST", "/wda/tap/0", ["x": x, "y": y])
        }
    }

    func typeText(_ text: String) async throws {
        _ = try await send("POST", "/wda/keys", ["value": Array(text).map { String($0) }])
    }

    func swipe(x1: Double, y1: Double, x2: Double, y2: Double, duration: Double) async throws {
        _ = try await send("POST", "/wda/dragfromtoforduration", [
            "fromX": x1, "fromY": y1, "toX": x2, "toY": y2, "duration": duration,
        ])
    }

    func pressButton(_ name: String) async throws {
        _ = try await send("POST", "/wda/pressButton", ["name": name])
    }

    func launchApp(_ bundleId: String) async throws {
        _ = try await send("POST", "/wda/apps/launch", ["bundleId": bundleId])
    }
}
