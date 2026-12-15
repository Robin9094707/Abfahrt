import CoreLocation
import Foundation
import MapKit

/// Wecker, der gerade im Editor bearbeitet wird.
struct AlarmDraft: Identifiable {
    let id = UUID()
    var alarm: SmartAlarm
    var isNew: Bool
}

/// Ergebnis der Losgeh-Berechnung.
struct LeavePlan: Equatable {
    var walkSeconds: TimeInterval
    var distance: Double?
    var leaveAt: Date
    var preWarnAt: Date
    var isEstimate: Bool

    var walkMinutes: Int { max(1, Int((walkSeconds / 60).rounded(.up))) }
}

extension AppModel {
    // MARK: Abfragen

    var activeAlarms: [SmartAlarm] {
        alarms.filter { $0.isActive() }.sorted { ($0.fireDate ?? $0.eventDate ?? .distantFuture) < ($1.fireDate ?? $1.eventDate ?? .distantFuture) }
    }

    func departureAlarms(for departure: Departure) -> [SmartAlarm] {
        alarms.filter { $0.isActive() && $0.departure?.id == departure.id && $0.kind != .exit }
    }

    func arrivalAlarm(for stop: Stop) -> SmartAlarm? {
        alarms.first { $0.isActive() && $0.kind == .arrival && $0.note == stop.id }
    }

    // MARK: Entwürfe

    func draftAlarm(kind: SmartAlarm.Kind, departure: Departure) -> AlarmDraft {
        if let existing = departureAlarms(for: departure).first(where: { $0.kind == kind }) {
            return AlarmDraft(alarm: existing, isNew: false)
        }
        let alarm = SmartAlarm(
            id: UUID(),
            kind: kind,
            departure: departure,
            targetName: [departure.stop.name, departure.platformText].compactMap { $0 }.joined(separator: " · "),
            targetCoordinate: departure.platform?.coordinate ?? departure.stop.coordinate,
            leadMinutes: settings.reminderLeadMinutes,
            bufferMinutes: settings.leaveBufferMinutes,
            preWarnMinutes: settings.preWarnMinutes
        )
        return AlarmDraft(alarm: alarm, isNew: true)
    }

    func draftArrivalAlarm(for stop: Stop) -> AlarmDraft {
        if let existing = arrivalAlarm(for: stop) { return AlarmDraft(alarm: existing, isNew: false) }
        let alarm = SmartAlarm(
            id: UUID(),
            kind: .arrival,
            departure: nil,
            targetName: stop.name,
            targetCoordinate: stop.coordinate,
            radius: settings.arrivalRadius,
            note: stop.id
        )
        return AlarmDraft(alarm: alarm, isNew: true)
    }

    // MARK: Speichern & Löschen

    func saveAlarm(_ alarm: SmartAlarm) async {
        var alarm = alarm
        // Bei geänderten Einstellungen komplett neu planen.
        if let old = alarms.first(where: { $0.id == alarm.id }) {
            if old.leadMinutes != alarm.leadMinutes || old.bufferMinutes != alarm.bufferMinutes
                || old.preWarnMinutes != alarm.preWarnMinutes || old.radius != alarm.radius {
                cancelSystemAlarm(old)
                alarm.systemAlarmID = nil
                alarm.fireDate = nil
            }
            alarms.removeAll { $0.id == alarm.id }
        }
        alarm.firedAt = nil
        alarms.append(alarm)
        SharedStore.alarms = alarms
        if alarm.usesLocation, alarm.kind != .exit {
            // Für zuverlässige Hintergrund-Wecker darf iOS nach „Immer“ fragen.
            location.requestAlwaysPermission()
        }
        _ = await NotificationService.requestAuthorization()
        await evaluateAlarms()
        if let saved = alarms.first(where: { $0.id == alarm.id }) {
            switch saved.kind {
            case .arrival:
                showToast("Weckt dich \(Formatting.distance(saved.radius)) vor \(saved.targetName)", symbol: "mappin.and.ellipse")
            case .leave:
                if let fire = saved.fireDate { showToast("Losgehen um \(Formatting.clock(fire))", symbol: "figure.walk.departure") }
            default:
                if let fire = saved.fireDate { showToast("Wecker um \(Formatting.clock(fire))", symbol: "alarm.fill") }
            }
        }
        haptic(.success)
    }

