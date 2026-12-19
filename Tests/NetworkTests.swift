import XCTest
@testable import Abfahrt

final class NetworkTests: XCTestCase {
    func testLineNumberAndHints() throws {
        let event: [String: Any] = [
            "departureTimePlanned": "2026-12-19T13:49:00Z",
            "transportation": ["number": "RE 11 (RRX)", "product": ["class": 13],
                               "properties": ["trainType": "RE", "trainNumber": "26718"]],
            "hints": [["content": "Fahrradmitnahme"]]
        ]
        let departure = try XCTUnwrap(VRRParser.parseDeparture(event, requestedStop: Stop(id: "1", name: "Hbf")))
        XCTAssertTrue(NetworkIndex.matches(departure, query: "RE11"))
        XCTAssertTrue(NetworkIndex.matches(departure, query: "RE 26718"))
        XCTAssertTrue(NetworkIndex.matches(departure, query: "26718"))
        XCTAssertFalse(NetworkIndex.matches(departure, query: "RE 1"))
        XCTAssertEqual(departure.serviceHints, ["Fahrradmitnahme"])
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(departure)) as? [String: Any])
        for key in ["trainType", "trainNumber", "serviceHints"] { old.removeValue(forKey: key) }
        let restored = try JSONDecoder().decode(Departure.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(restored.id, departure.id)
        XCTAssertNil(restored.trainNumber)
    }

    func testStationLookupWithoutLocation() {
        let index = NetworkIndex(stations: ["1": "Essen", "2": "Duisburg"],
                                 lines: ["RE11": ["1", "2", "1"]], numbers: ["26718": ["RE11"]])
        XCTAssertEqual(index.stops(for: "26718").map(\.name), ["Essen", "Duisburg"])
        XCTAssertEqual(index.stops(for: "re 11").count, 2)
        XCTAssertTrue(index.stops(for: "RB 26718").isEmpty)
    }
}
