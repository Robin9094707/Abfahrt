import XCTest
@testable import Abfahrt

final class TripPlanTests: XCTestCase {
    private let fixture = Data(#"""
    {"journeys":[{"interchanges":1,"legs":[
      {"duration":300,"distance":350,
       "origin":{"name":"Duisburg, Gallenkampstraße 10","type":"singlehouse","coord":[51.43,6.77],"departureTimePlanned":"2026-12-15T12:00:00Z"},
       "destination":{"name":"Duisburg Hbf","type":"platform","coord":[51.4304,6.7745],"parent":{"id":"de:05112:16032","name":"Duisburg Hbf","type":"stop"},"arrivalTimePlanned":"2026-12-15T12:05:00Z"},
       "transportation":{"product":{"class":100,"name":"footpath"}},
       "pathDescriptions":[{"turnDirection":"STRAIGHT","manoeuvre":"KEEP","name":"","distance":80,"fromCoordsIndex":0},
                           {"turnDirection":"LEFT","manoeuvre":"TURN","name":"Mercatorstraße","distance":120,"fromCoordsIndex":3},
                           {"turnDirection":"STRAIGHT","manoeuvre":"CONTINUE","name":"","distance":5,"fromCoordsIndex":5},
                           {"turnDirection":"STRAIGHT","manoeuvre":"CONTINUE","name":"Fußgängerampel","distance":10,"fromCoordsIndex":6},
                           {"turnDirection":"UNKNOWN","manoeuvre":"ENTER","name":"Einstieg Zug ICE 108","distance":0,"fromCoordsIndex":8}]},
      {"duration":1800,"isRealtimeControlled":true,
       "origin":{"name":"Duisburg Hbf","type":"platform","coord":[51.4304,6.7745],
                 "parent":{"id":"de:05112:16032","name":"Duisburg Hbf","type":"stop"},
                 "properties":{"platformName":"Gleis 12","plannedPlatformName":"Gleis 11","stopId":"20016032"},
                 "departureTimePlanned":"2026-12-15T12:10:00Z","departureTimeEstimated":"2026-12-15T12:13:00Z"},
       "destination":{"name":"Dortmund Hbf","type":"platform","coord":[51.5176,7.4594],
                 "parent":{"id":"de:05913:1","name":"Dortmund Hbf","type":"stop"},
                 "arrivalTimePlanned":"2026-12-15T12:40:00Z","arrivalTimeEstimated":"2026-12-15T12:44:00Z"},
       "transportation":{"id":"ddb:90E10: :H:j26","name":"ICE 108 InterCityExpress","number":"108",
                 "product":{"class":16,"name":"Zug"},"destination":{"name":"Hamburg-Altona"},
                 "properties":{"tripCode":496,"trainType":"ICE"}},
       "coords":[[51.4304,6.7745],[51.5176,7.4594]]},
      {"duration":600,
       "origin":{"name":"Dortmund Hbf","type":"platform","parent":{"id":"de:05913:1","name":"Dortmund Hbf","type":"stop"},
                 "properties":{"platformName":"U-Bahn Gleis 2"},"departureTimePlanned":"2026-12-15T12:46:00Z"},
       "destination":{"name":"Westfalenhallen","type":"stop","id":"de:05913:384","arrivalTimePlanned":"2026-12-15T12:56:00Z"},
       "transportation":{"id":"dsw:45045: :H:j26","name":"U-Bahn U45","number":"U45","product":{"class":2,"name":"U-Bahn"},
                 "destination":{"name":"Westfalenhallen"}}}
    ]}]}
    """#.utf8)

    func testJourneyParsesLegsPlatformsAndRealtime() throws {
        let journeys = try VRRParser.journeys(from: fixture)
        XCTAssertEqual(journeys.count, 1)
        let journey = journeys[0]
        XCTAssertEqual(journey.legs.count, 3)
        XCTAssertTrue(journey.legs[0].isWalk)
        XCTAssertEqual(journey.legs[0].instructions.map(\.text), ["Losgehen", "Links abbiegen auf Mercatorstraße", "Über die Ampel gehen"])
        XCTAssertEqual(journey.legs[0].instructions.map(\.pathIndex), [0, 3, 6])

        let ice = journey.legs[1]
        XCTAssertFalse(ice.isWalk)
        XCTAssertEqual(ice.displayLine, "ICE 108")
        XCTAssertEqual(ice.origin.platform, "12")
        XCTAssertTrue(ice.origin.hasPlatformChange)
        XCTAssertEqual(ice.origin.delayMinutes, 3)
        XCTAssertEqual(ice.origin.stopID, "de:05112:16032")
        XCTAssertTrue(ice.isRealtime)
        XCTAssertEqual(ice.path.count, 2)
        XCTAssertEqual(journey.legs[2].origin.platform, "2")
        XCTAssertEqual(journey.transitLegs.count, 2)
    }

    func testTransferBufferUsesLiveTimes() throws {
        let journey = try XCTUnwrap(VRRParser.journeys(from: fixture).first)
        let transfers = journey.transfers
        XCTAssertEqual(transfers.count, 1)
        // Ankunft 12:44 (live), Abfahrt 12:46 → 2 Minuten.
        XCTAssertEqual(transfers[0].bufferMinutes, 2)
        XCTAssertFalse(transfers[0].isBroken)
        XCTAssertFalse(journey.hasBrokenConnection)

        var late = journey
        late.legs[1].destination.estimated = late.legs[1].destination.planned?.addingTimeInterval(8 * 60)
        XCTAssertTrue(late.transfers[0].isBroken)
        XCTAssertTrue(late.hasBrokenConnection)
    }

    func testOptionsExcludeModesAndFilterICE() throws {
        var options = TripOptions()
        XCTAssertNil(options.requestParameters["excludedMeans"])
        options.excluded = [.bus, .ice]
        let parameters = options.requestParameters
        XCTAssertEqual(parameters["exclMOT_5"], "1")
        XCTAssertEqual(parameters["exclMOT_6"], "1")
        XCTAssertNil(parameters["exclMOT_16"], "Nur ICE aus: Fernverkehr wird lokal gefiltert")
        let journey = try XCTUnwrap(VRRParser.journeys(from: fixture).first)
        XCTAssertFalse(options.allows(journey))
        options.excluded = [.intercity]
        XCTAssertTrue(options.allows(journey))
        options.excluded = [.ice, .intercity]
        XCTAssertEqual(options.requestParameters["exclMOT_16"], "1")
    }

    func testPlacesAndPlatformNames() {
        XCTAssertEqual(VRRParser.shortPlatform("U-Bahn Gleis 2"), "2")
        XCTAssertEqual(VRRParser.shortPlatform("Bstg. 3"), "3")
        XCTAssertEqual(VRRParser.shortPlatform("7"), "7")
        let place = Place.coordinate(GeoPoint(latitude: 51.45, longitude: 7.01), name: "Rüttenscheider Str. 100")
        XCTAssertEqual(place.requestParameters("destination", currentLocation: nil)?["type_destination"], "coord")
        XCTAssertNil(Place.currentLocation.requestParameters("origin", currentLocation: nil))
        let data = Data(#"""
        {"locations":[{"id":"x","name":"Essen, Rüttenscheider Str. 100","disassembledName":"Rüttenscheider Str. 100","type":"singlehouse","coord":[51.43,7.0],"parent":{"name":"Essen"}}]}
        """#.utf8)
        let places = VRRParser.places(from: data, limit: 5)
        XCTAssertEqual(places.first?.name, "Rüttenscheider Str. 100")
        XCTAssertEqual(places.first?.subtitle, "Essen")
        XCTAssertEqual(places.first?.kind, .address)
    }
}

extension TripPlanTests {
    func testRecommendationBalancesRiskAndArrival() throws {
        let safe = try XCTUnwrap(VRRParser.journeys(from: fixture).first)
        let now = try XCTUnwrap(safe.departure)
        var tight = safe
        tight.id = "tight"
        tight.legs[2].origin.estimated = tight.legs[2].origin.planned?.addingTimeInterval(-60)
        tight.legs[2].destination.estimated = tight.legs[2].destination.planned?.addingTimeInterval(-60)
        XCTAssertEqual(Journey.recommended(in: [tight, safe], options: TripOptions(), now: now)?.id, safe.id)
        tight.legs[2].isCancelled = true
        XCTAssertNil(Journey.recommended(in: [tight], options: TripOptions(), now: now))
        XCTAssertNil(Journey.recommended(in: [safe], options: TripOptions(), now: now.addingTimeInterval(120)))
        XCTAssertNil(Journey.recommended(in: [safe], options: TripOptions(), now: now, arriveBy: now))
    }

    func testEarlyExitPreservesBoardingAndTrimsGeometry() throws {
        var journey = try XCTUnwrap(VRRParser.journeys(from: fixture).first)
        let now = try XCTUnwrap(journey.legs[1].departure)
        let path = RoutePath(journey.legs[1].path)
        var stops: [JourneyStop] = []
        for i in 0...3 {
            let point = path.point(at: path.length * Double(i) / 3.0)
            let time = now.addingTimeInterval(Double(i) * 600)
            stops.append(JourneyStop(id: String(i), stopID: "de:05112:\(i)", name: "Halt \(i)",
                        coordinate: point, plannedArrival: time, isCancelled: i == 1))
        }
        journey.legs[1].stops = stops
        let session = NavigationSession(journey: journey, origin: .currentLocation, destination: .currentLocation,
                                        options: TripOptions(), startedAt: now, legIndex: 1, boardedLeg: 1)
        let exits = DiversionStart.exits(session: session, next: 1, eta: nil, now: now)
        XCTAssertEqual(exits.count, 2)
        let exit = try XCTUnwrap(exits.last)
        XCTAssertEqual(exit.place.name, "Halt 2")
        XCTAssertEqual(exit.time, now.addingTimeInterval(1320))
        let ride = try XCTUnwrap(exit.prefix.last)
        XCTAssertEqual(ride.stops.count, 3)
        XCTAssertLessThan(RoutePath(ride.path).length, path.length)
        XCTAssertEqual(ride.tripCode, journey.legs[1].tripCode)
        XCTAssertEqual(DiversionStart.exits(session: session, next: 3, eta: nil, now: now).count, 1)
        var onward = Journey(id: "new", legs: [journey.legs[2]], interchanges: 0)
        XCTAssertEqual(exit.merge(onward, session: session)?.legs[1].destination.name, "Halt 2")
        onward.legs[0].origin.estimated = exit.time.addingTimeInterval(-60)
        XCTAssertNil(exit.merge(onward, session: session))
        onward.legs[0].origin.estimated = nil
        onward.legs[0].isCancelled = true
        XCTAssertNil(exit.merge(onward, session: session))
    }
}
