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
        let blockKeys = Set(board.cells.filter { !$0.kind.isItem }.map { "\($0.row),\($0.col)" })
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
            // Ball count sits on the floor next to the launcher, written "x60". Text below the board (AimLine's own
            // window has numbers too) doesn't count, and a number with the "x" beats one without.
            if cy > (Double(board.rows) - 1.2) * cellSmall && cy < (Double(board.rows) + 0.15) * cellSmall {
                let lx = (board.launchX ?? Double(board.cols) / 2) * cellSmall
                let d = abs(cx - lx) - (hasX ? 10_000 : 0)
                if d < bestBallDistance && value > 0 && value < 2000 {
                    bestBallDistance = d; reading.ballCount = value
                }
            }
        }
        // Second try, one square at a time, for blocks whose number wasn't read: a block glowing red near the
        // bottom (the danger row) washes out its number for the whole-board pass. Each square is turned to grey and
        // its contrast stretched so the dark digits stand out again.
        let missing = blockKeys.filter { reading.blockHP[$0] == nil }.sorted { a, b in
            (Int(a.split(separator: ",")[0]) ?? 0) > (Int(b.split(separator: ",")[0]) ?? 0)   // lowest rows first
        }
        for key in missing.prefix(10) {
            let p = key.split(separator: ",").compactMap { Int($0) }
            guard p.count == 2 else { continue }
            let inset = cellFull * 0.08
            let cellRect = CGRect(x: board.originX * f + Double(p[1]) * cellFull + inset,
                                  y: board.originY * f + Double(p[0]) * cellFull + inset,
                                  width: cellFull - 2 * inset, height: cellFull - 2 * inset).integral
                .intersection(CGRect(x: 0, y: 0, width: fullImage.width, height: fullImage.height))
            if let v = readOne(fullImage: fullImage, rect: cellRect) { reading.blockHP[key] = v }
        }
        return reading
    }

    /// Reads the game's running count of hits, shown in large digits above the middle of the board while a shot
    /// is going (and for a moment after). Returns nil when there's no number there (while aiming the game shows a
    /// progress bar in that spot instead).
    public static func readShotCounter(fullImage: CGImage, board: DetectedBoard) -> Int? {
        let rect = counterRect(board: board, fullWidth: fullImage.width, fullHeight: fullImage.height)
        guard rect.width > 20, rect.height > 10, let crop = fullImage.cropping(to: rect) else { return nil }
        return readCounter(crop: crop)
    }

    /// Where the hit count sits in a full-size frame (top-left origin).
    public static func counterRect(board: DetectedBoard, fullWidth: Int, fullHeight: Int) -> CGRect {
        let f = Double(fullWidth) / Double(board.imageWidth)
        let cell = board.cellSize * f
        return CGRect(x: board.originX * f + 2.0 * cell, y: board.originY * f - 1.6 * cell,
                      width: 4.0 * cell, height: 1.55 * cell).integral
            .intersection(CGRect(x: 0, y: 0, width: fullWidth, height: fullHeight))
    }

    /// Reads the hit count from an image of just the area above the board.
    public static func readCounter(crop: CGImage) -> Int? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: crop, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        var best: (Int, CGFloat)? = nil
        for obs in request.results ?? [] {
            guard let cand = obs.topCandidates(1).first, cand.confidence >= 0.3 else { continue }
            let digits = cand.string.lowercased().replacingOccurrences(of: "o", with: "0").filter { $0.isNumber }
            guard !digits.isEmpty, digits.count <= 5, let v = Int(digits) else { continue }
            let size = obs.boundingBox.height
            if best == nil || size > best!.1 { best = (v, size) }   // the counter is the biggest text there
        }
        return best?.0
    }

    /// Reads a single number from one square, after turning it grey and stretching its contrast.
    static func readOne(fullImage: CGImage, rect: CGRect) -> Int? {
        guard rect.width > 8, rect.height > 8, let crop = fullImage.cropping(to: rect) else { return nil }
        let w = 160, h = 160
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let raw = ctx.data else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = raw.bindMemory(to: UInt8.self, capacity: w * h)
        // Stretch the middle 90% of brightness values to the full range.
        var hist = [Int](repeating: 0, count: 256)
        for i in 0..<(w * h) { hist[Int(px[i])] += 1 }
        var lo = 0, hi = 255, acc = 0
        for v in 0..<256 { acc += hist[v]; if acc > w * h / 20 { lo = v; break } }
        acc = 0
        for v in stride(from: 255, through: 0, by: -1) { acc += hist[v]; if acc > w * h / 20 { hi = v; break } }
        if hi - lo > 10 {
            for i in 0..<(w * h) {
                let v = (Int(px[i]) - lo) * 255 / (hi - lo)
                px[i] = UInt8(max(0, min(255, v)))
            }
        }
        guard let img = ctx.makeImage() else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: img, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        var best: (Int, Float)? = nil
        for obs in request.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let digits = cand.string.lowercased().replacingOccurrences(of: "o", with: "0").filter { $0.isNumber }
            guard !digits.isEmpty, digits.count <= 4, let v = Int(digits), v > 0 else { continue }
            if best == nil || cand.confidence > best!.1 { best = (v, cand.confidence) }
        }
        return best?.0
    }
}
