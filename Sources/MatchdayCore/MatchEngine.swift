import Foundation
import Observation

/// Loads fixtures and matches, keeps live ones fresh, and runs the replay clock.
@MainActor @Observable
public final class MatchEngine {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    public private(set) var competition = Competition.premierLeague
    public private(set) var fixtures: [Fixture] = []
    public private(set) var table: [TableGroup] = []
    public private(set) var listError: String?
    public private(set) var selected: Fixture?
    public private(set) var match: MatchDetail?
    public private(set) var matchError: String?
    /// The moment being shown, in real (UTC) seconds.
    public private(set) var time = 0.0
    public private(set) var isPlaying = false
    public private(set) var speed = 10.0
    /// Showing the newest information, rather than an earlier point.
    public private(set) var isLatest = true

    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let now: () -> Double
    @ObservationIgnored private let pollEvery: Double
    @ObservationIgnored private var anchor = (time: 0.0, wall: 0.0)
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var matchTask: Task<Void, Never>?
    @ObservationIgnored private var months: [String: [Fixture]] = [:]
    @ObservationIgnored private var earliest = 1

    static let base = "https://site.api.espn.com/apis"

    public init(pollEvery: Double = 8, now: @escaping () -> Double = { Date().timeIntervalSince1970 }, fetch: Fetch? = nil) {
        self.pollEvery = pollEvery
        self.now = now
        self.fetch = fetch ?? { url in
            var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            r.setValue("Matchday", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: r)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw FeedError.http(code) }
            return data
        }
    }

    public func start() {
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        choose(.premierLeague)
    }

    // MARK: Lists

    public func choose(_ c: Competition) {
        competition = c
        fixtures = []
        table = []
        months = [:]
        earliest = 1
        close()
        reload()
    }

    public func reload() {
        listTask?.cancel()
        listError = nil
        let c = competition
        listTask = Task {
            var first = true
            while !Task.isCancelled {
                do {
                    // Far-off months rarely change, so after the first pass only refresh this one.
                    for back in first ? [0, 1, -1] : [0] { try await load(monthsBack: back, c) }
                    if selected == nil, let f = Self.best(fixtures, now: now()) { open(f) }
                    listError = nil
                    if let raw = try? await fetch(URL(string: "\(Self.base)/v2/sports/soccer/\(c.rawValue)/standings")!), c == competition {
                        table = (try? Parse.table(raw)) ?? table
                    }
                    first = false
                } catch {
                    if Task.isCancelled { return }
                    listError = error.localizedDescription
                }
                let soon = fixtures.contains { $0.phase == .live || ($0.phase == .upcoming && abs($0.date.timeIntervalSince1970 - now()) < 1800) }
                try? await Task.sleep(for: .seconds(soon ? 30 : first ? 15 : 300))
            }
        }
    }

    public func loadEarlier() async {
        earliest += 1
        do { try await load(monthsBack: earliest, competition) } catch { listError = error.localizedDescription; earliest -= 1 }
    }

    private func load(monthsBack: Int, _ c: Competition) async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let day = cal.date(byAdding: .month, value: -monthsBack, to: Date(timeIntervalSince1970: now()))!
        let p = cal.dateComponents([.year, .month], from: day)
        let key = String(format: "%04d%02d", p.year!, p.month!)
        let raw = try await fetch(URL(string: "\(Self.base)/site/v2/sports/soccer/\(c.rawValue)/scoreboard?dates=\(key)&limit=200")!)
        guard c == competition, !Task.isCancelled else { return }
        months[key] = try Parse.fixtures(raw, c)
        var seen = Set<String>()
        fixtures = months.values.joined().filter { seen.insert($0.id).inserted }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        if let s = selected, let f = fixtures.first(where: { $0.id == s.id }) { selected = f }
    }

    /// A live match, else the latest result, else the next one.
    nonisolated static func best(_ f: [Fixture], now: Double) -> Fixture? {
        f.first { $0.phase == .live } ?? f.last { $0.isPlayed } ?? f.first { $0.date.timeIntervalSince1970 > now }
    }

    // MARK: Match

    private func close() {
        matchTask?.cancel()
        selected = nil
        match = nil
        matchError = nil
        isPlaying = false
        isLatest = true
        time = 0
    }

    public func open(_ f: Fixture) {
        close()
        selected = f
        matchTask = Task {
            while !Task.isCancelled {
                do {
                    let raw = try await fetch(URL(string: "\(Self.base)/site/v2/sports/soccer/\(f.competition.rawValue)/summary?event=\(f.id)")!)
                    let m = try await Task.detached { try Parse.match(raw) }.value
                    if Task.isCancelled { return }
                    match = m
                    matchError = nil
                    if isLatest { time = latest }
                } catch {
                    if Task.isCancelled { return }
                    matchError = error.localizedDescription
                }
                // A finished match gets no more polling. One about to start is checked for line-ups.
                switch match?.phase {
                case .finished: return
                case .live, nil: try? await Task.sleep(for: .seconds(pollEvery))
                case .upcoming:
                    let wait = f.date.timeIntervalSince1970 - now()
                    try? await Task.sleep(for: .seconds(wait < 600 ? 15 : wait < 7200 ? 120 : 900))
                }
            }
        }
    }

    private var latest: Double { match?.phase == .live ? now() : match?.timeRange?.upperBound ?? now() }

    /// The span the slider covers.
    public var range: ClosedRange<Double>? {
        guard let r = match?.timeRange else { return nil }
        return r.lowerBound...max(latest, r.lowerBound + 1)
    }

    private func tick() {
        guard match != nil else { return }
        if isLatest {
            if match?.phase == .live { time = now() }
            return
        }
        guard isPlaying, let range else { return }
        var t = anchor.time + (now() - anchor.wall) * speed
        if let gap = match?.breaks.first(where: { $0.contains(t) }) {
            t = gap.upperBound
            anchor = (t, now())
        }
        if t >= range.upperBound { showLatest() } else { time = t }
    }

    public func seek(to t: Double) {
        guard let range else { return }
        isLatest = false
        time = min(max(t, range.lowerBound), range.upperBound)
        anchor = (time, now())
    }

    public func showLatest() {
        isLatest = true
        isPlaying = false
        time = latest
    }

    public func togglePlay() {
        guard let range else { return }
        if isPlaying { isPlaying = false; return }
        seek(to: isLatest ? range.lowerBound : time)
        isPlaying = true
    }

    public func setSpeed(_ s: Double) {
        speed = s
        anchor = (time, now())
    }
}
