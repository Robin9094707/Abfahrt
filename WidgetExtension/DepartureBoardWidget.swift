import AppIntents
import SwiftUI
import WidgetKit

struct DepartureBoardEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetBoardSnapshot?
    let errorText: String?
    let lineFilter: String?
}

struct DepartureBoardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DepartureBoardEntry {
        DepartureBoardEntry(date: .now, snapshot: .preview, errorText: nil, lineFilter: nil)
    }

    func snapshot(
        for configuration: DepartureWidgetConfigurationIntent,
        in context: Context
    ) async -> DepartureBoardEntry {
        if context.isPreview { return placeholder(in: context) }
        return await loadEntry(configuration: configuration)
    }

    func timeline(
        for configuration: DepartureWidgetConfigurationIntent,
        in context: Context
    ) async -> Timeline<DepartureBoardEntry> {
        let entry = await loadEntry(configuration: configuration)
        let next = Date().addingTimeInterval(entry.snapshot == nil ? 15 * 60 : 5 * 60)
        return Timeline(entries: [entry], policy: .after(next))
    }

    private func loadEntry(configuration: DepartureWidgetConfigurationIntent) async -> DepartureBoardEntry {
        let legacySnapshot = SharedStore.loadWidgetSnapshot()
        guard let stop = configuration.stop?.transitStop ?? legacySnapshot?.stop else {
            return DepartureBoardEntry(
                date: .now,
                snapshot: nil,
                errorText: "Widget gedrückt halten, bearbeiten und Haltestelle wählen.",
                lineFilter: configuration.line?.number
            )
        }
        let cached = SharedStore.loadWidgetSnapshot(for: stop.id)
            ?? (legacySnapshot?.stop.id == stop.id ? legacySnapshot : nil)
        let settings = SharedStore.loadSettings()
        do {
            let departures = try await EFAClient(baseURL: settings.apiBaseURL)
                .departures(for: stop, limit: 16)
            let unfiltered = WidgetBoardSnapshot(
                stop: stop,
                departures: Array(departures.prefix(16)),
                updatedAt: .now,
                sourceLabel: "VRR Live"
            )
            SharedStore.saveWidgetSnapshot(unfiltered)
            return entry(from: unfiltered, line: configuration.line?.number, errorText: nil)
        } catch {
            guard let cached else {
                return DepartureBoardEntry(
                    date: .now,
                    snapshot: nil,
                    errorText: error.localizedDescription,
                    lineFilter: configuration.line?.number
                )
            }
            return entry(
                from: cached,
                line: configuration.line?.number,
                errorText: cached.departures.isEmpty ? error.localizedDescription : nil
            )
        }
    }

    private func entry(from snapshot: WidgetBoardSnapshot, line: String?, errorText: String?) -> DepartureBoardEntry {
        guard let line, !line.isEmpty else {
            return DepartureBoardEntry(date: .now, snapshot: snapshot, errorText: errorText, lineFilter: nil)
        }
        var filtered = snapshot
        filtered.departures = snapshot.departures.filter { sameLine($0.line, line) }
        return DepartureBoardEntry(
            date: .now,
            snapshot: filtered,
            errorText: errorText,
            lineFilter: line
        )
    }

    private func sameLine(_ lhs: String, _ rhs: String) -> Bool {
        let canonical: (String) -> String = {
            $0.filter { !$0.isWhitespace && $0 != "-" }.lowercased()
        }
        return canonical(lhs) == canonical(rhs)
    }
}

