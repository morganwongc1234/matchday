import MatchdayCore
import SwiftUI

struct TrackedList: View {
    @Environment(TrackingEngine.self) private var engine
    var body: some View {
        Panel(title: "Matches with real tracking") {
            Text("Every player and the ball, ten times a second. Published free by SkillCorner from Australia's A-League, 2024/25. For the Premier League and Champions League, this kind of data is only sold commercially.")
                .font(.system(size: 11)).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(engine.matches) { m in
                        Button { engine.open(m) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.title).font(.system(size: 13)).lineLimit(1)
                                if let d = m.date { Text(d, format: .dateTime.day().month().year()).font(.system(size: 11)).foregroundStyle(Ink.secondary) }
                            }
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(m == engine.selected ? Ink.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Link("Data: SkillCorner Open Data (MIT)", destination: URL(string: "https://github.com/SkillCorner/opendata")!).font(.system(size: 11))
        }
    }
}

struct TrackingView: View {
    @Environment(TrackingEngine.self) private var engine
    @State private var picked: Int?

    var body: some View {
        Group {
            if let d = engine.data, let m = engine.selected, engine.state == .ready { content(d, m) } else {
                VStack(spacing: 12) {
                    switch engine.state {
                    case .downloading(let p):
                        ProgressView(value: p).frame(width: 260)
                        Text("Downloading about 90 MB, once per match")
                    case .preparing: ProgressView(); Text("Preparing")
                    case .failed(let why):
                        Text(why)
                        Button("Try Again") { if let m = engine.selected { engine.open(m) } else { Task { await engine.start() } } }
                    default: Text("Choose a match to watch the players move.")
                    }
                }
                .foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: engine.selected) { picked = nil }
    }

    private func content(_ d: TrackingData, _ m: TrackedMatch) -> some View {
        let f = d.frames[min(engine.frame, d.frames.count - 1)]
        return VStack(spacing: 10) {
            HStack(spacing: 20) {
                Text(m.title).font(.system(size: 18, weight: .semibold))
                key(.home, m.home)
                key(.away, m.away)
                Spacer()
                Text(f.possession.map { "Ball: \($0 == .home ? m.home : m.away)" } ?? "").foregroundStyle(Ink.secondary)
                Text(clock(f)).font(.data(18, .semibold))
            }
            .font(.system(size: 13)).padding(.horizontal, 4).frame(height: 30)
            HStack(spacing: 10) {
                Panel {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
                        Canvas { ctx, size in draw(ctx, size, d) }
                    }
                    .overlay { GeometryReader { g in Color.clear.contentShape(Rectangle()).onTapGesture { pick($0, g.size, d) } } }
                    .accessibilityLabel("Pitch with tracked players and ball")
                    Text(f.players.isEmpty ? "No tracking here: the broadcast had cut away from play."
                        : "Solid: seen on camera. Faded: off camera, estimated by SkillCorner. Click a player to follow them.")
                        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
                }
                playerList(d, f).frame(width: 250)
            }
            HStack(spacing: 14) {
                Button { engine.togglePlay() } label: { Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill").frame(width: 16) }
                    .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
                Slider(value: Binding(get: { Double(engine.frame) }, set: { engine.seek(to: Int($0)) }), in: 0...Double(d.frames.count - 1)).tint(Ink.secondary).accessibilityLabel("Match time")
                Picker("Speed", selection: Binding(get: { engine.speed }, set: { engine.setSpeed($0) })) { ForEach([1.0, 2, 4, 8], id: \.self) { Text("\(Int($0))×") } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 170)
            }
            .padding(.horizontal, 4).frame(height: 26)
        }
    }

    private func key(_ s: Side, _ name: String) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2).fill(s.colour).frame(width: 10, height: 10); Text(name) }
    }

    private func clock(_ f: TrackedFrame) -> String { String(format: "%d:%02d", Int(f.clock) / 60, Int(f.clock) % 60) + (f.period == 1 ? "  1st half" : "  2nd half") }

    private func playerList(_ d: TrackingData, _ f: TrackedFrame) -> some View {
        let on = f.players.compactMap { p in d.players[p.id] }.sorted { ($0.side == .home ? 0 : 1, $0.number) < ($1.side == .home ? 0 : 1, $1.number) }
        return Panel(title: "Speed now, km/h") {
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(on) { p in
                        Button { picked = picked == p.id ? nil : p.id } label: {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 1.5).fill(p.side.colour).frame(width: 3, height: 13)
                                Text("\(p.number)").foregroundStyle(Ink.secondary).frame(width: 20, alignment: .trailing)
                                Text(p.name).lineLimit(1)
                                Spacer()
                                Text(d.speed(p.id, at: engine.frame).map { String(format: "%.0f", $0) } ?? "–")
                            }
                            .font(.data(12)).padding(.horizontal, 6).padding(.vertical, 4)
                            .background(p.id == picked ? Ink.selected : .clear, in: RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(p.role)
                    }
                }
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ d: TrackingData) {
        let pitch = PitchFrame(length: d.length, width: d.width, in: size)
        pitch.draw(ctx)
        let now = engine.position(), f = d.moment(now)

        if let id = picked { // where the followed player has been over the last eight seconds
            var trail = Path(), open = false
            for i in stride(from: max(0, Int(now) - 80), through: Int(now), by: 2) {
                guard d.frames[i].period == f.period, let p = d.frames[i].players.first(where: { $0.id == id }) else { open = false; continue }
                let c = pitch.metres(p.x, p.y)
                if open { trail.addLine(to: c) } else { trail.move(to: c); open = true }
            }
            ctx.stroke(trail, with: .color(Ink.primary.opacity(0.6)), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        for p in f.players {
            guard let who = d.players[p.id] else { continue }
            let c = pitch.metres(p.x, p.y)
            var layer = ctx
            layer.opacity = p.seen ? 1 : 0.4
            layer.fill(ctx.circle(c, 10), with: .color(who.side.colour))
            layer.draw(Text("\(who.number)").font(.data(10, .bold)).foregroundStyle(.white), at: c)
            if p.id == picked {
                ctx.stroke(ctx.circle(c, 12), with: .color(.white), lineWidth: 2)
                ctx.plate(who.name, at: CGPoint(x: c.x, y: c.y - 24), in: size)
            }
        }
        if let b = f.ball {
            // The ball grows a little as it rises.
            let c = pitch.metres(b.x, b.y), r = 4.5 + min(max(b.z, 0), 12) * 0.35
            ctx.fill(ctx.circle(c, r + 1.5), with: .color(Ink.page))
            ctx.fill(ctx.circle(c, r), with: .color(.white))
        }
    }

    private func pick(_ at: CGPoint, _ size: CGSize, _ d: TrackingData) {
        let pitch = PitchFrame(length: d.length, width: d.width, in: size)
        let near = d.moment(engine.position()).players.map { p -> (Int, CGFloat) in
            let c = pitch.metres(p.x, p.y)
            return (p.id, hypot(c.x - at.x, c.y - at.y))
        }.min { $0.1 < $1.1 }
        picked = near.flatMap { $0.1 < 18 ? $0.0 : nil }
    }
}
