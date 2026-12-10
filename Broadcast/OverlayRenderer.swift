import UIKit

/// Draws the picture that shows in the floating window: a copy of the board with the best shot line.
enum OverlayRenderer {
    static let width: CGFloat = 400
    static let header: CGFloat = 86

    static let bg = UIColor(red: 0.08, green: 0.10, blue: 0.20, alpha: 1)
    static let blockColor = UIColor(red: 0.35, green: 0.70, blue: 0.95, alpha: 1)
    static let unknownBlockColor = UIColor(red: 0.45, green: 0.50, blue: 0.65, alpha: 1)
    static let lineColor = UIColor(red: 1.0, green: 0.25, blue: 0.85, alpha: 1)

    static func message(_ title: String, _ detail: String) -> UIImage {
        let size = CGSize(width: width, height: 300)
        return UIGraphicsImageRenderer(size: size, format: format()).image { _ in
            bg.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
            draw(title, at: CGPoint(x: 20, y: 90), size: 30, weight: .bold, color: .white)
            draw(detail, at: CGPoint(x: 20, y: 140), size: 20, weight: .regular, color: UIColor(white: 0.8, alpha: 1), width: width - 40)
        }
    }

    static func shot(_ plan: ShotPlanner.Plan) -> UIImage {
        let board = plan.board
        let cell = width / CGFloat(board.cols)
        let size = CGSize(width: width, height: header + cell * CGFloat(board.rows))
        return UIGraphicsImageRenderer(size: size, format: format()).image { ctx in
            let g = ctx.cgContext
            bg.setFill(); UIRectFill(CGRect(origin: .zero, size: size))

            // Header: angle and direction.
            if let r = plan.result {
                let dir: String
                if abs(r.angle - 90) < 0.5 { dir = "straight up" }
                else if r.angle < 90 { dir = String(format: "%.1f° right of straight up", 90 - r.angle) }
                else { dir = String(format: "%.1f° left of straight up", r.angle - 90) }
                draw(dir, at: CGPoint(x: 14, y: 10), size: 26, weight: .heavy, color: lineColor)
                let ballsText = plan.ballCountWasRead ? "\(plan.input.ballCount) balls" : "\(plan.input.ballCount) balls (guess)"
                draw("Hits \(r.damage) · clears \(r.kills) · +ball \(r.pickups) · \(ballsText)",
                     at: CGPoint(x: 14, y: 50), size: 16, weight: .medium, color: UIColor(white: 0.85, alpha: 1))
            } else {
                draw("No good shot found", at: CGPoint(x: 14, y: 20), size: 26, weight: .heavy, color: .white)
            }

            g.translateBy(x: 0, y: header)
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
                case .square: pts = [tl, tr, br, bl]
                case .triangle(let c):
                    switch c {
                    case .topLeft: pts = [tl, tr, bl]
                    case .topRight: pts = [tl, tr, br]
                    case .bottomRight: pts = [tr, br, bl]
                    case .bottomLeft: pts = [tl, br, bl]
                    }
                case .extraBall: pts = []
                }
                guard let first = pts.first else { continue }
                path.move(to: first); pts.dropFirst().forEach { path.addLine(to: $0) }; path.close()
                (b.hpKnown ? blockColor : unknownBlockColor).setFill(); path.fill()
                let label = b.hpKnown ? "\(b.hp)" : "?"
                drawCentered(label, in: CGRect(x: x0, y: y0, width: s, height: s), size: cell * 0.36, color: UIColor(red: 0.05, green: 0.1, blue: 0.2, alpha: 1))
            }
            // +ball pickups.
            for e in plan.input.extraBalls {
                let c = CGPoint(x: CGFloat(e.x) * cell, y: CGFloat(e.y) * cell)
                let r = cell * 0.28
                UIColor.orange.setStroke()
                let p = UIBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); p.lineWidth = 3; p.stroke()
                drawCentered("+1", in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), size: cell * 0.26, color: .white)
            }
            // Shot line.
            if let r = plan.result, r.path.count >= 2 {
                let pts = r.path.prefix(7).map { CGPoint(x: CGFloat($0.x) * cell, y: CGFloat($0.y) * cell) }
                let line = UIBezierPath()
                line.move(to: pts[0]); pts.dropFirst().forEach { line.addLine(to: $0) }
                line.lineWidth = 5; line.lineJoinStyle = .round; line.lineCapStyle = .round
                lineColor.setStroke(); line.stroke()
            }
            // Launcher.
            if let lx = board.launchX {
                let c = CGPoint(x: CGFloat(lx) * cell, y: cell * CGFloat(board.rows) - cell * 0.18)
                UIColor(red: 1, green: 0.8, blue: 0.3, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: c.x - cell * 0.18, y: c.y - cell * 0.18, width: cell * 0.36, height: cell * 0.36)).fill()
            }
        }
    }

    private static func format() -> UIGraphicsImageRendererFormat {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; return f
    }

    private static func draw(_ s: String, at p: CGPoint, size: CGFloat, weight: UIFont.Weight, color: UIColor, width: CGFloat = 380) {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        (s as NSString).draw(with: CGRect(x: p.x, y: p.y, width: width, height: 200), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
    }

    private static func drawCentered(_ s: String, in r: CGRect, size: CGFloat, color: UIColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
        let ts = (s as NSString).size(withAttributes: attrs)
        (s as NSString).draw(at: CGPoint(x: r.midX - ts.width / 2, y: r.midY - ts.height / 2), withAttributes: attrs)
    }
}
