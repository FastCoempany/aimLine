import Foundation

// MARK: - Physics the solver uses, learned on the phone

public struct PhysicsParams: Codable, Equatable {
    public var ballRadius: Double = 0.165
    public var minAngle: Double = 10
    public var maxAngle: Double = 170
    /// Shots the learning has seen, and how well the current physics predicts them (0...1, nil until enough shots).
    public var shotsLearned: Int = 0
    public var accuracy: Double?
    /// How believable each ball size still is, given the shots seen so far (used by the self-check).
    public var radiusCandidates: [Double] = []
    public var radiusWeights: [Double] = []
    /// While predictions are under 70% right, only suggest shots that survive being a little off.
    public var robust: Bool = true
    /// Shots where the player took the suggested shot, and how often the prediction held on those.
    public var followedShots: Int = 0
    public var followedAccuracy: Double?
    /// How close the predicted total damage comes to the game's own count shown above the board (0...1).
    public var gameCountAccuracy: Double?
    /// Shots where the game's own damage count was read.
    public var gameCountShots: Int?
    /// Special bricks whose effect has been worked out, matched on the board by their look.
    public var learnedSpecials: [LearnedSpecial] = []
    public init() {}
}

public struct LearnedSpecial: Codable, Equatable {
    public var thumb: String
    public var effect: SpecialEffect
    public var summary: String       // e.g. "hits its whole row"
    public var firings: Int

    /// Effect for a brick that looks like `thumb`, if one has been learned.
    public static func match(_ thumb: String, in list: [LearnedSpecial]) -> LearnedSpecial? {
        list.first { RuleStats.similar($0.thumb, thumb) }
    }
}

// MARK: - What happened in one turn

public struct BlockOutcome: Codable {
    public var r: Int
    public var c: Int
    public var kind: String
    public var hpBefore: Int
    public var damage: Int          // points taken this shot (hpBefore when destroyed)
}

public struct TurnFacts: Codable {
    public var time: Double
    public var rows: Int
    public var cols: Int
    public var launchX: Double
    public var aimAngle: Double            // degrees above horizontal, 90 = straight up
    public var ballsBefore: Int?
    public var ballsAfter: Int?
    public var rowsDropped: Int
    public var blocks: [BlockOutcome]      // every block with a readable number before the shot
    public var unreadBlocks: [BlockOutcome] // blocks without a readable number (damage unknown, kept for the solver)
    public var rings: [[Int]]              // [r, c] of +ball rings before the shot
    public var newCells: [RecordedCell]    // cells in the rows that dropped in
    public var ballColours: [String: Int]  // pink / yellow / other ball counts seen in flight (largest single frame)
    public var framesPerSecond: Double?    // how fast the screen reader actually read during this shot
    public var suggestedAngle: Double? = nil
    /// True when the shot fired was within 1° of AimLine's suggestion.
    public var followed: Bool = false
    /// Special bricks on the board before the shot (unusual look, with or without a number).
    public var specials: [RecordedCell] = []
    /// Laser rings on the board before the shot (kind "laser-H", "laser-V" or "laser-HV").
    public var lasers: [RecordedCell]? = nil
    /// The game's own count of hits for the shot (the number above the board while balls fly).
    public var gameDamage: Int? = nil
}

public enum TurnAnalysis {

    /// Aim angle from the first frames: the first ball seen clearly away from the launch point.
    static func aimAngle(_ turn: RecordedTurn, launchX: Double, rows: Int) -> Double? {
        let floorY = Double(rows) - 0.165
        var estimates: [Double] = []
        for f in turn.frames {
            // the ball nearest the launcher that has clearly left it is the one fired last; the farthest within
            // a short distance is the leading ball on its first straight leg
            let candidates = f.balls.filter {
                let d = hypot($0.x - launchX, $0.y - floorY)
                return d > 0.6 && d < 3.5 && $0.y < floorY - 0.4
            }
            guard let lead = candidates.max(by: { hypot($0.x - launchX, $0.y - floorY) < hypot($1.x - launchX, $1.y - floorY) }) else {
                if !estimates.isEmpty { break }
                continue
            }
            let a = atan2(floorY - lead.y, lead.x - launchX) * 180 / .pi
            if a > 1 && a < 179 { estimates.append(a) }
            if estimates.count >= 3 { break }
        }
        guard !estimates.isEmpty else { return nil }
        return estimates.sorted()[estimates.count / 2]
    }

