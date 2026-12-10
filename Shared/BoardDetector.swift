import Foundation
import CoreGraphics

/// A small BGRA copy of a screen frame, top row first.
public struct PixelImage {
    public let width: Int
    public let height: Int
    public var data: [UInt8]

    public init?(cgImage: CGImage, targetWidth: Int) {
        let w = targetWidth
        let h = Int((Double(cgImage.height) * Double(w) / Double(cgImage.width)).rounded())
        guard w > 0, h > 0, let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        width = w; height = h; data = buf
    }
}

public struct DetectedCell {
    public var row: Int
    public var col: Int
    public var kind: CellKind
}

public struct DetectedBoard {
    /// Board rectangle in the coordinates of the PixelImage that was analysed.
    public var originX: Double
    public var originY: Double
    public var cellSize: Double
    public var cols: Int
    public var rows: Int
    public var cells: [DetectedCell]
    /// Where the balls launch from, in cell units, if a resting ball was found on the floor.
    public var launchX: Double?
    /// Ball pixels above the floor band. A high count means a shot is in the air.
    public var flyingBallPixels: Int
    public var imageWidth: Int
    /// Pixel classes of the analysed image, kept so the ball tracker can reuse them.
    public var kinds: [UInt8] = []
    public var imageHeight: Int = 0

    public var signature: String {
        let c = cells.sorted { ($0.row, $0.col) < ($1.row, $1.col) }
            .map { "\($0.row),\($0.col),\($0.kind)" }.joined(separator: ";")
        let l = launchX.map { String(format: "%.1f", ($0 * 2).rounded() / 2) } ?? "-"
        return "\(rows)x\(cols)|\(l)|\(c)"
    }
}

public enum BoardDetector {
    static let other: UInt8 = 0, board: UInt8 = 1, ball: UInt8 = 2, ring: UInt8 = 3, white: UInt8 = 4, block: UInt8 = 5, hidden: UInt8 = 6

    @inline(__always) static func classify(r: Int, g: Int, b: Int) -> UInt8 {
        let mx = max(r, max(g, b)), mn = min(r, min(g, b))
        if mx < 80 && b > r + 15 { return board }
        // AimLine's own floating window is drawn in neutral dark grey so it is never mistaken for the board.
        if mx < 70 && mx - mn < 14 { return hidden }
        if r > 215 && g > 215 && b > 215 { return white }
        if mx > 90 {
            // Blocks and balls come in many colours, so anything solid counts. The +ball ring's orange is kept apart.
            if r > 170 && g > 70 && g < 150 && b < 110 { return ring }
            return block
        }
        return other
    }

    /// The red warning triangles (and red glow) the game puts on the bottom row when blocks get close.
    @inline(__always) static func warningRed(_ img: PixelImage, _ i: Int) -> Bool {
        let b = Int(img.data[i * 4]), g = Int(img.data[i * 4 + 1]), r = Int(img.data[i * 4 + 2])
        return r > 140 && g < 110 && b < 110 && r > g + 70
    }

