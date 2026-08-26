import ActivityKit
import SwiftUI
import WidgetKit

struct DepartureLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DepartureActivityAttributes.self) { context in
            lockScreen(context)
                .activityBackgroundTint(.black.opacity(0.82))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(deepLink(context.attributes.departureID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 4) {
                        lineBadge(context.attributes.line, mode: context.attributes.mode)
                        Text(context.attributes.stopName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context.state)
                        .font(.title3.bold()).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Richtung").font(.caption2).foregroundStyle(.secondary)
                            Text(context.attributes.destination).font(.headline).lineLimit(1)
                        }
                        Spacer()
                        statePill(context.state)
                    }
                }
            } compactLeading: {
                Text(context.attributes.line).font(.caption.bold()).foregroundStyle(context.attributes.mode.tintColor)
            } compactTrailing: {
                countdown(context.state).font(.caption.bold()).monospacedDigit()
            } minimal: {
                Image(systemName: context.attributes.mode.symbol).foregroundStyle(context.attributes.mode.tintColor)
            }
            .keylineTint(context.attributes.mode.tintColor)
            .widgetURL(deepLink(context.attributes.departureID))
        }
    }

    private func lockScreen(_ context: ActivityViewContext<DepartureActivityAttributes>) -> some View {
        VStack(spacing: 13) {
            HStack(spacing: 12) {
                lineBadge(context.attributes.line, mode: context.attributes.mode)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.destination).font(.headline).lineLimit(1)
                    Text(context.attributes.stopName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(context.state.estimatedDeparture, style: .time).font(.title2.bold()).monospacedDigit()
                    countdown(context.state).font(.caption.bold())
                }
            }
            HStack {
                if let platform = context.state.platform {
                    Label(platformText(platform, mode: context.attributes.mode), systemImage: "signpost.right")
                        .font(.caption.bold())
                }
                Spacer()
                statePill(context.state)
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func countdown(_ state: DepartureActivityAttributes.ContentState) -> some View {
        if state.isCancelled {
            Text("Ausfall").foregroundStyle(.red)
        } else if state.estimatedDeparture > .now {
            Text(timerInterval: Date.now...state.estimatedDeparture, countsDown: true, showsHours: true)
        } else {
            Text("jetzt")
        }
    }

    private func statePill(_ state: DepartureActivityAttributes.ContentState) -> some View {
        Text(state.isCancelled ? "Fällt aus" : state.delayMinutes > 0 ? "+\(state.delayMinutes) Min" : "Pünktlich")
            .font(.caption.bold())
            .foregroundStyle(state.isCancelled ? .red : state.delayMinutes > 0 ? .orange : .green)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.white.opacity(0.09), in: .capsule)
    }

    private func lineBadge(_ line: String, mode: TransitMode) -> some View {
        HStack(spacing: 5) {
            Image(systemName: mode.symbol)
            Text(line).fontWeight(.bold)
        }
        .font(.caption)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(mode.tintColor, in: .rect(cornerRadius: 7))
    }

    private func deepLink(_ departureID: String) -> URL? {
        let encoded = departureID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? departureID
        return URL(string: "abfahrt://departure/\(encoded)")
    }

    private func platformText(_ platform: String, mode: TransitMode) -> String {
        var value = platform.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("gl.") {
            value = String(value.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        if value.lowercased().hasPrefix("gleis") || value.lowercased().hasPrefix("steig") {
            return value
        }
        return "\(mode.usesRailwayPlatform ? "Gleis" : "Steig") \(value)"
    }
}
