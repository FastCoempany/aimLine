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
        /// Share of the self-check tests in which the suggested shot stayed best (0...1).
        public var confidence: Double = 0
        /// Blocks in the row just above the floor that even the best shot leaves standing (they end the game next turn).
        public var bottomLeft: Int = 0
    }

    /// Tries to break its own pick: re-runs the best few shots under every ball size it still finds believable,
    /// with the ball a little left or right and the aim a little off. Returns the weighted share of those tests in
    /// which the pick still does at least 95% as well as the best alternative.
    public static func confidence(input: SolverInput, result: ShotResult, params: PhysicsParams) -> Double {
        var hyps: [(Double, Double)]
        if params.radiusWeights.count == params.radiusCandidates.count && !params.radiusWeights.isEmpty {
            hyps = Array(zip(params.radiusCandidates, params.radiusWeights).sorted { $0.1 > $1.1 }.prefix(3))
        } else {
            hyps = [(0.13, 1), (0.165, 1), (0.21, 1)]   // nothing learned yet: wide doubt
        }
        let wsum = hyps.reduce(0) { $0 + $1.1 }
        hyps = hyps.map { ($0.0, $0.1 / max(wsum, 1e-9)) }
        let aimErr = max(result.tolerance, 0.25)
        var base = input
        base.ballCount = min(input.ballCount, 40)
        var ok = 0.0, total = 0.0
        for (r, w) in hyps {
            for dl in [-0.06, 0.0, 0.06] {
                var h = base
                h.ballRadius = r
                h.launchX = min(max(input.launchX + dl, 0.2), Double(input.cols) - 0.2)
                // Every candidate is judged the same way: its worst result if the aim is a little off either side.
                func worst(_ a: Double) -> Double {
                    min(Solver.outcome(h, angle: a).score, Solver.outcome(h, angle: a - aimErr).score,
                        Solver.outcome(h, angle: a + aimErr).score)
                }
                let pick = worst(result.angle)
                var bestOther = 0.0
                for c in result.candidates.dropFirst() { bestOther = max(bestOther, worst(c)) }
                total += w / 3
                if pick >= 0.95 * bestOther { ok += w / 3 }
            }
        }
        return total > 0 ? ok / total : 0
    }

    public static func plan(fullImage: CGImage, board: DetectedBoard, detectScale: Double, readNumbers: Bool = true,
                            params: PhysicsParams = PhysicsParams(), quick: Bool = false,
                            lastBallCount: Int? = nil,
                            thumb: ((Int, Int) -> String)? = nil) -> Plan? {
        guard let launch = board.launchX else { return nil }
        let reading = (readNumbers && !quick)
            ? NumberReader.read(fullImage: fullImage, board: board, detectScale: detectScale)
            : NumberReader.Reading(blockHP: [:], ballCount: nil)
        // A number that couldn't be read is guessed from the numbers that could: the middle value, or the largest
        // near the bottom, where guessing too low once made a block about to end the game look cheap.
        let readHPs = reading.blockHP.values.sorted()
        func guessHP(row: Int) -> Int {
            guard !readHPs.isEmpty else { return unknownHP }
            return row >= board.rows - 3 ? readHPs.last! : readHPs[readHPs.count / 2]
        }
        var blocks: [SolverBlock] = []
        var extras: [Vec2] = []
        var lasers: [SolverLaser] = []
        var board = board
        for c in board.cells {
            if c.kind == .extraBall { extras.append(Vec2(Double(c.col) + 0.5, Double(c.row) + 0.5)); continue }
            if case .laser(let hz, let vt) = c.kind { lasers.append(SolverLaser(row: c.row, col: c.col, horizontal: hz, vertical: vt)); continue }
            let hp = reading.blockHP["\(c.row),\(c.col)"]
            // Odd-looking things without a number (power-up icons) are not walls.
            if c.kind == .unknown && hp == nil { continue }
            blocks.append(SolverBlock(row: c.row, col: c.col, kind: c.kind, hp: hp ?? guessHP(row: c.row), hpKnown: hp != nil))
        }
        // Squares with a readable number are blocks even when they don't look like one (glowing special blocks).
        for (key, hp) in reading.extraBlocks {
            let parts = key.split(separator: ",").compactMap { Int($0) }
            guard parts.count == 2, !blocks.contains(where: { $0.row == parts[0] && $0.col == parts[1] }) else { continue }
            // Numbered but unusual-looking: a special brick with a number. Solid like a square.
            blocks.append(SolverBlock(row: parts[0], col: parts[1], kind: .unknown, hp: hp, hpKnown: true))
            board.cells.append(DetectedCell(row: parts[0], col: parts[1], kind: .unknown))
        }
        // The "x60" under the launcher is often unreadable (blank) or loses its 0 ("6"). The game never gives fewer
        // than 10 balls here, so fall back to the last good count; after a 180-ball bonus turn that means 60.
        var balls = reading.ballCount ?? 0
        var countRead = reading.ballCount != nil
        if balls < 10 {
            countRead = false
            if let last = lastBallCount { balls = last > 100 ? 60 : last } else { balls = defaultBallCount }
        }
        var input = SolverInput(cols: board.cols, rows: board.rows, blocks: blocks, extraBalls: extras,
                                launchX: launch, ballRadius: params.ballRadius, ballCount: min(balls, 200))
        input.minAngle = params.minAngle
        input.maxAngle = params.maxAngle
        if quick { input.angleStep = 1; input.ballCount = min(balls, 30) }
        input.robust = params.robust
        input.lasers = lasers
        // Special bricks, with the effect learned for their look when there is one.
        if let thumb = thumb {
            input.specials = board.cells.filter { $0.kind == .unknown }.map { c in
                SolverSpecial(row: c.row, col: c.col, effect: LearnedSpecial.match(thumb(c.row, c.col), in: params.learnedSpecials)?.effect)
            }
        }
        let result = Solver.solve(input)
        let mark = result.flatMap { AimLandmark.describe(input, path: $0.path) }
        var plan = Plan(board: board, input: input, result: result, ballCountWasRead: countRead,
                        ballCountShown: balls, landmark: mark, quick: quick)
        if let r = result, !quick { plan.confidence = confidence(input: input, result: r, params: params) }
        if let r = result {
            let hits = Solver.hits(input, angle: r.angle, balls: input.ballCount)
            plan.bottomLeft = input.blocks.indices.filter { i in
                input.blocks[i].row >= input.rows - 2 && hits[i] < input.blocks[i].hp
            }.count
        }
        return plan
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
