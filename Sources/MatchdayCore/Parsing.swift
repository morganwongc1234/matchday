import Foundation

enum Parse {
    static func root(_ data: Data) throws -> JSON {
        guard let o = try JSONSerialization.jsonObject(with: data) as? JSON else { throw FeedError.unreadable }
        return o
    }

    /// ESPN uses both "2026-12-19T17:30Z" and "2026-12-19T17:30:50Z".
    static func date(_ s: String?) -> Date? {
        guard var s else { return nil }
        if s.count == 17 { s = s.dropLast() + ":00Z" }
        return try? Date(s, strategy: .iso8601)
    }

    // MARK: Fixtures and table

    static func fixtures(_ data: Data, _ competition: Competition) throws -> [Fixture] {
        try root(data).list("events").compactMap { e in
            guard let id = e.string("id"), let date = date(e.string("date")) else { return nil }
            let teams = e.list("competitions").first?.list("competitors") ?? []
            guard let h = teams.first(where: { $0.string("homeAway") == "home" }),
                  let a = teams.first(where: { $0.string("homeAway") == "away" }) else { return nil }
            let status = e.object("status"), type = status.object("type")
            return Fixture(id: id, competition: competition, date: date, home: Team(h.object("team")), away: Team(a.object("team")),
                           homeScore: h.int("score") ?? 0, awayScore: a.int("score") ?? 0,
                           phase: type.string("state").flatMap(Fixture.Phase.init) ?? .upcoming,
                           clock: status.string("displayClock") ?? "", status: type.string("shortDetail") ?? "",
                           isPlayed: (type["completed"] as? Bool) ?? false)
        }
    }

    static func table(_ data: Data) throws -> [TableGroup] {
        let r = try root(data)
        let groups = r.list("children").isEmpty ? [r] : r.list("children")
        return groups.map { g in
            let rows = g.object("standings").list("entries").enumerated().map { i, e in
                func stat(_ n: String) -> Int { Int(e.list("stats").first { $0.string("name") == n }?.double("value") ?? 0) }
                return TableGroup.Row(team: Team(e.object("team")), rank: stat("rank") > 0 ? stat("rank") : i + 1,
                                      played: stat("gamesPlayed"), won: stat("wins"), drawn: stat("ties"), lost: stat("losses"),
                                      difference: stat("pointDifferential"), points: stat("points"),
                                      note: e.object("note").string("description"))
            }
            return TableGroup(id: g.string("id") ?? g.string("name") ?? "", name: g.string("name") ?? "", rows: rows.sorted { $0.rank < $1.rank })
        }
    }

    // MARK: Match

    static func kind(_ type: String) -> MatchEvent.Kind {
        switch type {
        case "own-goal": .ownGoal
        case "penalty---scored": .penaltyGoal
        case _ where type.hasPrefix("penalty---"): .penaltyMissed // missed, saved or hit the woodwork
        case _ where type.hasPrefix("goal"): .goal
        case "shot-on-target": .shotOnTarget
        case "shot-off-target": .shotOff
        case "shot-blocked": .shotBlocked
        case "shot-hit-woodwork": .woodwork
        case "corner-awarded": .corner
        case "foul": .foul
        case "offside": .offside
        case "handball": .handball
        case "yellow-card": .yellow
        case "red-card": .red
        case "substitution": .substitution
        case "deleted-after-review": .review
        case _ where type.hasPrefix("var---"): .review
        case "start-delay", "end-delay": .other
        case "kickoff", "halftime": .period
        case _ where type.hasPrefix("start-") || type.hasPrefix("end-"): .period
        default: .other
        }
    }

    /// The feed's own list names the passer; who was caught offside is only in the sentence.
    static func offsidePlayer(_ text: String) -> String? {
        guard let end = text.range(of: " is caught offside"), let start = text.range(of: ". ", range: text.startIndex..<end.lowerBound) else { return nil }
        return String(text[start.upperBound..<end.lowerBound])
    }

