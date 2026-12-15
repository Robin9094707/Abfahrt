import AppIntents
import SwiftUI
import WidgetKit

struct BoardEntry: TimelineEntry {
    let date: Date
    let stop: Stop?
    let departures: [Departure]
    let filterTitle: String?
    let isLive: Bool
    let message: String?
}

struct BoardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BoardEntry {
        .preview
    }

    func snapshot(for configuration: DepartureWidgetIntent, in context: Context) async -> BoardEntry {
        if context.isPreview && configuration.stop == nil { return .preview }
        return await entry(for: configuration)
    }

    func timeline(for configuration: DepartureWidgetIntent, in context: Context) async -> Timeline<BoardEntry> {
        let entry = await entry(for: configuration)
        // Abgefahrene Busse verschwinden durch Folge-Einträge auch ohne neue Netzabfrage.
        var entries = [entry]
        for departure in entry.departures.prefix(4) where departure.time > .now {
            let later = BoardEntry(
                date: departure.time.addingTimeInterval(30),
                stop: entry.stop,
                departures: entry.departures.filter { $0.time > departure.time.addingTimeInterval(30) },
                filterTitle: entry.filterTitle,
                isLive: entry.isLive,
                message: entry.message
            )
            if later.date < Date().addingTimeInterval(15 * 60) { entries.append(later) }
        }
        return Timeline(entries: entries, policy: .after(Date().addingTimeInterval(entry.stop == nil ? 30 * 60 : 5 * 60)))
    }

    private func entry(for configuration: DepartureWidgetIntent) async -> BoardEntry {
        guard let stop = configuration.stop?.stop ?? SharedStore.suggestedStops.first else {
            return BoardEntry(date: .now, stop: nil, departures: [], filterTitle: nil, isLive: false,
                              message: "Widget gedrückt halten → Bearbeiten → Haltestelle wählen")
        }
        let result = await WidgetData.departures(for: stop, limit: configuration.line == nil ? 25 : 80)
        var departures = result.departures
        var filterTitle: String?
        if let line = configuration.line {
            departures = departures.filter { line.matches($0) }
            filterTitle = line.destination.map { "\(line.line) → \($0)" } ?? line.line
        }
        return BoardEntry(
            date: .now,
            stop: stop,
            departures: departures,
            filterTitle: filterTitle,
            isLive: result.live,
            message: departures.isEmpty ? (result.live ? "Gerade keine Abfahrten" : "Keine Verbindung") : nil
        )
    }
}

struct DepartureBoardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "eu.rjuhas.abfahrt.board",
            intent: DepartureWidgetIntent.self,
            provider: BoardProvider()
        ) { entry in
            BoardWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackground() }
        }
        .configurationDisplayName("Abfahrten")
        .description("Live-Abfahrten einer Haltestelle – optional nur eine Linie in einer Richtung.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}

struct BoardWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BoardEntry

    var body: some View {
        Group {
            if let stop = entry.stop {
                content(stop)
                    .widgetURL(DeepLink.stop(stop.id))
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "bus.fill").font(.title2).foregroundStyle(Palette.accent)
                    Text(entry.message ?? "Haltestelle wählen")
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ stop: Stop) -> some View {
        switch family {
        case .accessoryInline:
            if let first = entry.departures.first {
                Text("\(first.line) \(Formatting.clock(first.time)) · \(first.destination)")
            } else {
                Text(stop.name)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.filterTitle ?? stop.name).font(.caption.weight(.bold)).lineLimit(1)
                ForEach(entry.departures.prefix(2)) { departure in
                    HStack {
                        Text(departure.line).fontWeight(.bold)
                        Text(departure.destination).lineLimit(1)
                        Spacer(minLength: 2)
                        Text(departure.time, style: .time).monospacedDigit()
                    }
                    .font(.caption)
                }
            }
        case .systemSmall:
            small(stop)
        default:
            list(stop, count: family == .systemLarge ? 7 : 3)
        }
    }

    private func small(_ stop: Stop) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: stop.name)
            if let first = entry.departures.first {
                HStack {
                    LineBadge(line: first.line, mode: first.mode)
                    Spacer()
                    if let platform = first.platform {
                        Text("\(first.mode.platformWord) \(platform.label)")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.08), in: .capsule)
                    }
                }
                Text(first.destination)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 0)
                if first.isCancelled {
                    Text("Fällt aus").font(.title3.weight(.bold)).foregroundStyle(Palette.cancel)
                } else {
                    Text(first.time, style: .relative)
                        .font(.title2.weight(.heavy))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
                if entry.departures.count > 1 {
                    let next = entry.departures[1]
                    Text("danach \(next.line) \(Formatting.clock(next.time))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Spacer()
                Text(entry.message ?? "Keine Abfahrten").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func list(_ stop: Stop, count: Int) -> some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 9 : 7) {
            WidgetHeader(title: stop.name, subtitle: entry.filterTitle ?? (entry.isLive ? "Live" : "Zuletzt"))
            if entry.departures.isEmpty {
                Spacer()
                Text(entry.message ?? "Keine Abfahrten")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(entry.departures.prefix(count)) { departure in
                    WidgetDepartureRow(departure: departure, compact: family != .systemLarge)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

extension BoardEntry {
    static var preview: BoardEntry {
        let stop = Stop(id: "de:05112:16078", name: "Hbf Osteingang", locality: "Duisburg")
        func departure(_ id: String, _ line: String, _ destination: String, _ minutes: Double, _ platform: String) -> Departure {
            Departure(
                id: id, stop: stop, platform: Platform(id: platform, label: platform, coordinate: nil), plannedPlatformLabel: platform,
                line: line, lineID: nil, lineName: nil, directionCode: nil, destination: destination, origin: nil, mode: .bus,
                plannedTime: .now.addingTimeInterval(minutes * 60), estimatedTime: nil, isRealtime: true, isCancelled: false,
                messages: [], tripCode: nil, numericStopID: nil, operatorName: nil, trainName: nil
            )
        }
        return BoardEntry(
            date: .now,
            stop: stop,
            departures: [
                departure("1", "923", "Baerl Kirche", 3, "2"),
                departure("2", "934", "Großenbaum", 6, "1"),
                departure("3", "929", "Neukirchen-Vluyn", 9, "3"),
                departure("4", "928", "Bissingheim", 12, "1")
            ],
            filterTitle: nil,
            isLive: true,
            message: nil
        )
    }
}
