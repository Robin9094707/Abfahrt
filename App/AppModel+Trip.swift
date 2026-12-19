import CoreLocation
import Foundation
import WidgetKit

/// Live-Zustand einer eingecheckten Fahrt, berechnet aus GPS und Fahrweg.
struct TripLive: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Noch am Einstieg, Bus noch nicht losgefahren.
        case waiting
        /// Per GPS im Bus erkannt.
        case riding
        /// Abfahrtszeit vorbei, du stehst aber noch an der Haltestelle.
        case missed
        /// Ziel erreicht.
        case arrived
    }

    var phase: Phase = .waiting
    /// Position entlang des Fahrwegs (Meter).
    var along: Double?
    /// Abstand zum Fahrweg (Meter).
    var offset: Double?
    var accuracy: Double?
    var lastPassedIndex: Int?
    var nextIndex: Int?
    var nextStopETA: Date?
    var targetETA: Date?
    /// Positiv: später als die Prognose, negativ: früher.
    var scheduleDelta: TimeInterval?
    var distanceToTarget: Double?
    var distanceToBoarding: Double?
    var progress: Double?
    var position: GeoPoint?
    var speed: Double?
    var updatedAt: Date = .now

    var deltaMinutes: Int? {
        guard let scheduleDelta else { return nil }
        let minutes = Int((scheduleDelta / 60).rounded())
        return minutes
    }

    /// „2 Min schneller als Prognose“ usw.
    var deltaText: String? {
        guard let minutes = deltaMinutes else { return nil }
        if minutes == 0 { return "Genau im Plan" }
        return minutes > 0 ? "\(minutes) Min langsamer als Prognose" : "\(-minutes) Min schneller als Prognose"
    }
}

extension AppModel {
    // MARK: Einchecken

    func startCheckIn(_ departure: Departure, route: [JourneyStop], exitStopID: String? = nil, recognizedSegment: Int? = nil) async {
        if let old = checkIn, let exit = old.exitAlarmID, let alarm = alarms.first(where: { $0.id == exit }) {
            deleteAlarm(alarm, silent: true)
        }
        var value = CheckIn(departure: departure, route: route, exitStopID: nil, exitAlarmID: nil, checkedInAt: .now)
        if let exitStopID, let stopID = exitStopID.split(separator: "|").last {
            value.exitStopID = route.first(where: { $0.stopID == stopID })?.id
        }
        if let recognizedSegment, route.indices.dropLast().contains(recognizedSegment) {
            value.boardedAt = .now
            value.recognizedStopID = route[recognizedSegment].id
        }
        checkIn = value
        tripLive = TripLive(phase: value.boardedAt == nil ? .waiting : .riding)
        tripStreet = StreetRoute.build(stops: route.map(\.coordinate), segments: [])
        tripSamples = []
        offRouteCount = 0
        SharedStore.checkIn = value
        haptic(.success)
        do {
            try await LiveActivityService.start(departure: departure, checkIn: value)
        } catch {
            DebugLogger.shared.log("Check-in live activity: \(error)")
        }
        refreshLiveActivityIDs()
        WidgetCenter.shared.reloadAllTimelines()
        showTrip = true
        location.start()
        updateBackgroundLocation()
        if let exit = value.exitStopID, let stop = route.first(where: { $0.id == exit }) {
            await setExit(stop)
        }
        await prepareTripStreet()
    }

    /// Lädt den echten Straßenverlauf der Fahrt.
    func prepareTripStreet() async {
        guard let value = checkIn, value.route.count >= 2 else { return }
        let segments = await lineGeometry(for: value.departure)
        guard checkIn?.departure.id == value.departure.id else { return }
        if let street = StreetRoute.build(stops: value.route.map(\.coordinate), segments: segments) {
            tripStreet = street
        }
        if let current = location.current { handleTripLocation(current) }
    }

    /// Wechselt auf einen anderen Bus (z. B. nachdem der eigene verpasst wurde).
    func switchCheckIn(to departure: Departure) async {
        let exit = checkIn?.targetStop.flatMap { checkIn?.exitStopID == nil ? nil : $0.id }
        let freshRoute = await route(for: departure)
        await startCheckIn(departure, route: freshRoute, exitStopID: exit)
        showToast("Umgestiegen auf \(departure.line) um \(Formatting.clock(departure.time))", symbol: "arrow.triangle.swap")
    }

