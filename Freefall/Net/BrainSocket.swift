import Foundation

/// WebSocket transport for a Freefall brain (`ws://host:8765/v1/session` or `wss://…`).
/// All callbacks fire on the main actor.
@MainActor
final class BrainSocket: NSObject {
    var onOpen: (() -> Void)?
    var onClosed: ((String) -> Void)?
    var onEnvelope: ((Envelope) -> Void)?
    var onMedia: ((MediaFrame) -> Void)?

    private var urlSession: URLSession?
    private var task: URLSessionWebSocketTask?
    private var loop: Task<Void, Never>?
    private var ping: Task<Void, Never>?
    private var closed = false

    func connect(url: URL, token: String) {
        close()
        closed = false
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
        urlSession = s
        let t = s.webSocketTask(with: req)
        t.maximumMessageSize = 16 * 1024 * 1024
        task = t
        t.resume()
    }

    func close() {
        closed = true
        loop?.cancel(); loop = nil
        ping?.cancel(); ping = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
    }

    func send(_ env: Envelope) {
        guard let t = task, let data = try? JSONEncoder().encode(env),
              let text = String(data: data, encoding: .utf8) else { return }
        t.send(.string(text)) { err in
            if let err { print("[freefall] send error:", err.localizedDescription) }
        }
    }

    func sendMedia(_ frame: MediaFrame) {
        guard let t = task else { return }
        t.send(.data(frame.encoded())) { err in
            if let err { print("[freefall] media send error:", err.localizedDescription) }
        }
    }

    private func startLoop(_ t: URLSessionWebSocketTask) {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await t.receive()
                    await MainActor.run { self?.handle(msg) }
                } catch {
                    let msg = error.localizedDescription
                    await MainActor.run {
                        guard let self, !self.closed else { return }
                        self.closed = true
                        self.onClosed?(msg)
                    }
                    return
                }
            }
        }
    }

    private func startPing(_ t: URLSessionWebSocketTask) {
        ping?.cancel()
        ping = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { return }
                t.sendPing { _ in }
            }
        }
    }

    private func handle(_ msg: URLSessionWebSocketTask.Message) {
        switch msg {
        case .string(let s):
            guard let d = s.data(using: .utf8) else { return }
            if let env = try? JSONDecoder().decode(Envelope.self, from: d) {
                onEnvelope?(env)
            }
        case .data(let d):
            if let f = try? MediaFrame.decode(d) {
                onMedia?(f)
            }
        @unknown default:
            break
        }
    }
}

extension BrainSocket: URLSessionWebSocketDelegate {
    nonisolated func urlSession(_ session: URLSession,
                                webSocketTask: URLSessionWebSocketTask,
                                didOpenWithProtocol proto: String?) {
        Task { @MainActor in
            self.onOpen?()
            self.startPing(webSocketTask)
            self.startLoop(webSocketTask)
        }
    }

    nonisolated func urlSession(_ session: URLSession,
                                webSocketTask: URLSessionWebSocketTask,
                                didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                                reason: Data?) {
        let why = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        Task { @MainActor in
            guard let self = self, !self.closed else { return }
            self.closed = true
            self.onClosed?("closed \(closeCode.rawValue) \(why)".trimmingCharacters(in: .whitespaces))
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let msg = error.localizedDescription
        Task { @MainActor in
            guard let self = self, !self.closed else { return }
            self.closed = true
            self.onClosed?(msg)
        }
    }
}
