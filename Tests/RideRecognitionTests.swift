import XCTest
@testable import Abfahrt

final class RideRecognitionTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1800000000)

    func point(_ meters: Double) -> GeoPoint {
        GeoPoint(latitude: 51.43 + meters / 111320, longitude: 6.77)
    }

    func testPlatformOverridesAndTies() {
        let a = PersonalPlatform(id: UUID(), station: "s", stationName: "Hbf", label: "4", kind: .bus, point: point(0))
        let b = PersonalPlatform(id: UUID(), station: "s", stationName: "Hbf", label: "5", kind: .rail, point: point(10))
        XCTAssertEqual(PersonalPlatform.clean(" Bussteig 4 "), "4")
        XCTAssertEqual(PersonalPlatform.closest([a,b], at: point(1), accuracy: 5), a)
        XCTAssertNil(PersonalPlatform.closest([a,b], at: point(5), accuracy: 5))
        XCTAssertNil(PersonalPlatform.closest([a], at: point(1), accuracy: 40))
        XCTAssertNil(PersonalPlatform.closest([a], at: point(40), accuracy: 3))
    }

    func testPersistentModesKeepICEAndICSeparate() throws {
        XCTAssertEqual(BoardMode.classify(.longDistance, line: "641", type: "ICE", name: nil), .ice)
        XCTAssertEqual(BoardMode.classify(.longDistance, line: "IC 5", type: nil, name: nil), .intercity)
        XCTAssertEqual(BoardMode.classify(.bus, line: "SB 30", type: nil, name: nil), .express)
        var prefs = BoardPreferences()
        XCTAssertFalse(prefs.automatic)
        prefs.hidden = [.ice, .bus]
        let restored = try JSONDecoder().decode(BoardPreferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(restored.hidden, prefs.hidden)
    }

    func testMovementDirectionTimeAndAmbiguity() throws {
        let event: [String: Any] = ["departureTimePlanned": "2026-12-19T13:49:00Z",
            "transportation": ["number": "934", "product": ["class": 5]]]
        var departure = try XCTUnwrap(VRRParser.parseDeparture(event, requestedStop: Stop(id: "A", name: "A")))
        departure.isRealtime = true
        departure.plannedTime = start
        let route = [
            JourneyStop(id: "0", stopID: "A", name: "A", coordinate: point(0), plannedDeparture: start, isCancelled: false),
            JourneyStop(id: "1", stopID: "B", name: "B", coordinate: point(1000), plannedArrival: start.addingTimeInterval(100), isCancelled: false)
        ]
        let path = [point(0), point(500), point(1000)]
        let street = StreetRoute(legs: [path], path: RoutePath(path), stopAlong: [0, 1000], streetLegCount: 1)
        let trip = RideCandidate(departure: departure, route: route, street: street)
        func samples(_ speed: Double) -> [RideFix] {
            (0...30).map { i in
                RideFix(point: point(400 + Double(i) * speed), time: start.addingTimeInterval(40 + Double(i)), accuracy: 6)
            }
        }
        let now = start.addingTimeInterval(70)
        let hit = try XCTUnwrap(RideRecognition.evaluate(trip, fixes: samples(10), now: now))
        XCTAssertTrue(RideRecognition.decisive([hit]))
        XCTAssertFalse(RideRecognition.decisive([hit, hit]))
        XCTAssertNil(RideRecognition.evaluate(trip, fixes: samples(0), now: now))
        XCTAssertNil(RideRecognition.evaluate(trip, fixes: samples(-10), now: now))
        XCTAssertNil(RideRecognition.evaluate(trip, fixes: samples(10), now: now.addingTimeInterval(60)))
        departure.isCancelled = true
        let cancelled = RideCandidate(departure: departure, route: route, street: street)
        XCTAssertNil(RideRecognition.evaluate(cancelled, fixes: samples(10), now: now))
    }

    func testLocalCorridorSelection() {
        let network = ScanNetwork(ids: ["A","B"], points: [[51.43,6.77],[51.44,6.77]], links: [[0,1,1,100],[1,0,1,100]])
        let a = RideFix(point: point(150), time: start, accuracy: 5)
        let b = RideFix(point: point(350), time: start.addingTimeInterval(20), accuracy: 5)
        let names = ["A":"Alpha","B":"Beta"]
        XCTAssertEqual(network.queries(a, b, names: names).first?.stop.id, "A")
        XCTAssertEqual(network.queries(b, a, names: names).first?.stop.id, "B")
        XCTAssertTrue(network.queries(a, a, names: names).isEmpty)
    }
}
