// Command-line check of the detector + solver on saved screenshots.
// Usage: solvecli input.png output.png
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3,
      let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    print("usage: solvecli input.png output.png"); exit(1)
}

let detectWidth = 300
guard let small = PixelImage(cgImage: full, targetWidth: detectWidth),
      let board = BoardDetector.detect(small) else { print("FAIL: no board found"); exit(2) }
let scale = Double(full.width) / Double(detectWidth)
print("board origin=(\(board.originX),\(board.originY)) cell=\(board.cellSize) rows=\(board.rows) launchX=\(board.launchX.map { String($0) } ?? "nil") flying=\(board.flyingBallPixels)")
for c in board.cells { print("  cell r\(c.row) c\(c.col) \(c.kind)") }
// Special pieces this screenshot is known to hold (TestBoards/<name>.specials: "row col kind" per line).
let specialsFile = args[1].replacingOccurrences(of: ".png", with: ".specials")
if let text = try? String(contentsOfFile: specialsFile, encoding: .utf8) {
    for line in text.split(separator: "\n") where !line.hasPrefix("#") {
        let p = line.split(separator: " ")
        guard p.count == 3, let r = Int(p[0]), let c = Int(p[1]) else { continue }
        let found = board.cells.first { $0.row == r && $0.col == c }.map { CellKindCode.code($0.kind) } ?? "nothing"
        if found == String(p[2]) { print("special r\(r) c\(c) \(found): OK") }
        else { print("FAIL: expected \(p[2]) at r\(r) c\(c), found \(found)"); exit(6) }
    }
    let unexpected = board.cells.filter { k in
        switch k.kind { case .starburst, .laser: return !text.contains("\(k.row) \(k.col) ") ; default: return false }
    }
    if let u = unexpected.first { print("FAIL: unexpected \(CellKindCode.code(u.kind)) at r\(u.row) c\(u.col)"); exit(7) }
}

