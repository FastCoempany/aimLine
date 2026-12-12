// Replays a day of real recorded shots through the app's own learning code and reports:
// how well the physics predicts the game's own hit count, and how the suggested shots compare with the shots fired.
// Usage: logcheck turns.jsonl
import Foundation

let args = CommandLine.arguments
guard args.count >= 2, let text = try? String(contentsOfFile: args[1], encoding: .utf8) else { print("usage: logcheck turns.jsonl"); exit(1) }
let decoder = JSONDecoder()
var turns: [RecordedTurn] = []
for line in text.split(separator: "\n") {
    if let t = try? decoder.decode(RecordedTurn.self, from: Data(line.utf8)) { turns.append(t) }
}
var facts = turns.compactMap { TurnAnalysis.analyse($0) }
// The ball count was often misread (blank, or "6" for 60): use 60 then, as the game shows on normal turns.
for i in facts.indices where (facts[i].ballsBefore ?? 0) < 10 { facts[i].ballsBefore = 60 }
let withCount = facts.filter { ($0.gameDamage ?? 0) > 0 }
print("shots in log: \(turns.count), analysed: \(facts.count), with the game's hit count: \(withCount.count)")

let fitted = Calibrator.fit(facts, current: PhysicsParams())
print(String(format: "fitted ball size %.3f, predicts %.0f%% of blocks, matches the game's hit count %.0f%%",
             fitted.ballRadius, (fitted.accuracy ?? 0) * 100, (fitted.gameCountAccuracy ?? 0) * 100))

func input(_ f: TurnFacts, radius: Double) -> SolverInput {
    let all = f.blocks + f.unreadBlocks
    var inp = SolverInput(cols: f.cols, rows: f.rows,
                          blocks: all.map { SolverBlock(row: $0.r, col: $0.c, kind: Calibrator.kind($0.kind), hp: $0.hpBefore, hpKnown: true) },
                          extraBalls: f.rings.map { Vec2(Double($0[1]) + 0.5, Double($0[0]) + 0.5) },
                          launchX: f.launchX, ballRadius: radius, ballCount: min(f.ballsBefore ?? 60, 200))
    inp.lasers = (f.lasers ?? []).map { SolverLaser(row: $0.r, col: $0.c, horizontal: $0.kind.contains("H"), vertical: $0.kind.contains("V")) }
    return inp
}
var followedN = 0, otherN = 0
var followedGame = 0.0, otherGame = 0.0, otherSuggestedPred = 0.0, otherActualPred = 0.0
var errors: [Double] = []
var bestBetter = 0, bestWorse = 0
for f in withCount {
    let inp = input(f, radius: fitted.ballRadius)
    let actualPred = Double(Solver.hits(inp, angle: f.aimAngle, balls: inp.ballCount).reduce(0, +))
    let game = Double(f.gameDamage!)
    errors.append(abs(actualPred - game) / game)
    guard let s = f.suggestedAngle else { continue }
    if abs(s - f.aimAngle) <= 1 { followedN += 1; followedGame += game; continue }
    let sugPred = Double(Solver.hits(inp, angle: s, balls: inp.ballCount).reduce(0, +))
    otherN += 1; otherGame += game; otherSuggestedPred += sugPred; otherActualPred += actualPred
    if sugPred > actualPred * 1.05 { bestBetter += 1 } else if sugPred < actualPred * 0.95 { bestWorse += 1 }
}
errors.sort()
if !errors.isEmpty {
    print(String(format: "prediction vs game hit count at the aim you fired: median off by %.0f%%, within 10%% on %d of %d shots",
                 errors[errors.count / 2] * 100, errors.filter { $0 <= 0.10 }.count, errors.count))
}
print("shots where you followed the suggestion (within 1°): \(followedN)" + (followedN > 0 ? String(format: ", average game hit count %.0f", followedGame / Double(followedN)) : ""))
if otherN > 0 {
    print(String(format: "shots where you didn't: %d, average game hit count %.0f; the model predicted %.0f for your shot and %.0f for its suggestion",
                 otherN, otherGame / Double(otherN), otherActualPred / Double(otherN), otherSuggestedPred / Double(otherN)))
    print("  the suggestion was predicted better on \(bestBetter), worse on \(bestWorse), about the same on \(otherN - bestBetter - bestWorse)")
}
// How many rows dropped after each shot, against how low the lowest block left by the shot sat.
var table: [Int: [Int: Int]] = [:]
for f in facts {
    let lowest = f.blocks.filter { $0.damage < $0.hpBefore }.map { $0.r }.max() ?? -1
    table[f.rowsDropped, default: [:]][lowest, default: 0] += 1
}
for k in table.keys.sorted() {
    print("rows dropped \(k): lowest surviving block row -> shots: " + table[k]!.keys.sorted().map { "\($0):\(table[k]![$0]!)" }.joined(separator: " "))
}
