import UIKit

/// Draws the picture that shows in the floating window: a copy of the board with the best shot line.
enum OverlayRenderer {
    static let width: CGFloat = 400
    static let header: CGFloat = 142

    static let bg = UIColor(white: 0.09, alpha: 1)   // neutral grey: the detector ignores it
    static let blockColor = UIColor(white: 0.36, alpha: 1)
    static let unknownBlockColor = UIColor(white: 0.22, alpha: 1)
    static let lineColor = UIColor(red: 1.0, green: 0.25, blue: 0.85, alpha: 1)

    // Wide and short, so the floating window fits in the strip under the game board.
    static let canvas = CGSize(width: 960, height: 470)   // same shape as the panel under the board

    static func message(_ title: String, _ detail: String) -> UIImage {
        let size = canvas
        return UIGraphicsImageRenderer(size: size, format: format()).image { _ in
            bg.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
            draw(title, at: CGPoint(x: 36, y: 110), size: 46, weight: .bold, color: .white, width: size.width - 72)
            draw(detail, at: CGPoint(x: 36, y: 185), size: 32, weight: .regular, color: UIColor(white: 0.8, alpha: 1), width: size.width - 72)
        }
    }

    /// What the player is aiming at right now, read from the game's guide.
    struct Live {
        var angle: Double
        var onTarget: Bool
        var ratio: Double      // how well this aim does compared with the best shot
        var damage: Int
        var kills: Int
    }

