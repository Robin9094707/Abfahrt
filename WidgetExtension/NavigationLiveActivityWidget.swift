import ActivityKit
import SwiftUI
import WidgetKit

/// Navigation auf dem Sperrbildschirm und in der Dynamic Island.
struct NavigationLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavigationActivityAttributes.self) { context in
            NavigationLockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(context.state.phase == .problem ? DeepLink.alternatives : DeepLink.navigation)
        } dynamicIsland: { context in
            let state = context.state
            let tint = state.tint
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    NavSymbol(state: state, size: 44)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        NavCountdown(state: state)
                            .font(.title3.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.65).frame(width: 76)
                            .foregroundStyle(tint)
                        Text(state.countdownLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title)
                            .font(.headline)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        Text(state.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        if let alert = state.alert {
                            Label(alert, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(state.phase == .problem ? Palette.cancel : Palette.delay)
                                .lineLimit(1)
                        }
                        ProgressView(value: min(1, max(0, state.progress)))
                            .tint(tint)
                        HStack {
                            Text(context.attributes.destinationName).lineLimit(1)
                            Spacer()
                            Text("Ankunft \(Formatting.clock(state.arrival))" + (state.arrivalDelay != 0 ? " (\(state.arrivalDelay > 0 ? "+" : "")\(state.arrivalDelay))" : ""))
                                .monospacedDigit()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: state.symbol)
                    if let distance = state.distanceText, state.phase == .walking || state.phase == .transfer {
                        Text(distance).fontWeight(.bold)
                    } else if let line = state.line {
                        Text(line).fontWeight(.heavy)
                    }
                }
                .font(.caption)
                .foregroundStyle(tint)
                .compactIslandSlot()
            } compactTrailing: {
                NavCountdown(state: state)
                    .font(.caption.weight(.bold))
                    .compactIslandSlot()
            } minimal: {
                Image(systemName: state.phase == .problem ? "exclamationmark.triangle.fill" : state.symbol)
                    .foregroundStyle(tint)
            }
            .keylineTint(tint)
        }
    }
}

extension NavigationActivityAttributes.ContentState {
    var tint: Color {
        switch phase {
        case .problem: Palette.cancel
        case .arrived: Palette.live
        case .walking, .transfer: Color(red: 0.25, green: 0.85, blue: 0.55)
        case .waiting, .riding: mode?.tint ?? Palette.accent
        }
    }
}

struct NavSymbol: View {
    let state: NavigationActivityAttributes.ContentState
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: state.symbol)
            .font(.system(size: size * 0.48, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(state.tint.gradient))
    }
}

struct NavCountdown: View {
    let state: NavigationActivityAttributes.ContentState

    var body: some View {
        let now = Date()
        if let target = state.countdownTo, target > now {
            Text(timerInterval: now...target, countsDown: true, showsHours: target.timeIntervalSinceNow >= 3_600)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else if state.phase == .arrived {
            Image(systemName: "checkmark")
        } else {
            Text("jetzt")
        }
    }
}

struct NavigationLockScreenView: View {
    let context: ActivityViewContext<NavigationActivityAttributes>

    var body: some View {
        let state = context.state
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                NavSymbol(state: state, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let distance = state.distanceText {
                            Text(distance).font(.headline.weight(.heavy)).foregroundStyle(state.tint)
                        }
                        Text(state.title)
                            .font(.headline)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    Text(state.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 0) {
                    NavCountdown(state: state)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(state.tint)
                    Text(state.countdownLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 84, alignment: .trailing)
            }
            if let alert = state.alert {
                Label(alert, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(state.phase == .problem ? Palette.cancel : Palette.delay)
                    .lineLimit(2)
            }
            ProgressView(value: min(1, max(0, state.progress)))
                .tint(state.tint)
            HStack {
                Image(systemName: "flag.checkered")
                Text(context.attributes.destinationName).lineLimit(1)
                Spacer()
                Text("Ankunft \(Formatting.clock(state.arrival))")
                    .monospacedDigit()
                if state.arrivalDelay != 0 {
                    Text("\(state.arrivalDelay > 0 ? "+" : "")\(state.arrivalDelay)")
                        .foregroundStyle(state.arrivalDelay > 1 ? Palette.delay : Palette.early)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .foregroundStyle(.white)
    }
}
