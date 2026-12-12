import Foundation

// Coordinates are in cell units. x runs 0...cols left to right, y runs 0...rows top to bottom.

public struct Vec2 {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public enum Corner: Int, CaseIterable {
    case topLeft, topRight, bottomRight, bottomLeft
    var opposite: Corner {
        switch self {
        case .topLeft: return .bottomRight
        case .topRight: return .bottomLeft
        case .bottomRight: return .topLeft
        case .bottomLeft: return .topRight
        }
    }
}

public enum CellKind: Equatable {
    case square
    case triangle(rightAngleAt: Corner)
    case extraBall
    /// Solid, but not a plain square, triangle or +ball ring (a special block). Treated as a square by the solver.
    case unknown
    /// A numbered brick in a dashed frame. Each hit takes 1 off its number like any block; when the number runs out
    /// it blows up and destroys every block on its row, its column and both diagonals.
    case starburst
    /// A pink ring with a bar across it. Balls fly through it, and every time one does, each block on its row
    /// (horizontal bar) and/or its column (vertical bar) takes a hit. It stays on the board.
    case laser(horizontal: Bool, vertical: Bool)

    /// Things balls fly through rather than bounce off.
    public var isItem: Bool {
        switch self {
        case .extraBall, .laser: return true
        default: return false
        }
    }
}

/// A laser ring on the board.
public struct SolverLaser {
    public var row: Int
    public var col: Int
    public var horizontal: Bool
    public var vertical: Bool
    public var perPass: Double = 1
    public init(row: Int, col: Int, horizontal: Bool, vertical: Bool) {
        self.row = row; self.col = col; self.horizontal = horizontal; self.vertical = vertical
    }
}

public struct SolverBlock {
    public var row: Int
    public var col: Int
    public var kind: CellKind
    public var hp: Int
    public var hpKnown: Bool
}

/// What a special brick does when a ball passes through it (or hits it, for one with a number).
public struct SpecialEffect: Codable, Equatable {
    public var offsets: [[Int]]      // [row offset, column offset] of the squares it hits
    public var perPass: Double       // hits each of those squares takes per ball that passes through
    public init(offsets: [[Int]], perPass: Double) { self.offsets = offsets; self.perPass = perPass }
}

public struct SolverSpecial {
    public var row: Int
    public var col: Int
    public var effect: SpecialEffect?
    public init(row: Int, col: Int, effect: SpecialEffect?) { self.row = row; self.col = col; self.effect = effect }
}

public struct SolverInput {
    public var cols: Int
    public var rows: Int
    public var blocks: [SolverBlock]       // squares and triangles
    public var extraBalls: [Vec2]          // centres of the +ball pickups
    public var launchX: Double             // cell units
    public var ballRadius: Double          // cell units
    public var ballCount: Int
    public var minAngle: Double = 10       // degrees above horizontal
    public var maxAngle: Double = 170
    public var angleStep: Double = 0.5
    /// When the physics is still uncertain, judge each angle by its worst result within ±1°, so only forgiving
    /// shots win.
    public var robust: Bool = false
    /// Special bricks on the board, with their learned effect when known.
    public var specials: [SolverSpecial] = []
    /// Laser rings on the board.
    public var lasers: [SolverLaser] = []
}

public struct ShotResult {
    public var angle: Double               // degrees above horizontal; 90 = straight up, <90 = to the right
    public var damage: Int
    public var kills: Int
    public var pickups: Int
    public var score: Double
    public var path: [Vec2]                // path of the first ball, launch point first
    /// How far off the aim can be (degrees either side) and still do at least 90% as well.
    public var tolerance: Double = 0
    /// The best few distinct angles found (best first), for the self-check.
    public var candidates: [Double] = []
    /// Score of the chosen angle on its own (not smoothed).
    public var rawScore: Double = 0
}

/// The predicted result of one angle.
public struct ShotOutcome {
    public var score: Double
    public var damage: Int
    public var kills: Int
    /// The shot leaves every block in the top 3 rows, so the game drops 3 rows and gives 180 balls next turn.
    public var setsUpBonus = false
}

struct Edge {
    let block: Int
    let ax: Double, ay: Double, ex: Double, ey: Double, nx: Double, ny: Double
    /// A block corner: (ax, ay) is the corner and the ball bounces off it as off a round post of the ball's radius,
    /// so where exactly the ball clips the corner decides the bounce angle.
    var isCorner = false
}

public enum Solver {

