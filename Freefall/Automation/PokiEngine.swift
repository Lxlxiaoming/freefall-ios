import Foundation

// MARK: - Launcher (Rust static lib, see native/launcher)

struct RunnerStatusInfo: Equatable {
    var state: String = "idle"
    var detail: String = ""
    var attempt: Int = 0
    var ios: String = ""
    var fix: String = ""
    var raw: String = ""

    var isRunning: Bool { state == "running" }
    var isFailed: Bool { state == "failed" }

    init(raw: String) {
        self.raw = raw
        let d = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
        state = d["state"] as? String ?? "idle"
        detail = (d["detail"] as? String) ?? ""
        attempt = (d["attempt"] as? Int) ?? 0
        ios = (d["ios"] as? String) ?? ""
        fix = (d["fix"] as? String) ?? ""
    }
}

struct LauncherConfig {
    var deviceAddress: String = "10.7.0.1"
    var pairingFile: String = ""
    var hostName: String = "Nova"
    var ddiDir: String = ""
    var runnerBundle: String? = nil
    var inProcess: Bool = true
    var wdaHost: String = "127.0.0.1"
    var wdaPort: Int = 8100

    func jsonString() -> String {
        var d: [String: Any] = [
            "device_address": deviceAddress,
            "pairing_file": pairingFile,
            "host_name": hostName,
            "ddi_dir": ddiDir,
            "wda_host": wdaHost,
            "wda_port": wdaPort,
            "in_process": inProcess,
        ]
        if let rb = runnerBundle { d["runner_bundle"] = rb }
        if let data = try? JSONSerialization.data(withJSONObject: d, options: []),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "{}"
    }
}

final class PokiLauncher {
    private var handle: OpaquePointer?
    private var monitor: Task<Void, Never>?
    var onEvent: ((RunnerStatusInfo) -> Void)?

    func start(_ config: LauncherConfig) -> Bool {
        stopLauncher()
        // Rust may still emit after stop returns. Observe status on the main queue so
        // no background callback can dereference a freed Swift object.
        let cfg = config.jsonString()
        let h = cfg.withCString { cs in
            poki_launcher_new(cs, { _, _ in }, nil)
        }
        guard let h = h else { return false }
        handle = h
        guard poki_launcher_start(h) == 0 else { stopLauncher(); return false }
        monitor = Task { @MainActor [weak self] in
            var previous: String?
            while !Task.isCancelled {
                if let raw = self?.statusJson(), raw != previous {
                    previous = raw
                    let status = RunnerStatusInfo(raw: raw)
                    if status.state != "idle" { self?.onEvent?(status) }
                    if status.isRunning && config.inProcess { return }
                }
                do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            }
        }
        return true
    }

    func restart() {
        if let h = handle { poki_launcher_restart(h) }
    }

    func stopLauncher() {
        monitor?.cancel()
        monitor = nil
        if let h = handle {
            poki_launcher_stop(h)
            poki_launcher_free(h)
        }
        handle = nil
    }

    func statusJson() -> String? {
        guard let h = handle, let c = poki_launcher_status(h) else { return nil }
        defer { poki_string_free(c) }
        return String(cString: c)
    }

    deinit {
        stopLauncher()
    }
}

// MARK: - Pairing (iOS 27 on-device pairing: advertise the pairable host + show the PIN)

final class PokiPairing: NSObject, NetServiceDelegate {
    private var handle: OpaquePointer?
    private var box: Unmanaged<CallbackBox>?
    private var advertised: NetService?
    private var publishRetries = 0
    var onEvent: (([String: Any]) -> Void)?
    var onLog: ((String) -> Void)?

    private final class CallbackBox {
        let deliver: (String) -> Void
        init(_ deliver: @escaping (String) -> Void) { self.deliver = deliver }
    }

    private static let cCallback: poki_event_cb = { ctx, ptr in
        guard let ctx = ctx, let ptr = ptr else { return }
        let box = Unmanaged<CallbackBox>.fromOpaque(ctx).takeUnretainedValue()
        box.deliver(String(cString: ptr))
    }

    func start(hostName: String, outPath: String, identityPath: String) -> Bool {
        cancel()
        let box = CallbackBox { [weak self] raw in
            let d = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
            DispatchQueue.main.async {
                self?.handleEvent(d)
                self?.onEvent?(d)
            }
        }
        let retained = Unmanaged.passRetained(box)
        self.box = retained
        let cfg: [String: Any] = ["host_name": hostName, "out_path": outPath, "identity_path": identityPath]
        let json = (try? JSONSerialization.data(withJSONObject: cfg)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let h = json.withCString { cs in
            poki_pair_start(cs, PokiPairing.cCallback, retained.toOpaque())
        }
        guard let h = h else { return false }
        handle = h
        return true
    }

    private func handleEvent(_ d: [String: Any]) {
        guard (d["event"] as? String) == "advertise" else { return }
        let type = (d["service_type"] as? String) ?? "_remotepairing-pairable-host._tcp"
        let instance = (d["instance"] as? String) ?? "Nova"
        let port = Int32((d["port"] as? Int) ?? 0)
        advertised?.stop()
        let svc = NetService(domain: "local.", type: type + ".", name: instance, port: port)
        if let txt = d["txt"] as? [String: Any], !txt.isEmpty {
            let data = NetService.data(fromTXTRecord: txt.mapValues { Data(String(describing: $0).utf8) })
            svc.setTXTRecord(data)
        }
        svc.delegate = self
        publishRetries = 0
        svc.publish()
        advertised = svc
        onLog?("广播 Bonjour: \(instance) \(type) 端口 \(port)")
    }

    func cancel() {
        publishRetries = 99
        advertised?.stop()
        advertised = nil
        if let h = handle {
            poki_pair_cancel(h)
        }
        handle = nil
        if let b = box {
            b.release()
            box = nil
        }
    }

    func netServiceDidPublish(_ sender: NetService) {
        publishRetries = 0
        onLog?("Bonjour 已发布：\(sender.name)")
        onEvent?(["event": "published"])
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        let code = errorDict["NSNetServicesErrorCode"]?.intValue ?? 0
        // Policy denied / no auth: usually the Local Network prompt is pending or was denied.
        // Keep retrying a while so tapping “Allow” on the prompt brings the service up without
        // the user having to re-tap the pairing button.
        if code == -72008 || code == -65555 || code == -65554 {
            if publishRetries < 20 {
                publishRetries += 1
                if publishRetries == 1 {
                    onLog?("等待「本地网络」授权…（若弹出提示请点允许）")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak sender] in
                    guard let self = self, let sender = sender, self.publishRetries < 21 else { return }
                    sender.publish()
                }
                return
            }
            let hint = "本地网络权限被拒绝：请到 设置 → 隐私与安全性 → 本地网络 → 打开 Freefall 的开关，然后重新点配对"
            onLog?("Bonjour 发布失败：" + hint)
            onEvent?(["event": "failed", "detail": hint])
            return
        }
        let hint: String
        switch code {
        case -72001: hint = "名称冲突"
        case -72003: hint = "无法分配端口"
        default: hint = "错误码 \(code)"
        }
        onLog?("Bonjour 发布失败：" + hint)
        onEvent?(["event": "failed", "detail": "Bonjour 发布失败：" + hint])
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        onLog?("Bonjour 解析失败")
    }

    deinit {
        cancel()
    }
}
