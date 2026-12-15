import Foundation
import ReplayKit
import CoreImage
import UIKit

/// In-app screen capture via ReplayKit. Emits downscaled JPEG frames that are
/// sent to the brain as `MediaFrame.Kind.jpeg`. (iOS does not allow a third-party
/// app to post touch events or capture other apps' screens without a Broadcast
/// Upload Extension; this feed drives the in-app "guide" preview.)
@MainActor
final class ScreenFeed {
    private(set) var running = false
    var fps: Double = 2.5
    var onFrame: ((Data, CGSize) -> Void)?

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var lastSent = Date.distantPast

    func start() async throws {
        guard !running else { return }
        let rec = RPScreenRecorder.shared()
        guard rec.isAvailable else {
            throw NSError(domain: "freefall.screen", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Screen recording is not available"])
        }
        rec.isMicrophoneEnabled = false
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            rec.startCapture { [weak self] sample, type, _ in
                guard type == .video, let sample else { return }
                Task { @MainActor [weak self] in self?.process(sample) }
            } completionHandler: { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            }
        }
        running = true
    }

    func stop() async {
        guard running else { return }
        running = false
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            RPScreenRecorder.shared().stopCapture { _ in cont.resume() }
        }
    }

    private func process(_ sample: CMSampleBuffer) {
        let now = Date()
        guard now.timeIntervalSince(lastSent) >= 1.0 / max(0.5, fps) else { return }
        lastSent = now
        guard let pb = CMSampleBufferGetImageBuffer(sample) else { return }
        var image = CIImage(cvPixelBuffer: pb)
        let ext = image.extent
        let longest = max(ext.width, ext.height)
        if longest > 1280 {
            let k = 1280 / longest
            image = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
        }
        guard let cg = ciContext.createCGImage(image, from: image.extent) else { return }
        guard let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.55) else { return }
        onFrame?(jpeg, image.extent.size)
    }
}
