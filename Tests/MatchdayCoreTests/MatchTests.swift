import XCTest
@testable import MatchdayCore

func fixture(_ name: String) throws -> Data {
    let p = name.split(separator: ".")
    return try Data(contentsOf: Bundle.module.url(forResource: String(p[0]), withExtension: String(p[1]), subdirectory: "Fixtures")!)
}

/// Real feed data: Liverpool v Tottenham, 19 December 2026.
final class MatchTests: XCTestCase {
    func at(_ hms: String) -> Double { Parse.date("2026-12-19T\(hms)Z")!.timeIntervalSince1970 }

    func testScoreFollowsTheGoalsAndEndsAtTheOfficialResult() throws {
        let m = try Parse.match(fixture("match.json"))
        XCTAssertEqual(m.score(at: at("18:06:00")).home, 0)
        XCTAssertEqual(m.score(at: at("18:06:40")).home, 1)
        XCTAssertEqual(m.score(at: at("18:41:30")).away, 1)
        let end = m.score(at: .infinity)
        XCTAssertEqual(end.home, m.homeScore)
        XCTAssertEqual(end.away, m.awayScore)
    }

    func testCountedStatsAgreeWithPublishedStats() throws {
        let m = try Parse.match(fixture("match.json"))
        let published = m.stats(at: .infinity, isLatest: true), counted = m.stats(at: .infinity, isLatest: false)
        for name in ["Shots", "Shots on target", "Corners", "Fouls", "Offsides"] {
            let p = published.first { $0.name == name }!, c = counted.first { $0.name == name }!
            XCTAssertEqual(p.home, c.home, name)
            XCTAssertEqual(p.away, c.away, name)
        }
        XCTAssertEqual(published.first { $0.name == "Possession" }!.home, 47)
    }

    func testHomeAttacksRightAndAwayAttacksLeft() throws {
        let m = try Parse.match(fixture("match.json"))
        for s in m.shots(upTo: .infinity) {
            XCTAssertEqual(s.from!.x > 50, s.side == .home, s.text)
            // "left side" for the home team is the top of the screen; mirrored for the away team.
            if s.text.contains("left side of the box") { XCTAssertEqual(s.from!.y > 50, s.side == .home, s.text) }
        }
    }

    func testOffsideNamesThePlayerCaught() throws {
        let e = try Parse.match(fixture("match.json")).events.first { $0.kind == .offside }!
        XCTAssertEqual(e.text, "Offside, Liverpool. Milos Kerkez is caught offside.")
        XCTAssertEqual(e.players, ["Milos Kerkez"])
    }

    func testClockAndHalfTime() throws {
        let m = try Parse.match(fixture("match.json"))
        XCTAssertEqual(m.minute(at: at("18:06:34")), "37'")
        XCTAssertEqual(m.minute(at: at("18:20:00")), "HT")
        XCTAssertEqual(m.minute(at: at("18:41:24")), "55'")
        XCTAssertEqual(m.minute(at: m.timeRange!.upperBound), "FT")
        XCTAssertEqual(m.breaks.count, 1)
        XCTAssertTrue(m.breaks[0].contains(at("18:25:00")))
    }

    func testFormationAndSubstitutions() throws {
        let m = try Parse.match(fixture("match.json"))
        let start = m.formation(.home, at: at("17:31:00")), end = m.formation(.home, at: .infinity)
        XCTAssertEqual(start.count, 11)
        XCTAssertTrue(start.contains { $0.player.name == "Florian Wirtz" })
        XCTAssertFalse(end.contains { $0.player.name == "Florian Wirtz" })
        XCTAssertEqual(end.count, 11)
        XCTAssertEqual(Set(end.map(\.id)).count, 11)
        let kerkez = start.first { $0.player.name == "Milos Kerkez" }!.spot, isak = start.first { $0.player.name == "Alexander Isak" }!.spot
        XCTAssertGreaterThan(kerkez.y, 75) // left back, top of the screen
        XCTAssertGreaterThan(isak.x, kerkez.x)
    }

    /// The 2026 final uses last season's data format and went to penalties.
    func testOldFormatAndShootout() throws {
        let m = try Parse.match(fixture("final2026.json"))
        XCTAssertFalse(m.hasFullPositions)
        XCTAssertEqual(m.score(at: .infinity).home, 1)
        XCTAssertEqual(m.score(at: .infinity).away, 1)
        XCTAssertEqual(m.shootout(at: .infinity)!.home, 4)
        XCTAssertEqual(m.shootout(at: .infinity)!.away, 3)
        XCTAssertTrue(m.located(upTo: .infinity).allSatisfy { $0.kind.isShot })
        for s in m.located(upTo: .infinity) { XCTAssertEqual(s.from!.x > 50, s.side == .home) }
    }

