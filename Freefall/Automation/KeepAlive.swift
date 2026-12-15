import Foundation
import AVFoundation
import UIKit

/// Keeps the app alive in the background: silent looping audio + background task renewal.
final class KeepAlive {
    static let shared = KeepAlive()
    private var player: AVAudioPlayer?
    private var taskId: UIBackgroundTaskIdentifier = .invalid
    private var timer: Timer?
    private(set) var running = false

    func start() {
        guard !running else { return }
        running = true
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let wav = KeepAlive.silentWav(seconds: 1)
            let p = try AVAudioPlayer(data: wav)
            p.numberOfLoops = -1
            p.volume = 0
            p.play()
            player = p
        } catch {
            running = false
            return
        }
        renewTask()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.renewTask()
        }
    }

    private func renewTask() {
        if taskId != .invalid { UIApplication.shared.endBackgroundTask(taskId) }
        taskId = UIApplication.shared.beginBackgroundTask(withName: "FreefallKeepAlive") { [weak self] in
            guard let self else { return }
            UIApplication.shared.endBackgroundTask(self.taskId)
            self.taskId = .invalid
        }
    }

    func stop() {
        running = false
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        if taskId != .invalid {
            UIApplication.shared.endBackgroundTask(taskId)
            taskId = .invalid
        }
    }

    /// 16-bit PCM mono 16 kHz WAV of silence.
    static func silentWav(seconds: Int) -> Data {
        let rate = 16000
        let samples = rate * seconds
        let dataSize = samples * 2
        var d = Data()
        func le32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le32(UInt32(36 + dataSize))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); le32(16); le16(1); le16(1); le32(UInt32(rate)); le32(UInt32(rate * 2)); le16(2); le16(16)
        d.append(contentsOf: Array("data".utf8)); le32(UInt32(dataSize))
        d.append(Data(count: dataSize))
        return d
    }
}
