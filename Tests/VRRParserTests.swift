import XCTest
@testable import Abfahrt

final class VRRParserTests: XCTestCase {
    func testNearbyStopsParseNameLocalityCoordinateAndModes() {
        let data = Data(#"""
        {"locations":[
          {"id":"de:05112:16078","name":"Hbf Osteingang","type":"stop","coord":[51.42982,6.778373],
           "parent":{"id":"placeID:5112000:20","name":"Duisburg","type":"locality"},
           "productClasses":[5,7,10,17],"properties":{"distance":480,"stopId":"20016078"}},
          {"id":"de:05112:16032","name":"Duisburg Hbf","type":"stop","coord":[51.430453,6.774528],
           "parent":{"name":"Duisburg","type":"locality"},"productClasses":[0,1,2,4,5,13],"properties":{"distance":98}}
        ]}
        """#.utf8)

        let origin = GeoPoint(latitude: 51.431, longitude: 6.7745)
        let stops = VRRParser.stops(from: data, origin: origin, limit: 10, sortByDistance: true)
        XCTAssertEqual(stops.map(\.id), ["de:05112:16032", "de:05112:16078"])
        XCTAssertEqual(stops[1].name, "Hbf Osteingang")
        XCTAssertEqual(stops[1].locality, "Duisburg")
        XCTAssertEqual(stops[1].fullName, "Hbf Osteingang, Duisburg")
        XCTAssertEqual(stops[1].coordinate?.latitude ?? 0, 51.42982, accuracy: 0.00001)
        XCTAssertTrue(stops[1].modes.contains(.bus))
        XCTAssertTrue(stops[1].modes.contains(.replacementBus))
        XCTAssertTrue(stops[0].modes.contains(.regionalTrain))
    }

    func testSearchStripsLocalityPrefixAndSkipsNonStops() {
        let data = Data(#"""
        {"locations":[
          {"id":"de:05113:9153","name":"Essen, Berliner Platz","disassembledName":"Berliner Platz","type":"stop","coord":[51.4597,7.0087],"parent":{"name":"Essen","type":"locality"},"productClasses":[2,4,5]},
          {"id":"poiID:1","name":"Essen, Berliner Schule","type":"poi"}
        ]}
        """#.utf8)
        let stops = VRRParser.stops(from: data, origin: nil, limit: 10, sortByDistance: false)
        XCTAssertEqual(stops.count, 1)
        XCTAssertEqual(stops[0].name, "Berliner Platz")
        XCTAssertEqual(stops[0].subtitle, "Essen")
    }

    func testDepartureReadsPlatformCoordinateDirectionAndDelay() throws {
        let data = Data(#"""
        {"stopEvents":[{
          "realtimeStatus":["MONITORED"],"isRealtimeControlled":true,
          "location":{"id":"de:05112:16078:0:2","name":"Duisburg Hbf Osteingang","disassembledName":"2","type":"platform",
            "coord":[51.429882,6.778481],
            "properties":{"stopId":"20016078","platform":"2","platformName":"2","plannedPlatformName":"2"},
            "parent":{"id":"de:05112:16078","name":"Hbf Osteingang","type":"stop","parent":{"name":"Duisburg","type":"locality"}}},
          "departureTimePlanned":"2099-12-15T11:37:00Z","departureTimeEstimated":"2099-12-15T11:40:18Z",
          "transportation":{"id":"dvg:21923: :R:j26","name":"Bus 923","number":"923",
            "product":{"id":13,"class":5,"name":"Niederflurbus"},
            "destination":{"name":"Duisburg Baerl Kirche"},"origin":{"name":"Duisburg Sportpark"},
            "operator":{"name":"DVG"},"properties":{"tripCode":146}}
        }]}
        """#.utf8)
        let stop = Stop(id: "de:05112:16078", name: "Hbf Osteingang", locality: "Duisburg")
        let departure = try XCTUnwrap(VRRParser.departures(from: data, requestedStop: stop).first)

        XCTAssertEqual(departure.line, "923")
        XCTAssertEqual(departure.mode, .bus)
        XCTAssertEqual(departure.directionCode, "R")
        XCTAssertEqual(departure.platform?.label, "2")
        XCTAssertEqual(departure.platformText, "Steig 2")
        XCTAssertEqual(departure.platform?.coordinate?.longitude ?? 0, 6.778481, accuracy: 0.000001)
        XCTAssertFalse(departure.hasPlatformChange)
        XCTAssertEqual(departure.delayMinutes, 3)
        XCTAssertEqual(departure.tripCode, "146")
        XCTAssertEqual(departure.numericStopID, "20016078")
        XCTAssertEqual(departure.lineID, "dvg:21923: :R:j26")
        XCTAssertEqual(departure.stop.id, stop.id)
    }

    func testRegionalTrainTrackAndCancellation() throws {
        let data = Data(#"""
        {"stopEvents":[{"isCancelled":true,"isRealtimeControlled":true,
          "location":{"id":"de:05112:16032:90:1","disassembledName":"1 B-D","type":"platform","coord":[51.430604,6.775732],
            "properties":{"platform":"1","platformName":"1 B-D","plannedPlatformName":"2"}},
          "departureTimePlanned":"2099-12-15T10:50:00Z",
          "transportation":{"id":"ddb:90RE3:K:R:j27","number":"RE 3","product":{"class":13,"name":"Regionalzug"},
            "destination":{"name":"Düsseldorf Hbf"},"properties":{"tripCode":168,"trainName":"Rhein-Emscher-Express"}},
          "infos":[{"id":"x","subtitle":"Störung","content":"<p>Weichenstörung</p>"}]
        }]}
        """#.utf8)
        let departure = try XCTUnwrap(VRRParser.departures(from: data, requestedStop: Stop(id: "de:05112:16032", name: "Duisburg Hbf")).first)
        XCTAssertEqual(departure.mode, .regionalTrain)
        XCTAssertTrue(departure.isCancelled)
        XCTAssertEqual(departure.platformText, "Gleis 1 B-D")
        XCTAssertTrue(departure.hasPlatformChange)
        XCTAssertEqual(departure.messages.first?.detail, "Weichenstörung")
    }

    func testReplacementBusIsDetected() {
        XCTAssertEqual(VRRParser.transitMode(productClass: 13, number: "RE 44", productName: "SEV"), .replacementBus)
        XCTAssertEqual(VRRParser.transitMode(productClass: 3, number: "U79", productName: "Stadtbahn"), .uBahn)
        XCTAssertEqual(VRRParser.transitMode(productClass: 4, number: "901", productName: "Straßenbahn"), .tram)
        XCTAssertEqual(VRRParser.transitMode(productClass: 7, number: "SB30", productName: "Schnellbus"), .bus)
        XCTAssertEqual(VRRParser.transitMode(productClass: 1, number: "S 1", productName: "S-Bahn"), .sBahn)
    }

    func testJourneyFromTripStopTimes() {
        let data = Data(#"""
        {"transportation":{"locationSequence":[
          {"id":"de:05112:16315:0:2","name":"Duisburg Sportpark","disassembledName":"2","type":"platform","coord":[51.414589,6.792818],
           "parent":{"id":"de:05112:16315","name":"Duisburg Sportpark","disassembledName":"Sportpark","type":"stop","parent":{"name":"Duisburg","type":"locality"}},
           "properties":{"platform":"2","platformName":"2"},
           "departureTimePlanned":"2099-12-15T11:21:00Z","departureTimeEstimated":"2099-12-15T11:21:06Z"},
          {"id":"de:05112:16366:0:2","name":"Duisburg Mozartstr.","disassembledName":"2","type":"platform","coord":[51.417441,6.791228],
           "parent":{"id":"de:05112:16366","name":"Duisburg Mozartstr.","disassembledName":"Mozartstr.","type":"stop","parent":{"name":"Duisburg","type":"locality"}},
           "properties":{"platform":"2"},
           "arrivalTimePlanned":"2099-12-15T11:22:30Z","arrivalTimeEstimated":"2099-12-15T11:24:06Z",
           "departureTimePlanned":"2099-12-15T11:22:30Z","departureTimeEstimated":"2099-12-15T11:24:30Z"}
        ]}}
        """#.utf8)
        let route = VRRParser.journey(from: data)
        XCTAssertEqual(route.count, 2)
        XCTAssertEqual(route[0].stopID, "de:05112:16315")
        XCTAssertEqual(route[0].name, "Sportpark")
        XCTAssertEqual(route[1].fullName, "Mozartstr., Duisburg")
        XCTAssertEqual(route[1].platformLabel, "2")
        XCTAssertEqual(route[1].delayMinutes, 2)
    }

    func testFavoriteMatchesOnlyItsDirection() {
        let stop = Stop(id: "s", name: "Halt")
        func departure(_ lineID: String, _ destination: String) -> Departure {
            Departure(
                id: UUID().uuidString, stop: stop, platform: nil, plannedPlatformLabel: nil, line: "923",
                lineID: lineID, lineName: nil, directionCode: VRRParser.directionCode(fromLineID: lineID),
                destination: destination, origin: nil, mode: .bus, plannedTime: .now, estimatedTime: nil,
                isRealtime: true, isCancelled: false, messages: [], tripCode: nil, numericStopID: nil,
                operatorName: nil, trainName: nil
            )
        }
        let favorite = FavoriteLine(departure: departure("dvg:21923: :R:j26", "Baerl Kirche"))
        XCTAssertTrue(favorite.matches(departure("dvg:21923: :R:j26", "Baerl Schule")))
        XCTAssertFalse(favorite.matches(departure("dvg:21923: :H:j26", "Sportpark")))
    }

    func testTripProgressInterpolatesVehicle() {
        let now = Date()
        let route = [
            JourneyStop(id: "0", stopID: "a", name: "A", coordinate: GeoPoint(latitude: 51.0, longitude: 7.0),
                        plannedDeparture: now.addingTimeInterval(-60), isCancelled: false),
            JourneyStop(id: "1", stopID: "b", name: "B", coordinate: GeoPoint(latitude: 51.1, longitude: 7.0),
                        plannedArrival: now.addingTimeInterval(60), isCancelled: false)
        ]
        let progress = TripProgress.compute(route: route, at: now)
        XCTAssertEqual(progress.lastPassedIndex, 0)
        XCTAssertEqual(progress.nextIndex, 1)
        XCTAssertEqual(progress.segmentFraction, 0.5, accuracy: 0.01)
        XCTAssertEqual(progress.vehiclePosition?.latitude ?? 0, 51.05, accuracy: 0.001)
    }
}

private extension JourneyStop {
    init(id: String, stopID: String, name: String, coordinate: GeoPoint?,
         plannedArrival: Date? = nil, plannedDeparture: Date? = nil, isCancelled: Bool) {
        self.init(id: id, stopID: stopID, name: name, locality: nil, coordinate: coordinate, platformLabel: nil,
                  plannedArrival: plannedArrival, estimatedArrival: nil, plannedDeparture: plannedDeparture,
                  estimatedDeparture: nil, isCancelled: isCancelled)
    }
}
