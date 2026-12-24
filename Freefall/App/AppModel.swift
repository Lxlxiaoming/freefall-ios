import Foundation
import UIKit
import Combine
import AVFoundation
import UserNotifications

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
    @Published var llmBaseURL: String {
        didSet {
            UserDefaults.standard.set(llmBaseURL, forKey: "ff.llm.url")
            if ModelKeyStore.origin(oldValue) != ModelKeyStore.origin(llmBaseURL) {
                cancelAgent()
                localHistory.removeAll()
                llmKey = ""
                keyChanged = false
                loadModelKey()
            }
        }
    }
    @Published var llmModel: String { didSet { UserDefaults.standard.set(llmModel, forKey: "ff.llm.model") } }
    @Published var llmKey = "" { didSet { keyChanged = true } }
    private var keyChanged = false
    @Published private(set) var keyWarning = ""
    var usesOpenAI: Bool { ModelKeyStore.origin(llmBaseURL) == "https://api.openai.com" }
    var missingOpenAIKey: Bool { usesOpenAI && llmKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    @Published var localBusy: Bool = false
    @Published private(set) var agentTask: Task<Void, Never>?
    private var sessionID = UUID()
    private var authorizing = false
    private var localHistory: [LocalTurn] = []

    // Setup wizard + system automation (Poki-style)
    @Published var setupDone: Bool { didSet { UserDefaults.standard.set(setupDone, forKey: "ff.setupDone") } }
    @Published var wdaBase: String {
        didSet {
            UserDefaults.standard.set(wdaBase, forKey: "ff.wda.url")
            if oldValue != wdaBase { disconnectWDA() }
        }
    }
    private var probe: Task<Void, Never>?
    private var preparing: Task<Void, Never>?
    private var wantsWDA = false
    let support = AutomationSupport.current
    @Published var wdaOnline: Bool = false
    @Published var inProcessReady: Bool = false
    var automationReady: Bool { brainMode == "local" && (inProcessReady || wdaOnline) }
    @Published var preferRunner = false
    var usesInProcess: Bool { support.supportsInProcess && !(support.usesRemotePairingFile && preferRunner) }
    var launcherActive: Bool { launcherState != "idle" }
    var hasPairing: Bool { FileManager.default.fileExists(atPath: pairingFileURL.path) }
    @Published var choosingPairing = false
    @Published private(set) var importingPairing = false
    @Published private(set) var pairingNotice = ""
    var activeWDA: String { launcherActive && !usesInProcess ? WDAClient.loopback : wdaBase }
    @Published var wdaInfo: String = ""
    @Published var speechOn: Bool = false
    @Published var speechPartial: String = ""
    @Published var keepAliveOn: Bool {
        didSet {
            UserDefaults.standard.set(keepAliveOn, forKey: "ff.keepAlive")
            if keepAliveOn != oldValue {
                if keepAliveOn { KeepAlive.shared.start() } else { KeepAlive.shared.stop() }
            }
        }
    }
    private let speech = SpeechInput()

    /// Brand-new pairing identity (host_name / Bonjour name / pairing-file UUID namespace).
    static let pairingIdentity = "Nova"
    private static let pairingIdentityKey = "ff.pairingIdentity"

    // On-device automation launcher (port of Poki's Rust launcher)
    @Published var launcherState: String = "idle"
    @Published var launcherDetail: String = ""
    @Published var pairingOn: Bool = false
    @Published var pairingPIN: String = ""
    @Published var pairingLog: String = ""
    @Published var pairingStep: String = ""
    private let launcher = PokiLauncher()
    private let pairer = PokiPairing()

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
        brainMode = d.string(forKey: "ff.brainMode") ?? (AutomationSupport.current.usesRemotePairingFile ? "local" : "remote")
        llmBaseURL = d.string(forKey: "ff.llm.url") ?? "https://api.openai.com/v1"
        llmModel = d.string(forKey: "ff.llm.model") ?? "gpt-5.4-mini"
        setupDone = d.bool(forKey: "ff.setupDone")
        wdaBase = d.string(forKey: "ff.wda.url") ?? WDAClient.loopback
        keepAliveOn = d.bool(forKey: "ff.keepAlive")
        if let old = d.string(forKey: "ff.llm.key"), !old.isEmpty {
            llmKey = old
            keyChanged = true
            saveModelKey()
        } else {
            loadModelKey()
        }
        d.removeObject(forKey: "ff.llm.key")
        speech.onPartial = { [weak self] t in self?.speechPartial = t }
        speech.onRunning = { [weak self] on in
            self?.speechOn = on
            if !on { self?.speechPartial = "" }
        }
        speech.onError = { [weak self] message in self?.report(message) }
        speech.onFinal = { [weak self] text in
            guard let self, self.brainMode == "local" else { return }
            self.feed.append(FeedItem(kind: .user, text: text))
            self.submitLocal(text)
        }
        if keepAliveOn { KeepAlive.shared.start() }
        // Identity changed: drop pairing data produced under the old host name.
        if support.supportsOnDevicePairing,
           UserDefaults.standard.string(forKey: Self.pairingIdentityKey) != Self.pairingIdentity {
            try? FileManager.default.removeItem(at: pairingFileURL)
            try? FileManager.default.removeItem(at: docsDir.appendingPathComponent("pairing-host.key"))
            UserDefaults.standard.set(Self.pairingIdentity, forKey: Self.pairingIdentityKey)
        }

        socket.onOpen = { [weak self] in self?.didOpen() }
        socket.onClosed = { [weak self] why in self?.didClose(why) }
        socket.onEnvelope = { [weak self] env in self?.handle(env) }
        socket.onMedia = { [weak self] frame in self?.handleMedia(frame) }

        mic.onFrame = { [weak self] pcm in self?.onMicFrame(pcm) }
        mic.onLevel = { [weak self] lvl in self?.micLevel = lvl }
        screenFeed.onFrame = { [weak self] jpeg, size in self?.onScreenFrame(jpeg, size) }
    }

    // MARK: - Connection

    private func loadModelKey() {
        keyWarning = ""
        guard ModelKeyStore.origin(llmBaseURL) != nil else { return }
        do {
            llmKey = try ModelKeyStore.load(for: llmBaseURL)
            keyChanged = false
        } catch { keyWarning = error.localizedDescription }
    }

    func saveModelKey() {
        guard keyChanged else { return }
        do {
            try ModelKeyStore.save(llmKey.trimmingCharacters(in: .whitespacesAndNewlines), for: llmBaseURL)
            keyChanged = false
            keyWarning = ""
        } catch {
            keyWarning = "密钥未保存，只能在本次会话使用。\(error.localizedDescription)"
        }
    }

    private func report(_ message: String) {
        lastError = message
        feed.append(FeedItem(kind: .system, text: message))
    }

    func connect() {
        if brainMode == "local" {
            lastError = ""
            saveModelKey()
            disconnect()
            phase = .ready
            brainName = "本机 Brain"
            brainModel = llmModel
            modeName = "guide"
            if !support.usesRemotePairingFile || wantsWDA { checkWDA() }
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
        speech.stop()
        cancelAgent()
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
        guard !text.isEmpty, !localBusy, !speechOn else { return }
        draft = ""
        feed.append(FeedItem(kind: .user, text: text))
        if brainMode == "local" {
            submitLocal(text)
            return
        }
        send("input.text.append", ["text": .string(text)])
    }

    // MARK: - In-app brain

    private func submitLocal(_ text: String) {
        guard !localBusy else { report("上一条任务还在执行，请稍后再试。"); return }
        if let command = LocalCommand(text) {
            guard automationReady else {
                report("已收到指令。当前为 GUIDE，请先在「设置 → 系统自动化」启用控制。测试返回主屏幕无需 API Key。")
                return
            }
            runDirect(command)
            return
        }
        let address = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ModelKeyStore.origin(address) != nil, !address.contains("?"), !address.contains("#"),
              !llmModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            report("请在设置里检查模型接口地址与模型名。")
            return
        }
        guard !missingOpenAIKey else {
            report("已收到文字。请在「设置 → 本机 Brain 模型」填写 OpenAI API Key 后重试。")
            return
        }
        if automationReady { runAgent(text) } else { askLocal(text) }
    }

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
        agentTask = Task { @MainActor in
            defer {
                if !Task.isCancelled { localBusy = false; agentTask = nil }
            }
            do {
                let reply = try await LocalBrain.shared.chat(config: cfg, history: hist, userText: text, image: img, canvas: canvas)
                try Task.checkCancellation()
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
                guard !Task.isCancelled else { return }
                report("本机 Brain 出错。\(cfg.safeError(error))")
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
            if speech.running {
                speech.submit()
            } else {
                guard !localBusy else { return }
                if speaker.isSpeaking { speaker.stopSpeaking(at: .immediate) }
                lastError = ""
                speechPartial = ""
                speech.start()
            }
            return
        }
        if mic.running {
            stopLive()
        } else {
            startLive()
        }
    }

    func cancelSpeech() { speech.stop() }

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


    // MARK: - System automation (WDA-driven agent loop)

    func disconnectWDA() {
        cancelAgent()
        wantsWDA = false
        probe?.cancel()
        probe = nil
        wdaOnline = false
        wdaInfo = ""
    }

    func checkWDA() {
        wantsWDA = true
        probe?.cancel()
        wdaOnline = false
        wdaInfo = "正在检测 WDA…"
        let base = activeWDA
        probe = Task { @MainActor in
            let result = await WDAClient(baseURL: base).status()
            guard !Task.isCancelled, base == self.activeWDA else { return }
            self.wdaOnline = result.ok
            self.wdaInfo = result.info
        }
    }

    private var docsDir: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    var pairingFileURL: URL {
        guard support.usesRemotePairingFile else { return docsDir.appendingPathComponent("pairing.plist") }
        return URL.applicationSupportDirectory
            .appendingPathComponent("FreefallPairing", isDirectory: true)
            .appendingPathComponent("record.plist", isDirectory: false)
    }
    var ddiDirURL: URL { URL.cachesDirectory.appendingPathComponent("FreefallDDI") }

    func choosePairing() {
        pairingNotice = "尚未收到所选文件。若已选完仍看到这行字，请改用「从 Freefall 文稿直接导入」。"
        choosingPairing = true
    }

    func pairingSelectionFailed(_ error: Error) {
        pairingNotice = RemotePairingRecord.Failure("未能取得所选文件，请尝试直接导入", error).message
    }

    func importUSBPairing() {
        importPairing(from: RemotePairingRecord.inbox(in: docsDir), direct: true)
    }

    func importPairing(from url: URL, direct: Bool = false) {
        guard support.usesRemotePairingFile, brainMode == "local" else {
            pairingNotice = "当前模式不支持导入配对文件。"
            return
        }
        guard !importingPairing, !launcherActive, !wdaOnline else {
            pairingNotice = "请等导入完成或停止本机控制后再试。"
            return
        }
        guard !hasPairing else {
            pairingNotice = "本机已有配对记录，未覆盖。"
            return
        }
        let destination = pairingFileURL
        importingPairing = true
        pairingNotice = direct ? "正在读取 Freefall 文稿…" : "正在读取所选文件…"
        Task { @MainActor in
            defer { importingPairing = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    let bytes: Data
                    if direct {
                        bytes = try RemotePairingRecord.readLocal(url)
                    } else {
                        bytes = try RemotePairingRecord.readSelection(url)
                    }
                    try RemotePairingRecord.store(bytes, at: destination)
                }.value
                pairingNotice = "配对记录已保存并读回校验。启动本机控制后才会验证设备配对。"
            } catch let error as RemotePairingRecord.Failure {
                pairingNotice = error.message
            } catch {
                pairingNotice = RemotePairingRecord.Failure("导入失败", error).message
            }
        }
    }

    func removeImportedPairing() {
        guard support.usesRemotePairingFile, !launcherActive, !importingPairing else { return }
        do {
            try FileManager.default.removeItem(at: pairingFileURL)
            pairingNotice = "已移除本机配对副本，原文件仍保留。"
        } catch {
            pairingNotice = "无法移除本机记录，请重试。"
        }
    }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    private func logPair(_ line: String) {
        pairingLog = line
    }

    func beginPairing() {
        guard support.supportsOnDevicePairing else { wdaInfo = "此系统需从电脑导入远程配对记录。"; return }
        pairingPIN = ""
        pairingOn = true
        pairingStep = "starting"
        pairingLog = "正在启动配对服务…"
        wdaInfo = "正在广播配对服务…"
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        // keep the app alive while the owner is in Settings
        KeepAlive.shared.start()
        pairer.onLog = { [weak self] line in
            DispatchQueue.main.async { self?.logPair(line) }
        }
        pairer.onEvent = { [weak self] d in
            guard let self = self else { return }
            let ev = d["event"] as? String ?? ""
            switch ev {
            case "advertise":
                let inst = d["instance"] as? String ?? Self.pairingIdentity
                let txt = d["txt"] as? [String: Any] ?? [:]
                let advertisedName = (txt["name"] as? String) ?? "?"
                self.logPair("广播中：name=" + advertisedName + "，instance=" + inst.prefix(8) + "…，等待系统配对…")
                self.pairingStep = "waiting"
                self.notify("Freefall 已开始广播", "去 设置 → 隐私与安全性 → 开发者模式 → 与 \(Self.pairingIdentity) 配对，然后输入 PIN")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    if let u = URL(string: "App-prefs:") { UIApplication.shared.open(u) }
                }
            case "pin":
                self.pairingPIN = d["pin"] as? String ?? ""
                self.pairingStep = "pin"
                let pin = self.pairingPIN
                self.logPair("系统已发起配对，PIN：" + pin)
                self.wdaInfo = "已发起配对：去 设置 → 隐私与安全性 → 开发者模式 → 与 \(Self.pairingIdentity) 配对，输入 PIN"
                self.notify("配对 PIN：" + pin, "在 设置 → 隐私与安全性 → 开发者模式 → 与 \(Self.pairingIdentity) 配对 里输入")
            case "paired":
                self.pairingOn = false
                self.pairingPIN = ""
                self.pairingStep = "paired"
                self.logPair("配对成功 · " + self.describePairingFile())
                self.wdaInfo = "配对成功，配对文件已保存"
                self.notify("配对成功", "现在可以回到 Freefall 点「② 启动自动化服务」")
                if !self.keepAliveOn { KeepAlive.shared.stop() }
            case "failed", "error":
                self.pairingOn = false
                self.pairingPIN = ""
                self.pairingStep = "failed"
                let msg = (d["detail"] as? String) ?? (d["message"] as? String) ?? "未知错误"
                self.logPair("配对失败：" + msg)
                self.wdaInfo = "配对失败：" + msg
                if !self.keepAliveOn { KeepAlive.shared.stop() }
            default:
                break
            }
        }
        let ok = pairer.start(hostName: Self.pairingIdentity, outPath: pairingFileURL.path,
                              identityPath: docsDir.appendingPathComponent("pairing-host.key").path)
        if !ok { pairingOn = false; pairingStep = "failed"; wdaInfo = "配对服务启动失败" }
    }

    func cancelPairing() {
        pairer.cancel()
        pairingOn = false
        pairingPIN = ""
        pairingStep = ""
        if !keepAliveOn { KeepAlive.shared.stop() }
    }

    func resetPairingData() {
        pairer.cancel()
        pairingOn = false
        pairingPIN = ""
        pairingStep = ""
        let fm = FileManager.default
        try? fm.removeItem(at: pairingFileURL)
        try? fm.removeItem(at: docsDir.appendingPathComponent("pairing-host.key"))
        wdaInfo = "已清除本机配对文件和身份密钥，请重新配对"
        logPair("已清除配对数据")
    }

    func describePairingFile() -> String {
        guard let d = NSDictionary(contentsOf: pairingFileURL) as? [String: Any] else { return "无配对文件" }
        let host = d["sending_host"] as? String ?? "?"
        let ident = d["identifier"] as? String ?? "?"
        let model = d["model"] as? String ?? "?"
        return "配对文件 sending_host=\(host) model=\(model) id=\(ident.prefix(8))…"
    }

    func openSettingsApp() {
        if let u = URL(string: "App-prefs:") { UIApplication.shared.open(u) }
    }

    func openAppSettingsPage() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    func startAutomationLauncher() {
        guard brainMode == "local", !launcherActive, !localBusy, !importingPairing else { return }
        guard hasPairing else {
            wdaInfo = support.supportsOnDevicePairing ? "请先配对这台 iPhone。" : "请导入远程配对文件，或直接连接已运行的 WDA。"
            return
        }
        disconnectWDA()
        launcherState = "preparing"
        launcherDetail = ""
        launcher.onEvent = { [weak self] st in
            guard let self, self.launcherActive else { return }
            self.launcherState = st.state
            self.launcherDetail = st.detail
            if st.isRunning {
                if self.usesInProcess { self.prepareInProcess() } else { self.checkWDA() }
            } else if !self.usesInProcess {
                self.disconnectWDA()
                self.wdaInfo = st.fix.isEmpty ? "正在启动本机 Runner…" : st.fix
            } else {
                self.wdaInfo = !st.fix.isEmpty ? st.fix : (st.isFailed ? "启动失败，请检查配对和本地回环。" : "正在连接设备并挂载镜像…")
            }
        }
        preparing = Task { @MainActor in
            do {
                wdaInfo = "正在校验开发者镜像…"
                let imageDir = try await DeveloperDiskImage.ensure(in: self.ddiDirURL) { [weak self] text in
                    Task { @MainActor in
                        if self?.launcherState == "preparing" { self?.wdaInfo = text }
                    }
                }
                try Task.checkCancellation()
                var cfg = LauncherConfig()
                cfg.pairingFile = self.pairingFileURL.path
                cfg.ddiDir = imageDir.path
                cfg.inProcess = self.usesInProcess
                if self.launcher.start(cfg) {
                    self.launcherState = "starting"
                    self.wdaInfo = "镜像已校验，启动自动化服务中…"
                } else {
                    self.stopAutomationLauncher()
                    self.wdaInfo = "启动器创建失败"
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.launcherState = "idle"
                self.wdaInfo = "开发者镜像准备失败 · " + error.localizedDescription
            }
        }
    }

    func useMountedImage() {
        guard support.usesRemotePairingFile, usesInProcess, !launcherActive,
              brainMode == "local", !localBusy else { return }
        disconnectWDA()
        launcherState = "mounted"
        prepareInProcess()
    }

    func prepareInProcess() {
        guard launcherActive, usesInProcess, !authorizing, !inProcessReady else { return }
        authorizing = true
        let session = sessionID
        wdaInfo = "请求系统授权 UI 自动化…（若弹出提示请点允许）"
        Task { @MainActor in
            guard self.sessionID == session else { return }
            let r = await InProcessDriver.shared.prepare()
            guard self.sessionID == session else { return }
            self.authorizing = false
            self.inProcessReady = r.ok
            self.wdaInfo = r.info
            if !r.ok && self.launcherState == "mounted" { self.launcherState = "idle" }
        }
    }

    func stopAutomationLauncher() {
        sessionID = UUID()
        authorizing = false
        if usesInProcess && launcherActive { InProcessDriver.shared.close() }
        preparing?.cancel()
        preparing = nil
        disconnectWDA()
        launcher.onEvent = nil
        launcher.stopLauncher()
        launcherState = "idle"
        launcherDetail = ""
        inProcessReady = false
        wdaOnline = false
        wdaInfo = "已停止自动化服务"
    }

    func autoCheckWDA() {
        guard brainMode == "local", wantsWDA, !inProcessReady, !localBusy else { return }
        checkWDA()
    }

    func cancelAgent() {
        guard let task = agentTask else { return }
        task.cancel()
        agentTask = nil
        localBusy = false
        report("任务已停止。已经发出的操作无法撤回。")
    }

    private func runDirect(_ command: LocalCommand) {
        let driver: ScreenDriver = inProcessReady ? InProcessDriver.shared : WDAClient(baseURL: activeWDA)
        localBusy = true
        agentTask = Task { @MainActor in
            defer {
                if !Task.isCancelled { localBusy = false; agentTask = nil }
            }
            guard !Task.isCancelled, automationReady else { return }
            do {
                switch command {
                case .home: try await driver.pressButton("home")
                }
                guard !Task.isCancelled else { return }
                feed.append(FeedItem(kind: .system, text: "已发送主屏幕按键。未截图，未调用模型。"))
            } catch {
                guard !Task.isCancelled else { return }
                report("主屏幕按键失败，请在设置中检查系统自动化。\(error.localizedDescription)")
            }
        }
    }

    private func runAgent(_ text: String) {
        guard !localBusy else { lastError = "上一条还在执行，稍等…"; return }
        let cfg = LocalBrainConfig(baseURL: llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                                   model: llmModel.trimmingCharacters(in: .whitespacesAndNewlines),
                                   apiKey: llmKey.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !cfg.baseURL.isEmpty, !cfg.model.isEmpty else {
            lastError = "请先填模型接口地址和模型名"
            return
        }
        localBusy = true
        lastError = ""
        let driver: ScreenDriver = inProcessReady ? InProcessDriver.shared : WDAClient(baseURL: activeWDA)
        let screen = UIScreen.main.bounds.size
        let hist = localHistory
        agentTask = Task { @MainActor in
            defer {
                if !Task.isCancelled { localBusy = false; agentTask = nil }
            }
            var messages: [[String: Any]] = [["role": "system", "content": AgentBrain.systemPrompt()]]
            for t in hist.suffix(8) { messages.append(["role": t.role, "content": t.text]) }
            messages.append(["role": "user", "content": text])
            var finalSay = ""
            do {
                for step in 0..<12 {
                    try Task.checkCancellation()
                    let png: Data
                    do {
                        png = try await driver.screenshot()
                    } catch {
                        guard !Task.isCancelled else { return }
                        if self.inProcessReady {
                            self.inProcessReady = false
                            self.wdaInfo = "本机截图失败，请停止控制后重新启动。"
                        } else {
                            self.wdaOnline = false
                            self.wdaInfo = "WDA 截图失败，请检查服务后重新连接。"
                        }
                        throw error
                    }
                    try Task.checkCancellation()
                    guard let jpg = AgentBrain.shrink(png) else { throw WDError.message("截图解码失败") }
                    let b64 = jpg.base64EncodedString()
                    let textPart: [String: Any] = ["type": "text", "text": "第 \(step + 1) 步 · 当前屏幕截图（屏幕 \(Int(screen.width))×\(Int(screen.height)) pt）"]
                    let imgPart: [String: Any] = ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
                    messages.append(["role": "user", "content": [textPart, imgPart]])
                    let msg = try await AgentBrain.complete(config: cfg, messages: messages)
                    try Task.checkCancellation()
                    if let c = msg["content"] as? String, !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        finalSay = c
                        feed.append(FeedItem(kind: .assistant, text: c))
                        speak(c)
                    }
                    guard let calls = msg["tool_calls"] as? [[String: Any]], !calls.isEmpty else {
                        if step == 0 { report("模型没有发出操作指令。请确认所选模型支持图片输入和工具调用。") }
                        break
                    }
                    let assistant: [String: Any] = ["role": "assistant", "content": msg["content"] ?? NSNull(), "tool_calls": calls]
                    messages.append(assistant)
                    var finished = false
                    for c in calls {
                        try Task.checkCancellation()
                        let id = c["id"] as? String ?? ""
                        let fn = c["function"] as? [String: Any] ?? [:]
                        let name = fn["name"] as? String ?? ""
                        let args = fn["arguments"] as? String ?? "{}"
                        let result = await AgentBrain.execute(name: name, argsJSON: args, driver: driver, screen: screen)
                        try Task.checkCancellation()
                        if result.hasPrefix("error:") { throw WDError.message("\(name) 执行失败。\(result)") }
                        messages.append(["role": "tool", "tool_call_id": id, "content": result])
                        if name == "done" { finished = true; break }
                    }
                    if finished { break }
                }
                localHistory.append(LocalTurn(role: "user", text: text))
                if !finalSay.isEmpty { localHistory.append(LocalTurn(role: "assistant", text: finalSay)) }
                if localHistory.count > 24 { localHistory.removeFirst(localHistory.count - 24) }
            } catch {
                guard !Task.isCancelled else { return }
                report("自动化出错。\(cfg.safeError(error))")
            }
        }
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
