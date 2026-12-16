import Foundation
import UIKit

/// Tool-calling agent loop helpers: the model sees a screenshot, calls a tool,
/// the tool is executed against WebDriverAgent, and the next screenshot is fed back.
final class AgentBrain {

    static let maxSteps = 10

    static func tools() -> [[String: Any]] {
        func fn(_ name: String, _ desc: String, _ props: [String: Any], _ req: [String]) -> [String: Any] {
            [
                "type": "function",
                "function": [
                    "name": name,
                    "description": desc,
                    "parameters": ["type": "object", "properties": props, "required": req],
                ],
            ]
        }
        let n: [String: Any] = ["type": "number"]
        return [
            fn("tap", "点击屏幕上的一个点", ["x": n, "y": n], ["x", "y"]),
            fn("swipe", "从一点滑到另一点", ["x1": n, "y1": n, "x2": n, "y2": n, "duration": n], ["x1", "y1", "x2", "y2"]),
            fn("type_text", "在当前聚焦的输入框里打字", ["text": ["type": "string", "description": "要输入的文字"]], ["text"]),
            fn("press_button", "按系统按键：home 回桌面，volumeUp，volumeDown，lock", ["name": ["type": "string", "enum": ["home", "volumeUp", "volumeDown", "lock"]]], ["name"]),
            fn("open_app", "按 bundle id 打开一个 App（如 com.apple.mobilesafari、com.tencent.mm）", ["bundle_id": ["type": "string"]], ["bundle_id"]),
            fn("wait", "等待若干秒（页面加载）", ["seconds": ["type": "number"]], ["seconds"]),
            fn("done", "任务完成或需要用户接手时调用，然后结束", [:], []),
        ]
    }

    static func systemPrompt() -> String {
        """
        你是 Freefall 的全系统代理，运行在用户的 iPhone 上。你可以看到整块屏幕的截图，并直接点击、滑动、打字、打开 App —— 就像用户自己在操作手机一样。

        工作方式：
        1. 每一步都会给你一张「当前屏幕」截图。
        2. 需要操作时调用工具；可以一次调用多个工具（按顺序执行）。
        3. 每轮操作后系统会自动再给你一张新截图，你据此判断下一步。
        4. 完成后调用 done，并用一句话告诉用户你做了什么。如果遇到需要用户输入密码/验证码/确认支付，停下来用一句话说明原因并调用 done。

        坐标规则：截图是整块 iPhone 屏幕。工具坐标一律使用 0-1000 的归一化值：(0,0) 是屏幕左上角，(1000,1000) 是右下角。例如屏幕正中央是 (500,500)，右上角的按钮大概是 (800,120)。
        注意：先看截图里的 UI 元素位置再点击；不确定就先用 wait，或者滑动看更多内容；输入文字前先点输入框让它聚焦。
        每次只说一句简短的中文，不要输出代码或大段解释。
        """
    }

    /// One chat-completion round with tools. Returns `choices[0].message` as a dictionary.
    static func complete(config: LocalBrainConfig, messages: [[String: Any]]) async throws -> [String: Any] {
        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let u = URL(string: base + "/chat/completions") else { throw WDError.message("模型地址无效") }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.isEmpty {
            req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "tools": tools(),
            "tool_choice": "auto",
            "temperature": 0.2,
        ]
        // Some endpoints reject `tools` + stream defaults; keep it simple and non-streaming.
        _ = body
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if http >= 400 || obj["error"] != nil {
            let msg = ((obj["error"] as? [String: Any])?["message"] as? String) ?? "模型返回 HTTP \(http)"
            throw WDError.message(msg)
        }
        let choices = obj["choices"] as? [[String: Any]] ?? []
        guard let first = choices.first, let msg = first["message"] as? [String: Any] else {
            throw WDError.message("模型返回格式异常")
        }
        return msg
    }

    /// Execute one tool call from the model.
    static func execute(name: String, argsJSON: String, driver: ScreenDriver, screen: CGSize) async -> String {
        let dict = (try? JSONSerialization.jsonObject(with: Data(argsJSON.utf8))) as? [String: Any] ?? [:]
        func pt(_ kx: String, _ ky: String) -> (Double, Double) {
            let x = (dict[kx] as? Double) ?? 0
            let y = (dict[ky] as? Double) ?? 0
            return (x / 1000.0 * screen.width, y / 1000.0 * screen.height)
        }
        do {
            switch name {
            case "tap":
                let (x, y) = pt("x", "y")
                try await driver.tap(x: x, y: y)
                return "ok: tapped at (\(Int(x)), \(Int(y)))"
            case "swipe":
                let (x1, y1) = pt("x1", "y1")
                let (x2, y2) = pt("x2", "y2")
                let d = min(max((dict["duration"] as? Double) ?? 0.3, 0.1), 2.0)
                try await driver.swipe(x1: x1, y1: y1, x2: x2, y2: y2, duration: d)
                return "ok: swiped"
            case "type_text":
                let text = (dict["text"] as? String) ?? ""
                try await driver.typeText(text)
                return "ok: typed \(text.count) chars"
            case "press_button":
                let btn = (dict["name"] as? String) ?? "home"
                try await driver.pressButton(btn)
                return "ok: pressed \(btn)"
            case "open_app":
                let bid = (dict["bundle_id"] as? String) ?? ""
                try await driver.launchApp(bid)
                return "ok: launched \(bid)"
            case "wait":
                let secs = min(max((dict["seconds"] as? Double) ?? 1, 0.2), 5.0)
                try await Task.sleep(nanoseconds: UInt64(secs * 1_000_000_000))
                return "ok: waited \(secs)s"
            case "done":
                return "ok: done"
            default:
                return "error: unknown tool \(name)"
            }
        } catch {
            return "error: \(error.localizedDescription)"
        }
    }

    /// Screenshot PNG -> JPEG no larger than `maxSide` pixels.
    static func shrink(_ png: Data, maxSide: CGFloat = 1100, quality: CGFloat = 0.7) -> Data? {
        guard let img = UIImage(data: png) else { return nil }
        let w = img.size.width, h = img.size.height
        let k = min(1, maxSide / max(w, h))
        if k >= 1 { return img.jpegData(compressionQuality: quality) }
        let target = CGSize(width: w * k, height: h * k)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let out = UIGraphicsImageRenderer(size: target, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: target))
        }
        return out.jpegData(compressionQuality: quality)
    }
}
