import SwiftUI

struct DepartureRow: View {
    let departure: Departure
    var showStop = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LineBadge(line: departure.line, mode: departure.mode)
                .frame(minWidth: 62, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                Text(departure.destination)
                    .font(.headline)
                    .lineLimit(2)
                if showStop {
                    Label(departure.stop.displayName, systemImage: "mappin.and.ellipse")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 7) {
                    if let platform = departure.platformText {
                        StatusPill(
                            text: platform,
                            color: departure.hasPlatformChange ? .orange : .cyan,
                            symbol: departure.hasPlatformChange ? "arrow.triangle.swap" : "signpost.right.fill"
                        )
                    }
                    if !departure.isRealtime {
                        Label("nur Fahrplan", systemImage: "clock")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if departure.isRealtime, departure.delayMinutes != 0 {
                    Text(departure.timingDetailText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 5) {
                Text(departure.effectiveTime.abfahrtTime)
                    .font(.title3.bold())
                    .monospacedDigit()
                    .strikethrough(departure.isCancelled, color: .red)
                DepartureCountdown(date: departure.effectiveTime)
                    .font(.caption.bold())
                    .foregroundStyle(departure.isCancelled ? .red : departure.delayMinutes > 0 ? .orange : .primary)
                if departure.isCancelled {
                    StatusPill(text: "Ausfall", color: .red, symbol: "xmark.octagon.fill")
                } else if departure.delayMinutes > 0 {
                    StatusPill(text: "+\(departure.delayMinutes) Min", color: .orange, symbol: "clock.badge.exclamationmark")
                } else if departure.delayMinutes < 0 {
                    StatusPill(text: "\(departure.delayMinutes) Min", color: .blue, symbol: "clock.arrow.2.circlepath")
                } else if departure.isRealtime {
                    StatusPill(text: "pünktlich", color: .green, symbol: "checkmark")
                }
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(departure.shareText)
    }
}

struct StopCard: View {
    let stop: TransitStop
    var departures: [Departure] = []
    var isFavorite = false

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.cyan.opacity(0.16))
                            .frame(width: 46, height: 46)
                        Image(systemName: "tram.fill")
                            .font(.title3)
                            .foregroundStyle(.cyan)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(stop.name).font(.headline).lineLimit(2)
                        HStack(spacing: 8) {
                            if let locality = stop.locality, !stop.name.contains(locality) {
                                Text(locality)
                            }
                            if let distance = stop.shortDistance {
                                Label(distance, systemImage: "figure.walk")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isFavorite {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }

                if departures.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Live-Abfahrten laden …")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Divider().opacity(0.6)
                    HStack(spacing: 12) {
                        ForEach(departures.prefix(3)) { departure in
                            VStack(alignment: .leading, spacing: 5) {
                                LineBadge(line: departure.line, mode: departure.mode, compact: true)
                                Text(departure.effectiveTime.abfahrtTime)
                                    .font(.caption.bold()).monospacedDigit()
                                Text(
                                    [departure.platformText, departure.isCancelled ? "Ausfall" : departure.statusText]
                                        .compactMap { $0 }
                                        .joined(separator: " · ")
                                )
                                    .font(.caption2)
                                    .foregroundStyle(
                                        departure.isCancelled ? .red : departure.hasPlatformChange ? .orange : .secondary
                                    )
                                    .lineLimit(1)
                            }
                            if departure.id != departures.prefix(3).last?.id {
                                Divider().frame(height: 48)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct PermissionCard: View {
    let title: String
    let message: String
    let symbol: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        GlassCard {
            VStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.cyan)
                Text(title).font(.title3.bold())
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(buttonTitle, action: action)
                    .buttonStyle(.glassProminent)
            }
            .frame(maxWidth: .infinity)
        }
    }
}