    static func polygon(for b: SolverBlock) -> [Vec2] {
        let x0 = Double(b.col), y0 = Double(b.row), x1 = x0 + 1, y1 = y0 + 1
        let corners: [Corner: Vec2] = [
            .topLeft: Vec2(x0, y0), .topRight: Vec2(x1, y0),
            .bottomRight: Vec2(x1, y1), .bottomLeft: Vec2(x0, y1),
        ]
        let order: [Corner] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        switch b.kind {
        case .square, .unknown, .starburst: return order.map { corners[$0]! }
        case .triangle(let right): return order.filter { $0 != right.opposite }.map { corners[$0]! }
        case .extraBall, .laser: return []
        }
    }

    /// Pushes every edge of a clockwise polygon outward by d, so a point can stand in for a ball of radius d.
    static func offset(_ poly: [Vec2], by d: Double) -> [Vec2] {
        let n = poly.count
        var lines: [(px: Double, py: Double, dx: Double, dy: Double)] = []
        for i in 0..<n {
            let a = poly[i], b = poly[(i + 1) % n]
            let dx = b.x - a.x, dy = b.y - a.y
            let len = (dx * dx + dy * dy).squareRoot()
            let nx = dy / len, ny = -dx / len
            lines.append((a.x + nx * d, a.y + ny * d, dx, dy))
        }
        var out: [Vec2] = []
        for i in 0..<n {
            let p = lines[(i + n - 1) % n], q = lines[i]
            let den = p.dx * q.dy - p.dy * q.dx
            let t = ((q.px - p.px) * q.dy - (q.py - p.py) * q.dx) / den
            out.append(Vec2(p.px + p.dx * t, p.py + p.dy * t))
        }
        return out
    }

    struct SimOutcome {
        var damage = 0
        var kills = 0
        var pickups = 0
        var killScore = 0.0
        /// Value of leaving the board so high that the game drops 3 rows and gives 180 balls next turn.
        var bonusSetup = 0.0
        var path: [Vec2] = []
        var hitsPerBlock: [Int] = []
        var specialPasses: [Int] = []
    }

