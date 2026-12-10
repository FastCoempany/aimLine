import Foundation
import CoreGraphics

/// Glue between detection, number reading and the solver.
public enum ShotPlanner {
    public static let unknownHP = 20
    public static let defaultBallCount = 40

    public struct Plan {
        public var board: DetectedBoard
        public var input: SolverInput
        public var result: ShotResult?
        public var ballCountWasRead: Bool
        public var ballCountShown: Int
    }

    public static func plan(fullImage: CGImage, board: DetectedBoard, detectScale: Double, readNumbers: Bool = true,
                            params: PhysicsParams = PhysicsParams()) -> Plan? {
        guard let launch = board.launchX else { return nil }
        let reading = readNumbers
            ? NumberReader.read(fullImage: fullImage, board: board, detectScale: detectScale)
            : NumberReader.Reading(blockHP: [:], ballCount: nil)
        var blocks: [SolverBlock] = []
        var extras: [Vec2] = []
        for c in board.cells {
            if c.kind == .extraBall { extras.append(Vec2(Double(c.col) + 0.5, Double(c.row) + 0.5)); continue }
            let hp = reading.blockHP["\(c.row),\(c.col)"]
            blocks.append(SolverBlock(row: c.row, col: c.col, kind: c.kind, hp: hp ?? unknownHP, hpKnown: hp != nil))
        }
        let balls = reading.ballCount ?? defaultBallCount
        var input = SolverInput(cols: board.cols, rows: board.rows, blocks: blocks, extraBalls: extras,
                                launchX: launch, ballRadius: params.ballRadius, ballCount: min(balls, 60))
        input.minAngle = params.minAngle
        input.maxAngle = params.maxAngle
        return Plan(board: board, input: input, result: Solver.solve(input), ballCountWasRead: reading.ballCount != nil, ballCountShown: balls)
    }
}
