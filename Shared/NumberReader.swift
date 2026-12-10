import Foundation
import CoreGraphics
import Vision

/// Reads the hit-point numbers on blocks and the ball count near the launcher.
public enum NumberReader {

    public struct Reading {
        public var blockHP: [String: Int]   // key "row,col"
        public var ballCount: Int?
        /// Numbers found on squares the pixel test didn't call a block (glowing or special blocks).
        public var extraBlocks: [String: Int] = [:]
    }

    /// `fullImage` is the full-resolution frame. `board` was detected on a copy that was `scale` times smaller.
    public static func read(fullImage: CGImage, board: DetectedBoard, detectScale: Double) -> Reading {
        var reading = Reading(blockHP: [:], ballCount: nil)
        let f = Double(fullImage.width) / Double(board.imageWidth) // detect px -> full px
        let cellFull = board.cellSize * f
        let rect = CGRect(x: board.originX * f, y: board.originY * f,
                          width: Double(board.cols) * cellFull,
                          height: (Double(board.rows) + 0.8) * cellFull).integral
            .intersection(CGRect(x: 0, y: 0, width: fullImage.width, height: fullImage.height))
        guard let crop = fullImage.cropping(to: rect) else { return reading }

        // Half size keeps memory low inside the broadcast extension.
        let s = min(1.0, 640.0 / Double(crop.width))
        let sw = Int(Double(crop.width) * s), sh = Int(Double(crop.height) * s)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return reading }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: sw, height: sh))
        guard let small = ctx.makeImage() else { return reading }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.012
        let handler = VNImageRequestHandler(cgImage: small, options: [:])
        do { try handler.perform([request]) } catch { return reading }
        guard let results = request.results else { return reading }

        let cellSmall = cellFull * s
        let blockKeys = Set(board.cells.filter { $0.kind != .extraBall }.map { "\($0.row),\($0.col)" })
        var bestBallDistance = Double.greatestFiniteMagnitude

        for obs in results {
            guard let text = obs.topCandidates(1).first?.string else { continue }
            let cleaned = text.lowercased().replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "o", with: "0")
            let hasX = cleaned.hasPrefix("x") || cleaned.hasPrefix("×")
            let digits = cleaned.filter { $0.isNumber }
            guard !digits.isEmpty, digits.count <= 4, let value = Int(digits) else { continue }
            let bb = obs.boundingBox
            let cx = bb.midX * Double(sw), cy = (1 - bb.midY) * Double(sh)
            let col = Int(cx / cellSmall), row = Int(cy / cellSmall)
            let key = "\(row),\(col)"
            if !hasX && blockKeys.contains(key) {
                reading.blockHP[key] = value
                continue
            }
            let ringKeys = Set(board.cells.filter { $0.kind == .extraBall }.map { "\($0.row),\($0.col)" })
            if !hasX && row >= 0 && row < board.rows - 1 && col >= 0 && col < board.cols && !ringKeys.contains(key) && value > 0 {
                reading.extraBlocks[key] = value
                continue
            }
            // Ball count sits near the floor, close to the launcher.
            if cy > (Double(board.rows) - 1.2) * cellSmall {
                let lx = (board.launchX ?? Double(board.cols) / 2) * cellSmall
                let d = abs(cx - lx)
                if d < bestBallDistance && value > 0 && value < 2000 {
                    bestBallDistance = d; reading.ballCount = value
                }
            }
        }
        return reading
    }
}