    func setExit(_ stop: JourneyStop?) async {
        guard var value = checkIn else { return }
        if let id = value.exitAlarmID, let alarm = alarms.first(where: { $0.id == id }) {
            deleteAlarm(alarm, silent: true)
        }
        value.exitStopID = stop?.id
        value.exitAlarmID = nil
        value.exitAlerted = false
        if let stop {
            let alarm = SmartAlarm(
                id: UUID(),
                kind: .exit,
                departure: value.departure,
                targetName: stop.name,
                targetCoordinate: stop.coordinate,
                leadMinutes: settings.exitAlertMinutes,
                radius: 450
            )
            alarms.append(alarm)
            value.exitAlarmID = alarm.id
            showToast("Ausstiegs-Wecker für \(stop.name)", symbol: "bell.badge.fill")
        }
        checkIn = value
        SharedStore.checkIn = value
        SharedStore.alarms = alarms
        haptic(.success)
        await LiveActivityService.update(departure: value.departure, checkIn: value, live: tripLive)
        await evaluateAlarms()
    }

    func checkOut() async {
        if let id = checkIn?.exitAlarmID, let alarm = alarms.first(where: { $0.id == id }) {
            deleteAlarm(alarm, silent: true)
        }
        let id = checkIn?.departure.id
        checkIn = nil
        tripLive = nil
        tripStreet = nil
        tripSamples = []
        SharedStore.checkIn = nil
        showTrip = false
        updateBackgroundLocation()
        await LiveActivityService.end(id)
        refreshLiveActivityIDs()
        WidgetCenter.shared.reloadAllTimelines()
        haptic(.success)
    }

    func refreshCheckIn() async {
        guard var value = checkIn else { return }
        if value.isFinished, tripLive?.phase != .riding {
            await checkOut()
            return
        }
        if let latest = try? await client.departures(for: value.departure.stop, limit: 60)
            .first(where: { $0.id == value.departure.id }) {
            value.departure = latest
        }
        let freshRoute = await self.route(for: value.departure)
        if !freshRoute.isEmpty {
            let exitStopID = value.exitStopID
            let geometryChanged = freshRoute.map(\.stopID) != value.route.map(\.stopID)
            value.route = freshRoute
            if let exitStopID, !freshRoute.contains(where: { $0.id == exitStopID }) { value.exitStopID = nil }
            if geometryChanged || tripStreet == nil {
                checkIn = value
                await prepareTripStreet()
            }
        }
        guard checkIn?.departure.id == value.departure.id else { return }
        value.boardedAt = checkIn?.boardedAt ?? value.boardedAt
        checkIn = value
        SharedStore.checkIn = value
        await LiveActivityService.update(departure: value.departure, checkIn: value, live: tripLive)
        lastTripActivityUpdate = .now
    }

    // MARK: GPS-Verfolgung