    static func colourName(_ b: BallBlob) -> String {
        if b.r > 180 && b.b > 140 { return "pink" }
        if b.r > 180 && b.b < 140 { return "yellow" }
        return "other"
    }

    public static func analyse(_ turn: RecordedTurn) -> TurnFacts? {
        guard let after = turn.after, let launchX = turn.before.launchX else { return nil }
        let before = turn.before
        guard let aim = aimAngle(turn, launchX: launchX, rows: before.rows) else { return nil }

        // How many rows dropped: the shift that lines up the most surviving blocks.
        let afterByPos = Dictionary(after.cells.map { ("\($0.r),\($0.c)", $0) }, uniquingKeysWith: { a, _ in a })
        var bestK = 0, bestScore = Int.min
        for k in 0...4 {
            var score = 0
            for cell in before.cells where cell.kind != "ring" {
                guard let a = afterByPos["\(cell.r + k),\(cell.c)"] else { continue }
                if a.kind == cell.kind { score += 2 } else { score -= 1 }
                if let hb = cell.hp, let ha = a.hp { score += ha <= hb ? 1 : -3 }
            }
            if score > bestScore { bestScore = score; bestK = k }
        }

        var blocks: [BlockOutcome] = [], unread: [BlockOutcome] = []
        var rings: [[Int]] = []
        var lasers: [RecordedCell] = []
        for cell in before.cells {
            if cell.kind == "ring" { rings.append([cell.r, cell.c]); continue }
            if cell.kind.hasPrefix("laser") { lasers.append(cell); continue }
            guard let hb = cell.hp else {
                unread.append(BlockOutcome(r: cell.r, c: cell.c, kind: cell.kind, hpBefore: ShotPlanner.unknownHP, damage: 0))
                continue
            }
            let survivor = afterByPos["\(cell.r + bestK),\(cell.c)"]
            let damage: Int
            if let s = survivor, s.kind == cell.kind {
                guard let ha = s.hp else { unread.append(BlockOutcome(r: cell.r, c: cell.c, kind: cell.kind, hpBefore: hb, damage: 0)); continue }
                damage = max(0, hb - ha)
            } else {
                damage = hb   // gone
            }
            blocks.append(BlockOutcome(r: cell.r, c: cell.c, kind: cell.kind, hpBefore: hb, damage: damage))
        }

        var colours: [String: Int] = [:]
        for f in turn.frames {
            var counts: [String: Int] = [:]
            for b in f.balls { counts[colourName(b), default: 0] += b.n }
            for (k, v) in counts where v > colours[k, default: 0] { colours[k] = v }
        }

        var fps: Double? = nil
        if let first = turn.frames.first, let last = turn.frames.last, last.t > first.t, turn.frames.count > 5 {
            fps = (Double(turn.frames.count - 1) / (last.t - first.t) * 10).rounded() / 10
        }
        return TurnFacts(time: before.time, rows: before.rows, cols: before.cols, launchX: launchX, aimAngle: aim,
                         ballsBefore: before.ballCount, ballsAfter: after.ballCount, rowsDropped: bestK,
                         blocks: blocks, unreadBlocks: unread, rings: rings,
                         newCells: after.cells.filter { $0.r < bestK }, ballColours: colours, framesPerSecond: fps,
                         suggestedAngle: before.suggestedAngle,
                         followed: before.suggestedAngle.map { abs($0 - aim) <= 1 } ?? false,
                         specials: before.cells.filter { $0.kind == "unknown" }, lasers: lasers,
                         gameDamage: turn.gameDamage)
    }
}

// MARK: - Fitting the physics to real shots

public enum Calibrator {
    public static let radiusCandidates: [Double] = [0.10, 0.12, 0.14, 0.165, 0.19, 0.21, 0.23, 0.25]

    static func kind(_ code: String) -> CellKind {
        switch code {
        case "tri-TL": return .triangle(rightAngleAt: .topLeft)
        case "tri-TR": return .triangle(rightAngleAt: .topRight)
        case "tri-BR": return .triangle(rightAngleAt: .bottomRight)
        case "tri-BL": return .triangle(rightAngleAt: .bottomLeft)
        case "burst": return .starburst
        default: return .square
        }
    }