    func deleteAlarm(_ alarm: SmartAlarm, silent: Bool = false) {
        cancelSystemAlarm(alarm)
        alarms.removeAll { $0.id == alarm.id }
        walkOrigins[alarm.id] = nil
        SharedStore.alarms = alarms
        if var value = checkIn, value.exitAlarmID == alarm.id {
            value.exitAlarmID = nil
            value.exitStopID = nil
            checkIn = value
            SharedStore.checkIn = value
        }
        updateBackgroundLocation()
        if !silent { showToast("Wecker gelöscht", symbol: "alarm") }
    }

    func clearFiredAlarms() {
        alarms.removeAll { !$0.isActive() }
        SharedStore.alarms = alarms
    }

    func cancelSystemAlarm(_ alarm: SmartAlarm) {
        AlarmService.cancel(alarm.systemAlarmID)
        NotificationService.cancel(ids: ["prewarn-\(alarm.id.uuidString)"])
    }

    // MARK: Abgleich mit Live-Daten

    /// Übernimmt Verspätungen, Verfrühungen und Gleiswechsel in die Wecker.
    func syncAlarmDepartures(with departures: [Departure]) {
        var changed = false
        for index in alarms.indices {
            guard alarms[index].isActive(), let current = alarms[index].departure,
                  let fresh = departures.first(where: { $0.id == current.id }), fresh != current else { continue }
            alarms[index].departure = fresh
            if let coordinate = fresh.platform?.coordinate, alarms[index].kind == .leave {
                alarms[index].targetCoordinate = coordinate
            }
            changed = true
        }
        if changed {
            SharedStore.alarms = alarms
            Task { await evaluateAlarms() }
        }
    }

    func handleAlarmLocation(_ point: GeoPoint) {
        guard Date().timeIntervalSince(lastAlarmLocationCheck) > 15,
              alarms.contains(where: { $0.isActive() && ($0.kind == .arrival || $0.kind == .leave) }) else { return }
        lastAlarmLocationCheck = .now
        Task { await evaluateAlarms() }
    }

    // MARK: Engine

    func evaluateAlarms() async {
        if isEvaluatingAlarms {
            needsAlarmEvaluation = true
            return
        }
        isEvaluatingAlarms = true
        defer { isEvaluatingAlarms = false }

        var rounds = 0
        repeat {
            needsAlarmEvaluation = false
            rounds += 1

            // Boards für bald fällige Wecker frisch halten (Verspätungen!).
            var refreshed = Set<String>()
            for alarm in alarms where alarm.isActive() && (alarm.kind == .departure || alarm.kind == .leave) {
                guard let departure = alarm.departure, refreshed.insert(departure.stop.id).inserted,
                      departure.time < Date().addingTimeInterval(3 * 3_600),
                      isBoardStale(departure.stop, maxAge: 60) else { continue }
                await loadBoard(for: departure.stop, limit: 60)
            }

            for id in alarms.map(\.id) {
                await evaluateAlarm(id: id)
            }
        } while needsAlarmEvaluation && rounds < 3

        SharedStore.alarms = alarms
        updateBackgroundLocation()
    }

