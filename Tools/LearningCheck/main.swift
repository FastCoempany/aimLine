// Checks the on-phone learning with made-up shots where the true physics is known.
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { print(ok ? "PASS" : "FAIL", msg); if !ok { failures += 1 } }

// A board like the coloured test board.
let blocks: [(Int, Int, String, Int)] = [
    (1,0,"tri-BR",120),(1,1,"sq",100),(1,2,"sq",150),(2,0,"sq",80),(2,2,"sq",60),(2,3,"tri-BL",70),(2,4,"sq",50),
    (3,0,"sq",90),(3,2,"sq",120),(3,4,"sq",40),(3,5,"sq",120),(3,6,"sq",130),(3,7,"sq",80),(4,0,"sq",27)]
let trueRadius = 0.21

// 1) Calibration recovers the true ball size from shots simulated with it.
var history: [TurnFacts] = []
// Fixed seed: the same made-up shots every run, so a check can't pass or fail by luck.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
var rng = SeededRandom(state: 139)
for i in 0..<40 {
    let angle = Double.random(in: 15...165, using: &rng)
    let launch = Double.random(in: 0.5...7.5, using: &rng)
    let balls = [60, 90, 180][i % 3]
    let input = SolverInput(cols: 8, rows: 10,
        blocks: blocks.map { SolverBlock(row: $0.0, col: $0.1, kind: Calibrator.kind($0.2), hp: $0.3, hpKnown: true) },
        extraBalls: [], launchX: launch, ballRadius: trueRadius, ballCount: balls)
    let hits = Solver.hits(input, angle: angle, balls: balls)
    let outcomes = blocks.enumerated().map { BlockOutcome(r: $1.0, c: $1.1, kind: $1.2, hpBefore: $1.3, damage: hits[$0]) }
    history.append(TurnFacts(time: Double(i), rows: 10, cols: 8, launchX: launch, aimAngle: angle, ballsBefore: balls, ballsAfter: balls + 1,
                             rowsDropped: 1, blocks: outcomes, unreadBlocks: [], rings: [], newCells: [], ballColours: ["yellow": balls], framesPerSecond: nil))
}
let fitted = Calibrator.fit(history, current: PhysicsParams())
print("fitted radius", fitted.ballRadius, "accuracy", fitted.accuracy ?? -1, "minAngle", fitted.minAngle)
check(abs(fitted.ballRadius - trueRadius) < 0.001, "calibration finds the true ball size (0.21)")
check((fitted.accuracy ?? 0) > 0.95, "predicts the made-up shots it learned from")
check(fitted.minAngle > 10, "learns the flattest angle actually used")

// 2) Turn analysis reads aim, dropped rows and damage from a recorded turn.
func board(_ cells: [RecordedCell], balls: Int?) -> RecordedBoard {
    RecordedBoard(time: 0, rows: 10, cols: 8, launchX: 4.0, ballCount: balls, cells: cells, suggestedAngle: nil)
}
let beforeCells = [RecordedCell(r: 2, c: 1, kind: "sq", hp: 50, thumb: ""), RecordedCell(r: 3, c: 5, kind: "tri-TL", hp: 30, thumb: ""),
                   RecordedCell(r: 1, c: 6, kind: "ring", hp: nil, thumb: "")]
// after: everything moved down 3 rows; first block lost 20, the triangle is gone; three new rows on top
let afterCells = [RecordedCell(r: 5, c: 1, kind: "sq", hp: 30, thumb: ""),
                  RecordedCell(r: 0, c: 0, kind: "sq", hp: 95, thumb: ""), RecordedCell(r: 1, c: 3, kind: "unknown", hp: nil, thumb: "ff0000"),
                  RecordedCell(r: 2, c: 7, kind: "sq", hp: 95, thumb: "")]
