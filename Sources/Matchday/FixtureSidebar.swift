import MatchdayCore
import SwiftUI

struct FixtureSidebar: View {
    @Environment(MatchEngine.self) private var engine
    @State private var showTable = false

    var body: some View {
        Panel {
            Picker("List", selection: $showTable) {
                Text("Matches").tag(false)
                Text("Table").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            if showTable { TableList() } else { matches }
        }
    }

    private var days: [(Date, [Fixture])] {
        Dictionary(grouping: engine.fixtures) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key < $1.key }
    }

    @ViewBuilder private var matches: some View {
        if engine.fixtures.isEmpty {
            Group {
                if let e = engine.listError {
                    VStack(spacing: 10) { Text(e).multilineTextAlignment(.center); Button("Try Again") { engine.reload() } }
                } else { ProgressView() }
            }
            .font(.system(size: 12)).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Button("Show Earlier Matches") { Task { await engine.loadEarlier() } }.controlSize(.small).padding(.bottom, 4)
                        ForEach(days, id: \.0) { day, list in
                            Text(day, format: .dateTime.weekday(.wide).day().month()).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Ink.secondary).padding(.top, 10).padding(.bottom, 2)
                            ForEach(list) { f in
                                Button { engine.open(f) } label: { FixtureRow(fixture: f, isSelected: f.id == engine.selected?.id) }
                                    .buttonStyle(.plain).id(f.id)
                            }
                        }
                    }
                }
                .onAppear { scroll(proxy) }
                .onChange(of: engine.selected?.id) { scroll(proxy) }
            }
        }
    }

    private func scroll(_ p: ScrollViewProxy) {
        if let id = engine.selected?.id { DispatchQueue.main.async { p.scrollTo(id, anchor: .center) } }
    }
}

struct FixtureRow: View {
    let fixture: Fixture
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                line(fixture.home, fixture.homeScore, fixture.awayScore)
                line(fixture.away, fixture.awayScore, fixture.homeScore)
            }
            Group {
                switch fixture.phase {
                case .live: Text(fixture.status == "HT" ? "HT" : fixture.clock).foregroundStyle(Ink.good).fontWeight(.semibold)
                case .finished: Text(fixture.status).foregroundStyle(Ink.secondary)
                case .upcoming: Text(fixture.date, format: .dateTime.hour().minute()).foregroundStyle(Ink.secondary)
                }
            }
            .font(.data(11)).lineLimit(1).frame(width: 56, alignment: .trailing)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(isSelected ? Ink.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func line(_ t: Team, _ score: Int, _ other: Int) -> some View {
        HStack(spacing: 7) {
            Badge(team: t, size: 16)
            Text(t.shortName).fontWeight(fixture.isPlayed && score > other ? .semibold : .regular).lineLimit(1)
            Spacer(minLength: 0)
            if fixture.phase == .live || fixture.isPlayed { Text("\(score)").font(.data(13, .semibold)) }
        }
        .font(.system(size: 13))
    }
}

struct TableList: View {
    @Environment(MatchEngine.self) private var engine
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(engine.table) { g in
                    if engine.table.count > 1 { Text(g.name).font(.system(size: 12, weight: .semibold)).padding(.top, 10) }
                    row("", name: { Text("Team") }, "P", "GD", "Pts").foregroundStyle(Ink.secondary).padding(.vertical, 5)
                    ForEach(g.rows) { r in
                        row("\(r.rank)", name: { HStack(spacing: 6) { Badge(team: r.team, size: 15); Text(r.team.shortName) } },
                            "\(r.played)", r.difference > 0 ? "+\(r.difference)" : "\(r.difference)", "\(r.points)")
                            .padding(.vertical, 5)
                            .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
                            .help("Won \(r.won), drew \(r.drawn), lost \(r.lost)" + (r.note.map { ". \($0)" } ?? ""))
                    }
                }
                if engine.table.isEmpty { Text("The table isn't available right now.").foregroundStyle(Ink.secondary) }
            }
            .font(.data(12))
        }
    }

    private func row(_ rank: String, @ViewBuilder name: () -> some View, _ p: String, _ gd: String, _ pts: String) -> some View {
        HStack(spacing: 0) {
            Text(rank).frame(width: 20, alignment: .trailing).padding(.trailing, 8)
            name().lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(p).frame(width: 26, alignment: .trailing)
            Text(gd).frame(width: 36, alignment: .trailing)
            Text(pts).fontWeight(.semibold).frame(width: 32, alignment: .trailing)
        }
    }
}
