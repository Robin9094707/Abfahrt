import XCTest
@testable import Abfahrt

final class EFAParserTests: XCTestCase {
    func testRahmCoordinateUsesLatitudeLongitudeOrder() throws {
        let data = Data(
            #"{"locations":[{"id":"de:05112:16416","name":"Duisburg, Rahm BF","disassembledName":"Rahm BF","coord":[51.346988,6.78158],"type":"stop","parent":{"name":"Duisburg","type":"locality"}}]}"#.utf8
        )

        let stop = try XCTUnwrap(EFAParser.stops(from: data).first)
        let coordinate = try XCTUnwrap(stop.coordinate)
        XCTAssertEqual(coordinate.latitude, 51.346988, accuracy: 0.000_001)
        XCTAssertEqual(coordinate.longitude, 6.78158, accuracy: 0.000_001)
    }

    func testDepartureReadsPlatformParentAndDelayFallback() throws {
        let data = Data(
            #"{"stopEvents":[{"location":{"id":"de:05112:16416:98:1","name":"Duisburg Rahm BF","disassembledName":"1","type":"platform","coord":[51.346786,6.779747],"properties":{"stopId":"20016416","platform":"1","platformName":"1","plannedPlatformName":"2","occupancy":"MANY_SEATS"},"parent":{"id":"de:05112:16416","name":"Duisburg Rahm BF","disassembledName":"Rahm BF","type":"stop","parent":{"name":"Duisburg","type":"locality"},"properties":{"stopId":"20016416"}}},"departureTimePlanned":"2099-08-26T10:25:00Z","transportation":{"id":"ddb:92E01: :R:j26","name":"S-Bahn S 1","disassembledName":"S1","number":"S 1","delay":4,"product":{"class":1,"name":"S-Bahn"},"destination":{"name":"Solingen, Hauptbahnhof"},"origin":{"name":"Duisburg Hbf"},"properties":{"tripCode":893,"trainNumber":"30190"}},"properties":{"AVMSTripID":"test-trip"}}]}"#.utf8
        )
        let requested = TransitStop(
            id: "de:05112:16416",
            name: "Rahm BF",
            locality: "Duisburg",
            coordinate: TransitCoordinate(latitude: 51.346988, longitude: 6.78158)
        )

        let departure = try XCTUnwrap(EFAParser.departures(from: data, requestedStop: requested).first)
        XCTAssertEqual(departure.stop.id, requested.id)
        XCTAssertEqual(departure.stop.name, "Rahm BF")
        XCTAssertEqual(departure.platform, "1")
        XCTAssertEqual(departure.plannedPlatform, "2")
        XCTAssertTrue(departure.hasPlatformChange)
        XCTAssertEqual(departure.platformText, "Gleis 1")
        XCTAssertEqual(departure.delayMinutes, 4)
        XCTAssertEqual(departure.serviceStopID, "20016416")
        XCTAssertEqual(departure.tripCode, "893")
        XCTAssertEqual(departure.trainNumber, "30190")
        XCTAssertEqual(departure.occupancyText, "Viele Plätze")
    }

    func testTripStopTimesProducesNamedRouteWithPlatforms() throws {
        let data = Data(
            #"{"transportation":{"locationSequence":[{"id":"de:05112:16416:98:1","name":"Duisburg Rahm BF","disassembledName":"1","type":"platform","coord":[51.346786,6.779747],"properties":{"platformName":"1"},"parent":{"id":"de:05112:16416","name":"Duisburg Rahm BF","disassembledName":"Rahm BF","type":"stop","parent":{"name":"Duisburg","type":"locality"}} ,"departureTimePlanned":"2099-08-26T10:25:00Z","departureTimeEstimated":"2099-08-26T10:27:00Z"},{"id":"de:05111:18372:98:1","name":"D-Angermund S","disassembledName":"1","type":"platform","coord":[51.330955,6.781741],"properties":{"platformName":"1"},"parent":{"id":"de:05111:18372","name":"D-Angermund S","disassembledName":"Angermund S","type":"stop","parent":{"name":"Düsseldorf","type":"locality"}},"arrivalTimePlanned":"2099-08-26T10:27:00Z","arrivalTimeEstimated":"2099-08-26T10:29:00Z"}]}}"#.utf8
        )

        let route = try EFAParser.journeyStops(from: data)
        XCTAssertEqual(route.count, 2)
        XCTAssertEqual(route[0].name, "Duisburg · Rahm BF")
        XCTAssertEqual(route[0].platform, "1")
        XCTAssertEqual(try XCTUnwrap(route[0].coordinate).latitude, 51.346786, accuracy: 0.000_001)
        XCTAssertEqual(route[1].name, "Düsseldorf · Angermund S")
        XCTAssertEqual(route[1].delayMinutes, 2)
    }
}
