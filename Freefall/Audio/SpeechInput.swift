import Foundation
@preconcurrency import Speech
@preconcurrency import AVFoundation
import Accelerate

/// All callbacks and lifecycle changes run on the main actor.
@MainActor
final class SpeechInput {
    var running: Bool { turn.id != nil }
    var onFinal: ((String) -> Void)?
    var onPartial: ((String) -> Void)?
    var onRunning: ((Bool) -> Void)?
    var onError: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Task<Void, Never>?
    private var turn = SpeechTurn()

    func start() {
        guard !running else { return }
        let id = turn.start()
        onRunning?(true)
        SFSpeechRecognizer.requestAuthorization { @Sendable [weak self] status in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.turn.id == id else { return }
                guard status == .authorized else {
                    self.handle(.error("请在系统设置中允许 Freefall 使用语音识别。"), id)
                    return
                }
                self.requestMicrophone(id)
            }
        }
    }

    private func requestMicrophone(_ id: UUID) {
        AVAudioSession.sharedInstance().requestRecordPermission { @Sendable [weak self] granted in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.turn.id == id else { return }
                if granted { self.begin(id) }
                else { self.handle(.error("请在系统设置中允许 Freefall 使用麦克风。"), id) }
            }
        }
    }

    private func begin(_ id: UUID) {
        guard let recognizer, recognizer.isAvailable else {
            handle(.error("中文语音识别暂不可用，请稍后再试或改用文字输入。"), id)
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetooth])
            try session.setActive(true)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                handle(.error("未检测到可用的麦克风，请检查音频设备。"), id)
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [weak self] buffer, _ in
                req.append(buffer)
                // Keep listening while the user speaks, even if transcription stalls.
                guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { return }
                var rms: Float = 0
                vDSP_rmsqv(samples, vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
                if rms > 0.012 {
                    DispatchQueue.main.async { [weak self] in self?.handle(.heardVoice, id) }
                }
            }
            request = req
            engine.prepare()
            try engine.start()
            task = recognizer.recognitionTask(with: req) { @Sendable [weak self] result, error in
                let event: SpeechTurn.Event
                if let error {
                    event = .error("听写中断，未发送指令。\(error.localizedDescription)")
                } else if let result {
                    event = .transcript(result.bestTranscription.formattedString, final: result.isFinal)
                } else { return }
                DispatchQueue.main.async { [weak self] in self?.handle(event, id) }
            }

            timer = Task { @MainActor [weak self] in
                let start = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
                    guard let self, self.turn.id == id else { return }
                    if self.request != nil && !self.engine.isRunning {
                        self.handle(.error("麦克风已中断，未发送指令。"), id)
                    } else if self.request != nil && self.turn.partial.isEmpty &&
                                ProcessInfo.processInfo.systemUptime - start >= 15 {
                        self.handle(.error("没有听清，请重新说一遍。"), id)
                    } else {
                        self.handle(.tick, id)
                    }
                }
            }
        } catch {
            handle(.error("听写启动失败。\(error.localizedDescription)"), id)
        }
    }

    func submit() {
        guard let id = turn.id else { return }
        guard task != nil else { stop(); return } // Still awaiting permission.
        handle(.submit, id)
    }

    func stop() {
        if let id = turn.id { handle(.cancel, id) }
    }

    private func handle(_ event: SpeechTurn.Event, _ id: UUID) {
        let action = turn.handle(event, for: id, now: ProcessInfo.processInfo.systemUptime)
        switch action {
        case .none: return
        case .preview(let text): onPartial?(text)
        case .endAudio: endAudio()
        case .send, .failed, .cancelled:
            timer?.cancel()
            timer = nil
            endAudio()
            task?.cancel()
            task = nil
            onRunning?(false)
            if case .send(let text) = action { onFinal?(text) }
            if case .failed(let message) = action { onError?(message) }
        }
    }

    private func endAudio() {
        guard let request else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request.endAudio()
        self.request = nil
    }
}
