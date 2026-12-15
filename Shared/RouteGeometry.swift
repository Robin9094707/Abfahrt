import Foundation

/// Polylinie mit kumulierten Distanzen für Projektion und Interpolation.
struct RoutePath: Sendable {
    let points: [GeoPoint]
    let cumulative: [Double]

    init(_ points: [GeoPoint]) {
        self.points = points
        var cumulative: [Double] = [0]
        cumulative.reserveCapacity(points.count)
        for index in points.indices.dropFirst() {
            cumulative.append(cumulative[index - 1] + points[index - 1].distance(to: points[index]))
        }
        self.cumulative = points.isEmpty ? [] : cumulative
    }

    var length: Double { cumulative.last ?? 0 }

    struct Projection {
        /// Distanz entlang der Linie in Metern.
        var along: Double
        /// Seitlicher Abstand zur Linie in Metern.
        var offset: Double
    }

    /// Projiziert einen Punkt auf die nächste Stelle der Linie.
    func project(_ point: GeoPoint, within range: ClosedRange<Double>? = nil) -> Projection? {
        guard points.count >= 2 else {
            return points.first.map { Projection(along: 0, offset: $0.distance(to: point)) }
        }
        // Lokale äquirektanguläre Näherung (in Metern).
        let metersPerLat = 111_320.0
        let metersPerLon = 111_320.0 * cos(point.latitude * .pi / 180)
        var best: Projection?
        for index in 0..<(points.count - 1) {
            if let range, cumulative[index + 1] < range.lowerBound || cumulative[index] > range.upperBound { continue }
            let a = points[index], b = points[index + 1]
            let ax = (a.longitude - point.longitude) * metersPerLon
            let ay = (a.latitude - point.latitude) * metersPerLat
            let bx = (b.longitude - point.longitude) * metersPerLon
            let by = (b.latitude - point.latitude) * metersPerLat
            let dx = bx - ax, dy = by - ay
            let lengthSquared = dx * dx + dy * dy
            var t = lengthSquared > 0 ? -(ax * dx + ay * dy) / lengthSquared : 0
            t = min(1, max(0, t))
            let px = ax + t * dx, py = ay + t * dy
            let offset = (px * px + py * py).squareRoot()
            if best == nil || offset < best!.offset {
                let segmentLength = cumulative[index + 1] - cumulative[index]
                best = Projection(along: cumulative[index] + t * segmentLength, offset: offset)
            }
        }
        return best
    }

    /// Punkt bei einer Distanz entlang der Linie.
    func point(at along: Double) -> GeoPoint? {
        guard let first = points.first else { return nil }
        guard points.count > 1 else { return first }
        let target = min(max(0, along), length)
        var low = 0, high = cumulative.count - 1
        while low < high - 1 {
            let mid = (low + high) / 2
            if cumulative[mid] <= target { low = mid } else { high = mid }
        }
        let span = cumulative[high] - cumulative[low]
        let fraction = span > 0 ? (target - cumulative[low]) / span : 0
        return points[low].interpolated(to: points[high], fraction: fraction)
    }

    /// Teilstück zwischen zwei Distanzen.
    func slice(from start: Double, to end: Double) -> [GeoPoint] {
        guard end > start, let first = point(at: start), let last = point(at: end) else { return [] }
        var result = [first]
        for (index, value) in cumulative.enumerated() where value > start && value < end {
            result.append(points[index])
        }
        result.append(last)
        return result
    }
}

/// Fahrweg einer Fahrt: je ein Straßen-Abschnitt zwischen zwei aufeinanderfolgenden Halten.
struct StreetRoute: Sendable {
    /// `legs[i]` verbindet Halt `i` mit Halt `i + 1`.
    let legs: [[GeoPoint]]
    let path: RoutePath
    /// Distanz jedes Halts entlang `path`.
    let stopAlong: [Double]
    /// Wie viele Abschnitte echten Straßen folgen.
    let streetLegCount: Int

    var allPoints: [GeoPoint] { path.points }

    /// Baut den Fahrweg aus den Halten und den VRR-Liniensegmenten.
    static func build(stops: [GeoPoint?], segments rawSegments: [[GeoPoint]]) -> StreetRoute? {
        let known = stops.compactMap { $0 }
        guard known.count >= 2 else { return nil }

        // Doppelte Segmente entfernen.
        var seen = Set<String>()
        let segments = rawSegments.filter { $0.count >= 2 }.filter { segment in
            let key = "\(segment.count)|\(segment[0].latitude)|\(segment[0].longitude)|\(segment[segment.count - 1].latitude)"
            return seen.insert(key).inserted
        }.map(RoutePath.init)

        var mapped: [[GeoPoint]] = []
        var streetLegs = 0
        for index in 0..<(stops.count - 1) {
            guard let from = stops[index], let to = stops[index + 1] else {
                mapped.append([])
                continue
            }
            if let leg = streetLeg(from: from, to: to, segments: segments) {
                mapped.append(leg)
                streetLegs += 1
            } else {
                mapped.append([from, to])
            }
        }

        var points: [GeoPoint] = []
        for leg in mapped where !leg.isEmpty {
            if let last = points.last, let first = leg.first, last.distance(to: first) < 1 {
                points.append(contentsOf: leg.dropFirst())
            } else {
                points.append(contentsOf: leg)
            }
        }
        let path = RoutePath(points)
        var along: [Double] = []
        var cursor = 0.0
        for stop in stops {
            if let stop, let projection = path.project(stop, within: cursor...(cursor + 50_000)) {
                cursor = projection.along
            }
            along.append(cursor)
        }
        return StreetRoute(legs: mapped, path: path, stopAlong: along, streetLegCount: streetLegs)
    }

    private static func streetLeg(from a: GeoPoint, to b: GeoPoint, segments: [RoutePath]) -> [GeoPoint]? {
        let direct = a.distance(to: b)
        let maxOffset = 70.0
        var best: (cost: Double, leg: [GeoPoint])?

        for segment in segments {
            guard let pa = segment.project(a), pa.offset < maxOffset,
                  let pb = segment.project(b, within: pa.along...segment.length), pb.offset < maxOffset,
                  pb.along > pa.along else { continue }
            let length = pb.along - pa.along
            guard length < direct * 3.5 + 600 else { continue }
            let cost = pa.offset + pb.offset + max(0, length - direct) * 0.01
            if best == nil || cost < best!.cost {
                best = (cost, [a] + segment.slice(from: pa.along, to: pb.along) + [b])
            }
        }
        if let best { return best.leg }

        // Zwei Segmente, die aneinander anschließen.
        for first in segments {
            guard let pa = first.project(a), pa.offset < maxOffset, let firstEnd = first.points.last else { continue }
            for second in segments where second.points.first.map({ $0.distance(to: firstEnd) < 40 }) == true {
                guard let pb = second.project(b), pb.offset < maxOffset else { continue }
                let length = (first.length - pa.along) + pb.along
                guard length < direct * 3.5 + 600 else { continue }
                return [a] + first.slice(from: pa.along, to: first.length) + second.slice(from: 0, to: pb.along) + [b]
            }
        }
        return nil
    }

    /// Position eines Fahrzeugs zwischen Halt `index` und `index + 1`.
    func position(afterStop index: Int, fraction: Double) -> GeoPoint? {
        guard stopAlong.indices.contains(index) else { return nil }
        let start = stopAlong[index]
        let end = index + 1 < stopAlong.count ? stopAlong[index + 1] : start
        return path.point(at: start + (end - start) * min(1, max(0, fraction)))
    }
}
