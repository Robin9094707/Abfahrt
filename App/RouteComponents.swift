import MapKit
import SwiftUI

/// Karte einer Fahrt mit Straßenverlauf, Halten und Fahrzeugposition.
struct RouteMap: View {
    let route: [JourneyStop]
    let mode: TransitMode
    var boardingIndex: Int = 0
    var targetIndex: Int? = nil
    var platformCoordinate: GeoPoint? = nil
    var followVehicle = false
    /// Echter Fahrweg entlang der Straßen (optional).
    var street: StreetRoute? = nil
    /// Per GPS ermittelte Position (während einer eingecheckten Fahrt).
    var livePosition: GeoPoint? = nil
    var cancelled = false

    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        // Geometrie einmal pro Body berechnen – nicht bei jedem Timeline-Tick.
        let full = fullCoordinates
        let active = activeCoordinates
        let stops = indexedStops
        let endIndex = targetIndex ?? route.count - 1

        TimelineView(.periodic(from: .now, by: 5)) { context in
            let progress = TripProgress.compute(route: route, at: context.date)
            let underway = progress.lastPassedIndex >= 0 && progress.lastPassedIndex < route.count - 1
            let vehicle = cancelled ? nil : (livePosition ?? (underway ? vehiclePosition(progress) : nil))
            Map(position: $position) {
                UserAnnotation()

                if full.count >= 2 {
                    MapPolyline(coordinates: full)
                        .stroke(mode.tint.opacity(0.3), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                if active.count >= 2 {
                    MapPolyline(coordinates: active)
                        .stroke(mode.tint, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }

                ForEach(stops) { item in
                    let index = item.index
                    if let coordinate = item.stop.coordinate {
                        Annotation(item.stop.name, coordinate: coordinate.clCoordinate, anchor: .center) {
                            StopDot(
                                tint: mode.tint,
                                isEndpoint: index == boardingIndex || index == endIndex,
                                isPassed: index <= progress.lastPassedIndex
                            )
                        }
                        .annotationTitles(index == boardingIndex || index == endIndex ? .visible : .hidden)
                    }
                }

                if let platformCoordinate {
                    Marker("Dein Steig", systemImage: "signpost.right.fill", coordinate: platformCoordinate.clCoordinate)
                        .tint(Palette.accent)
                }

                if let vehicle {
                    Annotation("Fahrzeug", coordinate: vehicle.clCoordinate, anchor: .center) {
                        VehicleMarker(mode: mode, isLive: livePosition != nil)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            .onChange(of: followVehicle) { _, enabled in
                if enabled, let vehicle {
                    position = .camera(MapCamera(centerCoordinate: vehicle.clCoordinate, distance: 2_000))
                } else if !enabled { fit() }
            }
            .onChange(of: vehicle, initial: true) { _, _ in
                if followVehicle, let vehicle {
                    withAnimation(.smooth(duration: 1.2)) {
                        position = .camera(MapCamera(centerCoordinate: vehicle.clCoordinate, distance: 2_000))
                    }
                }
            }
        }
        .onAppear { if !followVehicle || livePosition == nil { fit() } }
        .onChange(of: route.count) { _, _ in fit() }
        .onChange(of: street?.path.length) { _, _ in fit() }
    }

    private func vehiclePosition(_ progress: TripProgress) -> GeoPoint? {
        if let street, progress.lastPassedIndex >= 0, street.stopAlong.count == route.count {
            return street.position(afterStop: progress.lastPassedIndex, fraction: progress.segmentFraction)
        }
        return progress.vehiclePosition
    }

    private var fullCoordinates: [CLLocationCoordinate2D] {
        if let street, street.path.points.count >= 2 { return street.path.points.map(\.clCoordinate) }
        return coordinates(in: 0..<route.count)
    }

    private var activeCoordinates: [CLLocationCoordinate2D] {
        guard let range = activeRange else { return [] }
        if let street, street.stopAlong.count == route.count {
            let start = street.stopAlong[range.lowerBound]
            let end = street.stopAlong[range.upperBound - 1]
            let slice = street.path.slice(from: start, to: end)
            if slice.count >= 2 { return slice.map(\.clCoordinate) }
        }
        return coordinates(in: range)
    }

    private struct IndexedStop: Identifiable {
        var index: Int
        var stop: JourneyStop
        var id: String { stop.id }
    }

    private var indexedStops: [IndexedStop] {
        route.enumerated().map { IndexedStop(index: $0.offset, stop: $0.element) }
    }

    private var activeRange: Range<Int>? {
        let end = (targetIndex ?? route.count - 1) + 1
        guard boardingIndex < end, end <= route.count else { return nil }
        return boardingIndex..<end
    }

    private func coordinates(in range: Range<Int>) -> [CLLocationCoordinate2D] {
        route[range].compactMap { $0.coordinate?.clCoordinate }
    }

    private func fit() {
        let points = activeCoordinates.isEmpty ? fullCoordinates : activeCoordinates
        guard !points.isEmpty else { return }
        var rect = MKMapRect.null
        for point in points {
            let mapPoint = MKMapPoint(point)
            rect = rect.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        let padX = max(rect.size.width * 0.25, 600)
        let padY = max(rect.size.height * 0.3, 900)
        position = .rect(rect.insetBy(dx: -padX, dy: -padY))
    }
}

private struct StopDot: View {
    let tint: Color
    let isEndpoint: Bool
    let isPassed: Bool

    var body: some View {
        Circle()
            .fill(isEndpoint ? tint : Color.white)
            .frame(width: isEndpoint ? 16 : 10, height: isEndpoint ? 16 : 10)
            .overlay(Circle().stroke(isPassed && !isEndpoint ? tint.opacity(0.4) : tint, lineWidth: isEndpoint ? 3 : 2.5))
            .overlay {
                if isEndpoint { Circle().fill(.white).frame(width: 6, height: 6) }
            }
    }
}

struct VehicleMarker: View {
    let mode: TransitMode
    var isLive = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(mode.tint.opacity(0.3))
                .frame(width: 54, height: 54)
                .scaleEffect(pulse ? 1.15 : 0.7)
                .opacity(pulse ? 0 : 1)
            Image(systemName: mode.symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(mode.tint.gradient, in: .circle)
                .overlay(Circle().stroke(isLive ? Palette.live : .white, lineWidth: 2.5))
                .shadow(color: mode.tint.opacity(0.5), radius: 6, y: 2)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

/// Senkrechte Zeitleiste aller Halte einer Fahrt.
struct StopTimeline: View {
    let route: [JourneyStop]
    let mode: TransitMode
    var boardingIndex: Int = 0
    var targetIndex: Int? = nil
    var exitSelectable = false
    var onSelectExit: ((JourneyStop) -> Void)? = nil

    @State private var showEarlier = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let progress = TripProgress.compute(route: route, at: context.date)
            VStack(alignment: .leading, spacing: 0) {
                if boardingIndex > 0 {
                    Button {
                        withAnimation(.smooth) { showEarlier.toggle() }
                    } label: {
                        Label(showEarlier ? "Frühere Halte ausblenden" : "\(boardingIndex) frühere Halte", systemImage: showEarlier ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 8)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(route.enumerated()), id: \.element.id) { index, stop in
                    if index >= boardingIndex || showEarlier {
                        row(stop, index: index, progress: progress)
                    }
                }
            }
        }
    }

    private func row(_ stop: JourneyStop, index: Int, progress: TripProgress) -> some View {
        let isBoarding = index == boardingIndex
        let isTarget = index == targetIndex
        let isPassed = index <= progress.lastPassedIndex
        let isNext = index == progress.nextIndex
        let outside = index < boardingIndex || (targetIndex.map { index > $0 } ?? false)
        let isLast = index == route.count - 1

        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(isBoarding || isTarget ? mode.tint : Color.black)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(mode.tint.opacity(outside ? 0.35 : 1), lineWidth: 3))
                    if isNext {
                        Circle().stroke(mode.tint, lineWidth: 2)
                            .frame(width: 26, height: 26)
                            .phaseAnimator([0.6, 1.0]) { view, phase in
                                view.scaleEffect(phase).opacity(1.4 - phase)
                            } animation: { _ in .easeInOut(duration: 1) }
                    }
                }
                .frame(width: 26, height: 22)
                if !isLast {
                    Rectangle()
                        .fill(mode.tint.opacity(isPassed ? 0.35 : (outside ? 0.25 : 0.8)))
                        .frame(width: 3)
                        .frame(minHeight: 30)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(stop.name)
                        .font(isBoarding || isTarget || isNext ? .subheadline.weight(.bold) : .subheadline)
                        .foregroundStyle(outside ? Color.secondary : (isPassed ? Color.secondary : Color.primary))
                        .strikethrough(stop.isCancelled, color: Palette.cancel)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    if let time = stop.arrival ?? stop.departure {
                        HStack(spacing: 4) {
                            if let delay = stop.delayMinutes, delay > 0 {
                                Text("+\(delay)").foregroundStyle(Palette.delay)
                            }
                            Text(Formatting.clock(time))
                        }
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isPassed ? Color.secondary : Color.primary)
                    }
                }
                HStack(spacing: 6) {
                    if isBoarding { Pill(text: "Einstieg", symbol: "arrow.down.right", color: mode.tint) }
                    if isTarget { Pill(text: "Ausstieg", symbol: "bell.fill", color: Palette.accent) }
                    if isNext && !isBoarding { Pill(text: "Nächster Halt", color: Palette.live) }
                    if let platform = stop.platformLabel {
                        Text("\(mode.platformWord) \(platform)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if exitSelectable, index > boardingIndex, !isPassed, let onSelectExit {
                        Button {
                            onSelectExit(stop)
                        } label: {
                            Image(systemName: isTarget ? "bell.slash" : "bell")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .controlSize(.mini)
                        .accessibilityLabel(isTarget ? "Ausstieg entfernen" : "Hier aussteigen")
                    }
                }
                .padding(.bottom, isLast ? 0 : 10)
            }
        }
        .contentShape(.rect)
        .id(stop.id)
    }
}
