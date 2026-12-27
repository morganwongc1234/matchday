import AppKit
import MatchdayCore
import SwiftUI

enum Section: Hashable { case competition(Competition), tracking }

@main
struct MatchdayApp: App {
    @State private var engine = MatchEngine()
    @State private var tracking = TrackingEngine()
    @State private var section = Section.competition(.premierLeague)

    init() { NSApplication.shared.setActivationPolicy(.regular) }

    var body: some Scene {
        Window("Matchday", id: "main") {
            RootView(section: $section)
                .environment(engine)
                .environment(tracking)
                .frame(minWidth: 1180, minHeight: 740)
                .preferredColorScheme(.dark)
                .task {
                    NSApplication.shared.activate()
                    engine.start()
                    #if DEBUG
                    DebugCapture.run(engine, tracking) { section = $0 }
                    #endif
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandMenu("Playback") {
                Button("Play or Pause") { section == .tracking ? tracking.togglePlay() : engine.togglePlay() }.keyboardShortcut(.space, modifiers: [])
            }
        }
    }
}

struct RootView: View {
    @Binding var section: Section
    @Environment(MatchEngine.self) private var engine
    @Environment(TrackingEngine.self) private var tracking

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 10) {
                Picker("Show", selection: $section) {
                    Text("Premier League").tag(Section.competition(.premierLeague))
                    Text("Champions").tag(Section.competition(.championsLeague))
                    Text("Tracking").tag(Section.tracking)
                }
                .pickerStyle(.segmented).labelsHidden()
                if section == .tracking { TrackedList() } else { FixtureSidebar() }
            }
            .frame(width: 300)
            if section == .tracking { TrackingView() } else { MatchView() }
        }
        .padding(10)
        .background(Ink.page)
        .foregroundStyle(Ink.primary)
        .onChange(of: section) { _, new in
            if case .competition(let c) = new {
                tracking.pause()
                if c != engine.competition { engine.choose(c) }
            } else { Task { await tracking.start() } }
        }
    }
}

#if DEBUG
/// Development aid: MATCHDAY_CAPTURE=/path/prefix saves pictures of the main screens, then quits.
@MainActor enum DebugCapture {
    static func run(_ engine: MatchEngine, _ tracking: TrackingEngine, go: @escaping (Section) -> Void) {
        let env = ProcessInfo.processInfo.environment
        guard let prefix = env["MATCHDAY_CAPTURE"] else { return }
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        Task {
            if env["MATCHDAY_TRACKING"] != nil {
                go(.tracking)
                while tracking.matches.isEmpty { await pause(0.2) }
                tracking.open(tracking.matches.first { $0.id == 1_886_347 } ?? tracking.matches[0])
                let began = Date()
                while tracking.state != .ready { await pause(0.1) }
                print("tracking ready after \(Date().timeIntervalSince(began)) s")
                tracking.seek(to: 6000)
                await pause(4)
                save(prefix + "tracking.png")
            } else {
                if env["MATCHDAY_UCL"] != nil { go(.competition(.championsLeague)); await pause(1) }
                while engine.match == nil { await pause(0.2) }
                await pause(4)
                save(prefix + "full.png")
                if let r = engine.range { engine.seek(to: r.lowerBound + 2700); await pause(1); save(prefix + "mid.png") }
                if let next = engine.fixtures.first(where: { $0.phase == .upcoming }) { engine.open(next); await pause(3); save(prefix + "next.png") }
            }
            NSApplication.shared.terminate(nil)
        }
    }

    private static func save(_ path: String) {
        guard let view = NSApplication.shared.windows.first(where: { $0.isVisible && $0.frame.height > 300 })?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }
}
#endif
