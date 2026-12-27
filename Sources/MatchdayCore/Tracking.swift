import Foundation
import Observation

// Real player and ball tracking, from the matches SkillCorner has published under the MIT licence:
// https://github.com/SkillCorner/opendata

public struct TrackedMatch: Identifiable, Hashable, Sendable {
    public let id: Int
    public let home: String
    public let away: String
    public let date: Date?
    public var title: String { "\(home) v \(away)" }

    static func list(_ data: Data) throws -> [TrackedMatch] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [JSON] else { throw FeedError.unreadable }
        return rows.compactMap { r in
            r.int("id").map { TrackedMatch(id: $0, home: r.object("home_team").string("short_name") ?? "", away: r.object("away_team").string("short_name") ?? "",
                                           date: Parse.date(r.string("date_time"))) }
        }
    }
}

public struct TrackedPlayer: Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let number: Int
    public let side: Side
    public let role: String
}

public struct TrackedFrame: Sendable {
    public struct Dot: Sendable {
        public let id: Int
        public let x: Double // metres from the centre spot
        public let y: Double
        /// False when the player was off camera and SkillCorner estimated the position.
        public let seen: Bool
    }
    public let clock: Double // match seconds
    public let period: Int
    public let ball: (x: Double, y: Double, z: Double)?
    public let possession: Side?
    public let players: [Dot]
}

public struct TrackingData: Sendable {
    public static let rate = 10.0
    public let length: Double
    public let width: Double
    public let players: [Int: TrackedPlayer]
    public let frames: [TrackedFrame]
    /// Stretches with no tracking (replays, close-ups), as frame ranges.
    public let gaps: [Range<Int>]

    public init(info: Data, tracking: Data) throws {
        let m = try Parse.root(info)
        length = m.double("pitch_length") ?? 105
        width = m.double("pitch_width") ?? 68
        let homeID = m.object("home_team").int("id")
        var players: [Int: TrackedPlayer] = [:]
        for p in m.list("players") {
            guard let id = p.int("id") else { continue }
            players[id] = TrackedPlayer(id: id, name: p.string("short_name") ?? "", number: p.int("number") ?? 0,
                                        side: p.int("team_id") == homeID ? .home : .away, role: p.object("player_role").string("name") ?? "")
        }
        self.players = players

        let lines = tracking.split(separator: 10)
        let parts = 8, size = lines.count / parts + 1
        nonisolated(unsafe) var results = [[TrackedFrame]](repeating: [], count: parts)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: parts) { i in
            let slice = lines[min(i * size, lines.count)..<min((i + 1) * size, lines.count)]
            let out = slice.compactMap { line in autoreleasepool { Self.frame(line) } }
            lock.withLock { results[i] = out }
        }
        frames = Array(results.joined())
        guard !frames.isEmpty else { throw FeedError.unreadable }

        var gaps: [Range<Int>] = [], start: Int?
        for (i, f) in frames.enumerated() {
            if f.players.isEmpty { start = start ?? i } else if let s = start { gaps.append(s..<i); start = nil }
        }
        if let s = start { gaps.append(s..<frames.count) }
        self.gaps = gaps
    }

    static func frame(_ line: Data) -> TrackedFrame? {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? JSON, let period = o.int("period"),
              let stamp = o.string("timestamp") else { return nil }
        let t = stamp.split(separator: ":").compactMap { Double($0) }
        guard t.count == 3 else { return nil }
        let b = o.object("ball_data")
        let group = o.object("possession").string("group")
        return TrackedFrame(
            clock: t[0] * 3600 + t[1] * 60 + t[2], period: period,
            ball: b.double("x").flatMap { x in b.double("y").map { (x, $0, b.double("z") ?? 0) } },
            possession: group == "home team" ? .home : group == "away team" ? .away : nil,
            players: o.list("player_data").compactMap { p in
                guard let id = p.int("player_id"), let x = p.double("x"), let y = p.double("y") else { return nil }
                return .init(id: id, x: x, y: y, seen: (p["is_detected"] as? Bool) ?? false)
            })
    }

    public func gap(at i: Int) -> Range<Int>? {
        var lo = 0, hi = gaps.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if gaps[mid].upperBound <= i { lo = mid + 1 } else { hi = mid }
        }
        return lo < gaps.count && gaps[lo].contains(i) ? gaps[lo] : nil
    }

    /// Positions between frames, so movement is smooth.
    public func moment(_ f: Double) -> TrackedFrame {
        let i = min(max(Int(f), 0), frames.count - 1), a = frames[i]
        guard i + 1 < frames.count, frames[i + 1].period == a.period else { return a }
        let b = frames[i + 1], k = f - Double(i)
        let next = Dictionary(b.players.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let ball = a.ball.flatMap { p in b.ball.map { (p.x + ($0.x - p.x) * k, p.y + ($0.y - p.y) * k, p.z + ($0.z - p.z) * k) } } ?? a.ball
        return TrackedFrame(clock: a.clock + k / Self.rate, period: a.period, ball: ball, possession: a.possession,
                            players: a.players.map { p in
                                guard let q = next[p.id] else { return p }
                                return .init(id: p.id, x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k, seen: p.seen)
                            })
    }

    /// Speed in km/h over a one-second window, only while the player is on camera throughout.
    /// Faster than any footballer (12.5 m/s) is a tracking slip, not a sprint.
    public func speed(_ id: Int, at i: Int) -> Double? {
        let a = i - 5, b = i + 5
        guard a >= 0, b < frames.count, frames[a].period == frames[b].period,
              let p = frames[a].players.first(where: { $0.id == id }), p.seen,
              let m = frames[i].players.first(where: { $0.id == id }), m.seen,
              let q = frames[b].players.first(where: { $0.id == id }), q.seen else { return nil }
        let v = hypot(q.x - p.x, q.y - p.y)
        return v <= 12.5 ? v * 3.6 : nil
    }
}