let aim = 60.0, floorY = 10 - 0.165
var frames: [RecordedFrame] = []
for k in 1...6 {
    let d = Double(k) * 0.5
    frames.append(RecordedFrame(t: Double(k) * 0.08, balls: [BallBlob(x: 4.0 + d * cos(aim * .pi / 180), y: floorY - d * sin(aim * .pi / 180), n: 1, r: 240, g: 140, b: 210)]))
}
let turn = RecordedTurn(before: board(beforeCells, balls: 60), frames: frames, after: board(afterCells, balls: 245), endedBy: "board")
if let f = TurnAnalysis.analyse(turn) {
    print("aim", f.aimAngle, "rows dropped", f.rowsDropped, "damage", f.blocks.map { $0.damage }, "colours", f.ballColours)
    check(abs(f.aimAngle - 60) < 1.5, "reads the aim angle from the first frames")
    check(f.rowsDropped == 3, "sees that 3 rows dropped")
    check(f.blocks.map { $0.damage } == [20, 30], "works out damage per block, including destroyed ones")
    var stats = RuleStats(); stats.add(f)
    check(stats.ballJumps == [185], "records the +185 ball jump")
    check(stats.unknownLooks.count == 1, "keeps the look of a new special block")
    check(stats.ballColours["pink"] == 1, "counts ball colours")
    check(abs((f.framesPerSecond ?? 0) - 12.5) < 0.2, "measures the reading speed (12.5 frames/sec in this made-up shot)")
} else { check(false, "turn analysis returned nothing") }

// 3) Brain state survives saving and loading.
var brain = BrainState()
_ = brain.learn(turn)
let data = try! JSONEncoder().encode(brain)
let back = try! JSONDecoder().decode(BrainState.self, from: data)
check(back.history.count == 1 && back.rules.turns == 1, "learned state saves and loads (\(data.count) bytes)")

// 4) Believability of ball sizes concentrates on the true one, and forgiving mode switches off when predictions are good.
check((fitted.radiusWeights.max() ?? 0) > 0.5, "most belief goes to the true ball size")
check(fitted.robust == false, "switches to precise shots once predictions are good")
// 5) Self-check confidence: high when the physics is known, lower when it is not.
let input = SolverInput(cols: 8, rows: 10,
    blocks: blocks.map { SolverBlock(row: $0.0, col: $0.1, kind: Calibrator.kind($0.2), hp: $0.3, hpKnown: true) },
    extraBalls: [], launchX: 4.0, ballRadius: trueRadius, ballCount: 60)
if let r = Solver.solve(input) {
    let known = ShotPlanner.confidence(input: input, result: r, params: fitted)
    let unknown = ShotPlanner.confidence(input: input, result: r, params: PhysicsParams())
    print("confidence with learned physics", known, "with nothing learned", unknown, "candidates", r.candidates)
    check(known >= unknown, "confidence is not lower once the physics is learned")
    check(r.candidates.count >= 2, "keeps several candidate shots for the self-check")
}

// 6) Special bricks: a made-up icon at row 6, column 3 that hits every block in its row once per ball passing
//    through it. The learner must work that out from damage the balls alone can't explain.
let icon = String(repeating: "c040a0", count: 144)
let rowBlocks: [(Int, Int, String, Int)] = [(6,0,"sq",300),(6,1,"sq",300),(6,6,"sq",300),(6,7,"sq",300),(2,2,"sq",60),(3,5,"sq",80),(1,6,"sq",70)]
let trueEffect = SpecialEffect(offsets: [[0,-3],[0,-2],[0,-1],[0,1],[0,2],[0,3],[0,4]], perPass: 1)
var types: [SpecialType] = []
var fired = 0
for i in 0..<120 {
    let angle = Double.random(in: 20...160, using: &rng)
    let launch = Double.random(in: 0.5...7.5, using: &rng)
    var inp = SolverInput(cols: 8, rows: 10,
        blocks: rowBlocks.map { SolverBlock(row: $0.0, col: $0.1, kind: .square, hp: $0.3, hpKnown: true) },
        extraBalls: [], launchX: launch, ballRadius: trueRadius, ballCount: 40)
    inp.specials = [SolverSpecial(row: 6, col: 3, effect: trueEffect)]
    let sim = Solver.hitsAndPasses(inp, angle: angle, balls: 40)
    if sim.passes[0] > 0 { fired += 1 }
    let outcomes = rowBlocks.enumerated().map { BlockOutcome(r: $1.0, c: $1.1, kind: $1.2, hpBefore: $1.3, damage: sim.hits[$0]) }
    let facts = TurnFacts(time: Double(i), rows: 10, cols: 8, launchX: launch, aimAngle: angle, ballsBefore: 40, ballsAfter: 40,
                          rowsDropped: 1, blocks: outcomes, unreadBlocks: [], rings: [], newCells: [], ballColours: [:], framesPerSecond: nil,
                          specials: [RecordedCell(r: 6, c: 3, kind: "unknown", hp: nil, thumb: icon)])
    SpecialLearner.update(&types, facts: facts, radius: trueRadius)
}
print("special set off in", fired, "of 120 made-up shots; types seen:", types.count)
if let t = types.first, let learned = SpecialLearner.infer(t) {
    print("learned:", learned.summary, "offsets", learned.effect.offsets, "per pass", learned.effect.perPass)
    check(types.count == 1, "groups the icon as one type")
    check(learned.summary == "hits its row", "works out that it hits its row")
    check(Set(learned.effect.offsets.map { $0[1] }).isSubset(of: [-3, -2, -1, 1, 2, 3, 4]) && learned.effect.offsets.count >= 3, "finds the right squares")
    check(abs(learned.effect.perPass - 1) < 0.35, "works out about one hit per ball passing through")
} else { check(false, "learned nothing about the special brick") }


