import Foundation

/// One block on the board at rest.
public struct RecordedCell: Codable {
    public var r: Int
    public var c: Int
    public var kind: String          // "sq", "tri-TL"/"tri-TR"/"tri-BR"/"tri-BL", "ring", "unknown"
    public var hp: Int?              // nil when the number could not be read
    public var thumb: String         // 12×12 RGB thumbnail, hex
}

/// The board while the balls are resting.
public struct RecordedBoard: Codable {
    public var time: Double          // seconds since 1970
    public var rows: Int
    public var cols: Int
    public var launchX: Double?
    public var ballCount: Int?
    public var cells: [RecordedCell]
    public var suggestedAngle: Double?
}

/// Balls seen in one frame during a shot.
public struct RecordedFrame: Codable {
    public var t: Double             // seconds since the shot started
    public var balls: [BallBlob]
}

/// One full turn: board before, every frame of the shot, board after.
public struct RecordedTurn: Codable {
    public var version = 1
    public var before: RecordedBoard
    public var frames: [RecordedFrame]
    public var after: RecordedBoard?
    public var endedBy: String       // "board" or "timeout"
    /// The game's own count of hits for this shot, read from the number above the board.
    public var gameDamage: Int? = nil
}

public enum CellKindCode {
    public static func code(_ k: CellKind) -> String {
        switch k {
        case .square: return "sq"
        case .extraBall: return "ring"
        case .unknown: return "unknown"
        case .starburst: return "burst"
        case .laser(let hz, let vt): return "laser-" + (hz ? "H" : "") + (vt ? "V" : "")
        case .triangle(let c):
            switch c {
            case .topLeft: return "tri-TL"
            case .topRight: return "tri-TR"
            case .bottomRight: return "tri-BR"
            case .bottomLeft: return "tri-BL"
            }
        }
    }
}

/// Watches the stream of boards and frames and emits one RecordedTurn per shot.
public final class TurnRecorder {
    private var resting: RecordedBoard?
    private var restingBlockCells = Set<Int>()
    private var turn: RecordedTurn?
    private var turnStart = Date()
    private var lastActivity = Date()
    public static let maxFrames = 2400

    public var onTurn: ((RecordedTurn) -> Void)?
    /// Shots thrown away as too short or with too few balls (for checks).
    public var onDrop: ((RecordedTurn) -> Void)?
    /// The clock. The phone uses real time; the video check uses the video's own time.
    public var now: () -> Date = { Date() }
    public var isRecordingShot: Bool { turn != nil }

    public init() {}

    public static func snapshot(plan: ShotPlanner.Plan, image: PixelImage, time: Date = Date()) -> RecordedBoard {
        let board = plan.board
        var hpByKey: [String: Int] = [:]
        for b in plan.input.blocks where b.hpKnown { hpByKey["\(b.row),\(b.col)"] = b.hp }
        let cells = board.cells.map { c in
            RecordedCell(r: c.row, c: c.col, kind: CellKindCode.code(c.kind), hp: hpByKey["\(c.row),\(c.col)"],
                         thumb: BallTracker.thumbnail(board: board, image: image, row: c.row, col: c.col))
        }
        return RecordedBoard(time: time.timeIntervalSince1970, rows: board.rows, cols: board.cols,
                             launchX: board.launchX.map { ($0 * 100).rounded() / 100 },
                             ballCount: plan.ballCountWasRead ? plan.ballCountShown : nil,
                             cells: cells, suggestedAngle: plan.result?.angle)
    }

    /// A settled board with its numbers read. Ends the shot in progress, if any, and becomes the next "before".
    public func boardAtRest(_ snap: RecordedBoard, blockCells: Set<Int>) {
        if var t = turn {
            t.after = snap; t.endedBy = "board"
            // Too short or too few balls to have been a real shot: drop it.
            let duration = t.frames.last?.t ?? 0
            let maxBalls = t.frames.map { $0.balls.reduce(0) { $0 + $1.n } }.max() ?? 0
            if duration >= 1.0 && maxBalls >= 5 { onTurn?(t) } else { onDrop?(t) }
            turn = nil
        }
        resting = snap
        restingBlockCells = blockCells
        lastActivity = now()
    }

    /// A frame in which balls (or the aim guide) are on the board.
    /// `canStart` is false for quiet frames, which only extend a shot already being recorded.
    public func activeFrame(board: DetectedBoard, image: PixelImage, canStart: Bool = true) {
        if turn == nil && !canStart { return }
        lastActivity = now()
        if turn == nil {
            guard let before = resting else { return }
            turn = RecordedTurn(before: before, frames: [], after: nil, endedBy: "")
            turnStart = now()
        }
        guard var t = turn, t.frames.count < TurnRecorder.maxFrames else { return }
        let balls = BallTracker.find(board: board, image: image, blockCells: restingBlockCells)
        t.frames.append(RecordedFrame(t: (now().timeIntervalSince(turnStart) * 1000).rounded() / 1000, balls: balls))
        turn = t
    }

    /// Ends a shot that never reached a readable board (for example the game ended or the user left).
    /// The game shows a running count of hits above the board while a shot is going. It only goes up, so the
    /// largest reading is the shot's total.
    public func noteGameDamage(_ value: Int) {
        guard var t = turn else { return }
        // A shot can't do more damage than the board holds: a bigger number is something else on screen (the coin
        // total once read as 4300 while a menu was up).
        let known = t.before.cells.compactMap { $0.hp }
        let unknown = t.before.cells.filter { $0.hp == nil && !$0.kind.hasPrefix("laser") && $0.kind != "ring" }.count
        let most = known.reduce(0, +) + unknown * (known.max() ?? 100)
        guard Double(value) <= Double(most) * 1.3 + 100 else { return }
        t.gameDamage = max(t.gameDamage ?? 0, value)
        turn = t
    }

    public func tick() {
        guard var t = turn, now().timeIntervalSince(lastActivity) > 20 else { return }
        t.endedBy = "timeout"
        onTurn?(t)
        turn = nil
    }
}
