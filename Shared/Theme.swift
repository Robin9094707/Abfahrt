import SwiftUI

extension TransitMode {
    var tint: Color {
        switch self {
        case .longDistance: Color(red: 0.86, green: 0.12, blue: 0.20)
        case .regionalTrain: Color(red: 0.55, green: 0.27, blue: 0.85)
        case .sBahn: Color(red: 0.12, green: 0.62, blue: 0.36)
        case .uBahn: Color(red: 0.10, green: 0.40, blue: 0.85)
        case .tram: Color(red: 0.90, green: 0.27, blue: 0.22)
        case .bus: Color(red: 0.05, green: 0.55, blue: 0.72)
        case .replacementBus: Color(red: 0.93, green: 0.55, blue: 0.10)
        case .ferry: Color(red: 0.10, green: 0.60, blue: 0.65)
        case .onDemand: Color(red: 0.95, green: 0.45, blue: 0.25)
        case .other: Color(red: 0.40, green: 0.45, blue: 0.55)
        }
    }
}

enum Palette {
    static let accent = Color(red: 0.0, green: 0.62, blue: 0.72)
    static let live = Color(red: 0.16, green: 0.78, blue: 0.45)
    static let delay = Color(red: 0.98, green: 0.58, blue: 0.10)
    static let cancel = Color(red: 0.95, green: 0.25, blue: 0.25)
    static let early = Color(red: 0.25, green: 0.55, blue: 0.98)
}

extension Departure {
    var statusColor: Color {
        if isCancelled { return Palette.cancel }
        if !isRealtime { return .secondary }
        if delayMinutes >= 2 { return Palette.delay }
        if delayMinutes < 0 { return Palette.early }
        return Palette.live
    }
}

/// Linienkennzeichen im Stil eines Haltestellen-Displays.
struct LineBadge: View {
    let line: String
    let mode: TransitMode
    var size: Size = .regular

    enum Size { case small, regular, large }

    var body: some View {
        Text(line.replacingOccurrences(of: " ", with: "\u{2009}"))
            .font(font)
            .fontDesign(.rounded)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: minWidth, minHeight: height)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(mode.tint.gradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.white.opacity(0.25), lineWidth: 0.6)
            )
            .accessibilityLabel("\(mode.title) \(line)")
    }

    private var font: Font {
        switch size {
        case .small: .caption.weight(.heavy)
        case .regular: .subheadline.weight(.heavy)
        case .large: .title2.weight(.heavy)
        }
    }

    private var minWidth: CGFloat {
        switch size {
        case .small: 34
        case .regular: 48
        case .large: 70
        }
    }

    private var height: CGFloat {
        switch size {
        case .small: 20
        case .regular: 28
        case .large: 44
        }
    }

    private var horizontalPadding: CGFloat {
        switch size {
        case .small: 5
        case .regular: 7
        case .large: 12
        }
    }

    private var corner: CGFloat {
        switch size {
        case .small: 6
        case .regular: 8
        case .large: 12
        }
    }
}

enum DeepLink {
    static func stop(_ id: String) -> URL {
        URL(string: "abfahrt://stop/\(encode(id))")!
    }

    static func departure(_ id: String) -> URL {
        URL(string: "abfahrt://departure/\(encode(id))")!
    }

    static let trip = URL(string: "abfahrt://trip")!
    static let pinned = URL(string: "abfahrt://pinned")!
    static let navigation = URL(string: "abfahrt://navigation")!
    static let alternatives = URL(string: "abfahrt://alternatives")!

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }
}