    static func simulate(_ input: SolverInput, edges: [Edge], angle: Double, balls: Int, recordPath: Bool) -> SimOutcome {
        let W = Double(input.cols), H = Double(input.rows), rad = input.ballRadius
        var hp = input.blocks.map { $0.hp }
        var picked = [Bool](repeating: false, count: input.extraBalls.count)
        var out = SimOutcome()
        out.hitsPerBlock = [Int](repeating: 0, count: input.blocks.count)
        out.specialPasses = [Int](repeating: 0, count: input.specials.count)
        var blockAt: [Int: Int] = [:]
        for (i, b) in input.blocks.enumerated() { blockAt[b.row * 100 + b.col] = i }
        let specialBlock: [Int?] = input.specials.map { blockAt[$0.row * 100 + $0.col] }
        var extra = [Double](repeating: 0, count: input.blocks.count)
        func registerKill(_ i: Int, _ ball: Int) {
            out.kills += 1
            let row = Double(input.blocks[i].row)
            // A block left in the row just above the floor drops onto the floor next turn and ends the game, so
            // clearing it outweighs everything else. The two rows above that come next.
            let rowWeight = row >= Double(input.rows) - 2 ? 1000 : row >= Double(input.rows) - 4 ? 25 : 1 + 2 * row / Double(input.rows)
            let earliness = 1 - Double(ball) / Double(max(balls, 1))
            out.killScore += 1000 * rowWeight + 200 * earliness
        }
        // One hit (or more) on a block. A starburst whose number runs out blows up: every block on its row, its
        // column and both diagonals is destroyed, and another starburst caught in the blast blows up too.
        func damage(_ bi: Int, _ amount: Int, _ ball: Int) {
            guard hp[bi] > 0, amount > 0 else { return }
            let d = min(amount, hp[bi])
            hp[bi] -= d
            out.hitsPerBlock[bi] += d
            out.damage += d
            guard hp[bi] == 0 else { return }
            registerKill(bi, ball)
            guard case .starburst = input.blocks[bi].kind else { return }
            let r0 = input.blocks[bi].row, c0 = input.blocks[bi].col
            for (dr, dc) in [(0, 1), (0, -1), (1, 0), (-1, 0), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
                var r = r0 + dr, c = c0 + dc
                while r >= 0 && r < input.rows && c >= 0 && c < input.cols {
                    if let other = blockAt[r * 100 + c], hp[other] > 0 { damage(other, hp[other], ball) }
                    r += dr; c += dc
                }
            }
        }
        func fire(_ j: Int, _ ball: Int) {
            out.specialPasses[j] += 1
            guard let eff = input.specials[j].effect else { return }
            let sp = input.specials[j]
            for off in eff.offsets where off.count == 2 {
                guard let bi = blockAt[(sp.row + off[0]) * 100 + sp.col + off[1]], hp[bi] > 0 else { continue }
                extra[bi] += eff.perPass
                if extra[bi] >= 1 { let n = Int(extra[bi]); extra[bi] -= Double(n); damage(bi, n, ball) }
            }
        }
        var laserExtra = [Double](repeating: 0, count: input.blocks.count)
        let laserTargets: [[Int]] = input.lasers.map { l in
            input.blocks.indices.filter { i in
                (l.horizontal && input.blocks[i].row == l.row) || (l.vertical && input.blocks[i].col == l.col)
            }
        }
        func fireLaser(_ j: Int, _ ball: Int) {
            for bi in laserTargets[j] where hp[bi] > 0 {
                laserExtra[bi] += input.lasers[j].perPass
                if laserExtra[bi] >= 1 { let n = Int(laserExtra[bi]); laserExtra[bi] -= Double(n); damage(bi, n, ball) }
            }
        }
        let a = angle * .pi / 180
        let maxBounces = 120
        let pickupR = 0.35 + rad

        for ball in 0..<balls {
            var x = input.launchX, y = H - rad
            var dx = cos(a), dy = -sin(a)
            var passed = [Bool](repeating: false, count: input.specials.count)
            var inLaser = [Bool](repeating: false, count: input.lasers.count)
            if recordPath && ball == 0 { out.path = [Vec2(x, y)] }
            for _ in 0..<maxBounces {
                var best = Double.greatestFiniteMagnitude
                var hit = -3            // -1 side wall, -2 top wall, -4 floor, >=0 edge index
                if dx < 0 { let t = (rad - x) / dx; if t > 0 && t < best { best = t; hit = -1 } }
                if dx > 0 { let t = (W - rad - x) / dx; if t > 0 && t < best { best = t; hit = -1 } }
                if dy < 0 { let t = (rad - y) / dy; if t > 0 && t < best { best = t; hit = -2 } }
                if dy > 0 { let t = (H - rad - y) / dy; if t > 0 && t < best { best = t; hit = -4 } }
                for (k, e) in edges.enumerated() {
                    if hp[e.block] <= 0 { continue }
                    if e.isCorner {
                        let fx = x - e.ax, fy = y - e.ay
                        let bq = fx * dx + fy * dy
                        if bq >= 0 { continue }   // moving away from this corner
                        let disc = bq * bq - (fx * fx + fy * fy - rad * rad)
                        if disc < 0 { continue }
                        let t = -bq - disc.squareRoot()
                        if t > 1e-7 && t < best { best = t; hit = k }
                        continue
                    }
                    let dn = dx * e.nx + dy * e.ny
                    if dn >= 0 { continue }
                    let den = dx * e.ey - dy * e.ex
                    if abs(den) < 1e-12 { continue }
                    let t = ((e.ax - x) * e.ey - (e.ay - y) * e.ex) / den
                    let u = ((e.ax - x) * dy - (e.ay - y) * dx) / den
                    if t > 1e-7 && u >= -1e-9 && u <= 1 + 1e-9 && t < best { best = t; hit = k }
                }
                for j in 0..<input.extraBalls.count where !picked[j] {
                    let c = input.extraBalls[j]
                    let fx = x - c.x, fy = y - c.y
                    let bq = fx * dx + fy * dy
                    let disc = bq * bq - (fx * fx + fy * fy - pickupR * pickupR)
                    if disc >= 0 {
                        let t = -bq - disc.squareRoot()
                        if t < best && t > -pickupR { picked[j] = true; out.pickups += 1 }
                    }
                }
                // Balls passing through a special brick that has no number (an icon) set it off.
                for j in 0..<input.specials.count where !passed[j] && specialBlock[j] == nil {
                    let c = Vec2(Double(input.specials[j].col) + 0.5, Double(input.specials[j].row) + 0.5)
                    let fx = x - c.x, fy = y - c.y
                    let bq = fx * dx + fy * dy
                    let disc = bq * bq - (fx * fx + fy * fy - 0.45 * 0.45)
                    if disc >= 0 {
                        let t = -bq - disc.squareRoot()
                        if t < best && t > -0.45 { passed[j] = true; fire(j, ball) }
                    }
                }
                // A ball crossing a laser ring sets it off, once each time it flies through.
                for j in 0..<input.lasers.count where !inLaser[j] {
                    let c = Vec2(Double(input.lasers[j].col) + 0.5, Double(input.lasers[j].row) + 0.5)
                    let fx = x - c.x, fy = y - c.y
                    let bq = fx * dx + fy * dy
                    let disc = bq * bq - (fx * fx + fy * fy - 0.4 * 0.4)
                    if disc >= 0 {
                        let t = -bq - disc.squareRoot()
                        if t < best && t + 2 * disc.squareRoot() > 0 { inLaser[j] = true; fireLaser(j, ball) }
                    }
                }
                if hit == -3 { break }
                x += dx * best; y += dy * best
                // Once the ball has left a ring it can set it off again on a later pass.
                for j in 0..<input.lasers.count where inLaser[j] {
                    let c = Vec2(Double(input.lasers[j].col) + 0.5, Double(input.lasers[j].row) + 0.5)
                    if ((x - c.x) * (x - c.x) + (y - c.y) * (y - c.y)).squareRoot() > 0.4 { inLaser[j] = false }
                }
                if recordPath && ball == 0 { out.path.append(Vec2(x, y)) }
                if hit == -4 { break }
                if hit == -1 { dx = -dx }
                else if hit == -2 { dy = -dy }
                else {
                    let e = edges[hit]
                    var nx = e.nx, ny = e.ny
                    if e.isCorner {
                        nx = (x - e.ax) / rad; ny = (y - e.ay) / rad
                        let l = (nx * nx + ny * ny).squareRoot(); if l > 0 { nx /= l; ny /= l }
                    }
                    let d = dx * nx + dy * ny
                    dx -= 2 * d * nx; dy -= 2 * d * ny
                    // Blocks within three rows of the bottom end the game soon: registerKill puts those first.
                    damage(e.block, 1, ball)
                    // A numbered special brick goes off when a ball hits it.
                    for j in 0..<input.specials.count where !passed[j] && specialBlock[j] == e.block {
                        passed[j] = true; fire(j, ball)
                    }
                }
                // Keep the ball from sliding along the floor or ceiling forever.
                if abs(dy) < 0.03 {
                    dy = dy >= 0 ? 0.03 : -0.03
                    let n = (dx * dx + dy * dy).squareRoot(); dx /= n; dy /= n
                }
            }
        }
        // From 548 logged shots on Dec 11: when every block left sits in the top 3 rows, the game usually drops 3
        // rows and hands over 180 balls next turn; with the lowest block in the 4th row, about half the time; lower
        // than that, almost never.
        let lowest = input.blocks.indices.filter { hp[$0] > 0 && !input.blocks[$0].kind.isItem }.map { input.blocks[$0].row }.max() ?? -1
        out.bonusSetup = lowest <= 2 ? 4000 : lowest == 3 ? 2000 : 0
        return out
    }

