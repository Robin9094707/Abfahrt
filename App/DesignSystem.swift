import SwiftUI

// MARK: - Hintergrund

/// Tiefschwarzer Hintergrund. Bewusst statisch: nichts wird beim Scrollen neu berechnet.
struct AmbientBackground: View {
    var tint: Color = Palette.accent

    var body: some View {
        Color.black
            .overlay(alignment: .top) {
                // Ein Hauch Farbe ganz oben, damit Schwarz nicht flach wirkt.
                LinearGradient(colors: [tint.opacity(0.10), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 260)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea()
    }
}

// MARK: - Flächen

enum Surface {
    static let card = Color(white: 0.075)
    static let raised = Color(white: 0.11)
    static let stroke = Color.white.opacity(0.07)
}

extension View {
    /// Matte, hochwertige Karte auf schwarzem Grund (Name bleibt aus Kompatibilität).
    func glassCard(cornerRadius: CGFloat = 24, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(SurfaceCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    func cardPadding() -> some View {
        padding(.horizontal, 16).padding(.vertical, 14)
    }

    /// Kapsel für Filter-Chips und Auswahl.
    func chipBackground(selected: Bool, tint: Color = Palette.accent) -> some View {
        background(
            Capsule().fill(selected ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Surface.raised))
        )
        .overlay(Capsule().strokeBorder(selected ? Color.clear : Surface.stroke, lineWidth: 0.5))
    }
}

private struct SurfaceCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(Surface.card)
                    .overlay {
                        if let tint {
                            shape.fill(
                                LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                        }
                    }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [(tint ?? .white).opacity(tint == nil ? 0.10 : 0.35), Color.white.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
            }
    }
}

/// Dezenter Druck-Effekt für tippbare Karten.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

// MARK: - Live-Indikator

struct LiveDot: View {
    var color: Color = Palette.live
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.35))
                .frame(width: 14, height: 14)
                .scaleEffect(pulse ? 1.4 : 0.6)
                .opacity(pulse ? 0 : 1)
            Circle().fill(color).frame(width: 7, height: 7)
        }
        .frame(width: 14, height: 14)
        .onAppear {
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

struct LiveBadge: View {
    var date: Date?

    var body: some View {
        HStack(spacing: 6) {
            LiveDot()
            if let date {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    Text(age(date, now: context.date))
                }
            } else {
                Text("LIVE")
            }
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    private func age(_ date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 30 { return "LIVE" }
        if seconds < 90 { return "vor 1 Min" }
        return "vor \(seconds / 60) Min"
    }
}

// MARK: - Countdown

/// Großer, animierter Minuten-Countdown.
struct Countdown: View {
    let date: Date
    var cancelled = false
    var font: Font = .title3

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let minutes = Formatting.minutes(until: date, from: context.date)
            Group {
                if cancelled {
                    Text("Ausfall").foregroundStyle(Palette.cancel)
                } else if minutes == 0 {
                    Text("jetzt").foregroundStyle(Palette.live)
                } else if minutes >= 60 {
                    Text(Formatting.clock(date))
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(minutes)")
                            .contentTransition(.numericText(countsDown: true))
                        Text("Min")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .animation(.snappy, value: minutes)
        }
        .font(font.weight(.bold))
        .fontDesign(.rounded)
        .monospacedDigit()
    }
}

// MARK: - Chips & Pills

struct Pill: View {
    let text: String
    var symbol: String? = nil
    var color: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text).lineLimit(1)
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: .capsule)
    }
}

struct PlatformTag: View {
    let departure: Departure
    var highlighted = false

    var body: some View {
        if let platform = departure.platform {
            HStack(spacing: 3) {
                Image(systemName: highlighted ? "location.fill" : "signpost.right.fill")
                    .symbolEffect(.pulse, isActive: highlighted)
                Text("\(departure.mode.platformWord) \(platform.label)")
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(departure.hasPlatformChange ? Palette.delay : (highlighted ? .white : .primary))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(highlighted ? AnyShapeStyle(Palette.accent.gradient) : AnyShapeStyle(Color.white.opacity(0.09)))
            )
        }
    }
}

struct SectionTitle: View {
    let title: String
    var symbol: String? = nil
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(Palette.accent)
            }
            Text(title).font(.headline)
            Spacer()
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Abfahrtszeile

struct DepartureRow: View {
    let departure: Departure
    var highlightPlatform = false
    var isPinned = false
    var showStop = false

    var body: some View {
        HStack(spacing: 12) {
            LineBadge(line: departure.line, mode: departure.mode)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(departure.destination)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .strikethrough(departure.isCancelled, color: Palette.cancel)
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(Palette.accent)
                    }
                }
                HStack(spacing: 6) {
                    PlatformTag(departure: departure, highlighted: highlightPlatform)
                    if showStop {
                        Text(departure.stop.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if departure.isCancelled {
                        Pill(text: "Fällt aus", color: Palette.cancel)
                    } else if departure.hasPlatformChange {
                        Pill(text: "Steigwechsel", symbol: "arrow.triangle.swap", color: Palette.delay)
                    } else if !departure.messages.filter(\.isWarning).isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(Palette.delay)
                    }
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 2) {
                Countdown(date: departure.time, cancelled: departure.isCancelled)
                HStack(spacing: 4) {
                    if departure.isRealtime, !departure.isCancelled {
                        Image(systemName: "dot.radiowaves.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(departure.statusColor)
                    }
                    if departure.isRealtime, departure.delayMinutes != 0, !departure.isCancelled {
                        Text(Formatting.clock(departure.plannedTime))
                            .strikethrough()
                            .foregroundStyle(.tertiary)
                    }
                    Text(Formatting.clock(departure.time))
                        .foregroundStyle(departure.isRealtime ? departure.statusColor : .secondary)
                }
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            }
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(departure.shareText)
    }
}

// MARK: - Toast

struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.symbol)
                .foregroundStyle(Palette.accent)
                .symbolEffect(.bounce, value: toast.id)
            Text(toast.text)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 24)
    }
}

// MARK: - Zustände

struct StateCard: View {
    let symbol: String
    let title: String
    let message: String
    var tint: Color = Palette.accent
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil

    @State private var appeared = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(tint.gradient)
                .symbolEffect(.bounce, value: appeared)
                .padding(.bottom, 2)
            Text(title)
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(tint)
                .padding(.top, 4)
            }
            if let secondaryTitle, let secondaryAction {
                Button(secondaryTitle, action: secondaryAction)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
        .padding(24)
        .glassCard(cornerRadius: 28)
        .onAppear { appeared = true }
    }
}

struct SkeletonRow: View {
    @State private var shimmer = false

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8).frame(width: 48, height: 28)
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 4).frame(width: 150, height: 12)
                RoundedRectangle(cornerRadius: 4).frame(width: 70, height: 10)
            }
            Spacer()
            RoundedRectangle(cornerRadius: 4).frame(width: 40, height: 18)
        }
        .foregroundStyle(Color.primary.opacity(shimmer ? 0.06 : 0.12))
        .padding(.vertical, 10)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { shimmer = true }
        }
    }
}