    /// Share of readable blocks whose outcome (destroyed or not, and damage within 15%) the physics gets right.
    public static func score(_ facts: TurnFacts, radius: Double, specials: [LearnedSpecial] = []) -> (right: Int, total: Int) {
        let all = facts.blocks + facts.unreadBlocks
        var input = SolverInput(cols: facts.cols, rows: facts.rows,
                                blocks: all.map { SolverBlock(row: $0.r, col: $0.c, kind: kind($0.kind), hp: $0.hpBefore, hpKnown: true) },
                                extraBalls: facts.rings.map { Vec2(Double($0[1]) + 0.5, Double($0[0]) + 0.5) },
                                launchX: facts.launchX, ballRadius: radius, ballCount: min(facts.ballsBefore ?? 40, 250))
        input.specials = facts.specials.map {
            SolverSpecial(row: $0.r, col: $0.c, effect: LearnedSpecial.match($0.thumb, in: specials)?.effect)
        }
        input.lasers = (facts.lasers ?? []).map {
            SolverLaser(row: $0.r, col: $0.c, horizontal: $0.kind.contains("H"), vertical: $0.kind.contains("V"))
        }
        let hits = Solver.hits(input, angle: facts.aimAngle, balls: input.ballCount)
        var right = 0
        for (i, b) in facts.blocks.enumerated() {
            let predicted = hits[i]
            let killedReal = b.damage >= b.hpBefore, killedPred = predicted >= b.hpBefore
            let close = abs(predicted - b.damage) <= max(1, Int(Double(b.hpBefore) * 0.15))
            if killedReal == killedPred && close { right += 1 }
        }
        return (right, facts.blocks.count)
    }

    /// How close the predicted total damage is to the game's own count: 1 = exact, 0 = off by the whole count or more.
    public static func damageCloseness(_ facts: TurnFacts, radius: Double, specials: [LearnedSpecial] = []) -> Double? {
        guard let game = facts.gameDamage, game > 0 else { return nil }
        let all = facts.blocks + facts.unreadBlocks
        var input = SolverInput(cols: facts.cols, rows: facts.rows,
                                blocks: all.map { SolverBlock(row: $0.r, col: $0.c, kind: kind($0.kind), hp: $0.hpBefore, hpKnown: true) },
                                extraBalls: facts.rings.map { Vec2(Double($0[1]) + 0.5, Double($0[0]) + 0.5) },
                                launchX: facts.launchX, ballRadius: radius, ballCount: min(facts.ballsBefore ?? 40, 250))
        input.specials = facts.specials.map {
            SolverSpecial(row: $0.r, col: $0.c, effect: LearnedSpecial.match($0.thumb, in: specials)?.effect)
        }
        input.lasers = (facts.lasers ?? []).map {
            SolverLaser(row: $0.r, col: $0.c, horizontal: $0.kind.contains("H"), vertical: $0.kind.contains("V"))
        }
        let predicted = Solver.hits(input, angle: facts.aimAngle, balls: input.ballCount).reduce(0, +)
        return max(0, 1 - Double(abs(predicted - game)) / Double(game))
    }

    /// Picks the ball size that best explains the recent shots, keeps how believable every other size still is,
    /// and learns the flattest aims actually used. Shots where the suggestion was followed count three times.
    public static func fit(_ history: [TurnFacts], current: PhysicsParams) -> PhysicsParams {
        var p = current
        p.shotsLearned = history.count
        let recent = Array(history.suffix(150)).filter { !$0.blocks.isEmpty }
        guard recent.count >= 3 else { return p }
        var accs: [Double] = []
        var followedRight = 0, followedTotal = 0
        for r in radiusCandidates {
            var right = 0.0, total = 0.0
            for f in recent {
                let s = score(f, radius: r, specials: current.learnedSpecials)
                let w = f.followed ? 3.0 : 1.0
                right += w * Double(s.right); total += w * Double(s.total)
                // The game's own hit count is exact, so it weighs as much as four blocks.
                if let c = damageCloseness(f, radius: r, specials: current.learnedSpecials) {
                    right += w * 4 * c; total += w * 4
                }
            }
            accs.append(total > 0 ? right / total : 0)
        }
        var bestIndex = 0
        for i in 1..<accs.count where accs[i] > accs[bestIndex] + 0.005 { bestIndex = i }
        p.ballRadius = radiusCandidates[bestIndex]
        p.accuracy = accs[bestIndex]
        let top = accs[bestIndex]
        let raw = accs.map { exp(20 * ($0 - top)) }
        let sum = raw.reduce(0, +)
        p.radiusCandidates = radiusCandidates
        p.radiusWeights = raw.map { $0 / sum }
        p.robust = top < 0.7
        for f in recent where f.followed {
            let s = score(f, radius: p.ballRadius, specials: current.learnedSpecials); followedRight += s.right; followedTotal += s.total
        }
        let counted = recent.compactMap { damageCloseness($0, radius: p.ballRadius, specials: current.learnedSpecials) }
        p.gameCountShots = counted.count
        p.gameCountAccuracy = counted.isEmpty ? nil : counted.reduce(0, +) / Double(counted.count)
        p.followedShots = history.filter { $0.followed }.count
        p.followedAccuracy = followedTotal > 0 ? Double(followedRight) / Double(followedTotal) : nil
        // Angle limits: the flattest shots actually fired show how flat the game lets you aim.
        if history.count >= 20 {
            let flattest = history.map { min($0.aimAngle, 180 - $0.aimAngle) }.min() ?? current.minAngle
            p.minAngle = max(3, min(30, flattest - 0.5))
            p.maxAngle = 180 - p.minAngle
        }
        return p
    }
}