struct DepartureBoardWidget: Widget {
    let kind = "eu.rjuhas.abfahrt.departures"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: DepartureWidgetConfigurationIntent.self,
            provider: DepartureBoardProvider()
        ) { entry in
            DepartureBoardWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [Color.cyan.opacity(0.22), Color.indigo.opacity(0.12), Color(uiColor: .systemBackground)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("Live-Abfahrten")
        .description("Haltestelle und optional Linie direkt beim Bearbeiten des Widgets auswählen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct DepartureBoardWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DepartureBoardEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            Link(destination: stopURL(snapshot.stop)) {
                switch family {
                case .systemSmall: small(snapshot)
                case .systemLarge: large(snapshot)
                case .accessoryRectangular: accessory(snapshot)
                default: medium(snapshot)
                }
            }
        } else {
            ContentUnavailableView(
                "Abfahrt",
                systemImage: "tram.fill",
                description: Text(entry.errorText ?? "Haltestelle im Widget auswählen")
            )
        }
    }

    private func small(_ snapshot: WidgetBoardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(snapshot, compact: true)
            if let first = snapshot.departures.first {
                HStack {
                    widgetLine(first)
                    Spacer()
                    if let platform = first.platformText {
                        platformPill(platform, changed: first.hasPlatformChange)
                    }
                }
                Text(first.destination).font(.caption.bold()).lineLimit(2)
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(first.effectiveTime, style: .time).font(.title2.bold()).monospacedDigit()
                        Text(first.effectiveTime, style: .relative).font(.caption2.bold()).monospacedDigit()
                    }
                    Spacer()
                    Text(first.isCancelled ? "Ausfall" : first.statusText)
                        .font(.caption2.bold())
                        .foregroundStyle(statusColor(first))
                }
            } else {
                Spacer()
                Text(entry.lineFilter.map { "Keine Abfahrt für \($0)" } ?? "Keine Abfahrt")
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
            }
        }
    }

    private func medium(_ snapshot: WidgetBoardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(snapshot, compact: false)
            Divider()
            ForEach(snapshot.departures.prefix(3)) { departure in
                HStack(spacing: 8) {
                    widgetLine(departure)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(departure.destination).font(.caption.bold()).lineLimit(1)
                        if let platform = departure.platformText {
                            Text(platform)
                                .font(.caption2.bold())
                                .foregroundStyle(departure.hasPlatformChange ? .orange : .secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(departure.effectiveTime, style: .time).font(.subheadline.bold()).monospacedDigit()
                        Text(departure.effectiveTime, style: .relative)
                            .font(.caption2.bold())
                            .foregroundStyle(statusColor(departure))
                            .monospacedDigit()
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func large(_ snapshot: WidgetBoardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            header(snapshot, compact: false)
            Divider()
            ForEach(snapshot.departures.prefix(7)) { departure in
                HStack(spacing: 9) {
                    widgetLine(departure)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(departure.destination).font(.subheadline.bold()).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(departure.platformText ?? departure.mode.title)
                                .foregroundStyle(departure.hasPlatformChange ? .orange : .secondary)
                            Text(departure.timingDetailText).foregroundStyle(.secondary)
                        }
                        .font(.caption2)
                        .lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(departure.effectiveTime, style: .time).font(.headline).monospacedDigit()
                        if departure.isCancelled {
                            Text("Ausfall")
                                .font(.caption2.bold())
                                .foregroundStyle(.red)
                        } else {
                            HStack(spacing: 3) {
                                Text(departure.effectiveTime, style: .relative)
                                Text("· \(departure.statusText)")
                            }
                            .font(.caption2.bold())
                            .foregroundStyle(statusColor(departure))
                        }
                    }
                }
                if departure.id != snapshot.departures.prefix(7).last?.id { Divider() }
            }
            Spacer(minLength: 0)
        }
    }

    private func accessory(_ snapshot: WidgetBoardSnapshot) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(snapshot.stop.name).font(.headline).lineLimit(1)
                if let first = snapshot.departures.first {
                    Text("\(first.line) → \(first.destination)").font(.caption).lineLimit(1)
                }
            }
            Spacer()
            if let first = snapshot.departures.first {
                VStack(alignment: .trailing) {
                    Text(first.effectiveTime, style: .time).font(.headline).monospacedDigit()
                    Text(first.platformText ?? first.statusText).font(.caption2).lineLimit(1)
                }
            }
        }
    }

    private func header(_ snapshot: WidgetBoardSnapshot, compact: Bool) -> some View {
        HStack {
            Image(systemName: "tram.fill").foregroundStyle(.cyan)
            Text(snapshot.stop.name).font(compact ? .caption.bold() : .headline).lineLimit(1)
            Spacer()
            if !compact {
                HStack(spacing: 4) {
                    Circle().fill(.green).frame(width: 6, height: 6)
                    Text(entry.lineFilter ?? "LIVE")
                        .font(.caption2.bold())
                        .foregroundStyle(entry.lineFilter == nil ? .green : .cyan)
                }
            }
        }
    }

    private func widgetLine(_ departure: Departure) -> some View {
        Text(departure.line)
            .font(.caption2.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(departure.mode.tintColor, in: .rect(cornerRadius: 6))
            .lineLimit(1)
    }

    private func platformPill(_ text: String, changed: Bool) -> some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundStyle(changed ? .orange : .primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background((changed ? Color.orange : Color.secondary).opacity(0.12), in: .capsule)
    }

    private func statusColor(_ departure: Departure) -> Color {
        if departure.isCancelled { return .red }
        if departure.delayMinutes > 0 { return .orange }
        return departure.isRealtime ? .green : .secondary
    }

    private func stopURL(_ stop: TransitStop) -> URL {
        let encoded = stop.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? stop.id
        return URL(string: "abfahrt://stop/\(encoded)")!
    }
}

private extension WidgetBoardSnapshot {
    static var preview: WidgetBoardSnapshot {
        let stop = TransitStop(id: "de:05112:1000", name: "Duisburg Hbf", locality: "Duisburg")
        return WidgetBoardSnapshot(
            stop: stop,
            departures: [
                Departure(id: "1", stop: stop, line: "U79", destination: "Düsseldorf Universität Ost", mode: .uBahn, plannedTime: .now.addingTimeInterval(240), estimatedTime: .now.addingTimeInterval(300), platform: "1", plannedPlatform: "1", operatorName: "DVG", isRealtime: true, isCancelled: false, route: [], messages: []),
                Departure(id: "2", stop: stop, line: "S1", destination: "Dortmund Hbf", mode: .sBahn, plannedTime: .now.addingTimeInterval(540), estimatedTime: .now.addingTimeInterval(540), platform: "10", plannedPlatform: "10", operatorName: "DB Regio", isRealtime: true, isCancelled: false, route: [], messages: []),
                Departure(id: "3", stop: stop, line: "901", destination: "Mülheim Hbf", mode: .tram, plannedTime: .now.addingTimeInterval(720), estimatedTime: nil, platform: "2", plannedPlatform: nil, operatorName: "DVG", isRealtime: false, isCancelled: false, route: [], messages: [])
            ],
            updatedAt: .now,
            sourceLabel: "VRR Live"
        )
    }
}
