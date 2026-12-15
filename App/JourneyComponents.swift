import MapKit
import SwiftUI

// MARK: - Zeiten

/// Uhrzeit mit Echtzeit: Planzeit durchgestrichen, Live-Zeit farbig.
struct LiveTime: View {
    let point: TripPoint
    var font: Font = .body.weight(.semibold)
    var showsPlanned = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let time = point.time {
                Text(Formatting.clock(time))
                    .font(font)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .contentTransition(.numericText())
            } else {
                Text("–").font(font)
            }
            if showsPlanned, point.delayMinutes != 0, let planned = point.planned {
                Text(Formatting.clock(planned))
                    .font(.caption2)
                    .monospacedDigit()
                    .strikethrough()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var color: Color {
        guard point.estimated != nil else { return .primary }
        if point.delayMinutes >= 2 { return Palette.delay }
        if point.delayMinutes < 0 { return Palette.early }
        return Palette.live
    }
}

// MARK: - Abschnitts-Leiste

/// Proportionale Leiste aller Abschnitte einer Verbindung (wie in Karten-Apps).
struct LegBar: View {
    let journey: Journey
    var height: CGFloat = 26

    var body: some View {
        GeometryReader { proxy in
            let legs = journey.legs
            let total = max(1, legs.reduce(0) { $0 + max(60, $1.liveDuration) })
            let spacing: CGFloat = 3
            let available = max(0, proxy.size.width - spacing * CGFloat(max(0, legs.count - 1)))
            HStack(spacing: spacing) {
                ForEach(legs) { leg in
                    let width = max(leg.isWalk ? 18 : 30, available * max(60, leg.liveDuration) / total)
                    segment(leg)
                        .frame(width: width)
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
        }
        .frame(height: height)
        .clipShape(Capsule())
    }

    @ViewBuilder
    private func segment(_ leg: TripLeg) -> some View {
        if leg.isWalk {
            Capsule()
                .fill(Color.white.opacity(0.09))
                .overlay(
                    Image(systemName: "figure.walk")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                )
        } else {
            Capsule()
                .fill(leg.isCancelled ? AnyShapeStyle(Palette.cancel.opacity(0.5)) : AnyShapeStyle(leg.mode.tint.gradient))
                .overlay(
                    Text(leg.badgeLine)
                        .font(.caption.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 4)
                        .strikethrough(leg.isCancelled)
                )
        }
    }
}

// MARK: - Verbindungskarte

struct JourneyCard: View {
    let journey: Journey
    var highlight: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                if let first = journey.legs.first {
                    LiveTime(point: first.origin, font: .title3.weight(.bold), showsPlanned: false)
                }
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                if let last = journey.legs.last {
                    LiveTime(point: last.destination, font: .title3.weight(.bold), showsPlanned: false)
                }
                Spacer()
                Text(Self.durationText(journey.duration))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            LegBar(journey: journey)

            HStack(spacing: 10) {
                if let first = journey.firstTransit, let departure = first.departure {
                    HStack(spacing: 4) {
                        if first.isRealtime { LiveDot() }
                        Text("\(first.badgeLine) \(Formatting.countdown(departure))")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                    if let platform = first.origin.platform {
                        Text("\(first.mode.platformWord) \(platform)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(first.origin.hasPlatformChange ? Palette.delay : .secondary)
                    }
                }
                Spacer(minLength: 0)
                Label("\(journey.interchanges)", systemImage: "arrow.triangle.swap")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(journey.interchanges) Umstiege")
                if journey.walkingMinutes > 0 {
                    Label("\(journey.walkingMinutes) Min", systemImage: "figure.walk")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .labelStyle(CompactLabelStyle())

            if let warning = warning {
                HStack(spacing: 6) {
                    Image(systemName: warning.symbol)
                    Text(warning.text).lineLimit(2)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(warning.color)
            }

            if let highlight {
                Text(highlight)
                    .font(.caption2.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(Palette.accent)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var warning: (symbol: String, text: String, color: Color)? {
        if let cancelled = journey.legs.first(where: \.isCancelled) {
            return ("xmark.octagon.fill", "\(cancelled.badgeLine) fällt aus", Palette.cancel)
        }
        if let broken = journey.transfers.first(where: \.isBroken) {
            return ("exclamationmark.triangle.fill", "Anschluss in \(broken.stopName) wird wohl verpasst", Palette.cancel)
        }
        if let tight = journey.transfers.first(where: \.isTight) {
            return ("timer", "Knapper Umstieg in \(tight.stopName) (\(max(0, tight.bufferMinutes)) Min)", Palette.delay)
        }
        if let change = journey.transitLegs.first(where: { $0.origin.hasPlatformChange }) {
            return ("arrow.left.arrow.right", "\(change.mode.platformWord)wechsel: \(change.badgeLine) von \(change.origin.platform ?? "–")", Palette.delay)
        }
        if let message = journey.legs.flatMap(\.messages).first(where: \.isWarning) {
            return ("exclamationmark.bubble.fill", message.title, Palette.delay)
        }
        return nil
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) Min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) Std" : "\(hours) Std \(rest) Min"
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

// MARK: - Zeitstrahl

/// Vertikaler Zeitstrahl einer Verbindung. Im Navigationsmodus mit aktueller Position.
struct JourneyTimeline: View {
    let journey: Journey
    var currentLeg: Int? = nil
    var state: NavState? = nil
    var guide: WalkGuide? = nil
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                let passed = currentLeg.map { index < $0 } ?? false
                legView(leg, index: index, passed: passed)
                    .opacity(passed ? 0.45 : 1)
                if let transfer = journey.transfers.first(where: { $0.fromLeg == index }) {
                    transferRow(transfer)
                }
            }
            if let last = journey.legs.last {
                stopRow(name: last.destination.name, point: last.destination, color: .white, symbol: "flag.checkered", isEnd: true, platform: nil, mode: nil)
            }
        }
    }

    @ViewBuilder
    private func legView(_ leg: TripLeg, index: Int, passed: Bool) -> some View {
        let isCurrent = currentLeg == index
        let color = leg.isWalk ? Color.white.opacity(0.35) : leg.mode.tint
        stopRow(
            name: leg.origin.name,
            point: leg.origin,
            color: color,
            symbol: index == 0 ? "smallcircle.filled.circle" : nil,
            isEnd: false,
            platform: leg.isWalk ? nil : leg.origin.platform,
            mode: leg.isWalk ? nil : leg.mode,
            platformChanged: leg.origin.hasPlatformChange
        )
        HStack(alignment: .top, spacing: 12) {
            // Linie
            ZStack(alignment: .top) {
                if leg.isWalk {
                    DottedLine().stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 7]))
                        .frame(width: 4)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(color.gradient).frame(width: 6)
                }
                if isCurrent, let state {
                    GeometryReader { proxy in
                        Circle()
                            .fill(.white)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().fill(Palette.accent).padding(3))
                            .shadow(color: Palette.accent.opacity(0.7), radius: 6)
                            .offset(y: max(0, min(proxy.size.height - 16, proxy.size.height * state.legProgress - 8)))
                            .frame(maxWidth: .infinity)
                            .animation(.smooth(duration: 0.8), value: state.legProgress)
                    }
                }
            }
            .frame(width: 18)
            .frame(minHeight: 54)
            .padding(.leading, 51)

            VStack(alignment: .leading, spacing: 6) {
                if leg.isWalk {
                    walkBody(leg, index: index)
                } else {
                    transitBody(leg, index: index, isCurrent: isCurrent)
                }
            }
            .padding(.vertical, 10)
            Spacer(minLength: 0)
        }
    }

    private func walkBody(_ leg: TripLeg, index: Int) -> some View {
        let key = "walk-\(index)"
        let isOpen = expanded.contains(key)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy) { toggle(key) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "figure.walk")
                    Text("Fußweg \(leg.walkMinutes) Min")
                    if let distance = leg.distance, distance > 0 { Text("· \(DistanceText.short(distance))").foregroundStyle(.secondary) }
                    if !instructions(leg, index: index).isEmpty {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.plain)
            if isOpen {
                ForEach(Array(instructions(leg, index: index).enumerated()), id: \.offset) { offset, instruction in
                    HStack(spacing: 8) {
                        Image(systemName: instruction.symbol)
                            .frame(width: 18)
                            .foregroundStyle(Palette.accent)
                        Text(instruction.text)
                        Spacer(minLength: 0)
                        if instruction.distance > 0 {
                            Text(DistanceText.short(instruction.distance)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .font(.footnote)
                    .opacity(isPassedInstruction(offset, leg: index) ? 0.4 : 1)
                }
            }
        }
    }

    private func instructions(_ leg: TripLeg, index: Int) -> [WalkInstruction] {
        if let guide, guide.legIndex == index { return guide.instructions }
        return leg.instructions
    }

    private func isPassedInstruction(_ offset: Int, leg: Int) -> Bool {
        guard currentLeg == leg, let next = state?.nextInstruction else { return false }
        return offset < next
    }

    private func transitBody(_ leg: TripLeg, index: Int, isCurrent: Bool) -> some View {
        let key = "stops-\(index)"
        let isOpen = expanded.contains(key) || (isCurrent && state?.phase == .riding)
        let middle = leg.stops.count > 2 ? Array(leg.stops.dropFirst().dropLast()) : []
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LineBadge(line: leg.badgeLine, mode: leg.mode, size: .small)
                    .opacity(leg.isCancelled ? 0.5 : 1)
                Text(leg.direction ?? leg.destination.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if leg.isRealtime { LiveDot() }
            }
            if leg.isCancelled {
                Label("Fällt aus", systemImage: "xmark.octagon.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Palette.cancel)
            }
            Button {
                withAnimation(.snappy) { toggle(key) }
            } label: {
                HStack(spacing: 4) {
                    Text(stopsText(leg))
                    if !middle.isEmpty {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(middle.isEmpty)
            if isOpen {
                ForEach(Array(middle.enumerated()), id: \.offset) { offset, stop in
                    let stopIndex = offset + 1
                    let isNext = isCurrent && state?.nextStopIndex == stopIndex
                    let isPassed = isCurrent && (state?.nextStopIndex ?? 0) > stopIndex
                    HStack(spacing: 8) {
                        Text(stop.arrival.map(Formatting.clock) ?? "")
                            .monospacedDigit()
                            .foregroundStyle(stop.delayMinutes ?? 0 >= 2 ? Palette.delay : .secondary)
                            .frame(width: 44, alignment: .leading)
                        Text(stop.name)
                            .fontWeight(isNext ? .bold : .regular)
                            .lineLimit(1)
                        if isNext {
                            Text("nächster Halt")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Palette.accent)
                        }
                        if stop.isCancelled {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.cancel)
                        }
                    }
                    .font(.footnote)
                    .opacity(isPassed ? 0.4 : 1)
                }
            }
            ForEach(leg.messages.prefix(2)) { message in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: message.symbol)
                    Text(message.title).lineLimit(3)
                }
                .font(.caption)
                .foregroundStyle(message.isWarning ? Palette.delay : .secondary)
            }
        }
    }

    private func stopsText(_ leg: TripLeg) -> String {
        let count = max(0, leg.stops.count - 1)
        let minutes = Int((leg.liveDuration / 60).rounded())
        if count == 0 { return "\(minutes) Min" }
        return "\(count) \(count == 1 ? "Halt" : "Halte") · \(minutes) Min"
    }

    private func toggle(_ key: String) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }

    private func stopRow(name: String, point: TripPoint, color: Color, symbol: String?, isEnd: Bool, platform: String?, mode: TransitMode?, platformChanged: Bool = false) -> some View {
        HStack(spacing: 12) {
            LiveTime(point: point, font: .subheadline.weight(.bold))
                .frame(width: 50, alignment: .trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            ZStack {
                Circle().fill(Color.black).frame(width: 18, height: 18)
                Circle().strokeBorder(color, lineWidth: 4).frame(width: 18, height: 18)
                if let symbol, isEnd {
                    Image(systemName: symbol).font(.system(size: 8, weight: .black)).foregroundStyle(.white)
                }
            }
            .frame(width: 18)
            Text(name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            Spacer(minLength: 4)
            if let platform, let mode {
                Text("\(mode.platformWord) \(platform)")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(platformChanged ? Palette.delay.opacity(0.25) : Color.white.opacity(0.08)))
                    .foregroundStyle(platformChanged ? Palette.delay : .primary)
            }
        }
    }

    private func transferRow(_ transfer: Transfer) -> some View {
        HStack(spacing: 6) {
            Image(systemName: transfer.isBroken ? "exclamationmark.triangle.fill" : "arrow.triangle.swap")
            Text(transfer.isBroken ? "Anschluss gefährdet" : "\(max(0, transfer.bufferMinutes)) Min Umstiegszeit")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(transfer.isBroken ? Palette.cancel : (transfer.isTight ? Palette.delay : .secondary))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(0.05)))
        .padding(.leading, 80)
        .padding(.vertical, 2)
    }
}

struct DottedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

// MARK: - Karte

/// Alle Abschnitte einer Verbindung auf der Karte.
struct JourneyMapContent: MapContent {
    let journey: Journey
    var currentLeg: Int? = nil
    var guide: WalkGuide? = nil

