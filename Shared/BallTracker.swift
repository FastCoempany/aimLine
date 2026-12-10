import Foundation

/// A ball (or a few touching balls) seen in one frame. Positions are in cell units.
public struct BallBlob: Codable {
    public var x: Double
    public var y: Double
    public var n: Int          // estimated number of balls in the blob
    public var r: Int          // average colour
    public var g: Int
    public var b: Int
}

public enum BallTracker {
    /// Finds balls as small, compact solid blobs that sit outside the given block cells.
    /// `blockCells` should come from the last board seen at rest, since balls crowding a cell can look like a block mid-shot.
    public static func find(board: DetectedBoard, image: PixelImage, blockCells: Set<Int>) -> [BallBlob] {
        let w = board.imageWidth, h = board.imageHeight
        let kinds = board.kinds
        guard kinds.count == w * h, h > 0 else { return [] }
        let cell = board.cellSize
        let x0 = Int(board.originX), y0 = Int(board.originY)
        let x1 = min(w, Int(board.originX + cell * Double(board.cols)))
        let y1 = min(h, Int(board.originY + cell * Double(board.rows)))
        let ballArea = Double.pi * pow(0.165 * cell, 2)

        @inline(__always) func usable(_ x: Int, _ y: Int) -> Bool {
            let k = kinds[y * w + x]
            guard k == BoardDetector.block || k == BoardDetector.ring else { return false }
            let c = Int((Double(x) - board.originX) / cell), r = Int((Double(y) - board.originY) / cell)
            return !blockCells.contains(r * 100 + c)
        }

        var seen = [Bool](repeating: false, count: w * h)
        var out: [BallBlob] = []
        var stack: [Int] = []
        for y in max(y0, 0)..<y1 {
            for x in max(x0, 0)..<x1 {
                let i = y * w + x
                if seen[i] || !usable(x, y) { continue }
                seen[i] = true; stack = [i]
                var count = 0, sx = 0, sy = 0, sr = 0, sg = 0, sb = 0
                var minX = x, maxX = x, minY = y, maxY = y
                while let j = stack.popLast() {
                    let px = j % w, py = j / w
                    count += 1; sx += px; sy += py
                    sb += Int(image.data[j * 4]); sg += Int(image.data[j * 4 + 1]); sr += Int(image.data[j * 4 + 2])
                    minX = min(minX, px); maxX = max(maxX, px); minY = min(minY, py); maxY = max(maxY, py)
                    for (nx, ny) in [(px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1)] {
                        guard nx >= x0, nx < x1, ny >= y0, ny < y1 else { continue }
                        let k = ny * w + nx
                        if !seen[k] && usable(nx, ny) { seen[k] = true; stack.append(k) }
                    }
                }
                guard Double(count) >= ballArea * 0.35 else { continue }
                let fill = Double(count) / Double((maxX - minX + 1) * (maxY - minY + 1))
                guard fill >= 0.45 else { continue }   // long thin streaks are the aim guide or trails
                out.append(BallBlob(
                    x: ((Double(sx) / Double(count) - board.originX) / cell * 100).rounded() / 100,
                    y: ((Double(sy) / Double(count) - board.originY) / cell * 100).rounded() / 100,
                    n: max(1, Int((Double(count) / ballArea).rounded())),
                    r: sr / count, g: sg / count, b: sb / count))
            }
        }
        return out
    }

    /// 12×12 colour thumbnail of one cell, as hex RGB, for learning what special blocks look like.
    public static func thumbnail(board: DetectedBoard, image: PixelImage, row: Int, col: Int, size: Int = 12) -> String {
        let cell = board.cellSize
        var hex = ""
        hex.reserveCapacity(size * size * 6)
        for ty in 0..<size {
            for tx in 0..<size {
                let fx0 = board.originX + (Double(col) + Double(tx) / Double(size)) * cell
                let fy0 = board.originY + (Double(row) + Double(ty) / Double(size)) * cell
                let step = cell / Double(size)
                var r = 0, g = 0, b = 0, n = 0
                var yy = fy0
                while yy < fy0 + step {
                    var xx = fx0
                    while xx < fx0 + step {
                        let px = Int(xx), py = Int(yy)
                        if px >= 0, py >= 0, px < image.width, py < image.height {
                            let i = (py * image.width + px) * 4
                            b += Int(image.data[i]); g += Int(image.data[i + 1]); r += Int(image.data[i + 2]); n += 1
                        }
                        xx += 1
                    }
                    yy += 1
                }
                n = max(n, 1)
                hex += String(format: "%02x%02x%02x", r / n, g / n, b / n)
            }
        }
        return hex
    }
}