    public static func detect(_ img: PixelImage, columns: Int = 8) -> DetectedBoard? {
        let w = img.width, h = img.height
        var kinds = [UInt8](repeating: 0, count: w * h)
        img.data.withUnsafeBufferPointer { p in
            for i in 0..<(w * h) {
                let b = Int(p[i * 4]), g = Int(p[i * 4 + 1]), r = Int(p[i * 4 + 2])
                kinds[i] = classify(r: r, g: g, b: b)
            }
        }
        // Columns that are mostly board background.
        var colCount = [Int](repeating: 0, count: w)
        for y in 0..<h { for x in 0..<w where kinds[y * w + x] == board { colCount[x] += 1 } }
        let colIdx = (0..<w).filter { Double(colCount[$0]) / Double(h) > 0.25 }
        guard let x0 = colIdx.first, let xl = colIdx.last else { return nil }
        let x1 = xl + 1
        guard Double(x1 - x0) > 0.6 * Double(w) else { return nil }

        // Rows that are mostly board background, grouped into runs. A row packed with blocks breaks a run, so runs
        // separated by up to 3 rows of blocks are joined; the biggest group is the board.
        var runs: [(Int, Int)] = []
        var runStart = -1
        for y in 0...h {
            var isBoard = false
            if y < h {
                var c = 0
                for x in x0..<x1 where kinds[y * w + x] == board { c += 1 }
                isBoard = Double(c) / Double(x1 - x0) > 0.25
            }
            if isBoard { if runStart < 0 { runStart = y } }
            else if runStart >= 0 { runs.append((runStart, y - 1)); runStart = -1 }
        }
        let cellGuess = Double(x1 - x0) / Double(columns)
        runs = runs.filter { Double($0.1 - $0.0 + 1) >= cellGuess * 0.4 }
        guard !runs.isEmpty else { return nil }
        var groups: [(Int, Int, Int)] = []   // start, end, board rows inside
        for r in runs {
            if var g = groups.last, Double(r.0 - g.1) <= cellGuess * 3.2 {
                g.1 = r.1; g.2 += r.1 - r.0 + 1; groups[groups.count - 1] = g
            } else { groups.append((r.0, r.1, r.1 - r.0 + 1)) }
        }
        var best = groups.max { $0.2 < $1.2 }!
        // Stretch to the board's real edges: the warning row at the bottom (red triangles) and a row packed with
        // blocks at the top still show some board colour between the shapes.
        func loose(_ y: Int) -> Bool {
            guard y >= 0 && y < h else { return false }
            var c = 0
            for x in x0..<x1 where kinds[y * w + x] == board { c += 1 }
            return Double(c) / Double(x1 - x0) > 0.06
        }
        while loose(best.1 + 1) { best.1 += 1 }
        while loose(best.0 - 1) { best.0 -= 1 }
        // Measure from the top edge: the game's top row is always empty, so the edge there is clean, while the
        // bottom can be hidden by the red danger glow. The board is 10 rows (more only if clearly taller).
        let cell = cellGuess
        let spanRows = Int((Double(best.1 + 1 - best.0) / cell).rounded())
        let rows = spanRows >= 12 ? min(spanRows, 14) : 10
        let y0 = best.0
        let y1 = min(h, Int((Double(y0) + Double(rows) * cell).rounded()))

        func frac(_ kind: UInt8, _ rx0: Int, _ ry0: Int, _ rx1: Int, _ ry1: Int) -> Double {
            let ax0 = max(rx0, 0), ay0 = max(ry0, 0), ax1 = min(rx1, w), ay1 = min(ry1, h)
            guard ax1 > ax0, ay1 > ay0 else { return 0 }
            var c = 0
            for y in ay0..<ay1 { for x in ax0..<ax1 where kinds[y * w + x] == kind { c += 1 } }
            return Double(c) / Double((ax1 - ax0) * (ay1 - ay0))
        }

        func solid(_ rx0: Int, _ ry0: Int, _ rx1: Int, _ ry1: Int) -> Double {
            frac(block, rx0, ry0, rx1, ry1) + frac(ring, rx0, ry0, rx1, ry1)
        }

        var cells: [DetectedCell] = []
        let cs = Int(cell)
        let m = Int(Double(cs) * 0.12)
        for r in 0..<rows {
            for c in 0..<columns {
                let cx0 = Int(Double(x0) + Double(c) * cell), cy0 = Int(Double(y0) + Double(r) * cell)
                if frac(ring, cx0, cy0, cx0 + cs, cy0 + cs) > 0.03 && frac(white, cx0, cy0, cx0 + cs, cy0 + cs) > 0.03
                    && solid(cx0, cy0, cx0 + cs, cy0 + cs) < 0.45 {
                    cells.append(DetectedCell(row: r, col: c, kind: .extraBall)); continue
                }
                let ix0 = cx0 + m, iy0 = cy0 + m, n = cs - 2 * m, q = max(n / 3, 1)
                let total = solid(ix0, iy0, ix0 + n, iy0 + n)
                if total < 0.25 { continue }
                let corner: [Corner: Double] = [
                    .topLeft: solid(ix0, iy0, ix0 + q, iy0 + q),
                    .topRight: solid(ix0 + n - q, iy0, ix0 + n, iy0 + q),
                    .bottomLeft: solid(ix0, iy0 + n - q, ix0 + q, iy0 + n),
                    .bottomRight: solid(ix0 + n - q, iy0 + n - q, ix0 + n, iy0 + n),
                ]
                let full = corner.filter { $0.value > 0.5 }.map { $0.key }
                let empty = corner.filter { $0.value < 0.15 }.map { $0.key }
                let covered = frac(hidden, ix0, iy0, ix0 + n, iy0 + n)
                if covered > 0.2 {
                    // Partly under the floating window: count it as a square block.
                    cells.append(DetectedCell(row: r, col: c, kind: .square))
                } else if empty.count == 1 && !full.isEmpty {
                    cells.append(DetectedCell(row: r, col: c, kind: .triangle(rightAngleAt: empty[0].opposite)))
                } else if full.count >= 3 {
                    cells.append(DetectedCell(row: r, col: c, kind: .square))
                } else if total > 0.45 {
                    cells.append(DetectedCell(row: r, col: c, kind: .unknown))
                }
            }
        }

        // The resting ball on the floor marks the launch point: the compact, ball-sized blob in the floor band.
        let bandTop = Int(Double(y1) - cell * 0.5)
        let ballArea = Double.pi * pow(0.165 * cell, 2)
        var launch: Double? = nil
        do {
            var seen = [Bool](repeating: false, count: w * h)
            var bestScore = 0.0
            for y in max(bandTop, 0)..<min(y1, h) {
                for x in x0..<x1 {
                    let i = y * w + x
                    let k0 = kinds[i]
                    guard !seen[i], k0 == block || k0 == ring, !Self.warningRed(img, i) else { continue }
                    seen[i] = true
                    var stack = [i], count = 0, sx = 0, minX = x, maxX = x, minY = y, maxY = y
                    var satSum = 0, lowX = 0, lowN = 0
                    let lowLine = Int(Double(y1) - cell * 0.2)
                    while let j = stack.popLast() {
                        let px = j % w, py = j / w
                        count += 1; sx += px
                        let bb = Int(img.data[j * 4]), gg = Int(img.data[j * 4 + 1]), rr = Int(img.data[j * 4 + 2])
                        satSum += max(rr, gg, bb) - min(rr, gg, bb)
                        if py >= lowLine { lowX += px; lowN += 1 }
                        minX = min(minX, px); maxX = max(maxX, px); minY = min(minY, py); maxY = max(maxY, py)
                        for (nx, ny) in [(px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1)] {
                            guard nx >= x0, nx < x1, ny >= max(bandTop, 0), ny < min(y1, h) else { continue }
                            let n = ny * w + nx
                            let kn = kinds[n]
                            if !seen[n] && (kn == block || kn == ring) && !Self.warningRed(img, n) { seen[n] = true; stack.append(n) }
                        }
                    }
                    let fill = Double(count) / Double((maxX - minX + 1) * (maxY - minY + 1))
                    let size = Double(count) / ballArea
                    // Balls are strongly coloured; the grey "x60" label is not.
                    guard size > 0.35, size < 3, fill > 0.4, satSum / max(count, 1) > 60 else { continue }
                    // closest to one ball in size and most round wins
                    let score = fill / (1 + abs(1 - size))
                    if score > bestScore {
                        bestScore = score
                        // the bottom of the ball rests on the floor, clear of the glow trail above it
                        let cx = lowN >= 3 ? Double(lowX) / Double(lowN) : Double(sx) / Double(count)
                        launch = (cx - Double(x0)) / cell
                    }
                }
            }
        }
        if launch == nil {
            var hist = [Double](repeating: 0, count: x1 - x0)
            for y in max(bandTop, 0)..<min(y1, h) {
                for x in x0..<x1 { let k = kinds[y * w + x]; if (k == block || k == ring) && !Self.warningRed(img, y * w + x) { hist[x - x0] += 1 } }
            }
            let win = max(Int(cell * 0.3), 1)
            var bestX = 0, bestSum = 0.0, run = 0.0
            for i in 0..<hist.count {
                run += hist[i]; if i >= win { run -= hist[i - win] }
                if run > bestSum { bestSum = run; bestX = i - win / 2 }
            }
            if bestSum >= 3 { launch = Double(max(bestX, 0)) / cell }
        }

        // Solid pixels in empty cells above the floor: balls in the air or the game's own aim guide.
        let occupied = Set(cells.map { $0.row * 100 + $0.col })
        var flying = 0
        for r in 0..<rows {
            for c in 0..<columns where !occupied.contains(r * 100 + c) {
                let cx0 = Int(Double(x0) + Double(c) * cell), cy0 = Int(Double(y0) + Double(r) * cell)
                let ye = min(cy0 + cs, bandTop, h)
                guard ye > cy0 else { continue }
                for y in cy0..<ye { for x in cx0..<min(cx0 + cs, w) { let k = kinds[y * w + x]; if k == block || k == ring { flying += 1 } } }
            }
        }

        return DetectedBoard(originX: Double(x0), originY: Double(y0), cellSize: cell, cols: columns, rows: rows,
                             cells: cells, launchX: launch, flyingBallPixels: flying, imageWidth: w,
                             kinds: kinds, imageHeight: h)
    }
}