// Starburst: when its number runs out it destroys every block on its row, column and both diagonals.
do {
    var blocks = [SolverBlock(row: 5, col: 3, kind: .starburst, hp: 1, hpKnown: true)]
    let targets = [(5, 0), (5, 7), (0, 3), (2, 0), (2, 6), (7, 1), (7, 5)]   // row, column, both diagonals
    for (r, c) in targets { blocks.append(SolverBlock(row: r, col: c, kind: .square, hp: 500, hpKnown: true)) }
    blocks.append(SolverBlock(row: 1, col: 1, kind: .square, hp: 500, hpKnown: true))   // on no line: survives
    let inp = SolverInput(cols: 8, rows: 10, blocks: blocks, extraBalls: [], launchX: 3.5, ballRadius: 0.165, ballCount: 1)
    let hits = Solver.hits(inp, angle: 90, balls: 1)
    check(hits[0] == 1, "starburst takes the hit")
    check((1...targets.count).allSatisfy { hits[$0] >= 500 }, "starburst blast destroys every block on its 8 lines")
    check(hits.last! < 500, "starburst blast spares blocks off its lines")
}
// Laser ring: each ball flying through hits every block on its row (and/or column).
do {
    let blocks = [SolverBlock(row: 5, col: 0, kind: .square, hp: 2, hpKnown: true),
                  SolverBlock(row: 5, col: 7, kind: .square, hp: 2, hpKnown: true),
                  SolverBlock(row: 1, col: 6, kind: .square, hp: 50, hpKnown: true)]
    var inp = SolverInput(cols: 8, rows: 10, blocks: blocks, extraBalls: [], launchX: 3.5, ballRadius: 0.165, ballCount: 1)
    inp.lasers = [SolverLaser(row: 5, col: 3, horizontal: true, vertical: false)]
    let hits = Solver.hits(inp, angle: 90, balls: 1)
    print("laser row hits:", hits)
    check(hits[0] == 2 && hits[1] == 2, "a ball through a sideways laser (up and back down) hits its row twice")
    check(hits[2] == 0, "a sideways laser leaves other rows alone")
    inp.lasers = [SolverLaser(row: 5, col: 3, horizontal: true, vertical: true)]
    inp.blocks.append(SolverBlock(row: 9, col: 3, kind: .square, hp: 5, hpKnown: true))
    inp.launchX = 2.5
    let hits2 = Solver.hits(inp, angle: 80, balls: 1)
    check(hits2[3] >= 1, "a cross laser also hits its column")
}
print(failures == 0 ? "ALL LEARNING CHECKS PASSED" : "\(failures) LEARNING CHECKS FAILED")
exit(failures == 0 ? 0 : 1)
