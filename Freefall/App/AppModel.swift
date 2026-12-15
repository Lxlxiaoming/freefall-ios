import Foundation
import UIKit
import Combine
import AVFoundation

struct FeedItem: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, guide, system }
    let id = UUID()
    var kind: Kind
    var text: String
    var time = Date()
}

struct ConfirmPrompt: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
}

struct TaskInfo: Equatable {
    var title: String
    var state: String
    var notes: String
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable { case offline, connecting, ready, failed(String) }

    // Settings
    @Published var urlText: String { didSet { UserDefaults.standard.set(urlText, forKey: "ff.url") } }
    @Published var tokenText: String { didSet { UserDefaults.standard.set(tokenText, forKey: "ff.token") } }
    @Published var ttsOn: Bool { didSet { UserDefaults.standard.set(ttsOn, forKey: "ff.tts") } }
    @Published var shareScreen: Bool = false {
        didSet { if shareScreen != oldValue { Task { await toggleScreen(shareScreen) } } }
    }

    // Connection
    @Published var phase: Phase = .offline
    @Published var brainName: String = ""
    @Published var brainModel: String = ""
    @Published var modeName: String = "guide"

    // Conversation
    @Published var feed: [FeedItem] = []
    @Published var liveUser: String = ""
    @Published var liveAgent: String = ""
    @Published var liveActive: Bool = false
    @Published var task: TaskInfo?
    @Published var confirm: ConfirmPrompt?
    @Published var overlayNotice: String = ""
    @Published var guideSteps: [String] = []
    @Published var ink = InkScene()
    @Published var inkTick: Int = 0

    // Input
    @Published var draft: String = ""
    @Published var micOn: Bool = false
    @Published var micLevel: Float = 0
    @Published var lastError: String = ""

    // In-app brain (local mode)
    @Published var brainMode: String { didSet { UserDefaults.standard.set(brainMode, forKey: "ff.brainMode") } }
    @Published var llmBaseURL: String { didSet { UserDefaults.standard.set(llmBaseURL, forKey: "ff.llm.url") } }
    @Published var llmModel: String { didSet { UserDefaults.standard.set(llmModel, forKey: "ff.llm.model") } }
    @Published var llmKey: String { didSet { UserDefaults.standard.set(llmKey, forKey: "ff.llm.key") } }
    @Published var localBusy: Bool = false
    private var localHistory: [LocalTurn] = []

    // Screen preview
    @Published var preview: UIImage?
    @Published var previewAspect: CGSize = CGSize(width: 390, height: 844)

    private let socket = BrainSocket()
    private let mic = MicCapture()
    private let voice = VoicePlayer()
    private let screenFeed = ScreenFeed()
    private let speaker = AVSpeechSynthesizer()
    private let displaySize: CGSize = UIScreen.main.bounds.size
    private var frameSeq: UInt32 = 0
    private var audioSeq: UInt32 = 0
    private var sessionId: String = ""
    private var lastVoiceOut = Date.distantPast
    private var inkCreated = Date()
    private var inkTimer: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        urlText = d.string(forKey: "ff.url") ?? "ws://127.0.0.1:8765/v1/session"
        tokenText = d.string(forKey: "ff.token") ?? ""
        ttsOn = d.object(forKey: "ff.tts") == nil ? true : d.bool(forKey: "ff.tts")
        brainMode = d.string(forKey: "ff.brainMode") ?? "remote"
        llmBaseURL = d.string(forKey: "ff.llm.url") ?? "https://api.openai.com/v1"
        llmModel = d.string(forKey: "ff.llm.model") ?? "gpt-4o-mini"
        llmKey = d.string(forKey: "ff.llm.key") ?? ""

        socket.onOpen = { [weak self] in self?.didOpen() }
        socket.onClosed = { [weak self] why in self?.didClose(why) }
        socket.onEnvelope = { [weak self] env in self?.handle(env) }
        socket.onMedia = { [weak self] frame in self?.handleMedia(frame) }

