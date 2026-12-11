import Foundation

/// Decides, frame by frame, whether a volley is in the air. Shared by the phone's screen reader and the
/// video replay check, so both use exactly the same rules.
public final class ShotTracker {
    /// inAir: a volley is flying. starting: something started moving but it is too early to call it a shot
    /// (don't treat the board as settled yet). settling: a shot is ending. still: nothing is moving.
    public enum State { case inAir, starting, settling, still }

    private var previousBlobs: [BallBlob] = []
    private var motionFrames = 0             // consecutive frames with balls moving
    private var lastMotion = Date.distantPast
    /// Balls seen moving in the latest frame (estimated count).
    public private(set) var movingBalls = 0
    /// True while motion has been seen in the last frames: read every frame so the shot's start isn't missed.
    public var seesMotion: Bool { motionFrames > 0 }

    public init() {}

    /// `recording` is whether a shot is already being recorded; `now` is the frame's time.
    public func update(board: DetectedBoard, image: PixelImage, recording: Bool, now: Date) -> State {
        // Balls in the air: several ball-shaped blobs that moved since the last frame. Things that sit still
        // (power-up icons, glowing special blocks) don't count, and neither do the game's aim-guide markers.
        // Laser rings are left out too: their four pink arcs spin after firing and looked like balls in flight,
        // so a shot never ended while a laser was on the board.
        // +ball rings are left out for the same reason (their dashed rings turn).
        let blockCells = Set(board.cells.filter { c in
            if c.kind.isItem { return true }
            return c.kind != .unknown
        }.map { $0.row * 100 + $0.col })
        let blobs = BallTracker.find(board: board, image: image, blockCells: blockCells)
        // Moving = clearly shifted since the last frame and off the floor (the resting ball and the "x60" label
        // sit on the floor; pulsing blocks and icons barely shift). Count blobs, not their estimated ball count.
        let floorY = Double(board.rows) - 0.5
        let moving = blobs.filter { b in
            b.y < floorY && !previousBlobs.contains { abs($0.x - b.x) < 0.12 && abs($0.y - b.y) < 0.12 }
        }
        previousBlobs = blobs
        movingBalls = moving.reduce(0) { $0 + $1.n }
        motionFrames = moving.count >= 3 ? motionFrames + 1 : 0
        if motionFrames >= 3 || (recording && moving.count >= 3) {
            lastMotion = now
            return .inAir
        }
        // A volley can bunch up for a moment: the shot only ends after 0.6 s with nothing moving.
        if recording && now.timeIntervalSince(lastMotion) < 0.6 { return .settling }
        // A volley's worth of balls moving (not just the few markers of the aim guide while the player drags).
        if motionFrames > 0 && movingBalls >= 5 { return .starting }
        return .still
    }
}
