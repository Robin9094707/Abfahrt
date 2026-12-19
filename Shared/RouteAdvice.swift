import Foundation

extension Journey {
    /// Bei ähnlich früher Ankunft einen robusteren Anschluss bevorzugen.
    static func recommended(in results: [Journey], options: TripOptions, now: Date, arriveBy: Date? = nil) -> Journey? {
        let eligible = results.filter { journey in
            guard let start = journey.departure, let end = journey.arrival,
                  start >= now.addingTimeInterval(-60), end >= start,
                  !journey.hasBrokenConnection, options.allows(journey) else { return false }
            return arriveBy.map { end <= $0 } ?? true
        }
        func cost(_ journey: Journey) -> Double {
            let time = arriveBy == nil ? (journey.arrival ?? .distantFuture).timeIntervalSince1970
                                       : -(journey.departure ?? .distantPast).timeIntervalSince1970
            return time + Double(journey.transfers.filter(\.isTight).count) * 240
        }
        return eligible.min { a, b in
            switch options.routeType {
            case .fewestChanges where a.interchanges != b.interchanges: return a.interchanges < b.interchanges
            case .leastWalking where a.walkingMinutes != b.walkingMinutes: return a.walkingMinutes < b.walkingMinutes
            default: break
            }
            if cost(a) != cost(b) { return cost(a) < cost(b) }
            if a.interchanges != b.interchanges { return a.interchanges < b.interchanges }
            return a.walkingMinutes < b.walkingMinutes
        }
    }
}

struct DiversionStart: Sendable {
    let place: Place
    let time: Date
    let prefix: [TripLeg]

    static func exits(session: NavigationSession, next: Int?, eta: Date?, now: Date) -> [Self] {
        let index = session.legIndex
        guard session.boardedLeg == index, session.journey.legs.indices.contains(index) else { return [] }
        let leg = session.journey.legs[index]
        let previous = Array(session.journey.legs.prefix(index))
        let shift = max(0, (eta ?? leg.arrival ?? now).timeIntervalSince(leg.arrival ?? now))
        var result: [Self] = []
        func append(_ segment: TripLeg, arrival: Date) {
            let point = segment.destination
            let place: Place
            if let id = point.stopID, !id.isEmpty {
                place = Place(id: id, kind: .stop, name: point.name, coordinate: point.coordinate)
            } else if let coordinate = point.coordinate {
                place = .coordinate(coordinate, name: point.name)
            } else { return }
            guard !result.contains(where: { $0.place.id == place.id }) else { return }
            var ride = segment
            ride.destination.estimated = arrival
            result.append(Self(place: place, time: arrival.addingTimeInterval(120), prefix: previous + [ride]))
        }
        if leg.stops.last?.isCancelled != true {
            append(leg, arrival: max(now, (leg.arrival ?? now).addingTimeInterval(shift)))
        }
        guard let next else { return result }
        for i in leg.stops.indices.dropLast() where i >= max(1, next) {
            let stop = leg.stops[i]
            guard !stop.isCancelled, let time = stop.arrival, let coordinate = stop.coordinate,
                  stop.stopID.contains(":"), time.addingTimeInterval(shift) > now.addingTimeInterval(45) else { continue }
            var ride = leg
            ride.stops = Array(leg.stops[...i])
            ride.destination = TripPoint(name: stop.name, stopID: stop.stopID, coordinate: coordinate,
                                         platform: stop.platformLabel, planned: stop.planned, estimated: stop.estimatedArrival)
            ride.duration = max(0, time.timeIntervalSince(ride.departure ?? now))
            ride.distance = nil
            // Der alte Fahrweg reicht über den neuen Ausstieg hinaus.
            let path = RoutePath(leg.path)
            if let end = path.project(coordinate), end.offset < 150, end.along > 0 {
                ride.path = path.slice(from: 0, to: end.along)
            } else { ride.path = ride.stops.compactMap(\.coordinate) }
            append(ride, arrival: time.addingTimeInterval(shift))
            if result.count >= 4 { break }
        }
        return result
    }

    func merge(_ alternative: Journey, session: NavigationSession) -> Journey? {
        guard !alternative.hasBrokenConnection, let start = alternative.departure, start >= time,
              let end = alternative.arrival, end > start else { return nil }
        let blocked = session.journey.transitLegs.filter(\.isCancelled)
        for leg in alternative.transitLegs {
            if (blocked + prefix.suffix(1)).contains(where: { old in
                guard let line = leg.lineID, line == old.lineID else { return false }
                if let code = leg.tripCode, let previous = old.tripCode { return code == previous }
                return leg.origin.planned != nil && leg.origin.planned == old.origin.planned
            }) { return nil }
        }
        if prefix.isEmpty { return alternative }
        var legs = prefix + alternative.legs
        for i in legs.indices { legs[i].id = String(i) }
        let changes = max(0, legs.filter { !$0.isWalk }.count - 1)
        let journey = Journey(id: Journey.signature(legs), legs: legs, interchanges: changes)
        guard session.options.allows(journey),
              !journey.transfers.contains(where: { $0.toLeg >= prefix.count && $0.isTight }) else { return nil }
        return journey
    }
}