    func handleTripLocation(_ location: CLLocation) {
        guard settings.gpsTracking, var value = checkIn, value.route.count >= 2,
              location.horizontalAccuracy >= 0, location.horizontalAccuracy < 120 else { return }
        let now = Date()
        let point = GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        let route = value.route
        guard let street = tripStreet ?? StreetRoute.build(stops: route.map(\.coordinate), segments: []),
              street.stopAlong.count == route.count else { return }

        let boarding = value.boardingIndex
        let target = value.targetIndex
        guard boarding < target else { return }
        let boardAlong = street.stopAlong[boarding]
        let targetAlong = street.stopAlong[target]
        var live = tripLive ?? TripLive()
        let previous = live
        live.accuracy = location.horizontalAccuracy
        live.updatedAt = now
        if let coordinate = route[boarding].coordinate { live.distanceToBoarding = point.distance(to: coordinate) }

        let riding = live.phase == .riding || live.phase == .arrived
        let lower = riding ? max(boardAlong - 100, (live.along ?? boardAlong) - 500) : boardAlong - 400
        guard let projection = street.path.project(point, within: lower...(targetAlong + 1_500)) else { return }
        let tolerance = 45 + location.horizontalAccuracy * 0.6
        let onRoute = projection.offset <= tolerance
        live.offset = projection.offset

        // Einstieg / verpasst erkennen
        if !riding {
            let departed = now > value.departure.time.addingTimeInterval(-90)
            if onRoute, departed, projection.along > boardAlong + 150 {
                live.phase = .riding
                value.boardedAt = now
                tripSamples = []
                showToast("Einstieg erkannt – Fahrt wird per GPS verfolgt", symbol: "location.fill")
                haptic(.success)
            } else if live.phase == .waiting, !value.departure.isCancelled,
                      now > value.departure.time.addingTimeInterval(150),
                      (live.distanceToBoarding ?? .infinity) < 150 {
                live.phase = .missed
                haptic(.warning)
            } else if live.phase == .missed, (live.distanceToBoarding ?? 0) > 400, !onRoute {
                live.phase = .waiting
            }
        }

        if live.phase == .riding || live.phase == .arrived {
            if onRoute {
                offRouteCount = 0
                let along = max(projection.along, (live.along ?? projection.along) - 60)
                live.along = along
                live.position = street.path.point(at: along)
                tripSamples.append((now, along))
                tripSamples.removeAll { now.timeIntervalSince($0.date) > 180 }
                if let first = tripSamples.first, now.timeIntervalSince(first.date) > 30 {
                    live.speed = max(0, (along - first.along) / now.timeIntervalSince(first.date))
                }
                let lastPassed = street.stopAlong.lastIndex(where: { $0 <= along + 25 }) ?? boarding
                live.lastPassedIndex = max(boarding, lastPassed)
                live.nextIndex = lastPassed < target ? lastPassed + 1 : nil

                if let scheduled = scheduledTime(at: along, route: route, stopAlong: street.stopAlong) {
                    let delta = min(1_800, max(-600, now.timeIntervalSince(scheduled)))
                    // Glätten, damit der Wecker nicht bei jedem Fix springt.
                    let smoothed = previous.scheduleDelta.map { $0 * 0.6 + delta * 0.4 } ?? delta
                    live.scheduleDelta = smoothed
                    live.targetETA = route[target].arrival.map { max(now, $0.addingTimeInterval(smoothed)) }
                    if let next = live.nextIndex {
                        live.nextStopETA = route[next].arrival.map { max(now, $0.addingTimeInterval(smoothed)) }
                    } else {
                        live.nextStopETA = nil
                    }
                }
                live.distanceToTarget = targetAlong - along
                let span = targetAlong - boardAlong
                live.progress = span > 0 ? min(1, max(0, (along - boardAlong) / span)) : nil
                if along >= targetAlong - 30, live.phase != .arrived {
                    live.phase = .arrived
                    showToast("Angekommen: \(route[target].name)", symbol: "flag.checkered")
                }
            } else {
                offRouteCount += 1
            }
        }

        if live != previous { tripLive = live }
        if value.boardedAt != checkIn?.boardedAt {
            checkIn = value
            SharedStore.checkIn = value
        }

        if value.exitAlarmID != nil, live.phase == .riding,
           live.targetETA != previous.targetETA || (live.distanceToTarget ?? .infinity) < 500 {
            Task { await evaluateAlarms() }
        }
        if now.timeIntervalSince(lastTripActivityUpdate) > 20 || live.phase != previous.phase {
            lastTripActivityUpdate = now
            let snapshot = value
            let liveSnapshot = live
            Task { await LiveActivityService.update(departure: snapshot.departure, checkIn: snapshot, live: liveSnapshot) }
        }
    }

    /// Prognostizierte Zeit, zu der der Bus an Position `along` sein sollte.
    private func scheduledTime(at along: Double, route: [JourneyStop], stopAlong: [Double]) -> Date? {
        guard let index = stopAlong.lastIndex(where: { $0 <= along }) else { return route.first?.departure }
        guard index + 1 < route.count else { return route[index].arrival ?? route[index].departure }
        guard let start = route[index].departure ?? route[index].arrival,
              let end = route[index + 1].arrival ?? route[index + 1].departure else { return nil }
        let span = stopAlong[index + 1] - stopAlong[index]
        let fraction = span > 0 ? min(1, max(0, (along - stopAlong[index]) / span)) : 0
        return start.addingTimeInterval(end.timeIntervalSince(start) * fraction)
    }

    /// Vorschlag nach verpasstem Bus: die nächste Fahrt derselben Linie und Richtung.
    var missedAlternative: Departure? {
        guard let value = checkIn, tripLive?.phase == .missed else { return nil }
        return followingDepartures(like: value.departure, limit: 1).first { $0.time > .now && !$0.isCancelled }
    }
}
