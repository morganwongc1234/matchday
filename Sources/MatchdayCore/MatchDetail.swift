import Foundation

/// One match, queryable at any moment, so a replay never shows what hasn't happened yet.
public struct MatchDetail: Sendable {
    public let home: Team
    public let away: Team
    public let homeScore: Int
    public let awayScore: Int
    public let phase: Fixture.Phase
    public let status: String
    public let clock: String
    public let venue: String?
    public let events: [MatchEvent]
    public let homeLineup: Lineup
    public let awayLineup: Lineup
    let homeStats: [String: Double]
    let awayStats: [String: Double]
    /// False for older matches, where only shots can be placed.
    public let hasFullPositions: Bool

    public func team(_ s: Side) -> Team { s == .home ? home : away }

    // MARK: Time

    static let periodStart = [1: 0.0, 2: 2700, 3: 5400, 4: 6300]

    /// Real start time of each period, worked back from event times. The clock freezes in
    /// stoppage time, which only ever makes the estimate late, so the earliest one is right.
    public var periodStarts: [Int: Double] {
        var out: [Int: Double] = [:]
        for e in events where e.time > 0 && e.playID != nil {
            guard let base = Self.periodStart[e.period] else { continue }
            out[e.period] = min(out[e.period] ?? .infinity, e.time - max(0, e.clock - base))
        }
        return out
    }

    public var timeRange: ClosedRange<Double>? {
        guard let a = periodStarts[1], let b = events.last(where: { $0.time > 0 })?.time, b > a else { return nil }
        return a...(b + 5)
    }

    /// Breaks between periods, which playback jumps over.
    public var breaks: [ClosedRange<Double>] {
        let starts = periodStarts
        return events.compactMap { e in
            guard ["halftime", "end-regular-time", "end-extra-time"].contains(e.type) || e.type.hasPrefix("end-") && e.kind == .period,
                  let next = starts.values.filter({ $0 > e.time }).min(), next - e.time > 60 else { return nil }
            return (e.time + 10)...(next - 2)
        }
    }

    public func minute(at t: Double) -> String {
        let past = events.last { $0.time <= t && $0.kind == .period }
        if past?.type == "halftime", !breaks.isEmpty || phase != .finished,
           !(periodStarts[2].map { $0 <= t } ?? false) { return "HT" }
        if phase == .finished, let end = timeRange?.upperBound, t >= end - 5 { return "FT" }
        let starts = periodStarts.filter { $0.value <= t }
        guard let p = starts.keys.max(), let base = Self.periodStart[p] else { return "" }
        let minute = Int((base + t - starts[p]!) / 60) + 1
        let cap = [1: 45, 2: 90, 3: 105, 4: 120][p]!
        return minute > cap ? "\(cap)+\(minute - cap)'" : "\(minute)'"
    }

    public func events(upTo t: Double) -> ArraySlice<MatchEvent> {
        events[..<(events.firstIndex { $0.time > t } ?? events.endIndex)]
    }

    /// One entry per incident.
    static func incidents(_ e: ArraySlice<MatchEvent>) -> [MatchEvent] {
        var seen = Set<String>()
        return e.filter { $0.playID.map { seen.insert($0).inserted } ?? false }
    }

    // MARK: State at a moment

    /// Own goals are already credited to the side that benefits. Period 5 is the shootout.
    public func score(at t: Double) -> (home: Int, away: Int) {
        let goals = Self.incidents(events(upTo: t)).filter { $0.kind.isGoal && $0.period < 5 }
        return (goals.filter { $0.side == .home }.count, goals.filter { $0.side == .away }.count)
    }

    public func shootout(at t: Double) -> (home: Int, away: Int)? {
        let taken = Self.incidents(events(upTo: t)).filter { $0.period == 5 && ($0.kind == .penaltyGoal || $0.kind == .penaltyMissed) }
        guard !taken.isEmpty else { return nil }
        let scored = taken.filter { $0.kind == .penaltyGoal }
        return (scored.filter { $0.side == .home }.count, scored.filter { $0.side == .away }.count)
    }

    public func goals(at t: Double) -> [MatchEvent] {
        Self.incidents(events(upTo: t)).filter { $0.kind.isGoal && $0.period < 5 }
    }

    /// Incidents with a recorded place on the pitch, oldest first.
    public func located(upTo t: Double) -> [MatchEvent] {
        Self.incidents(events(upTo: t)).filter { $0.from != nil && $0.period < 5 }
    }

    public func shots(upTo t: Double) -> [MatchEvent] {
        Self.incidents(events(upTo: t)).filter { $0.kind.isShot && $0.period < 5 }
    }

