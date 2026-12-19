import Foundation

// MARK: - Geo

struct GeoPoint: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && !(latitude == 0 && longitude == 0)
    }

    /// Entfernung in Metern (Haversine).
    func distance(to other: GeoPoint) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let deltaLat = (other.latitude - latitude) * .pi / 180
        let deltaLon = (other.longitude - longitude) * .pi / 180
        let h = sin(deltaLat / 2) * sin(deltaLat / 2)
            + cos(lat1) * cos(lat2) * sin(deltaLon / 2) * sin(deltaLon / 2)
        return earthRadius * 2 * atan2(sqrt(h), sqrt(1 - h))
    }

    func interpolated(to other: GeoPoint, fraction: Double) -> GeoPoint {
        let f = min(1, max(0, fraction))
        return GeoPoint(
            latitude: latitude + (other.latitude - latitude) * f,
            longitude: longitude + (other.longitude - longitude) * f
        )
    }
}

// MARK: - Mode

enum TransitMode: String, Codable, CaseIterable, Hashable, Sendable {
    case longDistance
    case regionalTrain
    case sBahn
    case uBahn
    case tram
    case bus
    case replacementBus
    case ferry
    case onDemand
    case other

    var title: String {
        switch self {
        case .longDistance: "Fernverkehr"
        case .regionalTrain: "Regionalzug"
        case .sBahn: "S-Bahn"
        case .uBahn: "U-Bahn"
        case .tram: "Straßenbahn"
        case .bus: "Bus"
        case .replacementBus: "Ersatzverkehr"
        case .ferry: "Fähre"
        case .onDemand: "On-Demand"
        case .other: "ÖPNV"
        }
    }

    var symbol: String {
        switch self {
        case .longDistance: "train.side.front.car"
        case .regionalTrain: "train.side.front.car"
        case .sBahn: "lightrail.fill"
        case .uBahn: "tram.tunnel.fill"
        case .tram: "tram.fill"
        case .bus: "bus.fill"
        case .replacementBus: "bus.doubledecker.fill"
        case .ferry: "ferry.fill"
        case .onDemand: "car.side.fill"
        case .other: "point.topleft.down.to.point.bottomright.curvepath.fill"
        }
    }

    /// Bahnen halten an Gleisen, alles andere an Steigen.
    var usesTrack: Bool {
        switch self {
        case .longDistance, .regionalTrain, .sBahn: true
        default: false
        }
    }

    var platformWord: String { usesTrack ? "Gleis" : "Steig" }

    var sortOrder: Int {
        TransitMode.allCases.firstIndex(of: self) ?? 99
    }
}

// MARK: - Stop

struct Stop: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var locality: String?
    var coordinate: GeoPoint?
    var distance: Double?
    var modes: [TransitMode]

    init(
        id: String,
        name: String,
        locality: String? = nil,
        coordinate: GeoPoint? = nil,
        distance: Double? = nil,
        modes: [TransitMode] = []
    ) {
        self.id = id
        self.name = name
        self.locality = locality
        self.coordinate = coordinate
        self.distance = distance
        self.modes = modes
    }

    /// „Duisburg Hbf“ bzw. „Hbf Osteingang, Duisburg“.
    var fullName: String {
        guard let locality, !locality.isEmpty,
              !name.localizedCaseInsensitiveContains(locality) else { return name }
        return "\(name), \(locality)"
    }

    var subtitle: String? {
        guard let locality, !locality.isEmpty,
              !name.localizedCaseInsensitiveContains(locality) else { return nil }
        return locality
    }

    var distanceText: String? {
        distance.map(Formatting.distance)
    }

    var walkingMinutes: Int? {
        distance.map { max(1, Int(($0 / 75).rounded(.up))) }
    }

    var primaryMode: TransitMode {
        modes.sorted { $0.sortOrder > $1.sortOrder }.first ?? .bus
    }
}

// MARK: - Platform

struct Platform: Codable, Hashable, Sendable {
    /// EFA-Steig-ID, z. B. `de:05112:16078:0:2`.
    var id: String
    /// Anzeige ohne Präfix, z. B. `2` oder `1 B-D`.
    var label: String
    var coordinate: GeoPoint?
}

