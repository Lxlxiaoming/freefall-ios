import Foundation
import UIKit

protocol ScreenDriver {
    func screenshot() async throws -> Data
    func tap(x: Double, y: Double) async throws
    func typeText(_ text: String) async throws
    func swipe(x1: Double, y1: Double, x2: Double, y2: Double, duration: Double) async throws
    func pressButton(_ name: String) async throws
    func launchApp(_ bundleId: String) async throws
}

extension WDAClient: ScreenDriver {}

enum DriverError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

final class InProcessDriver: ScreenDriver {
    static let shared = InProcessDriver()
    private let queue = DispatchQueue(label: "freefall.inprocess", qos: .userInitiated)
    private var pk: PKInProcess { PKInProcess.shared() }

    func close() {
        queue.async { _ = self.pk.close() }
    }

    func prepare() async -> (ok: Bool, info: String) {
        await withCheckedContinuation { cont in
            self.queue.async {
                let d = self.pk.prepare() ?? [:]
                let ok = (d["ok"] as? Bool) ?? ((d["ok"] as? NSNumber)?.boolValue ?? false)
                var detail = (d["detail"] as? String) ?? ""
                if detail.isEmpty { detail = (d["code"] as? String) ?? "" }
                if !ok { _ = self.pk.close() }
                cont.resume(returning: (ok, ok ? "本机控制已就绪。可说「返回主屏幕」测试。" : "本机控制未就绪。请确认已开启开发者模式和 UI 自动化，且开发者镜像已挂载。\(detail)"))
            }
        }
    }

    func screenshot() async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            self.queue.async {
                var code: NSString?
                if let d = self.pk.screenshot(&code) {
                    cont.resume(returning: d)
                } else {
                    cont.resume(throwing: DriverError.message("screenshot failed: \(code as String? ?? "unknown")"))
                }
            }
        }
    }

    private func outcome(_ block: @escaping () -> PKOutcome) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.queue.async {
                let out = block()
                if out.delivery == .notSent {
                    cont.resume(throwing: DriverError.message(out.code ?? "input not sent"))
                } else {
                    cont.resume()
                }
            }
        }
    }

    func tap(x: Double, y: Double) async throws {
        let p = PKTouchPoint.at(CGPoint(x: x, y: y), offset: 0.05)
        try await outcome { self.pk.touch([[p]], timeout: 6.0) }
    }

    func swipe(x1: Double, y1: Double, x2: Double, y2: Double, duration: Double) async throws {
        let steps = 8
        let dur = max(0.15, min(duration, 2.0))
        var pts: [PKTouchPoint] = []
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let px = x1 + (x2 - x1) * t
            let py = y1 + (y2 - y1) * t
            pts.append(PKTouchPoint.at(CGPoint(x: px, y: py), offset: dur * t))
        }
        try await outcome { self.pk.touch([pts], timeout: dur + 6.0) }
    }

    func typeText(_ text: String) async throws {
        try await outcome { self.pk.type(text, timeout: 8.0) }
    }

    func pressButton(_ name: String) async throws {
        let lower = name.lowercased()
        let target: String
        switch lower {
        case "home": target = "home"
        case "lock": target = "lock"
        case "volumeup", "volume_up": target = "volumeUp"
        case "volumedown", "volume_down": target = "volumeDown"
        default: target = name
        }
        let err: String? = try await withCheckedThrowingContinuation { cont in
            self.queue.async {
                cont.resume(returning: self.pk.press(target))
            }
        }
        if let e = err { throw DriverError.message(e) }
    }

    func launchApp(_ bundleId: String) async throws {
        let err: String? = try await withCheckedThrowingContinuation { cont in
            self.queue.async {
                cont.resume(returning: self.pk.app(bundleId, action: "launch"))
            }
        }
        if let e = err { throw DriverError.message(e) }
    }
}
