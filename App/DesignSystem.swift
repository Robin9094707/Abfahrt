import SwiftUI

struct AbfahrtBackground: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            RadialGradient(
                colors: [Color.cyan.opacity(0.18), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 560
            )
            RadialGradient(
                colors: [Color.indigo.opacity(0.14), .clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 620
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassCard<Content: View>: View {
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

struct LineBadge: View {
    let line: String
    let mode: TransitMode
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            Image(systemName: mode.symbol)
                .font(compact ? .caption2 : .caption)
            Text(line)
                .font(compact ? .caption2.bold() : .subheadline.bold())
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 7 : 10)
        .padding(.vertical, compact ? 4 : 6)
        .background(mode.tintColor.gradient, in: .rect(cornerRadius: compact ? 7 : 9))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mode.title) \(line)")
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption.bold())
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: .capsule)
    }
}

struct LivePulse: View {
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(.green)
                .frame(width: 7, height: 7)
                .scaleEffect(pulse ? 1.25 : 0.8)
                .opacity(pulse ? 0.45 : 1)
            Text("LIVE")
                .font(.caption2.bold())
                .tracking(0.8)
        }
        .foregroundStyle(.green)
        .onAppear {
            withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityLabel("Echtzeitdaten aktiv")
    }
}

struct DepartureCountdown: View {
    let date: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let seconds = date.timeIntervalSince(context.date)
            if seconds < -30 {
                Text("vor \(max(1, Int(ceil(abs(seconds) / 60)))) Min")
            } else if seconds <= 30 {
                Text("jetzt")
            } else if seconds < 60 * 60 {
                Text("in \(max(1, Int(ceil(seconds / 60)))) Min")
            } else {
                Text("um \(date, format: .dateTime.hour().minute())")
            }
        }
        .monospacedDigit()
    }
}

struct EmptyGlassState: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        GlassCard {
            ContentUnavailableView(
                title,
                systemImage: symbol,
                description: Text(message)
            )
            .frame(maxWidth: .infinity)
        }
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.bold())
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing
        }
    }
}

extension Date {
    var abfahrtTime: String {
        formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}
