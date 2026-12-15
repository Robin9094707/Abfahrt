import XCTest
@testable import Abfahrt

final class RouteGeometryTests: XCTestCase {
    private func point(_ lat: Double, _ lon: Double) -> GeoPoint { GeoPoint(latitude: lat, longitude: lon) }

    func testPathProjectionAndInterpolation() throws {
        let path = RoutePath([point(51.0, 7.0), point(51.01, 7.0), point(51.01, 7.01)])
        XCTAssertEqual(path.length, 1113 + 700, accuracy: 25)

        let projection = try XCTUnwrap(path.project(point(51.005, 7.0005)))
        XCTAssertEqual(projection.along, 556, accuracy: 10)
        XCTAssertEqual(projection.offset, 35, accuracy: 5)

        let middle = try XCTUnwrap(path.point(at: 556))
        XCTAssertEqual(middle.latitude, 51.005, accuracy: 0.0002)
        XCTAssertEqual(path.slice(from: 100, to: 1500).count, 3)
    }

    func testStreetRouteFollowsSegmentBetweenStops() throws {
        // Straße mit Knick: A -> Knick -> B, die direkte Verbindung wäre eine Diagonale.
        let street = [point(51.0, 7.0), point(51.0, 7.005), point(51.0, 7.01), point(51.005, 7.01), point(51.01, 7.01)]
        let stops: [GeoPoint?] = [point(51.0, 7.0001), point(51.0099, 7.01)]
        let route = try XCTUnwrap(StreetRoute.build(stops: stops, segments: [street, street]))
        XCTAssertEqual(route.streetLegCount, 1)
        XCTAssertGreaterThan(route.legs[0].count, 3)
        XCTAssertGreaterThan(route.path.length, 1200)
        XCTAssertEqual(route.stopAlong.count, 2)
        XCTAssertLessThan(route.stopAlong[0], route.stopAlong[1])
    }

    func testStreetRouteFallsBackToStraightLine() throws {
        let unrelated = [point(52.0, 8.0), point(52.01, 8.0)]
        let route = try XCTUnwrap(StreetRoute.build(stops: [point(51.0, 7.0), point(51.01, 7.0)], segments: [unrelated]))
        XCTAssertEqual(route.streetLegCount, 0)
        XCTAssertEqual(route.legs[0].count, 2)
    }

    func testGeometryParsesCoordinatePaths() {
        let json: [String: Any] = [
            "transportations": [[
                "coords": [[[51.43, 6.77], [51.44, 6.78]], [[51.45, 6.79], [51.46, 6.80], [51.47, 6.81]]]
            ]]
        ]
        let paths = VRRParser.geometry(from: try! JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(paths.map(\.count), [2, 3])
        XCTAssertEqual(paths.first?.first?.latitude ?? 0, 51.43, accuracy: 0.0001)
    }

    func testServiceMessagesParseAffectedLinesAndStops() {
        let json: [String: Any] = [
            "infos": ["current": [
                [
                    "id": "m1", "type": "stopInfo", "priority": "normal",
                    "subtitle": "Aufzug defekt", "content": "Der Aufzug<br>ist au&szlig;er Betrieb",
                    "affected": ["stops": [["id": "de:05112:16078", "name": "Duisburg Hbf"]]]
                ],
                [
                    "id": "m2", "type": "lineBlocking", "priority": "veryHigh",
                    "subtitle": "Umleitung 923", "content": "Baustelle",
                    "affected": ["lines": [["id": "dvg:21923: :H:j26", "number": "923", "destination": ["name": "Sportpark"]]]]
                ]
            ]]
        ]
        let messages = VRRParser.serviceMessages(from: try! JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages.first?.id, "m2", "Hohe Priorität zuerst")
        XCTAssertTrue(messages[0].isHighPriority)
        XCTAssertEqual(messages[0].lineKeys, ["dvg:21923"])
        XCTAssertTrue(messages[1].affects(stopID: "de:05112:16078"))
        XCTAssertTrue((messages[1].detail ?? "").contains("außer Betrieb"))
    }
}
