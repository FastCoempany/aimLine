import Foundation

/// Reads the angle of the game's own aim guide while the player is dragging.
public enum GuideReader {
    /// Angle in degrees above horizontal (90 = straight up, more than 90 = to the left), or nil when no guide is showing.
    public static func angle(board: DetectedBoard, launchX: Double, blockCells: Set<Int>) -> Double? {
        let w = board.imageWidth, h = board.imageHeight
        guard board.kinds.count == w * h else { return nil }
        let cell = board.cellSize
        let lx = board.originX + launchX * cell
        let ly = board.originY + (Double(board.rows) - 0.165) * cell
        var angles: [Double] = []
        let r0 = 0.9 * cell, r1 = 3.0 * cell
        let yTop = max(0, Int(ly - r1)), yBottom = min(h - 1, Int(ly - 0.3 * cell))
        let xLeft = max(Int(board.originX), Int(lx - r1)), xRight = min(Int(board.originX + cell * Double(board.cols)) - 1, Int(lx + r1))
        guard yBottom > yTop, xRight > xLeft else { return nil }
        for y in yTop...yBottom {
            for x in xLeft...xRight {
                let k = board.kinds[y * w + x]
                guard k == BoardDetector.block || k == BoardDetector.white || k == BoardDetector.ring else { continue }
                let c = Int((Double(x) - board.originX) / cell), r = Int((Double(y) - board.originY) / cell)
                if blockCells.contains(r * 100 + c) { continue }
                let dx = Double(x) - lx, dy = ly - Double(y)
                let d = (dx * dx + dy * dy).squareRoot()
                guard d >= r0, d <= r1 else { continue }
                angles.append(atan2(dy, dx) * 180 / .pi)
            }
        }
        guard angles.count >= 12 else { return nil }
        // The guide is one thin straight line from the ball, so its pixels share one angle; take the busiest 3° window.
        angles.sort()
        var bestCount = 0, bestStart = 0, j = 0
        for i in 0..<angles.count {
            while angles[i] - angles[j] > 3 { j += 1 }
            if i - j + 1 > bestCount { bestCount = i - j + 1; bestStart = j }
        }
        guard bestCount >= 10 else { return nil }
        let slice = angles[bestStart..<(bestStart + bestCount)]
        return slice.reduce(0, +) / Double(slice.count)
    }
}
