import Foundation
import Speech
import AVFoundation

/// In-app voice input: on-device speech recognition -> final transcript.
final class SpeechInput: ObservableObject {
    @Published var running = false
    @Published var partial = ""
    var onFinal: ((String) -> Void)?
    var onPartial: ((String) -> Void)?
    var onRunning: ((Bool) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func toggle() {
        if running { stop() } else { start() }
    }

    func start() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else {
                DispatchQueue.main.async { self?.partial = "语音识别未授权" }
                return
            }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    guard granted else { self?.partial = "麦克风未授权"; return }
                    self?.begin()
                }
            }
        }
    }

    private func begin() {
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            if recognizer?.supportsOnDeviceRecognition == true {
                req.requiresOnDeviceRecognition = true
            }
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                req.append(buffer)
            }
            engine.prepare()
            try engine.start()
            request = req
            running = true
            partial = ""
            onRunning?(true)

            task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    DispatchQueue.main.async {
                        self.partial = text
                        self.onPartial?(text)
                    }
                    if result.isFinal {
                        self.finish(text)
                    }
                }
                if error != nil {
                    DispatchQueue.main.async {
                        if self.running, !self.partial.isEmpty { self.finish(self.partial) } else { self.stop() }
                    }
                }
            }
        } catch {
            partial = "听写启动失败：\(error.localizedDescription)"
            running = false
        }
    }

    private func finish(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        if !t.isEmpty { onFinal?(t) }
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        if running {
            running = false
            onRunning?(false)
        }
    }
}
