// Replays screen recordings of the game through the same rules the phone uses and reports every shot it
// records, every shot it throws away, and the special pieces it sees on each settled board.
// Usage: videocheck expected.txt video1.mp4 video2.mp4 ...
// expected.txt lines: "<video file name> <number of real shots>" (lines starting with # are notes).
import Foundation
import AVFoundation
import CoreImage

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: videocheck expected.txt videos..."); exit(1) }
var expected: [String: Int] = [:]
if let text = try? String(contentsOfFile: args[1], encoding: .utf8) {
    for line in text.split(separator: "\n") where !line.hasPrefix("#") {
        let p = line.split(separator: " ")
        if p.count >= 2, let n = Int(p[1]) { expected[String(p[0])] = n }
    }
}
let ci = CIContext()
let detectWidth = 300
var failures = 0

for path in args.dropFirst(2) {
    let name = URL(fileURLWithPath: path).lastPathComponent
    print("=== \(name)")
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
        print("FAIL: can't open"); failures += 1; continue
    }
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(out)
    reader.startReading()

    var videoT = 0.0
    let recorder = TurnRecorder()
    recorder.now = { Date(timeIntervalSince1970: videoT) }
    let tracker = ShotTracker()
    var kept: [RecordedTurn] = [], dropped: [RecordedTurn] = []
    recorder.onTurn = { kept.append($0) }
    recorder.onDrop = { dropped.append($0) }
    var lastProcessed = -1.0
    var lastSignature = "", solvedSignature = "", stableCount = 0
    var frames = 0, processed = 0, boards = 0
    var specialsSeen: [String: Int] = [:]

    var rainEpisodes = 0, wasRaining = false
    while true {
      let more: Bool = autoreleasepool {
        guard let sb = out.copyNextSampleBuffer() else { return false }
        frames += 1
        videoT = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
        // Like the phone: every frame while a shot is being recorded, 4 a second otherwise.
        if !recorder.isRecordingShot && !tracker.seesMotion && videoT - lastProcessed < 0.25 { return true }
        lastProcessed = videoT
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return true }
        let img = CIImage(cvPixelBuffer: pb)
        let k = CGFloat(detectWidth) / img.extent.width
        let scaled = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let cg = ci.createCGImage(scaled, from: scaled.extent),
              let small = PixelImage(cgImage: cg, targetWidth: detectWidth) else { return true }
        processed += 1
        recorder.tick()
        guard let board = BoardDetector.detect(small) else { stableCount = 0; return true }
        let state = tracker.update(board: board, image: small, recording: recorder.isRecordingShot, now: Date(timeIntervalSince1970: videoT))
        if tracker.isRaining && !wasRaining { rainEpisodes += 1; print(String(format: "  %6.2fs bonus balls raining in (not a shot)", videoT)) }
        wasRaining = tracker.isRaining
        switch state {
        case .inAir:
            if tracker.movingBalls >= 5 { solvedSignature = "" }
            recorder.activeFrame(board: board, image: small)
            stableCount = 0
            return true
        case .settling:
            recorder.activeFrame(board: board, image: small, canStart: false)
            stableCount = 0
            return true
        case .starting:
            stableCount = 0
            return true
        case .still:
            break
        }
        guard board.launchX != nil else { return true }
        let sig = board.signature
        if sig == lastSignature { stableCount += 1 } else { stableCount = 0; lastSignature = sig }
        if sig == solvedSignature || stableCount < 1 { return true }
        guard let plan = ShotPlanner.plan(fullImage: cg, board: board, detectScale: 1, readNumbers: false, quick: true) else { return true }
        solvedSignature = sig
        boards += 1
        let specials = board.cells.compactMap { c -> String? in
            switch c.kind {
            case .starburst, .laser: return "\(CellKindCode.code(c.kind))@r\(c.row)c\(c.col)"
            default: return nil
            }
        }
        for s in specials { specialsSeen[s, default: 0] += 1 }
        print(String(format: "  %6.2fs settled board %@ specials: %@", videoT, String(sig.prefix(40)),
                     specials.isEmpty ? "none" : specials.joined(separator: " ")))
        let blockCells = Set(board.cells.filter { $0.kind != .extraBall }.map { $0.row * 100 + $0.col })
        recorder.boardAtRest(TurnRecorder.snapshot(plan: plan, image: small, time: Date(timeIntervalSince1970: videoT)), blockCells: blockCells)
        return true
      }
      if !more { break }
    }
    if reader.status == .failed { print("  FAIL: video reading stopped: \(reader.error.map { "\($0)" } ?? "unknown")"); failures += 1 }
    print("  bonus-ball rain seen \(rainEpisodes) time(s)")
    func describe(_ t: RecordedTurn) -> String {
        let start = t.before.time
        let dur = t.frames.last?.t ?? 0
        let maxBalls = t.frames.map { $0.balls.reduce(0) { $0 + $1.n } }.max() ?? 0
        return String(format: "start %.2fs, %.2fs long, %d frames, up to %d balls, ended by %@", start, dur, t.frames.count, maxBalls, t.endedBy)
    }
    for t in kept { print("  SHOT     " + describe(t)) }
    for t in dropped { print("  dropped  " + describe(t)) }
    // A shot still in the air when the video ends is cut off, not counted.
    print("  frames \(frames), read \(processed), settled boards \(boards), shots kept \(kept.count), dropped \(dropped.count)\(recorder.isRecordingShot ? ", one shot still in the air at the end" : "")")
    if let want = expected[name] {
        if kept.count == want { print("  shot count matches the recording (\(want)): OK") }
        else { print("  FAIL: counted \(kept.count) shots, the recording has \(want)"); failures += 1 }
    } else {
        print("  (no expected count for this recording yet)")
    }
}
print(failures == 0 ? "ALL VIDEO CHECKS PASSED" : "\(failures) VIDEO CHECKS FAILED")
exit(failures == 0 ? 0 : 1)
