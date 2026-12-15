import SwiftUI
import WidgetKit

/// Gemeinsame Bausteine der Widgets.
struct WidgetDepartureRow: View {
    let departure: Departure
    var showPlatform = true
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            LineBadge(line: departure.line, mode: departure.mode, size: .small)
            VStack(alignment: .leading, spacing: 1) {
                Text(departure.destination)
                    .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
                    .strikethrough(departure.isCancelled)
                if showPlatform, let platform = departure.platformText {
                    Text(platform)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(departure.hasPlatformChange ? Palette.delay : .secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            WidgetTime(departure: departure, compact: compact)
        }
    }
}

struct WidgetTime: View {
    let departure: Departure
    var compact = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if departure.isCancelled {
                Text("Ausfall").foregroundStyle(Palette.cancel)
            } else if departure.time.timeIntervalSinceNow < 60 * 60 {
                Text(departure.time, style: .relative)
                    .multilineTextAlignment(.trailing)
            } else {
                Text(Formatting.clock(departure.time))
            }
            if !compact {
                Text(Formatting.clock(departure.time))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(departure.isRealtime ? departure.statusColor : .secondary)
            }
        }
        .font((compact ? Font.caption : Font.subheadline).weight(.bold))
        .monospacedDigit()
        .frame(maxWidth: 74, alignment: .trailing)
    }
}

struct WidgetHeader: View {
    let title: String
    var subtitle: String?
    var symbol: String = "bus.fill"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(Palette.accent)
            Text(title)
                .font(.caption.weight(.bold))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

struct WidgetBackground: View {
    var body: some View {
        LinearGradient(
            colors: [Palette.accent.opacity(0.22), Color.indigo.opacity(0.10), Color.clear],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

enum WidgetData {
    /// Lädt Abfahrten oder fällt auf den letzten Stand zurück.
    static func departures(for stop: Stop, limit: Int = 40) async -> (departures: [Departure], live: Bool) {
        do {
            let departures = try await VRRClient(timeout: 12).departures(for: stop, limit: limit)
            SharedStore.saveSnapshot(BoardSnapshot(stop: stop, departures: Array(departures.prefix(20)), updatedAt: .now))
            return (departures, true)
        } catch {
            let cached = SharedStore.snapshot(for: stop.id)?.departures.filter { $0.time > Date().addingTimeInterval(-60) } ?? []
            return (cached, false)
        }
    }
}