// MARK: - Messages

struct ServiceMessage: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var title: String
    var detail: String?
    var isWarning: Bool
    var kind: String? = nil
    var priority: String? = nil
    var url: String? = nil
    var validFrom: Date? = nil
    var validTo: Date? = nil
    /// Betroffene Liniennummern (kanonisch) und Linien-Schlüssel (`dvg:21923`).
    var lines: [String] = []
    var lineKeys: [String] = []
    var stopIDs: [String] = []
    var stopNames: [String] = []

    var isHighPriority: Bool {
        priority == "high" || priority == "veryHigh"
    }

    var symbol: String {
        switch kind {
        case "stopBlocking", "routeBlocking", "lineBlocking": "nosign"
        case "stopInfo": "mappin.and.ellipse"
        case "infrastructure": "figure.roll"
        case "tripMessage": "exclamationmark.bubble.fill"
        default: isWarning ? "exclamationmark.triangle.fill" : "info.circle.fill"
        }
    }

    var kindTitle: String {
        switch kind {
        case "stopBlocking": "Haltestelle gesperrt"
        case "routeBlocking", "lineBlocking": "Umleitung"
        case "stopInfo": "Haltestelle"
        case "infrastructure": "Aufzug / Rolltreppe"
        case "tripMessage": "Fahrt"
        case "lineInfo": "Linie"
        default: "Hinweis"
        }
    }

    func affects(stopID: String) -> Bool { stopIDs.contains(stopID) }

    func affects(_ departure: Departure) -> Bool {
        if let key = departure.lineKey, lineKeys.contains(key) { return true }
        return lineKeys.isEmpty && lines.contains(departure.canonicalLine)
    }
}

// MARK: - Departure

struct Departure: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var stop: Stop
    var platform: Platform?
    var plannedPlatformLabel: String?
    var line: String
    var lineID: String?
    var lineName: String?
    var directionCode: String?
    var destination: String
    var origin: String?
    var mode: TransitMode
    var plannedTime: Date
    var estimatedTime: Date?
    var isRealtime: Bool
    var isCancelled: Bool
    var messages: [ServiceMessage]
    var tripCode: String?
    var numericStopID: String?
    var operatorName: String?
    var trainName: String?
    var trainNumber: String? = nil
    var trainType: String? = nil
    var serviceHints: [String]? = nil

    var time: Date { estimatedTime ?? plannedTime }
    var delayMinutes: Int { Int((time.timeIntervalSince(plannedTime) / 60).rounded()) }

    var platformText: String? {
        platform.map { "\(mode.platformWord) \($0.label)" }
    }

    var hasPlatformChange: Bool {
        guard let current = platform?.label, let planned = plannedPlatformLabel,
              !planned.isEmpty else { return false }
        return current.localizedCaseInsensitiveCompare(planned) != .orderedSame
    }

    var statusText: String {
        if isCancelled { return "Fällt aus" }
        if !isRealtime { return "Fahrplan" }
        if delayMinutes > 0 { return "+\(delayMinutes)" }
        if delayMinutes < 0 { return "\(delayMinutes)" }
        return "pünktlich"
    }

    var canonicalLine: String { Departure.canonical(line) }

    /// Netz und Liniennummer ohne Richtung, z. B. `dvg:21923`.
    var lineKey: String? { lineID.flatMap(Departure.lineKey(fromID:)) }

    static func lineKey(fromID id: String) -> String? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return "\(parts[0]):\(parts[1])"
    }

    var shareText: String {
        var parts = ["\(line) → \(destination)", "ab \(stop.fullName)", "\(Formatting.clock(time)) Uhr"]
        if let platformText { parts.append(platformText) }
        if isCancelled { parts.append("fällt aus") } else if delayMinutes > 0 { parts.append("+\(delayMinutes) Min") }
        return parts.joined(separator: " · ")
    }

    static func canonical(_ line: String) -> String {
        line.filter { !$0.isWhitespace && $0 != "-" }.lowercased()
    }
}

// MARK: - Journey