    static func shot(_ plan: ShotPlanner.Plan, learned: PhysicsParams = PhysicsParams(), live: Live? = nil) -> UIImage {
        let liveAngle = live?.angle
        let board = plan.board
        let size = canvas
        let pad: CGFloat = 16
        let cell = min((size.height - 2 * pad) / CGFloat(board.rows), 52)
        let boardW = cell * CGFloat(board.cols)
        let textX = pad + boardW + 28, textW = size.width - textX - pad
        return UIGraphicsImageRenderer(size: size, format: format()).image { ctx in
            let g = ctx.cgContext
            bg.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
            if live?.onTarget == true {
                let frame = UIBezierPath(rect: CGRect(origin: .zero, size: size).insetBy(dx: 7, dy: 7))
                frame.lineWidth = 14; UIColor(red: 0.3, green: 1, blue: 0.4, alpha: 1).setStroke(); frame.stroke()
            }
            let width = boardW   // the board drawing below uses this for its grid lines

            // Header: what to aim at, then the angle, then what to expect.
            if let r = plan.result {
                let dir: String
                if abs(r.angle - 90) < 0.5 { dir = "straight up" }
                else if r.angle < 90 { dir = String(format: "%.1f° right of straight up", 90 - r.angle) }
                else { dir = String(format: "%.1f° left of straight up", r.angle - 90) }
                let aimText = plan.landmark?.text ?? dir
                draw(aimText, at: CGPoint(x: textX, y: 18), size: 50, weight: .heavy, color: lineColor, width: textW)
                let room = r.tolerance < 0.25 ? "precise shot, no room for error"
                    : r.tolerance < 1 ? String(format: "precise shot, ±%.2g°", r.tolerance)
                    : String(format: "forgiving, ±%.0f°", r.tolerance)
                if let lv = live {
                    let diff = r.angle - lv.angle          // positive: the line needs to turn left (counter-clockwise)
                    let msg = lv.onTarget ? "ON TARGET — shoot"
                        : String(format: "Turn the line %@ %.1f°", diff > 0 ? "LEFT" : "RIGHT", abs(diff))
                    draw(msg, at: CGPoint(x: textX, y: 196), size: 40, weight: .heavy,
                         color: lv.onTarget ? UIColor(red: 0.3, green: 1, blue: 0.4, alpha: 1) : UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1), width: textW)
                    draw(String(format: "Your aim: hits %d · clears %d · %.0f%% of the best shot", lv.damage, lv.kills, min(lv.ratio, 1.5) * 100),
                         at: CGPoint(x: textX, y: 252), size: 24, weight: .semibold, color: .white, width: textW)
                } else {
                    draw((plan.landmark == nil ? "" : dir + "\n") + room, at: CGPoint(x: textX, y: 205), size: 32, weight: .semibold, color: .white, width: textW)
                }
                let ballsText = plan.ballCountWasRead ? "\(plan.ballCountShown) balls" : "\(plan.ballCountShown) balls (guess)"
                let stats = plan.quick ? "Quick answer · reading the numbers…" : "Hits \(r.damage) · clears \(r.kills) · +ball \(r.pickups) · \(ballsText)"
                let conf = plan.confidence >= 0.97 ? "97%+ sure this is the best shot"
                    : String(format: "%.0f%% sure this is the best shot", plan.confidence * 100)
                if let r = plan.result, plan.bottomLeft == 0, Solver.outcome(plan.input, angle: r.angle).setsUpBonus {
                    draw("Likely sets up the 180-ball bonus", at: CGPoint(x: textX, y: 300), size: 26, weight: .bold,
                         color: UIColor(red: 1, green: 0.4, blue: 0.85, alpha: 1), width: textW)
                } else if plan.bottomLeft > 0 {
                    // Honest warning: nothing clears the block about to land on the floor.
                    draw(plan.bottomLeft == 1 ? "No shot clears the bottom block" : "No shot clears the bottom blocks",
                         at: CGPoint(x: textX, y: 300), size: 26, weight: .bold, color: UIColor(red: 1, green: 0.35, blue: 0.3, alpha: 1), width: textW)
                } else {
                    draw(conf, at: CGPoint(x: textX, y: 300), size: 26, weight: .bold,
                         color: plan.confidence >= 0.97 ? UIColor(red: 0.3, green: 1, blue: 0.4, alpha: 1) : UIColor(white: 0.9, alpha: 1), width: textW)
                }
                draw(stats, at: CGPoint(x: textX, y: 340), size: 22, weight: .medium, color: UIColor(white: 0.85, alpha: 1), width: textW)
                let learnText: String
                if learned.shotsLearned == 0 { learnText = "Learning starts after your first shot" }
                else if let a = learned.accuracy { learnText = "Learned from \(learned.shotsLearned) shots · predicts \(Int((a * 100).rounded()))% of blocks" }
                else { learnText = "Learned from \(learned.shotsLearned) shots · checking predictions after 3" }
                let countText = learned.gameCountAccuracy.map { " · matches the game's hit count \(Int(($0 * 100).rounded()))%" } ?? ""
                draw(learnText + countText + (learned.robust ? " · forgiving shots only" : ""), at: CGPoint(x: textX, y: 405), size: 22, weight: .regular, color: UIColor(white: 0.65, alpha: 1), width: textW)
            } else {
                draw("No good shot found", at: CGPoint(x: textX, y: 30), size: 40, weight: .heavy, color: .white, width: textW)
            }

            g.translateBy(x: pad, y: pad)
            // Grid.
            UIColor(white: 1, alpha: 0.06).setStroke()
            for i in 0...board.cols { g.move(to: CGPoint(x: CGFloat(i) * cell, y: 0)); g.addLine(to: CGPoint(x: CGFloat(i) * cell, y: cell * CGFloat(board.rows))) }
            for i in 0...board.rows { g.move(to: CGPoint(x: 0, y: CGFloat(i) * cell)); g.addLine(to: CGPoint(x: width, y: CGFloat(i) * cell)) }
            g.setLineWidth(1); g.strokePath()

            // Blocks.
            for b in plan.input.blocks {
                let x0 = CGFloat(b.col) * cell + 2, y0 = CGFloat(b.row) * cell + 2, s = cell - 4
                let path = UIBezierPath()
                let pts: [CGPoint]
                let tl = CGPoint(x: x0, y: y0), tr = CGPoint(x: x0 + s, y: y0)
                let br = CGPoint(x: x0 + s, y: y0 + s), bl = CGPoint(x: x0, y: y0 + s)
                switch b.kind {
                case .square, .unknown, .starburst: pts = [tl, tr, br, bl]
                case .triangle(let c):
                    switch c {
                    case .topLeft: pts = [tl, tr, bl]
                    case .topRight: pts = [tl, tr, br]
                    case .bottomRight: pts = [tr, br, bl]
                    case .bottomLeft: pts = [tl, br, bl]
                    }
                case .extraBall, .laser: pts = []
                }
                guard let first = pts.first else { continue }
                path.move(to: first); pts.dropFirst().forEach { path.addLine(to: $0) }; path.close()
                (b.hpKnown ? blockColor : unknownBlockColor).setFill(); path.fill()
                if b.kind == .starburst {
                    // Starburst: an orange frame so it stands out on the mini board.
                    UIColor(red: 1, green: 0.62, blue: 0.1, alpha: 1).setStroke(); path.lineWidth = 3; path.stroke()
                }
                let label = b.hpKnown ? "\(b.hp)" : "?"
                drawCentered(label, in: CGRect(x: x0, y: y0, width: s, height: s), size: cell * 0.36, color: UIColor(white: 0.95, alpha: 1))
            }
            // +ball pickups.
            for e in plan.input.extraBalls {
                let c = CGPoint(x: CGFloat(e.x) * cell, y: CGFloat(e.y) * cell)
                let r = cell * 0.28
                UIColor(white: 0.9, alpha: 1).setStroke()
                let p = UIBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); p.lineWidth = 3; p.stroke()
                drawCentered("+1", in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), size: cell * 0.26, color: .white)
            }
            // Laser rings: a pink circle with its bar(s).
            for l in plan.input.lasers {
                let c = CGPoint(x: (CGFloat(l.col) + 0.5) * cell, y: (CGFloat(l.row) + 0.5) * cell)
                let r = cell * 0.32
                UIColor(red: 1, green: 0.3, blue: 0.7, alpha: 1).setStroke()
                let p = UIBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); p.lineWidth = 3; p.stroke()
                let bar = UIBezierPath()
                if l.horizontal { bar.move(to: CGPoint(x: c.x - r, y: c.y)); bar.addLine(to: CGPoint(x: c.x + r, y: c.y)) }
                if l.vertical { bar.move(to: CGPoint(x: c.x, y: c.y - r)); bar.addLine(to: CGPoint(x: c.x, y: c.y + r)) }
                UIColor(red: 1, green: 0.9, blue: 0.5, alpha: 1).setStroke(); bar.lineWidth = 2; bar.stroke()
            }
            // Shot line.
            if let r = plan.result, r.path.count >= 2 {
                let pts = r.path.prefix(7).map { CGPoint(x: CGFloat($0.x) * cell, y: CGFloat($0.y) * cell) }
                let line = UIBezierPath()
                line.move(to: pts[0]); pts.dropFirst().forEach { line.addLine(to: $0) }
                line.lineWidth = 5; line.lineJoinStyle = .round; line.lineCapStyle = .round
                lineColor.setStroke(); line.stroke()
            }
            // The player's current aim, read from the game's guide.
            if let live = liveAngle, let lx = board.launchX {
                let start = CGPoint(x: CGFloat(lx) * cell, y: cell * CGFloat(board.rows) - cell * 0.165)
                let a = live * .pi / 180
                let len = cell * 4
                let cur = UIBezierPath()
                cur.move(to: start); cur.addLine(to: CGPoint(x: start.x + CGFloat(cos(a)) * len, y: start.y - CGFloat(sin(a)) * len))
                cur.lineWidth = 4; cur.setLineDash([8, 6], count: 2, phase: 0)
                UIColor(red: 0.3, green: 0.9, blue: 1, alpha: 1).setStroke(); cur.stroke()
            }
            // Aim point.
            if let m = plan.landmark {
                let c = CGPoint(x: CGFloat(m.point.x) * cell, y: CGFloat(m.point.y) * cell)
                let ring = UIBezierPath(ovalIn: CGRect(x: c.x - cell * 0.32, y: c.y - cell * 0.32, width: cell * 0.64, height: cell * 0.64))
                ring.lineWidth = 4; UIColor.white.setStroke(); ring.stroke()
            }
            // Launcher.
            if let lx = board.launchX {
                let c = CGPoint(x: CGFloat(lx) * cell, y: cell * CGFloat(board.rows) - cell * 0.18)
                UIColor(white: 0.95, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: c.x - cell * 0.18, y: c.y - cell * 0.18, width: cell * 0.36, height: cell * 0.36)).fill()
            }
        }
    }

    private static func format() -> UIGraphicsImageRendererFormat {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; return f
    }

    private static func draw(_ s: String, at p: CGPoint, size: CGFloat, weight: UIFont.Weight, color: UIColor, width: CGFloat = 900) {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        (s as NSString).draw(with: CGRect(x: p.x, y: p.y, width: width, height: 200), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
    }

    private static func drawCentered(_ s: String, in r: CGRect, size: CGFloat, color: UIColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
        let ts = (s as NSString).size(withAttributes: attrs)
        (s as NSString).draw(at: CGPoint(x: r.midX - ts.width / 2, y: r.midY - ts.height / 2), withAttributes: attrs)
    }
}