// MARK: - Special bricks, worked out from damage the balls can't explain

public struct SpecialType: Codable {
    public var thumb: String
    public var seen = 0                         // shots it was on the board for
    public var fired = 0                        // shots in which balls set it off
    public var damage: [String: Double] = [:]   // "dr,dc" -> unexplained damage at that offset, summed
    public var present: [String: Int] = [:]     // "dr,dc" -> firings with a block at that offset
    public var passes: [String: Int] = [:]      // "dr,dc" -> ball passes during those firings
    public init(thumb: String) { self.thumb = thumb }
}

public enum SpecialLearner {
    public static let minFirings = 4

    /// Adds one shot: for each special brick the balls set off, where did damage the balls alone can't explain land?
    public static func update(_ types: inout [SpecialType], facts: TurnFacts, radius: Double) {
        guard !facts.specials.isEmpty, !facts.blocks.isEmpty else { return }
        let all = facts.blocks + facts.unreadBlocks
        var input = SolverInput(cols: facts.cols, rows: facts.rows,
                                blocks: all.map { SolverBlock(row: $0.r, col: $0.c, kind: Calibrator.kind($0.kind), hp: $0.hpBefore, hpKnown: true) },
                                extraBalls: facts.rings.map { Vec2(Double($0[1]) + 0.5, Double($0[0]) + 0.5) },
                                launchX: facts.launchX, ballRadius: radius, ballCount: min(facts.ballsBefore ?? 40, 250))
        input.specials = facts.specials.map { SolverSpecial(row: $0.r, col: $0.c, effect: nil) }
        let sim = Solver.hitsAndPasses(input, angle: facts.aimAngle, balls: input.ballCount)
        for (j, sp) in facts.specials.enumerated() {
            var t: Int
            if let i = types.firstIndex(where: { RuleStats.similar($0.thumb, sp.thumb) }) { t = i }
            else if types.count < 30 { types.append(SpecialType(thumb: sp.thumb)); t = types.count - 1 }
            else { continue }
            types[t].seen += 1
            let p = sim.passes[j]
            guard p > 0 else { continue }
            types[t].fired += 1
            for (i, b) in facts.blocks.enumerated() {
                let dr = b.r - sp.r, dc = b.c - sp.c
                if dr == 0 && dc == 0 { continue }
                let key = "\(dr),\(dc)"
                types[t].present[key, default: 0] += 1
                types[t].passes[key, default: 0] += p
                types[t].damage[key, default: 0] += Double(max(0, b.damage - sim.hits[i]))
            }
        }
    }

    /// The squares a type reliably damages and how hard, once it has gone off enough times.
    public static func infer(_ t: SpecialType) -> LearnedSpecial? {
        guard t.fired >= minFirings else { return nil }
        var offsets: [[Int]] = [], rates: [Double] = []
        for (key, n) in t.present where n >= 3 {
            let rate = (t.damage[key] ?? 0) / Double(max(t.passes[key] ?? 0, 1))
            guard rate >= 0.3 else { continue }
            let parts = key.split(separator: ",").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            offsets.append(parts); rates.append(rate)
        }
        guard !offsets.isEmpty else { return nil }
        let perPass = rates.reduce(0, +) / Double(rates.count)
        return LearnedSpecial(thumb: t.thumb, effect: SpecialEffect(offsets: offsets.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }, perPass: perPass),
                              summary: describe(offsets), firings: t.fired)
    }

    public static func describe(_ offsets: [[Int]]) -> String {
        if offsets.allSatisfy({ $0[0] == 0 }) { return "hits its row" }
        if offsets.allSatisfy({ $0[1] == 0 }) { return "hits its column" }
        if offsets.allSatisfy({ $0[0] == 0 || $0[1] == 0 }) { return "hits its row and column" }
        if offsets.allSatisfy({ abs($0[0]) <= 1 && abs($0[1]) <= 1 }) { return "hits the squares around it" }
        return "hits \(offsets.count) squares around it"
    }
}