    var body: some MapContent {
        ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
            let points = (guide?.legIndex == index ? guide?.path : nil) ?? leg.drawPath
            let coordinates = points.map(\.clCoordinate)
            let passed = currentLeg.map { index < $0 } ?? false
            if coordinates.count >= 2 {
                if leg.isWalk {
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.white.opacity(passed ? 0.25 : 0.85), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [0.5, 9]))
                } else {
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.black.opacity(0.5), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: coordinates)
                        .stroke(leg.mode.tint.opacity(passed ? 0.35 : 1), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
            }
            if !leg.isWalk, let coordinate = leg.origin.coordinate {
                Annotation(leg.origin.name, coordinate: coordinate.clCoordinate, anchor: .center) {
                    LineBadge(line: leg.badgeLine, mode: leg.mode, size: .small)
                        .shadow(radius: 3)
                }
                .annotationTitles(.hidden)
            }
        }
        if let last = journey.legs.last, let coordinate = last.destination.coordinate {
            Annotation(last.destination.name, coordinate: coordinate.clCoordinate, anchor: .bottom) {
                Image(systemName: "flag.checkered.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Palette.accent)
                    .shadow(radius: 4)
            }
        }
    }
}

extension Journey {
    /// Alle Punkte für den Kartenausschnitt.
    var allPoints: [GeoPoint] { legs.flatMap(\.drawPath) }
}

extension MapCameraPosition {
    static func fitting(_ points: [GeoPoint], padding: Double = 1.35) -> MapCameraPosition {
        guard let first = points.first else { return .userLocation(fallback: .automatic) }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for point in points {
            minLat = min(minLat, point.latitude); maxLat = max(maxLat, point.latitude)
            minLon = min(minLon, point.longitude); maxLon = max(maxLon, point.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.004, (maxLat - minLat) * padding), longitudeDelta: max(0.004, (maxLon - minLon) * padding))
        return .region(MKCoordinateRegion(center: center, span: span))
    }
}