        mic.onFrame = { [weak self] pcm in self?.onMicFrame(pcm) }
        mic.onLevel = { [weak self] lvl in self?.micLevel = lvl }
        screenFeed.onFrame = { [weak self] jpeg, size in self?.onScreenFrame(jpeg, size) }
    }

    // MARK: - Connection

    func connect() {
        if brainMode == "local" {
            lastError = ""
            disconnect()
            phase = .ready
            brainName = "本机 Brain"
            brainModel = llmModel
            modeName = "guide"
            return
        }
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            phase = .failed("无效的 Brain 地址")
            return
        }
        lastError = ""
        phase = .connecting
        socket.connect(url: url, token: tokenText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func disconnect() {
        if mic.running { mic.stop() }
        micOn = false
        socket.close()
        localBusy = false
        phase = .offline
    }

    private func didOpen() {
        phase = .ready
        let display: JSONValue = [
            "id": 0,
            "width_pt": .number(Double(displaySize.width)),
            "height_pt": .number(Double(displaySize.height)),
            "scale": .number(Double(UIScreen.main.scale)),
            "origin": [0, 0],
        ]
        let data: JSONValue = [
            "client": "freefall-ios/1.0.1",
            "mode": .string(modeName),
            "modes": ["guide"],
            "capture": "screen",
            "confirmations": true,
            "capabilities": ["live", "voice.out", "draw"],
            "displays": [display],
        ]
        send("session.create", data)
    }

    private func didClose(_ why: String) {
        if case .ready = phase { phase = .offline }
        if case .connecting = phase { phase = .failed(why) }
        if mic.running { mic.stop() }
        micOn = false
    }

    private func send(_ type: String, _ data: JSONValue = [:]) {
        var env = Envelope(type: type, data: data)
        env.session = sessionId.isEmpty ? nil : sessionId
        socket.send(env)
    }

    // MARK: - Text & live voice

    func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        feed.append(FeedItem(kind: .user, text: text))
        if brainMode == "local" {
            askLocal(text)
            return
        }
        send("input.text.append", ["text": .string(text)])
    }

    // MARK: - In-app brain

    private func askLocal(_ text: String) {
        guard !localBusy else { lastError = "上一条还在生成，稍等…"; return }
        let cfg = LocalBrainConfig(baseURL: llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                                   model: llmModel.trimmingCharacters(in: .whitespacesAndNewlines),
                                   apiKey: llmKey.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !cfg.baseURL.isEmpty, !cfg.model.isEmpty else {
            lastError = "请先在设置里填写本机 Brain 的接口地址和模型"
            return
        }
        localBusy = true
        lastError = ""
        let img = preview?.jpegData(compressionQuality: 0.72)
        let canvas = previewAspect
        let hist = localHistory
        Task { @MainActor in
            do {
                let reply = try await LocalBrain.shared.chat(config: cfg, history: hist, userText: text, image: img, canvas: canvas)
                localBusy = false
                localHistory.append(LocalTurn(role: "user", text: text))
                if !reply.say.isEmpty {
                    localHistory.append(LocalTurn(role: "assistant", text: reply.say))
                }
                if localHistory.count > 24 { localHistory.removeFirst(localHistory.count - 24) }
                if !reply.say.isEmpty {
                    feed.append(FeedItem(kind: .assistant, text: reply.say))
                    speak(reply.say)
                }
                if !reply.draw.isEmpty { applyLocalDraw(reply.draw) }
            } catch {
                localBusy = false
                lastError = "本机 Brain 出错：\(error.localizedDescription)"
                feed.append(FeedItem(kind: .system, text: lastError))
            }
        }
    }

    private func applyLocalDraw(_ lines: [String]) {
        ink.shapes.removeAll()
        inkCreated = Date()
        var acted: [String] = []
        for line in lines {
            if InkParser.apply(line, to: &ink) {
                acted.append(line)
                guideSteps.append(line)
            }
        }
        bumpInk()
        overlayNotice = acted.isEmpty ? "" : "标注 \(acted.count)"
    }

    func toggleMic() {
        if brainMode == "local" {
            lastError = "本机模式请用文字输入（键盘上的听写键可用）"
            return
        }
        if mic.running {
            stopLive()
        } else {
            startLive()
        }
    }

    func startLive() {
        guard case .ready = phase else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try AVAudioSession.sharedInstance().setActive(true)
            try mic.start()
            micOn = true
            liveActive = true
            liveUser = ""
            liveAgent = ""
            send("live.start", [:])
        } catch {
            lastError = "麦克风不可用：\(error.localizedDescription)"
        }
    }

    func stopLive() {
        if mic.running { mic.stop() }
        micOn = false
        micLevel = 0
        if liveActive {
            send("live.stop", [:])
        }
        flushLiveTranscript()
    }

    private func flushLiveTranscript() {
        liveActive = false
        if !liveUser.isEmpty { feed.append(FeedItem(kind: .user, text: liveUser)) }
        if !liveAgent.isEmpty { feed.append(FeedItem(kind: .assistant, text: liveAgent)) }
        liveUser = ""
        liveAgent = ""
    }

    private func onMicFrame(_ pcm: Data) {
        guard mic.running else { return }
        audioSeq &+= 1
        let frame = MediaFrame(kind: .pcm16, ts: Date().timeIntervalSince1970, seq: audioSeq, payload: pcm)
        socket.sendMedia(frame)
    }

    func replyConfirm(_ allow: Bool) {
        guard let c = confirm else { return }
        confirm = nil
        send("confirm.reply", ["confirm_id": .string(c.id), "approved": .bool(allow)])
        feed.append(FeedItem(kind: .system, text: allow ? "已批准：\(c.title)" : "已拒绝：\(c.title)"))
    }

    // MARK: - Screen share

    private func toggleScreen(_ on: Bool) async {
        if on {
            do {
                try await screenFeed.start()
            } catch {
                shareScreen = false
                lastError = "屏幕录制不可用：\(error.localizedDescription)"
            }
        } else {
            await screenFeed.stop()
        }
    }

    private func onScreenFrame(_ jpeg: Data, _ size: CGSize) {
        guard case .ready = phase else { return }
        frameSeq &+= 1
        let ts = Date().timeIntervalSince1970
        let frame = MediaFrame(kind: .jpeg, ts: ts, seq: frameSeq, payload: jpeg)
        socket.sendMedia(frame)
        send("media.frame.meta", [
            "display": 0,
            "width": .number(Double(size.width)),
            "height": .number(Double(size.height)),
            "scale": 1,
            "seq": .number(Double(frameSeq)),
        ])
        preview = UIImage(data: jpeg)
        previewAspect = size
    }

    // MARK: - Incoming envelopes

    private func handle(_ env: Envelope) {
        let d = env.data
        switch env.type {
        case "session.created":
            if let s = d["session"]?.string { sessionId = s }
            brainName = d["brain"]?.string ?? d["name"]?.string ?? "Freefall Brain"
            brainModel = d["decider"]?.string ?? d["model"]?.string ?? ""
        case "say":
            if let text = d["text"]?.string, !text.isEmpty {
                feed.append(FeedItem(kind: .assistant, text: text))
                if ttsOn && Date().timeIntervalSince(lastVoiceOut) > 1.2 { speak(text) }
            }
        case "live.state":
            liveActive = d["on"]?.bool ?? false
        case "live.transcript":
            let role = d["role"]?.string ?? ""
            let text = d["text"]?.string ?? ""
            let final = d["final"]?.bool ?? false
            if role == "user" { liveUser = text } else { liveAgent = text }
            if final { flushAnswered(role: role) }
        case "live.activity":
            if let active = d["active"]?.bool {
                overlayNotice = active ? "在听…" : ""
            }
        case "task.updated":
            let title = d["title"]?.string ?? ""
            let state = d["state"]?.string ?? ""
            let notes = d["notes"]?.string ?? ""
            if title.isEmpty && state.isEmpty && notes.isEmpty {
                task = nil
            } else {
                task = TaskInfo(title: title, state: state, notes: notes)
            }
        case "confirm.request":
            confirm = ConfirmPrompt(
                id: d["confirm_id"]?.string ?? d["id"]?.string ?? "",
                title: d["summary"]?.string ?? d["title"]?.string ?? "需要确认",
                detail: d["detail"]?.string ?? ""
            )
        case "computer.commands":
            handleCommands(d)
        case "ink.draw":
            if let shape = d["shape"]?.string {
                let params = d["params"] ?? [:]
                let line = "\(shape) " + (params.object ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.string ?? "")" }.joined(separator: " ")
                if InkParser.apply(line, to: &ink) { bumpInk() }
            }
        case "error":
            let msg = d["message"]?.string ?? d["error"]?.string ?? "Brain 报错"
            lastError = msg
            feed.append(FeedItem(kind: .system, text: "⚠︎ \(msg)"))
        default:
            break
        }
    }

    private func flushAnswered(role: String) {
        // Keep live bubbles until live ends; nothing to flush per-turn.
        _ = role
    }

    private func handleCommands(_ data: JSONValue) {
        guard let cmds = data["cmds"]?.array, !cmds.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        var results: [JSONValue] = []
        var drawHit = false
        var acted: [String] = []
        for c in cmds {
            let cmdId = c["cmd_id"]?.string ?? ""
            let line = c["line"]?.string ?? ""
                        if InkParser.apply(line, to: &ink) {
                results.append([
                    "cmd_id": .string(cmdId), "ok": true, "at": .number(now),
                    "observed": ["via": "overlay", "at": .number(now)],
                ])
                drawHit = true
                guideSteps.append(line)
            } else {
                results.append([
                    "cmd_id": .string(cmdId), "ok": false, "at": .number(now),
                    "error": .string("guide_only: iOS 客户端不会注入系统输入"),
                ])
                acted.append(line)
                guideSteps.append(line)
            }
        }
        if drawHit { bumpInk() }
        send("computer.command.results", ["results": .array(results)])
        _ = acted
    }

    private func bumpInk() {
        inkCreated = Date()
        inkTick &+= 1
        inkTimer?.cancel()
        inkTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 14_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.ink = InkScene()
            self.inkTick &+= 1
        }
    }
    private func handleMedia(_ frame: MediaFrame) {
        switch frame.kind {
        case .jpeg:
            if let img = UIImage(data: frame.payload) {
                preview = img
                previewAspect = CGSize(width: max(img.size.width, 1), height: max(img.size.height, 1))
            }
        case .pcm16:
            lastVoiceOut = Date()
            voice.play(frame.payload)
        case .voice:
            lastVoiceOut = Date()
            voice.play(frame.payload)
        default:
            break
        }
    }

    private func speak(_ text: String) {
        guard ttsOn, !text.isEmpty else { return }
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if speaker.isSpeaking { speaker.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: s)
        u.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        u.rate = 0.52
        speaker.speak(u)
    }

    func clearFeed() {
        feed.removeAll()
        liveUser = ""
        liveAgent = ""
        overlayNotice = ""
        guideSteps.removeAll()
        ink.shapes.removeAll()
        bumpInk()
    }

    func replay(_ item: FeedItem) {
        speak(item.text)
    }
}
