import MatchdayCore
import SwiftUI

struct MatchView: View {
    @Environment(MatchEngine.self) private var engine
    @AppStorage("pitch") private var pitch = PitchMode.ball
    @AppStorage("details") private var side = 0

    var body: some View {
        if let m = engine.match, let f = engine.selected {
            VStack(spacing: 10) {
                MatchHeader(match: m, fixture: f)
                HStack(spacing: 10) {
                    Panel {
                        HStack {
                            Picker("Pitch", selection: $pitch) { ForEach(PitchMode.allCases, id: \.self) { Text($0.rawValue) } }
                                .pickerStyle(.segmented).labelsHidden().frame(width: 250)
                            Spacer()
                            Text("\(m.home.shortName) attack right").font(.system(size: 11)).foregroundStyle(Ink.secondary)
                        }
                        EventPitch(match: m, time: engine.time, mode: pitch)
                    }
                    Panel {
                        Picker("Details", selection: $side) { Text("Commentary").tag(0); Text("Stats").tag(1) }
                            .pickerStyle(.segmented).labelsHidden()
                        if side == 0 { CommentaryList(match: m, time: engine.time) } else { StatsList(match: m, time: engine.time, isLatest: engine.isLatest) }
                    }
                    .frame(width: 320)
                }
                if m.timeRange != nil {
                    ShotsChart(match: m, time: engine.time).frame(height: 138)
                    ReplayBar()
                }
            }
        } else {
            VStack(spacing: 12) {
                if let e = engine.matchError {
                    Text(e)
                    if let f = engine.selected { Button("Try Again") { engine.open(f) } }
                } else if engine.selected != nil || engine.fixtures.isEmpty && engine.listError == nil { ProgressView() } else { Text("Choose a match.").foregroundStyle(Ink.secondary) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct MatchHeader: View {
    @Environment(MatchEngine.self) private var engine
    let match: MatchDetail
    let fixture: Fixture

    var body: some View {
        let t = engine.time, score = match.score(at: t), goals = match.goals(at: t)
        HStack(alignment: .top, spacing: 24) {
            team(match.home, .home, goals)
            VStack(spacing: 3) {
                if match.phase == .upcoming {
                    Text(fixture.date, format: .dateTime.hour().minute()).font(.data(30, .semibold))
                    Text(fixture.date, format: .dateTime.weekday(.wide).day().month()).foregroundStyle(Ink.secondary)
                } else {
                    // At the live edge trust the feed's own score; earlier, count the goals.
                    Text(engine.isLatest ? "\(match.homeScore) – \(match.awayScore)" : "\(score.home) – \(score.away)").font(.data(34, .bold))
                    if let p = match.shootout(at: t) { Text("Penalties \(p.home) – \(p.away)").font(.data(12)) }
                    HStack(spacing: 6) {
                        if match.phase == .live, engine.isLatest { Circle().fill(Ink.good).frame(width: 7, height: 7) }
                        Text(engine.isLatest ? (match.phase == .live && match.status != "HT" ? match.clock : match.status) : match.minute(at: t)).font(.data(13, .semibold))
                    }
                }
                if let e = engine.matchError { Text(e).foregroundStyle(Ink.warning).lineLimit(1) }
            }
            .font(.system(size: 12))
            .frame(width: 210)
            team(match.away, .away, goals)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(Ink.panel, in: RoundedRectangle(cornerRadius: 8))
        .help(match.venue ?? "")
    }

    private func team(_ team: Team, _ side: Side, _ goals: [MatchEvent]) -> some View {
        let mine = goals.filter { $0.side == side }
        let names = VStack(alignment: side == .home ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 8) {
                if side == .away { key(side) }
                Text(team.name).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                if side == .home { key(side) }
            }
            Text(scorers(mine))
            .font(.data(12)).foregroundStyle(Ink.secondary).lineLimit(2).multilineTextAlignment(side == .home ? .trailing : .leading)
        }
        return HStack(spacing: 14) {
            if side == .home { Spacer(minLength: 0); names; Badge(team: team, size: 52) } else { Badge(team: team, size: 52); names; Spacer(minLength: 0) }
        }
    }

    /// "Alysson 9', 37', Watkins 60' (pen)"
    private func scorers(_ goals: [MatchEvent]) -> String {
        var order: [String] = [], times: [String: [String]] = [:]
        for g in goals {
            let who = g.players.first?.split(separator: " ").last.map(String.init) ?? "Goal"
            if times[who] == nil { order.append(who) }
            times[who, default: []].append(g.minute + (g.kind == .penaltyGoal ? " (pen)" : g.kind == .ownGoal ? " (og)" : ""))
        }
        return order.map { "\($0) \(times[$0]!.joined(separator: ", "))" }.joined(separator: ", ")
    }

    private func key(_ s: Side) -> some View { RoundedRectangle(cornerRadius: 2).fill(s.colour).frame(width: 10, height: 10) }
}

struct CommentaryList: View {
    let match: MatchDetail
    let time: Double
    var body: some View {
        let lines = Array(match.events(upTo: match.phase == .upcoming ? .infinity : time).reversed())
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(lines) { e in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(e.minute).font(.data(11)).foregroundStyle(Ink.secondary).frame(width: 42, alignment: .leading)
                        Image(systemName: e.kind.symbol).font(.system(size: 10)).foregroundStyle(e.kind.tint).frame(width: 14).opacity(e.kind.symbol == "circle" ? 0 : 1)
                        Text(e.text).font(.system(size: 12, weight: e.kind.isGoal ? .semibold : .regular)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if lines.isEmpty { Text("Commentary starts shortly before kick-off.").font(.system(size: 12)).foregroundStyle(Ink.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension MatchEvent.Kind {
    var symbol: String {
        switch self {
        case .goal, .penaltyGoal, .ownGoal: "soccerball"
        case .yellow, .red: "rectangle.portrait.fill"
        case .substitution: "arrow.left.arrow.right"
        case .shotOnTarget, .shotOff, .shotBlocked, .woodwork, .penaltyMissed: "scope"
        case .corner: "flag"
        case .review: "tv"
        case .period: "clock"
        default: "circle"
        }
    }
    var tint: Color { self == .yellow ? Ink.warning : self == .red ? Ink.critical : isGoal ? Ink.primary : Ink.secondary }
    var label: String {
        switch self {
        case .goal: "Goal"; case .penaltyGoal: "Penalty scored"; case .ownGoal: "Own goal"; case .penaltyMissed: "Penalty missed"
        case .shotOnTarget: "Shot saved"; case .shotOff: "Shot wide"; case .shotBlocked: "Shot blocked"; case .woodwork: "Hit the woodwork"
        case .corner: "Corner"; case .foul: "Foul"; case .offside: "Offside"; case .handball: "Handball"
        default: "Play"
        }
    }
}

struct StatsList: View {
    let match: MatchDetail
    let time: Double
    let isLatest: Bool
    var body: some View {
        ScrollView {
            VStack(spacing: 13) {
                if match.phase == .upcoming { Text("Stats appear once the match starts.").foregroundStyle(Ink.secondary) } else {
                    ForEach(match.stats(at: time, isLatest: isLatest)) { s in
                        VStack(spacing: 5) {
                            HStack {
                                Text(show(s.home, s)).fontWeight(s.home > s.away ? .semibold : .regular)
                                Spacer()
                                Text(s.name).foregroundStyle(Ink.secondary)
                                Spacer()
                                Text(show(s.away, s)).fontWeight(s.away > s.home ? .semibold : .regular)
                            }
                            GeometryReader { g in
                                let total = s.home + s.away, w = g.size.width - 2
                                HStack(spacing: 2) {
                                    RoundedRectangle(cornerRadius: 2).fill(total > 0 ? Ink.home : Ink.line).frame(width: total > 0 ? w * s.home / total : w / 2)
                                    RoundedRectangle(cornerRadius: 2).fill(total > 0 ? Ink.away : Ink.line)
                                }
                            }
                            .frame(height: 4)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if !isLatest { Text("Counted from events up to this point. Possession and passing are only published for the whole match.").foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .font(.data(12))
        }
    }
    private func show(_ v: Double, _ s: TeamStat) -> String { "\(Int(v.rounded()))" + (s.isPercent ? "%" : "") }
}

/// Shots per five minutes: home above the line, away below, with goals marked.
struct ShotsChart: View {
    let match: MatchDetail
    let time: Double
    @State private var hover: Int?

    var body: some View {
        let (home, away) = match.shotsByFiveMinutes(upTo: time)
        Panel {
            HStack(spacing: 14) {
                Text("Shots every 5 minutes").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.secondary)
                ForEach([Side.home, .away], id: \.self) { s in
                    HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(s.colour).frame(width: 9, height: 9); Text(match.team(s).shortName) }
                }
                HStack(spacing: 5) { Image(systemName: "soccerball"); Text("Goal") }
                Spacer()
                if let h = hover, h < home.count { Text("\(h * 5)–\(h * 5 + 5)\([8, 17, 20, 23].contains(h) ? " + stoppage" : "") min: \(match.home.code) \(home[h]), \(match.away.code) \(away[h])") }
            }
            .font(.data(12))
            GeometryReader { g in
                Canvas { ctx, size in draw(ctx, size, home, away) }
                    .onContinuousHover { p in
                        if case .active(let q) = p { hover = min(max(Int(q.x / g.size.width * CGFloat(home.count)), 0), home.count - 1) } else { hover = nil }
                    }
            }
            .accessibilityLabel("Shots every five minutes. \(match.home.name) \(home.reduce(0, +)), \(match.away.name) \(away.reduce(0, +)).")
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ home: [Int], _ away: [Int]) {
        let h = size.height - 14, mid = h / 2, w = size.width / CGFloat(home.count)
        let unit = (mid - 13) / CGFloat(max(home.max() ?? 0, away.max() ?? 0, 3))
        if let hover { ctx.fill(Path(CGRect(x: CGFloat(hover) * w, y: 0, width: w, height: h)), with: .color(Ink.selected)) }
        for i in home.indices {
            let x = CGFloat(i) * w + 3
            for (n, up) in [(home[i], true), (away[i], false)] where n > 0 {
                let tall = CGFloat(n) * unit
                let r = CGRect(x: x, y: up ? mid - 1 - tall : mid + 1, width: w - 6, height: tall)
                let shape = UnevenRoundedRectangle(topLeadingRadius: up ? 3 : 0, bottomLeadingRadius: up ? 0 : 3, bottomTrailingRadius: up ? 0 : 3, topTrailingRadius: up ? 3 : 0)
                ctx.fill(shape.path(in: r), with: .color(up ? Ink.home : Ink.away))
            }
        }
        ctx.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)), with: .color(Ink.line))
        var stacked: [String: Int] = [:]
        for goal in match.goals(at: time) {
            let i = MatchDetail.bin(goal), up = goal.side == .home
            let n = stacked["\(i)\(up)", default: 0]
            stacked["\(i)\(up)"] = n + 1
            let tall = CGFloat(up ? home[i] : away[i]) * unit
            ctx.draw(Text(Image(systemName: "soccerball")).font(.system(size: 10)).foregroundStyle(Ink.primary),
                     at: CGPoint(x: (CGFloat(i) + 0.5) * w + CGFloat(n) * 12, y: up ? mid - tall - 8 : mid + tall + 8))
        }
        for m in stride(from: 0, through: home.count * 5, by: 15) {
            let anchor: UnitPoint = m == 0 ? .leading : m == home.count * 5 ? .trailing : .center
            ctx.draw(Text("\(m)'").font(.data(10)).foregroundStyle(Ink.secondary), at: CGPoint(x: CGFloat(m) / 5 * w, y: size.height - 5), anchor: anchor)
        }
    }
}

struct ReplayBar: View {
    @Environment(MatchEngine.self) private var engine
    var body: some View {
        if let range = engine.range, let m = engine.match {
            HStack(spacing: 14) {
                Button { engine.togglePlay() } label: { Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill").frame(width: 16) }
                    .help(engine.isLatest ? "Replay from kick-off (Space)" : engine.isPlaying ? "Pause (Space)" : "Play (Space)")
                    .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
                Text(m.minute(at: engine.time)).font(.data(13)).frame(width: 48, alignment: .trailing)
                Slider(value: Binding(get: { min(max(engine.time, range.lowerBound), range.upperBound) }, set: { engine.seek(to: $0) }), in: range)
                    .tint(Ink.secondary).accessibilityLabel("Match time")
                Picker("Speed", selection: Binding(get: { engine.speed }, set: { engine.setSpeed($0) })) {
                    ForEach([1.0, 10, 30, 60], id: \.self) { Text("\(Int($0))×") }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                Button(m.phase == .live ? "Go to Live" : "Full Time") { engine.showLatest() }.disabled(engine.isLatest)
            }
            .padding(.horizontal, 4).frame(height: 26)
        }
    }
}