    private func evaluateAlarm(id: UUID) async {
        guard var alarm = alarms.first(where: { $0.id == id }), alarm.isActive() else { return }
        let now = Date()
        var fireNow = false
        var desired: Date?
        let lead = TimeInterval(alarm.leadMinutes * 60)

        switch alarm.kind {
        case .departure:
            guard let departure = alarm.departure else { return }
            if departure.isCancelled {
                await handleCancellation(&alarm, departure: departure)
                store(alarm)
                return
            }
            desired = departure.time.addingTimeInterval(-lead)

        case .leave:
            guard let departure = alarm.departure else { return }
            if departure.isCancelled {
                await handleCancellation(&alarm, departure: departure)
                store(alarm)
                return
            }
            await updateWalk(&alarm)
            let walk = alarm.walkSeconds ?? 600
            desired = departure.time.addingTimeInterval(-walk - TimeInterval(alarm.bufferMinutes * 60))

        case .exit:
            guard let checkIn, checkIn.exitAlarmID == alarm.id else {
                cancelSystemAlarm(alarm)
                alarms.removeAll { $0.id == id }
                return
            }
            if let live = tripLive, live.phase == .riding || live.phase == .arrived {
                if let distance = live.distanceToTarget, distance < alarm.radius { fireNow = true }
                desired = live.targetETA?.addingTimeInterval(-lead)
            }
            if desired == nil, let arrival = checkIn.targetStop?.arrival {
                desired = arrival.addingTimeInterval(-lead)
            }
            if let point = location.freshPoint(maxAge: 60), let target = alarm.targetCoordinate,
               point.distance(to: target) < min(alarm.radius, 350), checkIn.boardedAt != nil {
                fireNow = true
            }

        case .arrival:
            if let point = location.freshPoint(maxAge: 180), let target = alarm.targetCoordinate,
               point.distance(to: target) <= alarm.radius {
                fireNow = true
            }
        }

        if let desired, desired <= now.addingTimeInterval(5) { fireNow = true }

        if fireNow {
            cancelSystemAlarm(alarm)
            let texts = alertTexts(for: alarm, firingNow: true)
            alarm.systemAlarmID = try? await AlarmService.schedule(
                title: texts.title, alertTitle: texts.alert, subtitle: texts.subtitle,
                line: alarm.departure?.line ?? "", mode: alarm.departure?.mode ?? .bus,
                eventDate: alarm.eventDate ?? now, fireDate: now
            )
            alarm.firedAt = now
            alarm.fireDate = now
            if alarm.kind == .exit, var value = checkIn {
                value.exitAlerted = true
                checkIn = value
                SharedStore.checkIn = value
            }
        } else if let desired {
            let previous = alarm.fireDate
            if alarm.systemAlarmID == nil || abs((previous ?? .distantPast).timeIntervalSince(desired)) >= 30 {
                cancelSystemAlarm(alarm)
                alarm.fireDate = desired
                let texts = alertTexts(for: alarm, firingNow: false)
                do {
                    alarm.systemAlarmID = try await AlarmService.schedule(
                        title: texts.title, alertTitle: texts.alert, subtitle: texts.subtitle,
                        line: alarm.departure?.line ?? "", mode: alarm.departure?.mode ?? .bus,
                        eventDate: alarm.eventDate ?? desired, fireDate: desired
                    )
                } catch {
                    alarm.systemAlarmID = nil
                    showToast(error.localizedDescription, symbol: "exclamationmark.triangle.fill")
                }
                if alarm.kind == .leave {
                    let preWarn = desired.addingTimeInterval(-TimeInterval(alarm.preWarnMinutes * 60))
                    if alarm.preWarnMinutes > 0, preWarn > now.addingTimeInterval(30), let departure = alarm.departure {
                        await NotificationService.schedule(
                            id: "prewarn-\(alarm.id.uuidString)",
                            title: "In \(alarm.preWarnMinutes) Min losgehen",
                            body: "\(departure.line) → \(departure.destination) um \(Formatting.clock(departure.time)) ab \(alarm.targetName). Losgehen um \(Formatting.clock(desired)).",
                            at: preWarn,
                            critical: true
                        )
                    }
                }
                if let previous, abs(desired.timeIntervalSince(previous)) >= 120, !isActive, let departure = alarm.departure {
                    let shift = Int((desired.timeIntervalSince(previous) / 60).rounded())
                    await NotificationService.post(
                        id: "shift-\(alarm.id.uuidString)",
                        title: "Wecker verschoben: \(departure.line)",
                        body: "\(shift > 0 ? "\(shift) Min später" : "\(-shift) Min früher") – klingelt jetzt um \(Formatting.clock(desired)). \(departure.statusText)"
                    )
                }
            }
        }
        alarm.lastUpdate = now
        store(alarm)
    }

    private func store(_ alarm: SmartAlarm) {
        if let index = alarms.firstIndex(where: { $0.id == alarm.id }), alarms[index] != alarm {
            alarms[index] = alarm
        }
    }

