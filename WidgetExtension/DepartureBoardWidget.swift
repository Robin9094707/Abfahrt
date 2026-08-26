import SwiftUI
import WidgetKit

struct DepartureBoardEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetBoardSnapshot?
    let errorText: String?
}

struct DepartureBoardProvider: TimelineProvider {
    func placeholder(in context: Context) -> DepartureBoardEntry {
        DepartureBoardEntry(date: .now, snapshot: .preview, errorText: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (DepartureBoardEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(DepartureBoardEntry(date: .now, snapshot: SharedStore.loadWidgetSnapshot(), errorText: nil))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DepartureBoardEntry>) -> Void) {
        Task {
            let entry = await loadEntry()
            let next = Date().addingTimeInterval(entry.snapshot == nil ? 15 * 60 : 5 * 60)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    private func loadEntry() async -> DepartureBoardEntry {
        guard let cached = SharedStore.loadWidgetSnapshot() else {
            return DepartureBoardEntry(
                date: .now,
                snapshot: nil,
                errorText: "Öffne Abfahrt und hefte eine Haltestelle an."
            )
        }
        let settings = SharedStore.loadSettings()
        do {
            let departures = try await EFAClient(baseURL: settings.apiBaseURL)
                .departures(for: cached.stop, limit: 8)
            let fresh = WidgetBoardSnapshot(
                stop: cached.stop,
                departures: Array(departures.prefix(8)),
                updatedAt: .now,
                sourceLabel: "VRR Live"
            )
            SharedStore.saveWidgetSnapshot(fresh)
            return DepartureBoardEntry(date: .now, snapshot: fresh, errorText: nil)
        } catch {
            return DepartureBoardEntry(
                date: .now,
                snapshot: cached,
                errorText: cached.departures.isEmpty ? error.localizedDescription : nil
            )
        }
    }
}

struct DepartureBoardWidget: Widget {
    let kind = "eu.rjuhas.abfahrt.departures"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DepartureBoardProvider()) { entry in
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
        .description("Zeigt die nächsten VRR-Abfahrten deiner angehefteten Haltestelle.")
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
                description: Text(entry.errorText ?? "Haltestelle anheften")
            )
        }
    }

    private func small(_ snapshot: WidgetBoardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(snapshot, compact: true)
            if let first = snapshot.departures.first {
                widgetLine(first)
                Text(first.destination).font(.caption).lineLimit(2)
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline) {
                    Text(first.effectiveTime, style: .time).font(.title2.bold()).monospacedDigit()
                    Spacer()
                    Text(first.isCancelled ? "Ausfall" : first.statusText)
                        .font(.caption2.bold())
                        .foregroundStyle(first.isCancelled ? .red : first.delayMinutes > 0 ? .orange : .green)
                }
            } else {
                Spacer()
                Text("Keine Abfahrt").font(.headline)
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
                    Text(departure.destination).font(.caption.bold()).lineLimit(1)
                    Spacer()
                    Text(departure.effectiveTime, style: .time).font(.subheadline.bold()).monospacedDigit()
                    statusDot(departure)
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
                        Text(departure.platformText ?? departure.mode.title).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(departure.effectiveTime, style: .time).font(.headline).monospacedDigit()
                        Text(departure.isCancelled ? "Ausfall" : departure.statusText)
                            .font(.caption2.bold())
                            .foregroundStyle(departure.isCancelled ? .red : departure.delayMinutes > 0 ? .orange : .green)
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
                Text(first.effectiveTime, style: .time).font(.headline).monospacedDigit()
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
                    Text("LIVE").font(.caption2.bold()).foregroundStyle(.green)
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

    private func statusDot(_ departure: Departure) -> some View {
        Circle()
            .fill(departure.isCancelled ? .red : departure.delayMinutes > 0 ? .orange : .green)
            .frame(width: 7, height: 7)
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

