import MatchdayCore
import SwiftUI

enum PitchMode: String, CaseIterable { case ball = "Ball", shots = "Shots", lineups = "Line-ups" }

/// Pitch markings in metres, scaled to fit. Origin at the centre spot, y up.
struct PitchFrame {
    let length: Double, width: Double, rect: CGRect
    private var scale: CGFloat { rect.width / length }

    init(length: Double = 105, width: Double = 68, in size: CGSize) {
        self.length = length
        self.width = width
        let k = min((size.width - 16) / length, (size.height - 16) / width)
        rect = CGRect(x: (size.width - length * k) / 2, y: (size.height - width * k) / 2, width: length * k, height: width * k)
    }

    func metres(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.midX + x * scale, y: rect.midY - y * scale) }
    func spot(_ s: Spot) -> CGPoint { CGPoint(x: rect.minX + s.x / 100 * rect.width, y: rect.maxY - s.y / 100 * rect.height) }

    func draw(_ ctx: GraphicsContext) {
        ctx.fill(Path(roundedRect: rect.insetBy(dx: -8, dy: -8), cornerRadius: 6), with: .color(Ink.pitch))
        var p = Path(rect)
        p.move(to: metres(0, width / 2)); p.addLine(to: metres(0, -width / 2))
        p.addEllipse(in: CGRect(x: rect.midX - 9.15 * scale, y: rect.midY - 9.15 * scale, width: 18.3 * scale, height: 18.3 * scale))
        for s in [-1.0, 1] {
            let goal = s * length / 2
            func box(_ deep: Double, _ wide: Double) {
                let a = metres(goal, wide / 2), b = metres(goal - s * deep, -wide / 2)
                p.addRect(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
            }
            box(16.5, 40.32); box(5.5, 18.32); box(-0.8, 7.32)
            // The arc of the "D" outside the penalty area.
            let spot = metres(goal - s * 11, 0), open = 53.05
            let mid = s > 0 ? 180.0 : 0
            p.move(to: CGPoint(x: spot.x + 9.15 * scale * cos((mid - open) * .pi / 180), y: spot.y + 9.15 * scale * sin((mid - open) * .pi / 180)))
            p.addArc(center: spot, radius: 9.15 * scale, startAngle: .degrees(mid - open), endAngle: .degrees(mid + open), clockwise: false)
        }
        ctx.stroke(p, with: .color(Ink.pitchLine), lineWidth: 1.2)
    }
}

extension GraphicsContext {
    func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }

    /// Text on a dark plate, nudged to stay inside `bounds`.
    func plate(_ s: String, at c: CGPoint, in bounds: CGSize, size: CGFloat = 11) {
        let t = resolve(Text(s).font(.data(size, .medium)).foregroundStyle(Ink.primary)), m = t.measure(in: bounds)
        let x = min(max(c.x - m.width / 2, 6), bounds.width - m.width - 6), y = min(max(c.y - m.height / 2, 3), bounds.height - m.height - 3)
        let r = CGRect(x: x, y: y, width: m.width, height: m.height)
        fill(Path(roundedRect: r.insetBy(dx: -5, dy: -2), cornerRadius: 4), with: .color(Ink.page.opacity(0.85)))
        draw(t, in: r)
    }
}

struct EventPitch: View {
    let match: MatchDetail
    let time: Double
    let mode: PitchMode
    @State private var hover: CGPoint?