    func testFixturesAndTable() throws {
        let f = try Parse.fixtures(fixture("december.json"), .premierLeague)
        XCTAssertEqual(f.count, 60)
        let now = Parse.date("2026-12-24T12:00Z")!.timeIntervalSince1970
        XCTAssertTrue(MatchEngine.best(f, now: now)!.isPlayed)
        let t = try Parse.table(fixture("table.json"))
        XCTAssertEqual(t[0].rows.count, 20)
        XCTAssertEqual(t[0].rows[0].rank, 1)
        XCTAssertGreaterThanOrEqual(t[0].rows[0].points, t[0].rows[1].points)
        XCTAssertEqual(t[0].rows[0].won * 3 + t[0].rows[0].drawn, t[0].rows[0].points)
    }

    func testTracking() throws {
        let d = try TrackingData(info: fixture("tracked.json"), tracking: fixture("tracking.jsonl"))
        XCTAssertEqual(d.frames.count, 140)
        let f = d.frames[40]
        XCTAssertEqual(f.players.count, 22)
        XCTAssertEqual(f.players.filter { d.players[$0.id]?.side == .home }.count, 11)
        XCTAssertEqual(f.ball!.x, 7.1, accuracy: 0.001)
        let half = d.moment(40.5)
        XCTAssertEqual(half.players[0].x, (d.frames[40].players[0].x + d.frames[41].players.first { $0.id == half.players[0].id }!.x) / 2, accuracy: 1e-9)
        XCTAssertTrue(f.players.compactMap { d.speed($0.id, at: 40) }.allSatisfy { $0 >= 0 && $0 <= 45 })
    }
}

/// A pretend live match: the real one, revealed line by line as the test clock advances.
final class LiveTests: XCTestCase {
    @MainActor func testLiveMatchUpdatesAndAllowsLookingBack() async throws {
        let full = try Parse.root(fixture("match.json"))
        let goal = Parse.date("2026-12-19T18:06:34Z")!.timeIntervalSince1970
        let began = Date()
        // Starts 60 s before the goal and runs 40 times faster than life.
        let clock: @Sendable () -> Double = { goal - 60 + Date().timeIntervalSince(began) * 40 }
        nonisolated(unsafe) let feed = full
        let engine = MatchEngine(pollEvery: 0.2, now: clock) { url in
            if !url.path.contains("summary") { return Data(#"{"events":[]}"#.utf8) }
            var d = feed
            var header = d.object("header"), comp = header.list("competitions")[0]
            let shown = d.list("commentary").filter { (Parse.date($0.object("play").string("wallclock"))?.timeIntervalSince1970 ?? 0) <= clock() }
            comp["status"] = ["displayClock": "36'", "type": ["state": "in", "shortDetail": "36'"]]
            var teams = comp.list("competitors")
            teams[0]["score"] = shown.contains { $0.object("play").object("type").string("type") == "goal" } ? "1" : "0"
            teams[1]["score"] = "0"
            comp["competitors"] = teams
            header["competitions"] = [comp]
            d["header"] = header
            d["commentary"] = shown
            return try JSONSerialization.data(withJSONObject: d)
        }
        engine.start()
        engine.open(try Parse.fixtures(fixture("december.json"), .premierLeague).first { $0.id == "401879200" }!)

        func wait(_ what: String, _ done: () -> Bool) async throws {
            let limit = Date().addingTimeInterval(8)
            while !done(), Date() < limit { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(done(), what)
        }
        try await wait("loads live") { engine.match?.phase == .live }
        XCTAssertEqual(engine.match?.homeScore, 0)
        XCTAssertTrue(engine.isLatest)
        try await wait("goal arrives without reopening") { engine.match?.homeScore == 1 }

        engine.seek(to: goal - 600)
        let events = engine.match!.events.count
        XCTAssertEqual(engine.match!.score(at: engine.time).home, 0)
        try await wait("keeps updating while looking back") { engine.match!.events.count > events }
        XCTAssertFalse(engine.isLatest)
        XCTAssertEqual(engine.time, goal - 600, accuracy: 1)
        engine.showLatest()
        XCTAssertGreaterThan(engine.time, goal)
    }
}