    static func buildEdges(_ input: SolverInput) -> [Edge] {
        // Each block face is pushed out by the ball's radius; each corner becomes a round post of that radius.
        let r = input.ballRadius
        var edges: [Edge] = []
        for (i, b) in input.blocks.enumerated() {
            let poly = polygon(for: b)
            for k in 0..<poly.count {
                let a = poly[k], c = poly[(k + 1) % poly.count]
                let ex = c.x - a.x, ey = c.y - a.y
                let len = (ex * ex + ey * ey).squareRoot()
                let nx = ey / len, ny = -ex / len
                edges.append(Edge(block: i, ax: a.x + nx * r, ay: a.y + ny * r, ex: ex, ey: ey, nx: nx, ny: ny))
                edges.append(Edge(block: i, ax: a.x, ay: a.y, ex: 0, ey: 0, nx: 0, ny: 0, isCorner: true))
            }
        }
        return edges
    }

    /// Hits each block takes from a full volley at one angle. Used to check the physics against real shots.
    public static func hits(_ input: SolverInput, angle: Double, balls: Int) -> [Int] {
        simulate(input, edges: buildEdges(input), angle: angle, balls: balls, recordPath: false).hitsPerBlock
    }

    /// Hits per block and how many balls set off each special brick.
    public static func hitsAndPasses(_ input: SolverInput, angle: Double, balls: Int) -> (hits: [Int], passes: [Int]) {
        let o = simulate(input, edges: buildEdges(input), angle: angle, balls: balls, recordPath: false)
        return (o.hitsPerBlock, o.specialPasses)
    }