    /// Full team statistics exist only for "now", so mid-replay we count from the events instead.
    public func stats(at t: Double, isLatest: Bool) -> [TeamStat] {
        if isLatest, !homeStats.isEmpty {
            func s(_ name: String, _ key: String, percent: Bool = false, scale: Double = 1) -> TeamStat? {
                guard let h = homeStats[key], let a = awayStats[key] else { return nil }
                return TeamStat(name: name, home: h * scale, away: a * scale, isPercent: percent)
            }
            return [s("Possession", "possessionPct", percent: true), s("Shots", "totalShots"), s("Shots on target", "shotsOnTarget"),
                    s("Blocked shots", "blockedShots"), s("Corners", "wonCorners"), s("Passes", "totalPasses"),
                    s("Pass accuracy", "passPct", percent: true, scale: 100), s("Crosses", "totalCrosses"), s("Tackles", "totalTackles"),
                    s("Interceptions", "interceptions"), s("Saves", "saves"), s("Fouls", "foulsCommitted"), s("Offsides", "offsides"),
                    s("Yellow cards", "yellowCards"), s("Red cards", "redCards")].compactMap { $0 }
        }
        let all = Self.incidents(events(upTo: t)).filter { $0.period < 5 }
        func count(_ name: String, _ test: (MatchEvent) -> Bool) -> TeamStat {
            TeamStat(name: name, home: Double(all.filter { $0.side == .home && test($0) }.count),
                     away: Double(all.filter { $0.side == .away && test($0) }.count), isPercent: false)
        }
        return [count("Shots") { $0.kind.isShot }, count("Shots on target") { $0.kind.isOnTarget }, count("Corners") { $0.kind == .corner },
                count("Fouls") { $0.kind == .foul || $0.kind == .handball } /* as the official count does */, count("Offsides") { $0.kind == .offside },
                count("Yellow cards") { $0.kind == .yellow }, count("Red cards") { $0.kind == .red }]
    }

    /// Shots in each five-minute stretch. Stoppage time counts towards the last stretch of its half.
    public func shotsByFiveMinutes(upTo t: Double) -> (home: [Int], away: [Int]) {
        let bins = events.contains { $0.period == 3 || $0.period == 4 } ? 24 : 18
        var h = Array(repeating: 0, count: bins), a = h
        for s in shots(upTo: t) { if s.side == .home { h[Self.bin(s)] += 1 } else if s.side == .away { a[Self.bin(s)] += 1 } }
        return (h, a)
    }

    public static func bin(_ e: MatchEvent) -> Int {
        let last = [1: 8, 2: 17, 3: 20, 4: 23][e.period] ?? 23, first = [1: 0, 2: 9, 3: 18, 4: 21][e.period] ?? 0
        return min(max(Int(e.clock / 300), first), last)
    }

    // MARK: Line-ups

    public struct Placed: Identifiable, Sendable {
        public let player: Player
        public let spot: Spot
        public var id: String { player.id }
    }

    /// The eleven on the pitch at `t`, in their starting shape. These are formation slots, not tracked positions.
    public func formation(_ side: Side, at t: Double) -> [Placed] {
        let l = side == .home ? homeLineup : awayLineup
        var on = Self.arrange(l)
        let past = Self.incidents(events(upTo: t))
        for e in past where e.kind == .substitution && e.side == side && e.players.count == 2 {
            guard let i = on.firstIndex(where: { $0.player.name == e.players[1] || $0.player.name == e.players[0] }) else { continue }
            let coming = on[i].player.name == e.players[1] ? e.players[0] : e.players[1]
            if let p = l.players.first(where: { $0.name == coming }) { on[i] = Placed(player: p, spot: on[i].spot) }
        }
        let off = Set(past.filter { $0.kind == .red && $0.side == side }.compactMap(\.players.first))
        on.removeAll { off.contains($0.player.name) }
        return side == .home ? on : on.map { Placed(player: $0.player, spot: Spot(x: 100 - $0.spot.x, y: 100 - $0.spot.y)) }
    }

    /// Splits the starters into the lines of the formation ("4-2-3-1"), back to front and left to right.
    static func arrange(_ l: Lineup) -> [Placed] {
        let starters = l.players.filter(\.isStarter)
        let outfield = starters.filter { $0.position != "G" }.sorted { (depth($0.position), lateral($0.position)) < (depth($1.position), lateral($1.position)) }
        var lines = (l.formation ?? "").split(separator: "-").compactMap { Int($0) }
        if lines.isEmpty || lines.reduce(0, +) != outfield.count { lines = outfield.count == 10 ? [4, 3, 3] : [max(outfield.count, 1)] }
        var out = starters.filter { $0.position == "G" }.map { Placed(player: $0, spot: Spot(x: 5, y: 50)) }
        var next = outfield[...]
        for (i, n) in lines.enumerated() {
            let row = next.prefix(n).sorted { lateral($0.position) < lateral($1.position) }
            next = next.dropFirst(n)
            let x = 15 + 30 * Double(i) / Double(max(lines.count - 1, 1))
            for (j, p) in row.enumerated() { out.append(Placed(player: p, spot: Spot(x: x, y: 100 - 100 * (Double(j) + 0.5) / Double(row.count)))) }
        }
        return out
    }

    static func depth(_ p: String) -> Int {
        switch p {
        case "SW", "LB", "RB", "CD", "CD-L", "CD-R": 1
        case "DM", "DM-L", "DM-R": 2
        case "CM", "CM-L", "CM-R", "LM", "RM": 3
        case "AM", "AM-L", "AM-R": 4
        case "LF", "RF", "CF-L", "CF-R": 5
        default: 6
        }
    }

    static func lateral(_ p: String) -> Int {
        if p.hasPrefix("L") { return 0 }
        if p.hasPrefix("R") { return 4 }
        return p.hasSuffix("-L") ? 1 : p.hasSuffix("-R") ? 3 : 2
    }
}
