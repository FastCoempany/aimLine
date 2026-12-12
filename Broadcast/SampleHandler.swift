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
    private let recorder = TurnRecorder()
    private let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }()
    private let ciContext = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: false])
    private let lock = NSLock()
    private var busy = false
    private var lastStart = Date.distantPast
    private var fastMode = false   // set while a shot is being recorded; read under `lock`
    private var params = PhysicsParams()   // learned by the app; only touched on `queue`
    private let tracker = ShotTracker()
    private var lastBallCount: Int?
    private var lastCounterRead = Date.distantPast

    /// While a shot is going, read the game's own hit count above the board about twice a second.
    private func readCounterIfDue(_ ci: CIImage, board: DetectedBoard) {
        guard recorder.isRecordingShot, Date().timeIntervalSince(lastCounterRead) > 0.5 else { return }
        lastCounterRead = Date()
        // Only the small area above the board is turned into an image (Core Image counts from the bottom).
        let r = NumberReader.counterRect(board: board, fullWidth: Int(ci.extent.width), fullHeight: Int(ci.extent.height))
        guard r.width > 20, r.height > 10 else { return }
        let ciRect = CGRect(x: r.minX, y: ci.extent.height - r.maxY, width: r.width, height: r.height)
        guard let crop = ciContext.createCGImage(ci, from: ciRect),
              let v = NumberReader.readCounter(crop: crop) else { return }
        recorder.noteGameDamage(v)
    }
    private var currentPlan: ShotPlanner.Plan?
    private var keptPlan: ShotPlanner.Plan?
    private var lastGuideAngle: Double?
    private var lastGuideDraw = Date.distantPast
    private var guideReadings: [Double] = []
    private var onTarget = false
    private var liveCache: [Int: ShotOutcome] = [:]   // keyed by angle in tenths of a degree

    private var lastSignature = ""
    private var stableCount = 0
    private var solvedSignature = ""
    private var lastState = ""
    private var lastSentImage: Data?
    private var lastSentAt = Date.distantPast

    static let detectWidth = 300

    func start() {
        recorder.onTurn = { [weak self] turn in
            guard let self = self, var data = try? self.encoder.encode(turn) else { return }
            data.append(0x0A)
            self.sender.sendLog(data)
        }
        sender.onParams = { [weak self] p in
            guard let self = self else { return }
            self.queue.async {
                let changed = p.ballRadius != self.params.ballRadius || p.minAngle != self.params.minAngle
                self.params = p
                if changed { self.solvedSignature = "" }   // re-plan the current board with the new physics
            }
        }
        sender.start()
        send(OverlayRenderer.message("AimLine is watching", "Open the game and drag this window below the board, over the buttons."), state: "start")
    }

    func stop() { sender.stop() }

    func offer(_ pb: CVPixelBuffer) {
        lock.lock()
        // Every frame iOS delivers while a shot is being recorded (frames that arrive while busy are skipped), 4 a second otherwise.
        let gap = fastMode ? 0.0 : 0.25
        if busy || Date().timeIntervalSince(lastStart) < gap { lock.unlock(); return }
        busy = true; lastStart = Date()
        lock.unlock()
        queue.async {
            autoreleasepool { self.process(pb) }
            let recording = self.recorder.isRecordingShot
            let fast = recording || self.tracker.seesMotion
            self.lock.lock(); self.busy = false; self.fastMode = fast; self.lock.unlock()
        }
    }

    private func process(_ pb: CVPixelBuffer) {
        recorder.tick()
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
        switch tracker.update(board: board, image: small, recording: recorder.isRecordingShot, now: Date()) {
        case .inAir:
            readCounterIfDue(ci, board: board)
            // Only a real volley (5+ balls in the air) means the board will change; a few markers moving while
            // the player drags the aim must not throw away the current suggestion.
            if tracker.movingBalls >= 5 { solvedSignature = "" }
            recorder.activeFrame(board: board, image: small)
            stableCount = 0
            resendIfStale()
            return
        case .settling:
            readCounterIfDue(ci, board: board)
            recorder.activeFrame(board: board, image: small, canStart: false)
            stableCount = 0
            return
        case .starting:
            stableCount = 0
            resendIfStale()
            return
        case .still:
            break
        }
        guard board.launchX != nil else {
            send(OverlayRenderer.message("Can't see your ball", "If this window covers the bottom of the board, drag it lower."), state: "nolaunch")
            return
        }

        let sig = board.signature
        if sig == lastSignature { stableCount += 1 } else { stableCount = 0; lastSignature = sig }
        if sig == solvedSignature {
            liveAim(board)
            return
        }
        // Two matching frames in a row means the board has stopped moving: read the numbers and plan properly.
        guard stableCount >= 1 else { resendIfStale(); return }

        // Full-size copy only when a new board needs its numbers read.
        guard let full = ciContext.createCGImage(ci, from: ci.extent) else { return }
        let scale = Double(full.width) / Double(Engine.detectWidth)
        guard var plan = ShotPlanner.plan(fullImage: full, board: board, detectScale: scale, params: params,
                                          lastBallCount: lastBallCount, thumb: { r, c in BallTracker.thumbnail(board: board, image: small, row: r, col: c) }) else { return }
        // Stick with the suggestion already given for this same board unless the new one is clearly (>5%) better:
        // two very different shots often score almost the same, and tiny reading changes must not flip between them.
        if let old = keptPlan, old.board.signature == sig, let oldShot = old.result, let newShot = plan.result,
           abs(oldShot.angle - newShot.angle) > 0.5 {
            let oldNow = Solver.outcome(plan.input, angle: oldShot.angle).score
            if newShot.rawScore <= 1.05 * oldNow { plan = old }
        }
        if plan.ballCountWasRead { lastBallCount = plan.ballCountShown }
        keptPlan = plan
        solvedSignature = sig
        currentPlan = plan
        lastGuideAngle = nil
        guideReadings = []
        onTarget = false
        liveCache = [:]
        send(OverlayRenderer.shot(plan, learned: params), state: "shot:\(sig):\(Date().timeIntervalSince1970)")
        let restingCells = Set(board.cells.filter { $0.kind != .extraBall }.map { $0.row * 100 + $0.col })
        // The game's hit count for the shot that just ended is still showing above the board.
        if recorder.isRecordingShot, let v = NumberReader.readShotCounter(fullImage: full, board: board) {
            recorder.noteGameDamage(v)
        }
        recorder.boardAtRest(TurnRecorder.snapshot(plan: plan, image: small), blockCells: restingCells)
    }

    /// While the player drags, read the game's aim guide, smooth it, predict what that aim would do, and go green
    /// when it does at least 95% as well as the best shot (staying green until it drops under 90%).
    private func liveAim(_ board: DetectedBoard) {
        guard let plan = currentPlan, let launch = plan.board.launchX, let best = plan.result else { resendIfStale(); return }
        let blockCells = Set(plan.board.cells.filter { !$0.kind.isItem && $0.kind != .unknown }.map { $0.row * 100 + $0.col })
        guard let raw = GuideReader.angle(board: board, launchX: launch, blockCells: blockCells) else {
            if lastGuideAngle != nil {
                lastGuideAngle = nil; guideReadings = []; onTarget = false
                send(OverlayRenderer.shot(plan, learned: params), state: "live:none:\(Date().timeIntervalSince1970)")
            } else { resendIfStale() }
            return
        }
        // A jump of more than 3° means a new drag: start the smoothing over.
        if let last = guideReadings.last, abs(last - raw) > 3 { guideReadings = [] }
        guideReadings.append(raw)
        if guideReadings.count > 6 { guideReadings.removeFirst(guideReadings.count - 6) }
        let smooth = guideReadings.sorted()[guideReadings.count / 2]
        let key = Int((smooth * 10).rounded())
        let mine: ShotOutcome
        if let c = liveCache[key] { mine = c } else {
            mine = Solver.outcome(plan.input, angle: Double(key) / 10)
            liveCache[key] = mine
        }
        let ratio = best.rawScore > 0 ? mine.score / best.rawScore : 0
        onTarget = onTarget ? ratio >= 0.90 : ratio >= 0.95
        if let prev = lastGuideAngle, abs(prev - smooth) < 0.1, Date().timeIntervalSince(lastGuideDraw) < 1 { return }
        lastGuideAngle = smooth; lastGuideDraw = Date()
        let live = OverlayRenderer.Live(angle: smooth, onTarget: onTarget, ratio: ratio, damage: mine.damage, kills: mine.kills)
        send(OverlayRenderer.shot(plan, learned: params, live: live), state: "live:\(key):\(onTarget):\(Date().timeIntervalSince1970)")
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
