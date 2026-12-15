import SwiftUI
import WidgetKit

/// Angepinnte Linien (je Richtung) mit ihren nächsten Abfahrten.
struct PinnedEntry: TimelineEntry {
    struct Item: Identifiable {
        var favorite: FavoriteLine
        var departures: [Departure]
        var id: String { favorite.id }
    }

    let date: Date
    let items: [Item]
}

struct PinnedProvider: TimelineProvider {
    func placeholder(in context: Context) -> PinnedEntry {
        PinnedEntry(date: .now, items: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (PinnedEntry) -> Void) {
        Task { completion(await load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PinnedEntry>) -> Void) {
        Task {
            let entry = await load()
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(5 * 60))))
        }
    }

    private func load() async -> PinnedEntry {
        let favorites = Array(SharedStore.favoriteLines.prefix(6))
        var stops: [Stop] = []
        for favorite in favorites where !stops.contains(where: { $0.id == favorite.stop.id }) {
            stops.append(favorite.stop)
        }
        var boards: [String: [Departure]] = [:]
        await withTaskGroup(of: (String, [Departure]).self) { group in
            for stop in stops.prefix(4) {
                group.addTask { (stop.id, await WidgetData.departures(for: stop, limit: 60).departures) }
            }
            for await (id, departures) in group { boards[id] = departures }
        }
        let items = favorites.map { favorite in
            PinnedEntry.Item(
                favorite: favorite,
                departures: Array((boards[favorite.stop.id] ?? []).filter { favorite.matches($0) }.prefix(3))
            )
        }
        return PinnedEntry(date: .now, items: items)
    }
}

struct PinnedLinesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "eu.rjuhas.abfahrt.pinned", provider: PinnedProvider()) { entry in
            PinnedWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackground() }
                .widgetURL(DeepLink.pinned)
        }
        .configurationDisplayName("Meine Linien")
        .description("Deine angepinnten Linien in ihrer Richtung mit den nächsten Abfahrten.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct PinnedWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PinnedEntry

    var body: some View {
        if entry.items.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "pin.fill").font(.title2).foregroundStyle(Palette.accent)
                Text("In der App eine Linie anpinnen")
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
        } else {
            switch family {
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(entry.items.prefix(3)) { item in
                        HStack {
                            Text(item.favorite.line).fontWeight(.bold)
                            Text(item.favorite.destination).lineLimit(1)
                            Spacer(minLength: 2)
                            if let next = item.departures.first {
                                Text(next.time, style: .time).monospacedDigit()
                            } else {
                                Text("–")
                            }
                        }
                        .font(.caption)
                    }
                }
            case .systemSmall:
                small
            default:
                list(count: family == .systemLarge ? 6 : 3)
            }
        }
    }

    private var small: some View {
        let item = entry.items[0]
        return VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: item.favorite.stop.name, symbol: "pin.fill")
            LineBadge(line: item.favorite.line, mode: item.favorite.mode)
            Text("→ \(item.favorite.destination)")
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            Spacer(minLength: 0)
            if let next = item.departures.first {
                Text(next.time, style: .relative)
                    .font(.title2.weight(.heavy))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if item.departures.count > 1 {
                    Text("danach \(Formatting.clock(item.departures[1].time))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Keine Abfahrt").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func list(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: "Meine Linien", subtitle: Formatting.clock(entry.date), symbol: "pin.fill")
            ForEach(entry.items.prefix(count)) { item in
                HStack(spacing: 8) {
                    LineBadge(line: item.favorite.line, mode: item.favorite.mode, size: .small)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("→ \(item.favorite.destination)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(item.favorite.stop.name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let next = item.departures.first {
                        WidgetTime(departure: next, compact: true)
                    } else {
                        Text("–").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}
