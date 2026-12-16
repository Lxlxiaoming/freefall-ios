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
    var hostName: String = "Freefall"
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
    private var box: Unmanaged<CallbackBox>?
    var onEvent: ((RunnerStatusInfo) -> Void)?

    private final class CallbackBox {
        let deliver: (String) -> Void
        init(_ deliver: @escaping (String) -> Void) { self.deliver = deliver }
    }

    private static let cCallback: poki_event_cb = { ctx, ptr in
        guard let ctx = ctx, let ptr = ptr else { return }
        let box = Unmanaged<CallbackBox>.fromOpaque(ctx).takeUnretainedValue()
        box.deliver(String(cString: ptr))
    }

    func start(_ config: LauncherConfig) -> Bool {
        stopLauncher()
        let box = CallbackBox { [weak self] raw in
            let st = RunnerStatusInfo(raw: raw)
            DispatchQueue.main.async { self?.onEvent?(st) }
        }
        let retained = Unmanaged.passRetained(box)
        self.box = retained
        let cfg = config.jsonString()
        let h = cfg.withCString { cs in
            poki_launcher_new(cs, PokiLauncher.cCallback, retained.toOpaque())
        }
        guard let h = h else { return false }
        handle = h
        return poki_launcher_start(h) == 0
    }

    func restart() {
        if let h = handle { poki_launcher_restart(h) }
    }

    func stopLauncher() {
        if let h = handle {
            poki_launcher_stop(h)
            poki_launcher_free(h)
        }
        handle = nil
        if let b = box {
            b.release()
            box = nil
        }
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

final class PokiPairing {
    private var handle: OpaquePointer?
    private var box: Unmanaged<CallbackBox>?
    private var advertised: NetService?
    var onEvent: (([String: Any]) -> Void)?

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
        let instance = (d["instance"] as? String) ?? "Freefall"
        let port = Int32((d["port"] as? Int) ?? 0)
        advertised?.stop()
        let svc = NetService(domain: "local.", type: type + ".", name: instance, port: port)
        if let txt = d["txt"] as? [String: String], !txt.isEmpty {
            let data = NetService.data(fromTXTRecord: txt.mapValues { Data($0.utf8) })
            svc.setTXTRecord(data)
        }
        svc.publish()
        advertised = svc
    }

    func cancel() {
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

    deinit {
        cancel()
    }
}
