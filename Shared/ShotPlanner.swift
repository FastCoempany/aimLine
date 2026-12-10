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
        public var landmark: AimLandmark.Landmark?
        public var quick: Bool = false
    }

    public static func plan(fullImage: CGImage, board: DetectedBoard, detectScale: Double, readNumbers: Bool = true,
                            params: PhysicsParams = PhysicsParams(), quick: Bool = false) -> Plan? {
        guard let launch = board.launchX else { return nil }
        let reading = (readNumbers && !quick)
            ? NumberReader.read(fullImage: fullImage, board: board, detectScale: detectScale)
            : NumberReader.Reading(blockHP: [:], ballCount: nil)
        var blocks: [SolverBlock] = []
        var extras: [Vec2] = []
        var board = board
        for c in board.cells {
            if c.kind == .extraBall { extras.append(Vec2(Double(c.col) + 0.5, Double(c.row) + 0.5)); continue }
            let hp = reading.blockHP["\(c.row),\(c.col)"]
            // Odd-looking things without a number (power-up icons) are not walls.
            if c.kind == .unknown && hp == nil { continue }
            blocks.append(SolverBlock(row: c.row, col: c.col, kind: c.kind, hp: hp ?? unknownHP, hpKnown: hp != nil))
        }
        // Squares with a readable number are blocks even when they don't look like one (glowing special blocks).
        for (key, hp) in reading.extraBlocks {
            let parts = key.split(separator: ",").compactMap { Int($0) }
            guard parts.count == 2, !blocks.contains(where: { $0.row == parts[0] && $0.col == parts[1] }) else { continue }
            blocks.append(SolverBlock(row: parts[0], col: parts[1], kind: .square, hp: hp, hpKnown: true))
            board.cells.append(DetectedCell(row: parts[0], col: parts[1], kind: .square))
        }
        let balls = reading.ballCount ?? defaultBallCount
        var input = SolverInput(cols: board.cols, rows: board.rows, blocks: blocks, extraBalls: extras,
                                launchX: launch, ballRadius: params.ballRadius, ballCount: min(balls, 60))
        input.minAngle = params.minAngle
        input.maxAngle = params.maxAngle
        if quick { input.angleStep = 1; input.ballCount = min(balls, 30) }
        let result = Solver.solve(input)
        let mark = result.flatMap { AimLandmark.describe(input, path: $0.path) }
        return Plan(board: board, input: input, result: result, ballCountWasRead: reading.ballCount != nil,
                    ballCountShown: balls, landmark: mark, quick: quick)
    }
}

/// Turns the first leg of a shot into an instruction a person can aim by.
public enum AimLandmark {
    public struct Landmark {
        public var text: String
        public var point: Vec2        // cell units
    }

    public static func describe(_ input: SolverInput, path: [Vec2]) -> Landmark? {
        guard path.count >= 2 else { return nil }
        let p = path[1], rad = input.ballRadius
        let W = Double(input.cols), H = Double(input.rows)
        if p.x <= rad + 0.02 || p.x >= W - rad - 0.02 {
            let side = p.x < W / 2 ? "left" : "right"
            let up = H - p.y
            return Landmark(text: "Aim at the \(side) wall, \(squares(up)) up", point: Vec2(p.x < W / 2 ? 0 : W, p.y))
        }
        if p.y <= rad + 0.02 {
            let col = Int(p.x) + 1
            return Landmark(text: "Aim at the top edge, above column \(col) from the left", point: Vec2(p.x, 0))
        }
        // A block: the one whose square the hit point is closest to.
        var best: (SolverBlock, Double)?
        for b in input.blocks {
            let cx = Double(b.col) + 0.5, cy = Double(b.row) + 0.5
            let d = max(abs(p.x - cx), abs(p.y - cy))
            if best == nil || d < best!.1 { best = (b, d) }
        }
        guard let (b, _) = best else { return nil }
        let name = b.hpKnown ? "the \(b.hp) block" : "the block in row \(b.row + 1), column \(b.col + 1)"
        let lx = p.x - Double(b.col), ly = p.y - Double(b.row)   // where on the block, 0...1 (can be just outside)
        let left = lx < 0.3, right = lx > 0.7, top = ly < 0.3, bottom = ly > 0.7
        let part: String
        switch (left, right, top, bottom) {
        case (true, _, _, true): part = "bottom-left corner"
        case (_, true, _, true): part = "bottom-right corner"
        case (true, _, true, _): part = "top-left corner"
        case (_, true, true, _): part = "top-right corner"
        case (true, _, _, _): part = "left side"
        case (_, true, _, _): part = "right side"
        case (_, _, true, _): part = "top"
        case (_, _, _, true): part = "bottom, middle"
        default: part = "middle"
        }
        if case .triangle = b.kind { return Landmark(text: "Aim at \(name) (triangle), \(part)", point: p) }
        return Landmark(text: "Aim at \(name), \(part)", point: p)
    }

    static func squares(_ v: Double) -> String {
        let r = (v * 2).rounded() / 2
        if r == 1 { return "1 square" }
        return r == r.rounded() ? "\(Int(r)) squares" : String(format: "%.1f squares", r)
    }
}
