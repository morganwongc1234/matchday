import Foundation

public typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func object(_ k: String) -> JSON { self[k] as? JSON ?? [:] }
    func list(_ k: String) -> [JSON] { self[k] as? [JSON] ?? [] }
    func string(_ k: String) -> String? { self[k] as? String }
    func double(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue }
    func int(_ k: String) -> Int? { (self[k] as? NSNumber)?.intValue ?? string(k).flatMap { Int($0) } }
}

public enum Competition: String, CaseIterable, Identifiable, Sendable {
    case premierLeague = "eng.1", championsLeague = "uefa.champions"
    public var id: String { rawValue }
    public var name: String { self == .premierLeague ? "Premier League" : "Champions League" }
}

public enum Side: Sendable { case home, away
    public var other: Side { self == .home ? .away : .home }
}

public struct Team: Hashable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let code: String
    public let logo: URL?

    init(_ t: JSON) {
        id = t.string("id") ?? ""
        name = t.string("displayName") ?? "To be decided"
        shortName = t.string("shortDisplayName") ?? name
        code = t.string("abbreviation") ?? ""
        let url = t.string("logo") ?? t.list("logos").first?.string("href")
        // ESPN keeps a second set of badges drawn for dark backgrounds.
        logo = url.flatMap { URL(string: $0.replacingOccurrences(of: "/500/", with: "/500-dark/")) }
    }
}

public struct Fixture: Identifiable, Hashable, Sendable {
    public enum Phase: String, Sendable { case upcoming = "pre", live = "in", finished = "post" }
    public let id: String
    public let competition: Competition
    public let date: Date
    public let home: Team
    public let away: Team
    public let homeScore: Int
    public let awayScore: Int
    public let phase: Phase
    public let clock: String     // "63'"
    public let status: String    // "FT", "HT", "Postponed"
    public let isPlayed: Bool    // finished with a result, as opposed to postponed or abandoned
}

public struct Player: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let number: String
    public let position: String
    public let isStarter: Bool
}

public struct Lineup: Sendable {
    public var formation: String?
    public var players: [Player] = []
    public init() {}
}

/// Metres-free pitch coordinates, 0...100 both ways, with the home team always attacking right.
/// y = 100 is the top of the screen.
public struct Spot: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct MatchEvent: Identifiable, Sendable {
    public enum Kind: Sendable {
        case goal, ownGoal, penaltyGoal, penaltyMissed, shotOnTarget, shotOff, shotBlocked, woodwork
        case corner, foul, offside, handball, yellow, red, substitution, review, period, other

        public var isGoal: Bool { self == .goal || self == .ownGoal || self == .penaltyGoal }
        public var isShot: Bool {
            switch self {
            case .goal, .penaltyGoal, .penaltyMissed, .shotOnTarget, .shotOff, .shotBlocked, .woodwork: true
            default: false
            }
        }
        public var isOnTarget: Bool { self == .goal || self == .penaltyGoal || self == .shotOnTarget }
    }

    public let id: Int
    /// Several commentary lines can describe one incident ("Foul by…", "… wins a free kick").
    public let playID: String?
    public let kind: Kind
    public let type: String
    public let period: Int
    public let minute: String
    /// Match seconds; stops at 45:00 and 90:00 while stoppage time is played.
    public let clock: Double
    /// Real time at which it happened.
    public let time: Double
    public let side: Side?
    public let from: Spot?
    public let to: Spot?
    public let players: [String]
    public let text: String
}

public struct TeamStat: Identifiable, Sendable {
    public let name: String
    public let home: Double
    public let away: Double
    public let isPercent: Bool
    public var id: String { name }
}

public struct TableGroup: Identifiable, Sendable {
    public struct Row: Identifiable, Sendable {
        public let team: Team
        public let rank: Int
        public let played: Int
        public let won: Int
        public let drawn: Int
        public let lost: Int
        public let difference: Int
        public let points: Int
        public let note: String?
        public var id: String { team.id }
    }
    public let id: String
    public let name: String
    public let rows: [Row]
}
