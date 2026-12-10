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

    public var signature: String {
        let c = cells.sorted { ($0.row, $0.col) < ($1.row, $1.col) }
            .map { "\($0.row),\($0.col),\($0.kind)" }.joined(separator: ";")
        let l = launchX.map { String(format: "%.1f", ($0 * 4).rounded() / 4) } ?? "-"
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
        if r > 200 && g > 150 && g < 235 && b < 140 { return ball }
        if r > 170 && g > 70 && g < 150 && b < 110 { return ring }
        if r > 215 && g > 215 && b > 215 { return white }
        if mx > 110 { return block }
        return other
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

        // Longest run of rows that are mostly board background.
        var bestStart = 0, bestEnd = -1, runStart = -1
        for y in 0...h {
            var isBoard = false
            if y < h {
                var c = 0
                for x in x0..<x1 where kinds[y * w + x] == board { c += 1 }
                isBoard = Double(c) / Double(x1 - x0) > 0.25
            }
            if isBoard { if runStart < 0 { runStart = y } }
            else if runStart >= 0 {
                if y - 1 - runStart > bestEnd - bestStart { bestStart = runStart; bestEnd = y - 1 }
                runStart = -1
            }
        }
        let y0 = bestStart, y1 = bestEnd + 1
        let cell = Double(x1 - x0) / Double(columns)
        let rows = Int((Double(y1 - y0) / cell).rounded())
        guard rows >= 6 && rows <= 16 else { return nil }

        func frac(_ kind: UInt8, _ rx0: Int, _ ry0: Int, _ rx1: Int, _ ry1: Int) -> Double {
            let ax0 = max(rx0, 0), ay0 = max(ry0, 0), ax1 = min(rx1, w), ay1 = min(ry1, h)
            guard ax1 > ax0, ay1 > ay0 else { return 0 }
            var c = 0
            for y in ay0..<ay1 { for x in ax0..<ax1 where kinds[y * w + x] == kind { c += 1 } }
            return Double(c) / Double((ax1 - ax0) * (ay1 - ay0))
        }

        var cells: [DetectedCell] = []
        let cs = Int(cell)
        let m = Int(Double(cs) * 0.12)
        for r in 0..<rows {
            for c in 0..<columns {
                let cx0 = Int(Double(x0) + Double(c) * cell), cy0 = Int(Double(y0) + Double(r) * cell)
                if frac(ring, cx0, cy0, cx0 + cs, cy0 + cs) > 0.03 && frac(white, cx0, cy0, cx0 + cs, cy0 + cs) > 0.03 {
                    cells.append(DetectedCell(row: r, col: c, kind: .extraBall)); continue
                }
                let ix0 = cx0 + m, iy0 = cy0 + m, n = cs - 2 * m, q = max(n / 3, 1)
                let total = frac(block, ix0, iy0, ix0 + n, iy0 + n)
                if total < 0.25 { continue }
                let corner: [Corner: Double] = [
                    .topLeft: frac(block, ix0, iy0, ix0 + q, iy0 + q),
                    .topRight: frac(block, ix0 + n - q, iy0, ix0 + n, iy0 + q),
                    .bottomLeft: frac(block, ix0, iy0 + n - q, ix0 + q, iy0 + n),
                    .bottomRight: frac(block, ix0 + n - q, iy0 + n - q, ix0 + n, iy0 + n),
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
                }
            }
        }

        // Resting ball on the floor marks the launch point.
        let bandTop = Int(Double(y1) - cell * 0.45)
        var sumX = 0, nBand = 0, flying = 0
        for y in y0..<y1 {
            for x in x0..<x1 where kinds[y * w + x] == ball {
                if y >= bandTop { sumX += x; nBand += 1 } else { flying += 1 }
            }
        }
        let launch: Double? = nBand >= 3 ? (Double(sumX) / Double(nBand) - Double(x0)) / cell : nil

        return DetectedBoard(originX: Double(x0), originY: Double(y0), cellSize: cell, cols: columns, rows: rows,
                             cells: cells, launchX: launch, flyingBallPixels: flying, imageWidth: w)
    }
}
