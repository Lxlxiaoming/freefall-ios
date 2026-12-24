import Foundation
import CoreGraphics

// MARK: - 本机 Brain（内置于 iOS 客户端，不依赖任何外部 Freefall brain 进程）

struct LocalBrainConfig: Codable {
    var baseURL: String
    var model: String
    var apiKey: String

    func safeError(_ error: Error) -> String {
        if case let LocalBrainError.http(code, _) = error {
            switch code {
            case 401, 403: return "模型接口拒绝授权（HTTP \(code)）。请核对接口、项目权限和 API Key。"
            case 429: return "模型额度不足或请求过于频繁（HTTP 429）。请检查 API 额度或稍后再试。"
            case 404: return "接口或模型不存在（HTTP 404）。请核对地址和模型名。"
            case 400: return "请求被拒绝（HTTP 400）。请检查模型是否支持当前输入与工具调用。"
            default: return "模型接口返回 HTTP \(code)。"
            }
        }
        let message = error.localizedDescription
        return apiKey.isEmpty ? message : message.replacingOccurrences(of: apiKey, with: "•••")
    }
}

struct LocalTurn: Codable {
    var role: String
    var text: String
}

struct LocalBrainReply {
    var say: String
    var draw: [String]
}

enum LocalBrainError: LocalizedError {
    case badURL
    case http(Int, String)
    case empty
    case badPayload

    var errorDescription: String? {
        switch self {
        case .badURL: return "接口地址无效"
        case .http(let code, let body): return "HTTP \(code)：\(String(body.prefix(200)))"
        case .empty: return "模型没有返回内容"
        case .badPayload: return "无法解析模型响应"
        }
    }
}

final class LocalBrain {
    static let shared = LocalBrain()

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 180
        c.waitsForConnectivity = true
        return URLSession(configuration: c)
    }()

    func chat(config: LocalBrainConfig, history: [LocalTurn], userText: String,
              image: Data?, canvas: CGSize) async throws -> LocalBrainReply {
        let trimmed = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + "/chat/completions") else { throw LocalBrainError.badURL }

        var messages: [[String: Any]] = [
            ["role": "system", "content": LocalBrain.systemPrompt(canvas: canvas)]
        ]
        for t in history.suffix(16) {
            messages.append(["role": t.role, "content": t.text])
        }
        if let image, !image.isEmpty {
            let b64 = image.base64EncodedString()
            let textPart: [String: Any] = ["type": "text", "text": userText]
            let imagePart: [String: Any] = ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
            messages.append(["role": "user", "content": [textPart, imagePart]])
        } else {
            messages.append(["role": "user", "content": userText])
        }

        var body: [String: Any] = [
            "model": config.model,
            "messages": messages,
        ]

        let content = try await post(url: url, apiKey: config.apiKey, body: &body)
        return LocalBrain.parse(content)
    }

    private func post(url: URL, apiKey: String, body: inout [String: Any]) async throws -> String {
        do {
            return try await sendJSON(url: url, apiKey: apiKey, body: body)
        } catch LocalBrainError.http(let code, let text) where code == 400 && text.contains("image") {
            // 某些兼容端点不支持多模态：把最后一条 user 的数组内容降级为纯文本再试一次
            if var msgs = body["messages"] as? [[String: Any]], var last = msgs.last,
               let parts = last["content"] as? [[String: Any]] {
                let texts = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                last["content"] = texts.isEmpty ? "(图片无法发送)" : texts
                msgs[msgs.count - 1] = last
                body["messages"] = msgs
                _ = code
                return try await sendJSON(url: url, apiKey: apiKey, body: body)
            }
            throw LocalBrainError.http(code, text)
        }
    }

    private func sendJSON(url: URL, apiKey: String, body: [String: Any]) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw LocalBrainError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any] else {
            throw LocalBrainError.badPayload
        }
        if let s = msg["content"] as? String { return s }
        if let parts = msg["content"] as? [[String: Any]] {
            let txt = parts.compactMap { $0["text"] as? String }.joined()
            if !txt.isEmpty { return txt }
        }
        throw LocalBrainError.empty
    }

    // MARK: - 把模型输出解析成 {say, draw}

    static func systemPrompt(canvas: CGSize) -> String {
        let w = Int(max(canvas.width, 1))
        let h = Int(max(canvas.height, 1))

        return """
        你是 Freefall 的内置大脑，直接运行在用户的 iPhone 上。用简短、口语化的中文回答，并在合适的时候在画布上画标注来引导用户。

        画布尺寸：宽 \(w) pt × 高 \(h) pt，原点在左上角，x 向右、y 向下。所有坐标都基于这个画布。

        你只能输出一个 JSON 对象，不要 markdown 代码块，不要任何多余文字：
        {"say": "要对用户说的话（可以是空字符串）", "draw": ["绘制命令", ...]}

        draw 可以是空数组。每条绘制命令的格式：
        - box x y 宽 高 [color=red]        矩形框
        - highlight x y 宽 高 [color=yellow] 半透明高亮块
        - circle 圆心x 圆心y 半径 [color=red] 圆
        - ellipse x y 宽 高 [color=red]    椭圆
        - arrow x1 y1 x2 y2 [color=red]    箭头
        - line x1 y1 x2 y2 [color=red]     直线
        - underline x1 y1 x2 y2           下划线
        - pen x1 y1 x2 y2 ... [color=red]  手绘路径（连续的点对）
        - label x y 文字                  文字标注（文字尽量短）
        color 可选 red / yellow / green / blue / white / black。

        坐标范围必须落在 0..\(w) 和 0..\(h) 之内，标注一次不要超过 4 个，位置要贴合画面里的目标。
        画布里是用户 iPhone 上本 App 预览到的画面（用户打开“屏幕共享”后才会更新）。如果问题需要看画面但画布是空的，直接说明没看到画面，不要瞎猜。你看不到用户手机上的其他 App，也不能替用户点按，只能讲解和画标注。
        """
    }

    static func parse(_ raw: String) -> LocalBrainReply {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNL = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNL)...])
            }
            if let fence = text.range(of: "```", options: .backwards) {
                text = String(text[..<fence.lowerBound])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let l = text.firstIndex(of: "{"), let r = text.lastIndex(of: "}") {
            let slice = String(text[l...r])
            if let data = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let say = (obj["say"] as? String) ?? ""
                var draw: [String] = []
                if let arr = obj["draw"] as? [String] {
                    draw = arr
                } else if let arr = obj["draw"] as? [[String: Any]] {
                    draw = arr.compactMap { $0["line"] as? String ?? $0["cmd"] as? String }
                } else if let arr = obj["cmds"] as? [String] {
                    draw = arr
                }
                return LocalBrainReply(say: say, draw: draw.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            }
        }
        // 非 JSON：整段当作要说的内容
        return LocalBrainReply(say: text, draw: [])
    }
}
