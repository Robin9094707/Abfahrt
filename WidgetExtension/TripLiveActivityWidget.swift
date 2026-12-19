import ActivityKit
import SwiftUI
import WidgetKit

struct TripLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            LockScreenTripView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(context.state.isCheckedIn ? DeepLink.trip : DeepLink.departure(context.attributes.departureID))
        } dynamicIsland: { context in
            let tint = context.attributes.mode.tint
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        LineBadge(line: context.attributes.line, mode: context.attributes.mode)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TripTimer(state: context.state)
                        .font(.title3.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.65).frame(width: 76)
                        .foregroundStyle(tint)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.destination)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        TripStatusLine(attributes: context.attributes, state: context.state)
                        if context.state.isCheckedIn {
                            TripProgressBar(progress: context.state.progress, tint: tint)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: context.attributes.mode.symbol)
                    Text(context.attributes.line).fontWeight(.heavy)
                }
                .font(.caption)
                .foregroundStyle(tint)
                .compactIslandSlot()
            } compactTrailing: {
                TripTimer(state: context.state)
                    .font(.caption.weight(.bold))
                    .compactIslandSlot()
            } minimal: {
                Image(systemName: context.attributes.mode.symbol)
                    .foregroundStyle(tint)
            }
            .keylineTint(tint)
        }
    }
}

/// Countdown zur Abfahrt bzw. (eingecheckt) zur Ankunft.
struct TripTimer: View {
    let state: TripActivityAttributes.ContentState

    var body: some View {
        let now = Date()
        let target = targetDate
        if state.isCancelled {
            Text("Ausfall").foregroundStyle(Palette.cancel)
        } else if let target, target > now {
            Text(timerInterval: now...target, countsDown: true, showsHours: false)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Text("jetzt")
        }
    }

    private var targetDate: Date? {
        if state.isCheckedIn, state.departureTime <= .now {
            return state.nextStopTime ?? state.targetTime
        }
        return state.departureTime
    }
}

struct TripStatusLine: View {
    let attributes: TripActivityAttributes
    let state: TripActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            if state.isCheckedIn && state.departureTime <= .now {
                Image(systemName: "arrow.right.circle.fill").foregroundStyle(attributes.mode.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.nextStopName.map { "Nächster Halt: \($0)" } ?? "Unterwegs")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let target = state.targetStopName, let time = state.targetTime {
                        Text("Ausstieg \(target) · \(Formatting.clock(time))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                Image(systemName: "signpost.right.fill").foregroundStyle(attributes.mode.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.platform.map { "\($0) · \(attributes.boardingStop)" } ?? attributes.boardingStop)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(state.isCancelled ? Palette.cancel : (state.delayMinutes > 1 ? Palette.delay : .secondary))
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var statusText: String {
        if state.isCancelled { return "Fahrt fällt aus" }
        let clock = Formatting.clock(state.departureTime)
        if state.delayMinutes > 0 { return "\(clock) · +\(state.delayMinutes) Min" }
        return "\(clock) · pünktlich"
    }
}

struct TripProgressBar: View {
    let progress: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(tint.gradient)
                    .frame(width: max(8, proxy.size.width * progress))
            }
        }
        .frame(height: 6)
    }
}

struct LockScreenTripView: View {
    let context: ActivityViewContext<TripActivityAttributes>

    var body: some View {
        let tint = context.attributes.mode.tint
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                LineBadge(line: context.attributes.line, mode: context.attributes.mode, size: .large)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.isCheckedIn ? "EINGECHECKT" : "ABFAHRT")
                        .font(.caption2.weight(.heavy))
                        .tracking(1)
                        .foregroundStyle(tint)
                    Text(context.attributes.destination)
                        .font(.headline)
                        .lineLimit(1)
                }
                Spacer()
                TripTimer(state: context.state)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .frame(maxWidth: 110, alignment: .trailing)
            }
            TripStatusLine(attributes: context.attributes, state: context.state)
            if context.state.isCheckedIn {
                TripProgressBar(progress: context.state.progress, tint: tint)
            }
        }
        .padding(16)
        .foregroundStyle(.white)
    }
}

extension View {
    /// Timer-Text nimmt sonst die gesamte angebotene Breite der Insel ein.
    func compactIslandSlot() -> some View {
        lineLimit(1)
            .minimumScaleFactor(0.65)
            .dynamicTypeSize(...DynamicTypeSize.large)
            .frame(width: 46, height: 22)
            .clipped()
    }
}