struct JourneyStop: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var stopID: String
    var name: String
    var locality: String?
    var coordinate: GeoPoint?
    var platformLabel: String?
    var plannedArrival: Date?
    var estimatedArrival: Date?
    var plannedDeparture: Date?
    var estimatedDeparture: Date?
    var isCancelled: Bool

    var arrival: Date? { estimatedArrival ?? plannedArrival ?? departure }
    var departure: Date? { estimatedDeparture ?? plannedDeparture ?? estimatedArrival ?? plannedArrival }
    var planned: Date? { plannedArrival ?? plannedDeparture }

    var delayMinutes: Int? {
        guard let planned, let actual = estimatedArrival ?? estimatedDeparture else { return nil }
        return Int((actual.timeIntervalSince(planned) / 60).rounded())
    }

    var fullName: String {
        guard let locality, !locality.isEmpty,
              !name.localizedCaseInsensitiveContains(locality) else { return name }
        return "\(name), \(locality)"
    }
}

/// Position eines Fahrzeugs auf seiner Route – rein aus den Fahrplan-/Echtzeitzeiten berechnet.
struct TripProgress: Hashable, Sendable {
    /// Index des zuletzt erreichten Halts (−1 = noch nicht abgefahren).
    var lastPassedIndex: Int
    /// Anteil zwischen `lastPassedIndex` und dem nächsten Halt.
    var segmentFraction: Double
    var vehiclePosition: GeoPoint?
    var nextIndex: Int? {
        lastPassedIndex + 1 < count ? lastPassedIndex + 1 : nil
    }
    var count: Int

    static func compute(route: [JourneyStop], at now: Date = .now) -> TripProgress {
        guard !route.isEmpty else {
            return TripProgress(lastPassedIndex: -1, segmentFraction: 0, vehiclePosition: nil, count: 0)
        }
        var last = -1
        for (index, stop) in route.enumerated() {
            if let time = stop.departure ?? stop.arrival, time <= now { last = index }
        }
        var fraction = 0.0
        var position: GeoPoint?
        if last >= 0, last + 1 < route.count,
           let leave = route[last].departure,
           let arrive = route[last + 1].arrival, arrive > leave {
            fraction = min(1, max(0, now.timeIntervalSince(leave) / arrive.timeIntervalSince(leave)))
            if let a = route[last].coordinate, let b = route[last + 1].coordinate {
                position = a.interpolated(to: b, fraction: fraction)
            }
        } else if last >= 0 {
            position = route[min(last, route.count - 1)].coordinate
        } else {
            position = route.first?.coordinate
        }
        return TripProgress(lastPassedIndex: last, segmentFraction: fraction, vehiclePosition: position, count: route.count)
    }

    /// Fortschritt zwischen zwei Halt-Indizes (0…1).
    func overall(from start: Int, to end: Int) -> Double {
        guard end > start else { return 0 }
        let value = (Double(lastPassedIndex - start) + segmentFraction) / Double(end - start)
        return min(1, max(0, value))
    }
}

// MARK: - Favorites

/// Eine angepinnte Linie in genau einer Richtung an einer Haltestelle.
struct FavoriteLine: Identifiable, Codable, Hashable, Sendable {
    var id: String { "\(stop.id)|\(Departure.canonical(line))|\(directionCode ?? destination)" }
    var stop: Stop
    var line: String
    var mode: TransitMode
    var directionCode: String?
    var destination: String
    var platformLabel: String?
    var createdAt: Date

    init(departure: Departure) {
        stop = departure.stop
        line = departure.line
        mode = departure.mode
        directionCode = departure.directionCode
        destination = departure.destination
        platformLabel = departure.platform?.label
        createdAt = .now
    }

    func matches(_ departure: Departure) -> Bool {
        guard departure.canonicalLine == Departure.canonical(line) else { return false }
        if let directionCode, let other = departure.directionCode {
            return directionCode == other
        }
        return departure.destination.localizedCaseInsensitiveCompare(destination) == .orderedSame
    }
}

// MARK: - Check-in

struct CheckIn: Codable, Hashable, Sendable {
    var departure: Departure
    var route: [JourneyStop]
    var exitStopID: String?
    var exitAlarmID: UUID?
    var checkedInAt: Date
    var boardedAt: Date? = nil
    var exitAlerted: Bool = false
    var recognizedStopID: String? = nil

