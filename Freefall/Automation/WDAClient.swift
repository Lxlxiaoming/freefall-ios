import Foundation

enum WDError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

/// HTTP client for WebDriverAgent (the automation endpoint Poki launches on the phone).
/// Works with the session-less `/wda/*` routes and the legacy `/screenshot` route.
final class WDAClient {
    var baseURL: String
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
        if b.isEmpty { b = "http://127.0.0.1:8100" }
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
        let obj = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        if let dict = obj as? [String: Any] {
            if let st = dict["status"] as? Int {
                if st != 0 {
                    let msg = (dict["value"] as? [String: Any])?["message"] as? String
                        ?? (dict["value"] as? String)
                        ?? "wda status \(st)"
                    throw WDError.message(msg)
                }
                return dict["value"] ?? dict
            }
        }
        if http >= 400 { throw WDError.message("HTTP \(http)") }
        return obj
    }

    func status() async -> (ok: Bool, info: String) {
        do {
            let v = try await send("GET", "/status")
            let d = v as? [String: Any] ?? [:]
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
                return "无法连接 \(baseURL)：自动化服务（WDA Runner）没有在运行。\n解决：装好 Poki 并按它的引导把 Runner 启动起来（它监听 8100 并负责保活），再回来点「检测」。"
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
        } catch {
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