let t0 = Date()
guard let plan = ShotPlanner.plan(fullImage: full, board: board, detectScale: scale) else {
    print("FAIL: no launch point"); exit(3)
}
// Numbers this screenshot is known to show (TestBoards/<name>.hp: "row col number" per line).
if let text = try? String(contentsOfFile: args[1].replacingOccurrences(of: ".png", with: ".hp"), encoding: .utf8) {
    for line in text.split(separator: "\n") where !line.hasPrefix("#") {
        let p = line.split(separator: " ").compactMap { Int($0) }
        guard p.count == 3 else { continue }
        let b = plan.input.blocks.first { $0.row == p[0] && $0.col == p[1] }
        if let b = b, b.hpKnown, b.hp == p[2] { print("number r\(p[0]) c\(p[1]) = \(p[2]): OK") }
        else { print("FAIL: expected \(p[2]) at r\(p[0]) c\(p[1]), read \(b.map { $0.hpKnown ? String($0.hp) : "nothing" } ?? "no block")"); exit(8) }
    }
}
print("blocks:", plan.input.blocks.map { "r\($0.row)c\($0.col)=\($0.hp)\($0.hpKnown ? "" : "?")" }.joined(separator: " "))
if let want = try? String(contentsOfFile: args[1].replacingOccurrences(of: ".png", with: ".balls"), encoding: .utf8),
   let n = Int(want.trimmingCharacters(in: .whitespacesAndNewlines)) {
    if plan.ballCountWasRead && plan.ballCountShown == n { print("ball count \(n): OK") }
    else { print("FAIL: ball count should be \(n), read \(plan.ballCountWasRead ? String(plan.ballCountShown) : "nothing")"); exit(9) }
}
if let want = try? String(contentsOfFile: args[1].replacingOccurrences(of: ".png", with: ".counter"), encoding: .utf8),
   let n = Int(want.trimmingCharacters(in: .whitespacesAndNewlines)) {
    let got = NumberReader.readShotCounter(fullImage: full, board: board)
    if got == n { print("hit count above the board \(n): OK") }
    else { print("FAIL: hit count above the board should be \(n), read \(got.map(String.init) ?? "nothing")"); exit(10) }
}
print("balls:", plan.ballCountShown, "simulated:", plan.input.ballCount, plan.ballCountWasRead ? "(read)" : "(default)")
guard let r = plan.result else { print("FAIL: no result"); exit(4) }
let blockCells = Set(board.cells.filter { !$0.kind.isItem }.map { $0.row * 100 + $0.col })
let tracked = BallTracker.find(board: board, image: small, blockCells: blockCells)
print("ball blobs:", tracked.count, "balls:", tracked.reduce(0) { $0 + $1.n })
let snap = TurnRecorder.snapshot(plan: plan, image: small)
let rec = TurnRecorder()
var emitted: RecordedTurn?
rec.onTurn = { emitted = $0 }
rec.boardAtRest(snap, blockCells: blockCells)
rec.activeFrame(board: board, image: small)
rec.boardAtRest(snap, blockCells: blockCells)
// A one-frame "shot" is too short to be real and must be dropped, not learned from.
if emitted == nil { print("recorder drops a too-short shot: OK") }
else { print("FAIL: recorder kept a one-frame shot"); exit(5) }
if let json = try? JSONEncoder().encode(snap) { print("board snapshot bytes:", json.count, "cells:", snap.cells.count) }
if let lx = board.launchX {
    let cellsForGuide = Set(board.cells.filter { !$0.kind.isItem && $0.kind != .unknown }.map { $0.row * 100 + $0.col })
    print("GUIDE angle:", GuideReader.angle(board: board, launchX: lx, blockCells: cellsForGuide).map { String(format: "%.1f", $0) } ?? "none")
}
print("AIM:", plan.landmark?.text ?? "none", "| room for error ±", plan.result?.tolerance ?? -1)
let t1 = Date()
if let q = ShotPlanner.plan(fullImage: full, board: board, detectScale: scale, quick: true) {
    print(String(format: "QUICK angle=%.1f time=%.2fs aim: %@", q.result?.angle ?? -1, Date().timeIntervalSince(t1), q.landmark?.text ?? "none"))
}
do {
    let hits = Solver.hits(plan.input, angle: r.angle, balls: plan.input.ballCount)
    let danger = plan.input.blocks.indices.filter { plan.input.blocks[$0].row >= plan.input.rows - 3 }
    print("danger rows after best shot:", danger.map { i in
        let b = plan.input.blocks[i]; return "r\(b.row)c\(b.col) \(b.hp)->\(max(0, b.hp - hits[i]))" }.joined(separator: " "))
}
print(String(format: "BEST angle=%.1f dmg=%d kills=%d pickups=%d time=%.2fs", r.angle, r.damage, r.kills, r.pickups, Date().timeIntervalSince(t0)))

// Draw the path on the screenshot.
let w = full.width, h = full.height
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(full, in: CGRect(x: 0, y: 0, width: w, height: h))
ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
func px(_ v: Vec2) -> CGPoint {
    CGPoint(x: (board.originX + v.x * board.cellSize) * scale, y: (board.originY + v.y * board.cellSize) * scale)
}
ctx.setLineWidth(8); ctx.setStrokeColor(CGColor(red: 1, green: 0, blue: 1, alpha: 1))
let pts = r.path.prefix(8).map(px)
if let first = pts.first { ctx.move(to: first); for p in pts.dropFirst() { ctx.addLine(to: p) }; ctx.strokePath() }
ctx.setStrokeColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1)); ctx.setLineWidth(4)
for c in board.cells {
    ctx.stroke(CGRect(x: (board.originX + Double(c.col) * board.cellSize) * scale,
                      y: (board.originY + Double(c.row) * board.cellSize) * scale,
                      width: board.cellSize * scale, height: board.cellSize * scale).insetBy(dx: 6, dy: 6))
}
if let out = ctx.makeImage(),
   let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil) {
    CGImageDestinationAddImage(dest, out, nil); CGImageDestinationFinalize(dest)
}
print("OK")