    /// Index des Einstiegshalts innerhalb der Route.
    var boardingIndex: Int {
        if let recognizedStopID, let index = route.firstIndex(where: { $0.id == recognizedStopID }) { return index }
        return route.firstIndex(where: { $0.stopID == departure.stop.id })
            ?? route.firstIndex(where: {
                $0.name.localizedCaseInsensitiveContains(departure.stop.name)
                    || departure.stop.name.localizedCaseInsensitiveContains($0.name)
            })
            ?? 0
    }

    var exitIndex: Int? {
        guard let exitStopID else { return nil }
        return route.firstIndex(where: { $0.id == exitStopID })
    }

    var targetIndex: Int { exitIndex ?? max(0, route.count - 1) }
    var targetStop: JourneyStop? { route.indices.contains(targetIndex) ? route[targetIndex] : nil }

    var arrivalTime: Date? { targetStop?.arrival }

    var isFinished: Bool {
        if let arrivalTime { return arrivalTime < Date().addingTimeInterval(-10 * 60) }
        return departure.time < Date().addingTimeInterval(-3 * 60 * 60)
    }
}

// MARK: - Wecker

/// Intelligenter Wecker. Wird bei Verspätungen, Verfrühungen und neuem Standort neu berechnet.
struct SmartAlarm: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// X Minuten vor Abfahrt eines bestimmten Busses.
        case departure
        /// Rechtzeitig losgehen: Fußweg + Puffer vor Abfahrt.
        case leave
        /// Ausstieg während einer eingecheckten Fahrt.
        case exit
        /// Ankunft in der Nähe einer Haltestelle (per Standort).
        case arrival
    }

    let id: UUID
    var kind: Kind
    var departure: Departure?
    var targetName: String
    var targetCoordinate: GeoPoint?
    var leadMinutes: Int = 3
    var bufferMinutes: Int = 5
    var preWarnMinutes: Int = 15
    var radius: Double = 600
    var walkSeconds: Double?
    var fireDate: Date?
    var systemAlarmID: UUID?
    var createdAt: Date = .now
    var firedAt: Date?
    var lastUpdate: Date?
    var note: String?

    var eventDate: Date? { departure?.time }

    var title: String {
        switch kind {
        case .departure, .leave:
            if let departure { return "\(departure.line) → \(departure.destination)" }
            return targetName
        case .exit: return "Ausstieg \(targetName)"
        case .arrival: return "Ankunft \(targetName)"
        }
    }

    var kindTitle: String {
        switch kind {
        case .departure: "Abfahrts-Wecker"
        case .leave: "Losgeh-Wecker"
        case .exit: "Ausstiegs-Wecker"
        case .arrival: "Haltestellen-Wecker"
        }
    }

    var symbol: String {
        switch kind {
        case .departure: "alarm.fill"
        case .leave: "figure.walk.departure"
        case .exit: "bell.badge.fill"
        case .arrival: "mappin.and.ellipse"
        }
    }

    /// Braucht dieser Wecker laufende Standortdaten?
    var usesLocation: Bool { kind == .arrival || kind == .exit || kind == .leave }

    func isActive(at now: Date = .now) -> Bool {
        guard firedAt == nil else { return false }
        switch kind {
        case .departure, .leave:
            guard let eventDate else { return false }
            return eventDate > now.addingTimeInterval(-5 * 60)
        case .exit:
            return createdAt > now.addingTimeInterval(-6 * 3_600)
        case .arrival:
            return createdAt > now.addingTimeInterval(-24 * 3_600)
        }
    }
}

// MARK: - Widget

struct BoardSnapshot: Codable, Hashable, Sendable {
    var stop: Stop
    var departures: [Departure]
    var updatedAt: Date
}

// MARK: - Settings

