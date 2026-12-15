import Foundation
import AVFoundation

/// Captures microphone audio and emits 24 kHz mono PCM16LE chunks
/// (the format the brain expects for `MediaFrame.Kind.pcm16`).
@MainActor
final class MicCapture {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private(set) var running = false

    var onFrame: ((Data) -> Void)?
    var onLevel: ((Float) -> Void)?

    func start() throws {
        guard !running else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)

        let input = engine.inputNode
        let inFmt = input.outputFormat(forBus: 0)
        guard inFmt.sampleRate > 0, inFmt.channelCount > 0 else {
            throw NSError(domain: "freefall.mic", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No microphone input available"])
        }
        guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                         sampleRate: 24000,
                                         channels: 1,
                                         interleaved: true),
              let conv = AVAudioConverter(from: inFmt, to: outFmt) else {
            throw NSError(domain: "freefall.mic", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot create audio converter"])
        }
        converter = conv

        input.installTap(onBus: 0, bufferSize: 2400, format: inFmt) { [weak self] buf, _ in
            guard let self else { return }
            let ratio = 24000.0 / inFmt.sampleRate
            let capacity = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 256
            guard let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: capacity) else { return }
            var fed = false
            var convErr: NSError?
            _ = conv.convert(to: out, error: &convErr) { _, status in
                if fed {
                    status.pointee = .noDataNow
                    return nil
                }
                fed = true
                status.pointee = .haveData
                return buf
            }
            _ = convErr
            guard out.frameLength > 0, let ptr = out.int16ChannelData?[0] else { return }
            let count = Int(out.frameLength)
            let data = Data(bytes: ptr, count: count * 2)
            var peak: Float = 0
            for i in 0..<count {
                let v = abs(Float(ptr[i])) / 32768.0
                if v > peak { peak = v }
            }
            let level = peak
            Task { @MainActor [weak self] in
                self?.onFrame?(data)
                self?.onLevel?(level)
            }
        }

        engine.prepare()
        try engine.start()
        running = true
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
        onLevel?(0)
    }
}

/// Plays PCM16LE 24 kHz mono chunks received from the brain (`MediaFrame.Kind.voice`).
@MainActor
final class VoicePlayer {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                       sampleRate: 24000,
                                       channels: 1,
                                       interleaved: false)!
    private var started = false

    func play(_ pcm: Data) {
        let frames = pcm.count / 2
        guard frames > 0 else { return }
        startIfNeeded()
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buf.frameLength = AVAudioFrameCount(frames)
        guard let dst = buf.floatChannelData?[0] else { return }
        pcm.withUnsafeBytes { raw in
            for i in 0..<frames {
                let v = raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)
                dst[i] = Float(v) / 32768.0
            }
        }
        player.scheduleBuffer(buf, completionHandler: nil)
        if !player.isPlaying { player.play() }
    }

    func stop() {
        player.stop()
    }

    private func startIfNeeded() {
        guard !started else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try? s.setActive(true)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try? engine.start()
        started = true
    }
}

/// Plain-text speech fallback when the brain only sends `say` without voice frames.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private(set) var speaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    func speak(_ text: String) {
        stop()
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first ?? "en-US")
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        speaking = true
        synth.speak(u)
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        speaking = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = false }
    }
}