@MainActor @Observable
public final class TrackingEngine {
    public enum State: Equatable { case idle, downloading(Double), preparing, ready, failed(String) }

    public private(set) var matches: [TrackedMatch] = []
    public private(set) var selected: TrackedMatch?
    public private(set) var state = State.idle
    public private(set) var data: TrackingData?
    public private(set) var isPlaying = false
    public private(set) var speed = 1.0
    /// Frame shown on the slider, refreshed ten times a second.
    public private(set) var frame = 0

    @ObservationIgnored private var anchor = (frame: 0.0, wall: Date())
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var ticker: Timer?

    static let raw = "https://raw.githubusercontent.com/SkillCorner/opendata/master/data"
    static let large = "https://media.githubusercontent.com/media/SkillCorner/opendata/master/data"

    public init() {}

    public func start() async {
        if ticker == nil {
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        }
        guard matches.isEmpty else { return }
        do {
            matches = try TrackedMatch.list(try await Self.get("\(Self.raw)/matches.json"))
        } catch { state = .failed(error.localizedDescription) }
    }

    private static func get(_ url: String) async throws -> Data {
        let (d, r) = try await URLSession.shared.data(from: URL(string: url)!)
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw FeedError.http(code) }
        return d
    }

    public func open(_ m: TrackedMatch) {
        task?.cancel()
        selected = m
        data = nil
        isPlaying = false
        state = .downloading(0)
        task = Task {
            do {
                let info = try await Self.get("\(Self.raw)/matches/\(m.id)/\(m.id)_match.json")
                let file = URL.cachesDirectory.appending(path: "Matchday/tracking/\(m.id).jsonl")
                if !FileManager.default.fileExists(atPath: file.path) { try await download(m, to: file) }
                if Task.isCancelled { return }
                state = .preparing
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try TrackingData(info: info, tracking: Data(contentsOf: file, options: .mappedIfSafe))
                }.value
                if Task.isCancelled { return }
                data = parsed
                setFrame(Double(parsed.gaps.first.map { $0.lowerBound == 0 ? $0.upperBound : 0 } ?? 0))
                state = .ready
                isPlaying = true
            } catch {
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
            }
        }
    }

    private func download(_ m: TrackedMatch, to file: URL) async throws {
        let url = URL(string: "\(Self.large)/matches/\(m.id)/\(m.id)_tracking_extrapolated.jsonl")!
        let progress = Progress { [weak self] p in
            Task { @MainActor in if case .downloading = self?.state, self?.selected == m { self?.state = .downloading(p) } }
        }
        let (temp, response) = try await URLSession.shared.download(from: url, delegate: progress)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw FeedError.http(code) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temp, to: file)
    }

    private final class Progress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let report: @Sendable (Double) -> Void
        private var watch: NSKeyValueObservation?
        init(_ r: @escaping @Sendable (Double) -> Void) { report = r }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            watch = task.progress.observe(\.fractionCompleted) { [report] p, _ in report(p.fractionCompleted) }
        }
    }

    /// Exact playhead in frames; read on every redraw of the pitch.
    public func position() -> Double {
        guard isPlaying, let data else { return anchor.frame }
        return min(anchor.frame + Date().timeIntervalSince(anchor.wall) * TrackingData.rate * speed, Double(data.frames.count - 1))
    }

    private func setFrame(_ f: Double) {
        anchor = (f, Date())
        frame = Int(f)
    }

    private func tick() {
        guard let data else { return }
        let p = position()
        if isPlaying {
            if p >= Double(data.frames.count - 1) { setFrame(p); isPlaying = false; return }
            // Nothing to watch while the broadcast shows a replay, so move on.
            if let g = data.gap(at: Int(p)), g.count > 20, g.upperBound < data.frames.count { setFrame(Double(g.upperBound)); return }
        }
        if frame != Int(p) { frame = Int(p) }
    }

    public func seek(to f: Int) { setFrame(Double(f)) }
    public func togglePlay() {
        setFrame(position())
        isPlaying.toggle()
    }
    public func setSpeed(_ s: Double) {
        setFrame(position())
        speed = s
    }
    public func pause() { if isPlaying { togglePlay() } }
}