    var body: some View {
        VStack(spacing: 8) {
            Canvas { ctx, size in
                let f = PitchFrame(in: size)
                f.draw(ctx)
                switch mode {
                case .ball: ball(ctx, f, size)
                case .shots: shots(ctx, f, size)
                case .lineups: lineups(ctx, f, size)
                }
            }
            .onContinuousHover { p in if case .active(let q) = p { hover = q } else { hover = nil } }
            Text(caption).font(.system(size: 11)).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }

    private var caption: String {
        switch mode {
        case .ball:
            match.phase == .upcoming ? "The ball appears here once the match starts."
                : match.hasFullPositions || match.events.isEmpty
                ? "Last recorded place of the ball. It updates at shots, fouls, corners and offsides, not continuously."
                : "Only shots can be placed for this match."
        case .shots: "Filled: on target. Ring: off target or blocked. Ball: goal. Point at a shot for details."
        case .lineups: match.homeLineup.players.isEmpty ? "Line-ups are usually published about an hour before kick-off."
            : "\(match.home.shortName) \(match.homeLineup.formation ?? ""), \(match.away.shortName) \(match.awayLineup.formation ?? ""). Starting shape with substitutions, not live positions."
        }
    }

    private func ball(_ ctx: GraphicsContext, _ f: PitchFrame, _ size: CGSize) {
        let seen = match.located(upTo: time).suffix(6)
        guard let last = seen.last, let from = last.from else { return }
        for (i, e) in seen.dropLast().enumerated() {
            guard let s = e.from else { continue }
            ctx.fill(ctx.circle(f.spot(s), 5), with: .color((e.side ?? .home).colour.opacity(0.25 + 0.12 * Double(i))))
        }
        // Only a shot has a recorded path. Other gaps are left blank rather than guessed at.
        var at = f.spot(from)
        if let to = last.to {
            let start = at, end = f.spot(to), k = min(max((time - last.time) / 1.2, 0), 1)
            at = CGPoint(x: start.x + (end.x - start.x) * k, y: start.y + (end.y - start.y) * k)
            var line = Path()
            line.move(to: start)
            line.addLine(to: at)
            ctx.stroke(line, with: .color((last.side ?? .home).colour), style: .init(lineWidth: 2, dash: [5, 4]))
            ctx.stroke(ctx.circle(start, 5), with: .color((last.side ?? .home).colour), lineWidth: 2)
        }
        ctx.stroke(ctx.circle(at, 13), with: .color((last.side ?? .home).colour), lineWidth: 2)
        ctx.fill(ctx.circle(at, 6), with: .color(.white))
        let club = last.side.map { match.team($0).shortName } ?? ""
        let who = last.kind == .corner ? club : last.players.first ?? club
        ctx.plate("\(last.minute) \(last.kind.label), \(who)", at: CGPoint(x: at.x, y: at.y + (at.y > size.height - 50 ? -28 : 28)), in: size, size: 12)
    }

    private func shots(_ ctx: GraphicsContext, _ f: PitchFrame, _ size: CGSize) {
        var near: (MatchEvent, CGPoint)?
        for e in match.shots(upTo: time) {
            guard let s = e.from, let side = e.side else { continue }
            let c = f.spot(s)
            if let h = hover, hypot(h.x - c.x, h.y - c.y) < min(16, near.map { hypot(h.x - $0.1.x, h.y - $0.1.y) } ?? 16) { near = (e, c) }
            if e.kind.isGoal {
                ctx.fill(ctx.circle(c, 9), with: .color(side.colour))
                ctx.draw(Text(Image(systemName: "soccerball")).font(.system(size: 12)).foregroundStyle(.white), at: c)
            } else if e.kind.isOnTarget {
                ctx.fill(ctx.circle(c, 5.5), with: .color(side.colour))
                ctx.stroke(ctx.circle(c, 6.5), with: .color(Ink.pitch), lineWidth: 2)
            } else {
                ctx.stroke(ctx.circle(c, 4.5), with: .color(side.colour), lineWidth: 2)
            }
        }
        guard let (e, c) = near else { return }
        if let to = e.to {
            var line = Path()
            line.move(to: c)
            line.addLine(to: f.spot(to))
            ctx.stroke(line, with: .color(Ink.primary), style: .init(lineWidth: 1.5, dash: [4, 3]))
        }
        ctx.plate("\(e.minute) \(e.kind.label), \(e.players.first ?? "")", at: CGPoint(x: c.x, y: c.y - 24), in: size, size: 12)
    }

    private func lineups(_ ctx: GraphicsContext, _ f: PitchFrame, _ size: CGSize) {
        for side in [Side.home, .away] {
            for p in match.formation(side, at: match.phase == .upcoming ? .infinity : time) {
                let c = f.spot(p.spot)
                ctx.fill(ctx.circle(c, 12), with: .color(side.colour))
                ctx.draw(Text(p.player.number).font(.data(11, .bold)).foregroundStyle(.white), at: c)
                ctx.draw(Text(p.player.shortName).font(.system(size: 10.5)).foregroundStyle(Ink.primary), at: CGPoint(x: c.x, y: c.y + 20))
            }
        }
    }
}