    private func handleCancellation(_ alarm: inout SmartAlarm, departure: Departure) async {
        guard alarm.note != "cancelled" else { return }
        cancelSystemAlarm(alarm)
        alarm.systemAlarmID = nil
        alarm.note = "cancelled"
        await NotificationService.post(
            id: "cancel-\(alarm.id.uuidString)",
            title: "\(departure.line) um \(Formatting.clock(departure.plannedTime)) fällt aus",
            body: "Dein Wecker für \(departure.line) → \(departure.destination) wurde pausiert."
        )
        if isActive { showToast("\(departure.line) fällt aus – Wecker pausiert", symbol: "xmark.octagon.fill") }
    }

    private func alertTexts(for alarm: SmartAlarm, firingNow: Bool) -> (title: String, alert: String, subtitle: String) {
        switch alarm.kind {
        case .departure:
            let departure = alarm.departure!
            let minutes = firingNow ? Formatting.minutes(until: departure.time) : alarm.leadMinutes
            return (
                "\(departure.line) → \(departure.destination)",
                minutes <= 0 ? "\(departure.line) fährt jetzt" : "\(departure.line) fährt in \(minutes) Min",
                [departure.stop.name, departure.platformText, departure.statusText].compactMap { $0 }.joined(separator: " · ")
            )
        case .leave:
            let departure = alarm.departure!
            let walk = Int(((alarm.walkSeconds ?? 600) / 60).rounded(.up))
            return (
                "Losgehen zu \(departure.line)",
                "Jetzt losgehen: \(departure.line) um \(Formatting.clock(departure.time))",
                "\(walk) Min zu Fuß zu \(alarm.targetName) + \(alarm.bufferMinutes) Min Puffer"
            )
        case .exit:
            return (
                "Ausstieg \(alarm.targetName)",
                "Gleich aussteigen: \(alarm.targetName)",
                alarm.departure.map { "\($0.line) → \($0.destination)" } ?? "Nächster Halt"
            )
        case .arrival:
            return (
                "Ankunft \(alarm.targetName)",
                "Gleich da: \(alarm.targetName)",
                "Du bist weniger als \(Formatting.distance(alarm.radius)) entfernt"
            )
        }
    }

    // MARK: Fußweg

    private func updateWalk(_ alarm: inout SmartAlarm) async {
        guard let target = alarm.targetCoordinate, let origin = location.freshPoint(maxAge: 900) else { return }
        if let last = walkOrigins[alarm.id], alarm.walkSeconds != nil, last.distance(to: origin) < 75 { return }
        alarm.walkSeconds = await walkTime(from: origin, to: target).seconds
        walkOrigins[alarm.id] = origin
    }

    /// Fußweg über Apple Karten, sonst eine Schätzung aus der Luftlinie.
    func walkTime(from origin: GeoPoint, to target: GeoPoint) async -> (seconds: TimeInterval, distance: Double, estimate: Bool) {
        let straight = origin.distance(to: target)
        if straight < 40 { return (0, straight, false) }
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin.clCoordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: target.clCoordinate))
        request.transportType = .walking
        if let route = try? await MKDirections(request: request).calculate().routes.first {
            return (route.expectedTravelTime, route.distance, false)
        }
        return (straight * 1.3 / 1.3, straight * 1.3, true)
    }

    /// Berechnet, wann du für eine Abfahrt losgehen musst.
    func leavePlan(for departure: Departure, bufferMinutes: Int, preWarnMinutes: Int) async -> LeavePlan? {
        guard let target = departure.platform?.coordinate ?? departure.stop.coordinate else { return nil }
        let origin = location.freshPoint(maxAge: 900)
        let walk: (seconds: TimeInterval, distance: Double, estimate: Bool)
        if let origin {
            walk = await walkTime(from: origin, to: target)
        } else {
            walk = (600, 0, true)
        }
        let leaveAt = departure.time.addingTimeInterval(-walk.seconds - TimeInterval(bufferMinutes * 60))
        return LeavePlan(
            walkSeconds: walk.seconds,
            distance: origin == nil ? nil : walk.distance,
            leaveAt: leaveAt,
            preWarnAt: leaveAt.addingTimeInterval(-TimeInterval(preWarnMinutes * 60)),
            isEstimate: walk.estimate || origin == nil
        )
    }
}