    static func scoreOf(_ o: SimOutcome) -> Double { Double(o.damage) + 300 * Double(o.pickups) + o.killScore + o.bonusSetup }

    /// Predicted result of a full volley at one angle.
    public static func outcome(_ input: SolverInput, angle: Double) -> ShotOutcome {
        let o = simulate(input, edges: buildEdges(input), angle: angle, balls: input.ballCount, recordPath: false)
        var r = ShotOutcome(score: scoreOf(o), damage: o.damage, kills: o.kills)
        r.setsUpBonus = o.bonusSetup >= 4000
        return r
    }

    public static func solve(_ input: SolverInput) -> ShotResult? {
        guard input.launchX > 0, input.launchX < Double(input.cols) else { return nil }
        let edges = buildEdges(input)
        // Coarse pass every 1°, then a fine pass every 0.25° around the three best coarse angles.
        var coarse: [Double] = []
        var a = input.minAngle
        while a <= input.maxAngle + 1e-9 { coarse.append(a); a += max(input.angleStep, 1.0) }
        guard !coarse.isEmpty else { return nil }
        var cache: [Double: SimOutcome] = [:]
        func run(_ ang: Double) -> SimOutcome {
            let key = (ang * 1000).rounded() / 1000
            if let o = cache[key] { return o }
            let o = simulate(input, edges: edges, angle: key, balls: input.ballCount, recordPath: false)
            cache[key] = o; return o
        }
        func smoothed(_ ang: Double, step: Double) -> Double {
            if input.robust {
                // worst case within ±1°: a shot only wins if being a little off doesn't ruin it
                var worst = scoreOf(run(ang))
                for d in [-1.0, -0.5, 0.5, 1.0] {
                    let a = min(max(ang + d, input.minAngle), input.maxAngle)
                    worst = min(worst, scoreOf(run(a)))
                }
                return worst
            }
            let l = scoreOf(run(max(ang - step, input.minAngle))), c = scoreOf(run(ang)), r = scoreOf(run(min(ang + step, input.maxAngle)))
            return (l + 2 * c + r) / 4
        }
        let ranked = coarse.map { ($0, smoothed($0, step: 1.0)) }.sorted { $0.1 > $1.1 }
        var fine: [Double] = []
        for (c, _) in ranked.prefix(3) {
            var f = max(c - 0.75, input.minAngle)
            while f <= min(c + 0.75, input.maxAngle) + 1e-9 { fine.append(f); f += 0.25 }
        }
        var angles = fine
        var bestIndex = 0, bestScore = -Double.greatestFiniteMagnitude
        for (i, ang) in angles.enumerated() {
            let s = smoothed(ang, step: 0.5)
            if s > bestScore { bestScore = s; bestIndex = i }
        }
        let outcomes = angles.map { run($0) }
        if angles.isEmpty { angles = [ranked[0].0]; bestIndex = 0 }
        let ang = angles[bestIndex]
        let o = outcomes.isEmpty ? run(ang) : outcomes[bestIndex]
        let pathRun = simulate(input, edges: edges, angle: ang, balls: 1, recordPath: true)
        // Room for error: step outward 0.25° at a time while the shot still scores at least 90% as well.
        let bestRaw = scoreOf(o)
        func ok(_ a: Double) -> Bool { a >= input.minAngle && a <= input.maxAngle && scoreOf(run(a)) >= 0.9 * bestRaw }
        var lo = 0.0, hi = 0.0
        while lo < 3, ok(ang - lo - 0.25) { lo += 0.25 }
        while hi < 3, ok(ang + hi + 0.25) { hi += 0.25 }
        var result = ShotResult(angle: ang, damage: o.damage, kills: o.kills, pickups: o.pickups,
                                score: bestScore, path: pathRun.path)
        result.tolerance = min(lo, hi)
        result.rawScore = bestRaw
        // Best few distinct shots (at least 2° apart) for the self-check.
        var picks: [Double] = [ang]
        for (c, _) in ranked where picks.count < 5 {
            if picks.allSatisfy({ abs($0 - c) >= 2 }) { picks.append(c) }
        }
        result.candidates = picks
        return result
    }
}
