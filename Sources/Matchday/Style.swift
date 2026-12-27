import MatchdayCore
import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt32(hex, radix: 16) ?? 0x888888
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

enum Ink {
    static let page = Color(hex: "0E0F12")
    static let panel = Color(hex: "17181C")
    static let selected = Color(hex: "262830")
    static let line = Color(hex: "2C2E35")
    static let primary = Color(hex: "EFEFEF")
    static let secondary = Color(hex: "A0A3AB")
    // Home and away everywhere. A validated colour-blind-safe pair: real kit colours often clash.
    static let home = Color(hex: "3987E5")
    static let away = Color(hex: "D95926")
    static let good = Color(hex: "0AAC23")
    static let warning = Color(hex: "FBB315")
    static let critical = Color(hex: "E5484D")
    static let pitch = Color(hex: "1B2A22")
    static let pitchLine = Color(hex: "4B6155")
}

extension Font {
    static func data(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight).monospacedDigit() }
}

struct Panel<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.secondary) }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Ink.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}

extension Side { var colour: Color { self == .home ? Ink.home : Ink.away } }

struct Badge: View {
    let team: Team
    var size: CGFloat = 18
    var body: some View {
        AsyncImage(url: team.logo) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}
