import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

struct DepartureAlarmLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<DepartureAlarmMetadata>.self) { context in
            lockScreen(context)
                .activityBackgroundTint(.black.opacity(0.82))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Image(systemName: metadata(context).mode.symbol)
                            .foregroundStyle(metadata(context).mode.tint)
                        Text(metadata(context).line).font(.headline)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    timer(context).font(.title3.bold()).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65).frame(width: 76)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 9) {
                        Text(metadata(context).title).font(.headline).lineLimit(1)
                        alarmActions(context)
                    }
                }
            } compactLeading: {
                Text(metadata(context).line).font(.caption.bold()).foregroundStyle(metadata(context).mode.tint)
                    .compactIslandSlot()
            } compactTrailing: {
                timer(context).font(.caption.bold()).monospacedDigit()
                    .compactIslandSlot()
            } minimal: {
                Image(systemName: "alarm.fill").foregroundStyle(metadata(context).mode.tint)
            }
            .keylineTint(metadata(context).mode.tint)
        }
    }

    private func lockScreen(_ context: ActivityViewContext<AlarmAttributes<DepartureAlarmMetadata>>) -> some View {
        VStack(spacing: 13) {
            HStack(spacing: 12) {
                Image(systemName: metadata(context).mode.symbol)
                    .font(.title2)
                    .foregroundStyle(metadata(context).mode.tint)
                    .frame(width: 44, height: 44)
                    .background(metadata(context).mode.tint.opacity(0.16), in: .circle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(metadata(context).title).font(.headline).lineLimit(1)
                    Text(metadata(context).subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                timer(context).font(.title2.bold()).monospacedDigit()
            }
            alarmActions(context)
        }
        .padding(16)
    }

    @ViewBuilder
    private func timer(_ context: ActivityViewContext<AlarmAttributes<DepartureAlarmMetadata>>) -> some View {
        switch context.state.mode {
        case .countdown(let countdown):
            Text(timerInterval: Date.now...max(countdown.fireDate, .now), countsDown: true, showsHours: true)
        case .paused(let paused):
            Text(clock(max(0, paused.totalCountdownDuration - paused.previouslyElapsedDuration)))
        case .alert:
            Text("Jetzt")
        @unknown default:
            Text("–")
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let remaining = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remaining)
            : String(format: "%02d:%02d", minutes, remaining)
    }

    @ViewBuilder
    private func alarmActions(_ context: ActivityViewContext<AlarmAttributes<DepartureAlarmMetadata>>) -> some View {
        HStack(spacing: 10) {
            switch context.state.mode {
            case .countdown:
                Button(intent: PauseDepartureAlarmIntent(alarmID: context.state.alarmID.uuidString)) {
                    Label("Pause", systemImage: "pause.fill")
                }
                .buttonStyle(.bordered)
                Button(intent: StopDepartureAlarmIntent(alarmID: context.state.alarmID.uuidString)) {
                    Label("Beenden", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
            case .paused:
                Button(intent: ResumeDepartureAlarmIntent(alarmID: context.state.alarmID.uuidString)) {
                    Label("Weiter", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                Button(intent: StopDepartureAlarmIntent(alarmID: context.state.alarmID.uuidString)) {
                    Label("Beenden", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
            case .alert:
                Button(intent: StopDepartureAlarmIntent(alarmID: context.state.alarmID.uuidString)) {
                    Label("Fertig", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
            @unknown default:
                EmptyView()
            }
        }
        .tint(metadata(context).mode.tint)
    }

    private func metadata(
        _ context: ActivityViewContext<AlarmAttributes<DepartureAlarmMetadata>>
    ) -> DepartureAlarmMetadata {
        context.attributes.metadata ?? DepartureAlarmMetadata(
            line: "Abfahrt",
            title: "Deine Fahrt",
            subtitle: "Erinnerung",
            eventDate: .now,
            mode: .other
        )
    }
}