struct AppSettings: Codable, Hashable, Sendable {
    var searchRadius: Double = 1_000
    var refreshSeconds: Int = 30
    var reminderLeadMinutes: Int = 3
    var exitAlertMinutes: Int = 2
    var leaveBufferMinutes: Int = 5
    var preWarnMinutes: Int = 15
    var arrivalRadius: Double = 600
    var gpsTracking = true
    var detectPlatform = true
    var hapticsEnabled = true
    var hasOnboarded = false
    // Navigation
    /// Gesprochene Anweisungen beim Laufen (optional).
    var voiceWalking = false
    /// Gesprochene Anweisungen nur über Kopfhörer/AirPods.
    var voiceOnlyWithHeadphones = true
    /// Ausstieg, Umstieg und Störungen über AirPods ansagen.
    var headphoneAnnouncements = true
    /// AlarmKit-Wecker bei Ausfall oder geplatztem Anschluss.
    var disruptionAlarm = true
    /// Hinweis kurz vor dem Ausstieg.
    var navigationExitAlert = true
    /// Ausstiegshinweis als AlarmKit-Wecker statt als Mitteilung.
    var navigationExitAlarm = false

    static let standard = AppSettings()

    init() {}

    /// Tolerant gegenüber neuen Feldern: fehlende Werte bekommen den Standard.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        searchRadius = try c.decodeIfPresent(Double.self, forKey: .searchRadius) ?? d.searchRadius
        refreshSeconds = try c.decodeIfPresent(Int.self, forKey: .refreshSeconds) ?? d.refreshSeconds
        reminderLeadMinutes = try c.decodeIfPresent(Int.self, forKey: .reminderLeadMinutes) ?? d.reminderLeadMinutes
        exitAlertMinutes = try c.decodeIfPresent(Int.self, forKey: .exitAlertMinutes) ?? d.exitAlertMinutes
        leaveBufferMinutes = try c.decodeIfPresent(Int.self, forKey: .leaveBufferMinutes) ?? d.leaveBufferMinutes
        preWarnMinutes = try c.decodeIfPresent(Int.self, forKey: .preWarnMinutes) ?? d.preWarnMinutes
        arrivalRadius = try c.decodeIfPresent(Double.self, forKey: .arrivalRadius) ?? d.arrivalRadius
        gpsTracking = try c.decodeIfPresent(Bool.self, forKey: .gpsTracking) ?? d.gpsTracking
        detectPlatform = try c.decodeIfPresent(Bool.self, forKey: .detectPlatform) ?? d.detectPlatform
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? d.hapticsEnabled
        voiceWalking = try c.decodeIfPresent(Bool.self, forKey: .voiceWalking) ?? d.voiceWalking
        voiceOnlyWithHeadphones = try c.decodeIfPresent(Bool.self, forKey: .voiceOnlyWithHeadphones) ?? d.voiceOnlyWithHeadphones
        headphoneAnnouncements = try c.decodeIfPresent(Bool.self, forKey: .headphoneAnnouncements) ?? d.headphoneAnnouncements
        disruptionAlarm = try c.decodeIfPresent(Bool.self, forKey: .disruptionAlarm) ?? d.disruptionAlarm
        navigationExitAlert = try c.decodeIfPresent(Bool.self, forKey: .navigationExitAlert) ?? d.navigationExitAlert
        navigationExitAlarm = try c.decodeIfPresent(Bool.self, forKey: .navigationExitAlarm) ?? d.navigationExitAlarm
        hasOnboarded = try c.decodeIfPresent(Bool.self, forKey: .hasOnboarded) ?? d.hasOnboarded
    }
}

// MARK: - Formatting

enum Formatting {
    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    static func distance(_ meters: Double) -> String {
        if meters < 1_000 { return "\(Int((meters / 10).rounded()) * 10) m" }
        return String(format: "%.1f km", meters / 1_000).replacingOccurrences(of: ".", with: ",")
    }

    /// Minuten bis `date`, mindestens 0.
    static func minutes(until date: Date, from now: Date = .now) -> Int {
        let seconds = date.timeIntervalSince(now)
        return seconds <= 30 ? 0 : Int((seconds / 60).rounded(.up))
    }

    /// Kompakter Countdown: „jetzt“, „4 Min“, „12:40“.
    static func countdown(_ date: Date, from now: Date = .now) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds < -60 { return "weg" }
        if seconds <= 30 { return "jetzt" }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes >= 60 { return clock(date) }
        return "\(minutes) Min"
    }
}