// MARK: - The game's rules, counted as you play

public struct RuleStats: Codable {
    public var turns = 0
    public var rowsDropped: [String: Int] = [:]          // "1": 140, "3": 6 ...
    public var blocksPerNewRow: [String: Int] = [:]
    public var newKinds: [String: Int] = [:]              // sq / tri-* / ring / unknown
    public var ballJumps: [Int] = []                      // ball count change on turns where it jumped by more than 5
    public var newRowHPPerBall: [Double] = []             // new block points divided by balls before the shot
    public var ballColours: [String: Int] = [:]
    public var unknownLooks: [String] = []                // thumbnails of special blocks, first time each look appears

    public init() {}

    public mutating func add(_ f: TurnFacts) {
        turns += 1
        rowsDropped["\(f.rowsDropped)", default: 0] += 1
        for r in 0..<f.rowsDropped {
            let row = f.newCells.filter { $0.r == r }
            blocksPerNewRow["\(row.filter { $0.kind != "ring" }.count)", default: 0] += 1
        }
        for c in f.newCells {
            newKinds[c.kind, default: 0] += 1
            if let hp = c.hp, let balls = f.ballsBefore, balls > 0, c.kind != "ring" {
                newRowHPPerBall.append((Double(hp) / Double(balls) * 100).rounded() / 100)
            }
            if c.kind == "unknown" && unknownLooks.count < 40 && !unknownLooks.contains(where: { Self.similar($0, c.thumb) }) {
                unknownLooks.append(c.thumb)
            }
        }
        if let a = f.ballsAfter, let b = f.ballsBefore, abs(a - b) > 5 { ballJumps.append(a - b) }
        for (k, v) in f.ballColours { ballColours[k, default: 0] += v }
        if newRowHPPerBall.count > 2000 { newRowHPPerBall.removeFirst(newRowHPPerBall.count - 2000) }
        if ballJumps.count > 500 { ballJumps.removeFirst(ballJumps.count - 500) }
    }

    /// Two thumbnails look alike when their average colour difference is small.
    static func similar(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count, x.count >= 6 else { return false }
        func val(_ s: [UInt8], _ i: Int) -> Int {
            func h(_ c: UInt8) -> Int { c >= 97 ? Int(c) - 87 : Int(c) - 48 }
            return h(s[i]) * 16 + h(s[i + 1])
        }
        var diff = 0, n = 0
        var i = 0
        while i + 1 < x.count { diff += abs(val(x, i) - val(y, i)); n += 1; i += 2 }
        return Double(diff) / Double(max(n, 1)) < 18
    }
}

// MARK: - Everything the phone has learned, saved between sessions

public struct BrainState: Codable {
    public var params = PhysicsParams()
    public var rules = RuleStats()
    public var history: [TurnFacts] = []      // the most recent 400 shots
    public var totalLearned = 0               // every shot ever learned from
    public var specialTypes: [SpecialType] = []
    public init() {}

    enum CodingKeys: String, CodingKey { case params, rules, history, totalLearned, specialTypes }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        params = (try? c.decodeIfPresent(PhysicsParams.self, forKey: .params)) ?? PhysicsParams()
        specialTypes = (try? c.decodeIfPresent([SpecialType].self, forKey: .specialTypes)) ?? []
        rules = try c.decodeIfPresent(RuleStats.self, forKey: .rules) ?? RuleStats()
        history = try c.decodeIfPresent([TurnFacts].self, forKey: .history) ?? []
        // files saved before this field existed: start the total from what was kept
        totalLearned = try c.decodeIfPresent(Int.self, forKey: .totalLearned) ?? max(history.count, rules.turns)
    }

    public mutating func learn(_ turn: RecordedTurn) -> Bool {
        guard let facts = TurnAnalysis.analyse(turn) else { return false }
        totalLearned += 1
        history.append(facts)
        if history.count > 400 { history.removeFirst(history.count - 400) }
        rules.add(facts)
        params = Calibrator.fit(history, current: params)
        SpecialLearner.update(&specialTypes, facts: facts, radius: params.ballRadius)
        params.learnedSpecials = specialTypes.compactMap { SpecialLearner.infer($0) }
        params.shotsLearned = totalLearned
        return true
    }
}