    static func match(_ data: Data) throws -> MatchDetail {
        let r = try root(data)
        let comp = r.object("header").list("competitions").first ?? [:]
        let teams = comp.list("competitors")
        guard let h = teams.first(where: { $0.string("homeAway") == "home" }),
              let a = teams.first(where: { $0.string("homeAway") == "away" }) else { throw FeedError.unreadable }
        let home = Team(h.object("team")), away = Team(a.object("team"))
        let status = comp.object("status"), type = status.object("type")

        let raw = r.list("commentary")
        func xy(_ p: JSON, _ kx: String, _ ky: String) -> (Double, Double)? {
            guard let x = p.double(kx), let y = p.double(ky), x != 0 || y != 0 else { return nil }
            return (x, y)
        }
        // Matches up to spring 2026 use a 0...1 scale measured from the opposite corner.
        let largest = raw.compactMap { $0.object("play").double("fieldPositionX") }.max() ?? 0
        let oldScale = largest > 0 && largest <= 1

        /// Feed coordinates run towards the goal the team is attacking, with its left wing at y = 100.
        func spot(_ p: (Double, Double)?, _ side: Side?) -> Spot? {
            guard var (x, y) = p, let side else { return nil }
            if oldScale { (x, y) = (100 - x * 100, 100 - y * 100) }
            return side == .home ? Spot(x: x, y: y) : Spot(x: 100 - x, y: 100 - y)
        }

        var events: [MatchEvent] = []
        for c in raw {
            guard let text = c.string("text") else { continue }
            let p = c.object("play")
            let type = p.object("type").string("type") ?? ""
            let kind = kind(type)
            let teamName = p.object("team").string("displayName")
            let side: Side? = teamName == home.name ? .home : teamName == away.name ? .away : nil
            var from = xy(p, "fieldPositionX", "fieldPositionY")
            var to = kind.isShot || kind == .ownGoal ? xy(p, "fieldPosition2X", "fieldPosition2Y") : nil
            // In old-scale matches only shots have trustworthy positions: fouls contradict their own text.
            if oldScale, !kind.isShot || (from?.0 ?? 1) > 0.5 { from = nil; to = nil }
            var players = p.list("participants").compactMap { $0.object("athlete").string("displayName") }
            if kind == .offside { players = offsidePlayer(text).map { [$0] } ?? [] }
            let time = date(p.string("wallclock"))?.timeIntervalSince1970
            events.append(MatchEvent(
                id: c.int("sequence") ?? events.count, playID: p.string("id"), kind: kind, type: type,
                period: p.object("period").int("number") ?? events.last?.period ?? 1,
                minute: c.object("time").string("displayValue") ?? "",
                clock: p.object("clock").double("value") ?? c.object("time").double("value") ?? 0,
                // A few lines have no timestamp; they belong with the line before.
                time: time ?? events.last?.time ?? 0, side: side, from: spot(from, side), to: spot(to, side),
                players: players, text: text))
        }

        func lineup(_ where_: String) -> Lineup {
            var l = Lineup()
            guard let ro = r.list("rosters").first(where: { $0.string("homeAway") == where_ }) else { return l }
            l.formation = ro.string("formation")
            l.players = ro.list("roster").map { e in
                let at = e.object("athlete")
                return Player(id: at.string("id") ?? "", name: at.string("displayName") ?? "", shortName: at.string("lastName") ?? at.string("displayName") ?? "",
                              number: e.string("jersey") ?? "", position: e.object("position").string("abbreviation") ?? "",
                              isStarter: (e["starter"] as? Bool) ?? false)
            }
            return l
        }

        let box = r.object("boxscore").list("teams")
        func numbers(_ id: String) -> [String: Double] {
            let s = box.first { $0.object("team").string("id") == id }?.list("statistics") ?? []
            return Dictionary(s.compactMap { x in x.string("name").flatMap { n in x.string("displayValue").flatMap(Double.init).map { (n, $0) } } },
                              uniquingKeysWith: { $1 })
        }
        return MatchDetail(home: home, away: away, homeScore: h.int("score") ?? 0, awayScore: a.int("score") ?? 0,
                           phase: type.string("state").flatMap(Fixture.Phase.init) ?? .upcoming,
                           status: type.string("shortDetail") ?? "", clock: status.string("displayClock") ?? "",
                           venue: r.object("gameInfo").object("venue").string("fullName"),
                           events: events, homeLineup: lineup("home"), awayLineup: lineup("away"),
                           homeStats: numbers(home.id), awayStats: numbers(away.id), hasFullPositions: largest > 1)
    }
}

public enum FeedError: LocalizedError {
    case unreadable, http(Int)
    public var errorDescription: String? {
        switch self {
        case .unreadable: "The match feed sent something this app doesn't understand."
        case .http(let c): "The match feed returned an error (\(c))."
        }
    }
}
