import ReplayKit
import CoreImage
import UIKit

/// Receives screen frames while the screen broadcast is running.
class SampleHandler: RPBroadcastSampleHandler {
    private let engine = Engine()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        engine.start()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        engine.offer(pb)
    }

    override func broadcastFinished() {
        engine.stop()
    }
}

/// Turns frames into overlay pictures. Works on one frame at a time and skips frames while busy.
final class Engine {
    private let queue = DispatchQueue(label: "aimline.engine", qos: .userInitiated)
    private let sender = FrameSender()
    private let ciContext = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: false])
    private let lock = NSLock()
    private var busy = false
    private var lastStart = Date.distantPast

    private var lastSignature = ""
    private var stableCount = 0
    private var solvedSignature = ""
    private var lastState = ""
    private var lastSentImage: Data?
    private var lastSentAt = Date.distantPast

    static let detectWidth = 300

    func start() {
        sender.start()
        send(OverlayRenderer.message("AimLine is watching", "Open the game and drag this window below the board, over the buttons."), state: "start")
    }

    func stop() { sender.stop() }

    func offer(_ pb: CVPixelBuffer) {
        lock.lock()
        if busy || Date().timeIntervalSince(lastStart) < 0.25 { lock.unlock(); return }
        busy = true; lastStart = Date()
        lock.unlock()
        queue.async {
            autoreleasepool { self.process(pb) }
            self.lock.lock(); self.busy = false; self.lock.unlock()
        }
    }

    private func process(_ pb: CVPixelBuffer) {
        let ci = CIImage(cvPixelBuffer: pb)
        let k = CGFloat(Engine.detectWidth) / ci.extent.width
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let smallCG = ciContext.createCGImage(scaled, from: scaled.extent),
              let small = PixelImage(cgImage: smallCG, targetWidth: Engine.detectWidth) else { return }

        guard let board = BoardDetector.detect(small) else {
            stableCount = 0
            if lastState.hasPrefix("shot:") { resendIfStale(); return }
            send(OverlayRenderer.message("Looking for the board", "Switch to the game. If the game is open, this version may not recognise its colours yet."), state: "noboard")
            return
        }
        // Balls in the air or the game's aim guide on screen: keep showing the last shot and wait.
        let flyingThreshold = Int(board.cellSize * board.cellSize * 0.6)
        if board.flyingBallPixels > flyingThreshold {
            stableCount = 0
            resendIfStale()
            return
        }
        guard board.launchX != nil else {
            send(OverlayRenderer.message("Waiting for the balls", "Can't see the resting ball on the floor yet."), state: "nolaunch")
            return
        }

        let sig = board.signature
        if sig == lastSignature { stableCount += 1 } else { stableCount = 0; lastSignature = sig }
        // Two matching frames in a row means the board has stopped moving.
        guard stableCount >= 1, sig != solvedSignature else { resendIfStale(); return }

        // Full-size copy only when a new board needs its numbers read.
        guard let full = ciContext.createCGImage(ci, from: ci.extent) else { return }
        let scale = Double(full.width) / Double(Engine.detectWidth)
        guard let plan = ShotPlanner.plan(fullImage: full, board: board, detectScale: scale) else { return }
        solvedSignature = sig
        send(OverlayRenderer.shot(plan), state: "shot:" + sig)
    }

    private func send(_ image: UIImage, state: String) {
        if state == lastState { resendIfStale(); return }
        lastState = state
        guard let jpeg = image.jpegData(compressionQuality: 0.8) else { return }
        lastSentImage = jpeg; lastSentAt = Date()
        sender.send(jpeg)
    }

    /// Re-sends the current picture every few seconds in case the app reconnected.
    private func resendIfStale() {
        guard let j = lastSentImage, Date().timeIntervalSince(lastSentAt) > 3 else { return }
        lastSentAt = Date()
        sender.send(j)
    }
}
