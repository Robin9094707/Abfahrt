import XCTest
@testable import Abfahrt

final class PlatformLocatorTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 12345)
    let origin = GeoPoint(latitude: 51.43, longitude: 6.77)

    private func offset(_ meters: Double) -> GeoPoint {
        GeoPoint(latitude: origin.latitude, longitude: origin.longitude + meters / 69400)
    }

    private func samples(_ point: GeoPoint, accuracy: Double = 3) -> [PlatformLocator.Sample] {
        [2.0, 0.0].map { .init(point: point, accuracy: accuracy, date: now.addingTimeInterval(-$0)) }
    }

    func testAlongLongPlatformAndAcrossParallelTracks() throws {
        let layout = StationLayout(edges: [0.0, 10.0].enumerated().map { index, meters in
            let start = offset(meters)
            return StationLayout.Edge(track: String(index + 1), points: [start,
                GeoPoint(latitude: start.latitude + 0.004, longitude: start.longitude)])
        }, signs: [])
        let point = GeoPoint(latitude: origin.latitude + 0.003, longitude: origin.longitude)
        let match = try XCTUnwrap(PlatformLocator.locate(samples: samples(point), departures: [],
                                                         layout: layout, personal: [], now: now))
        XCTAssertEqual(match.label, "1")
        XCTAssertTrue(match.isConfident)
        let middle = try XCTUnwrap(PlatformLocator.locate(samples: samples(offset(5)), departures: [],
                                                          layout: layout, personal: [], now: now))
        XCTAssertNotNil(middle.alternative)
        XCTAssertFalse(middle.isConfident)
        XCTAssertNil(PlatformLocator.locate(samples: samples(point), departures: [], layout: layout,
                                             personal: [], now: now.addingTimeInterval(30)))
        XCTAssertNil(PlatformLocator.locate(samples: samples(point, accuracy: 80), departures: [],
                                             layout: layout, personal: [], now: now))
    }

    func testSectionsRequireNearbyUnambiguousMarkers() {
        let signs = [SectionSign(track: "2", section: "A", point: origin),
                     SectionSign(track: "2", section: "B", point: offset(30))]
        func section(_ x: Double) -> String? {
            PlatformLocator.locate(samples: samples(offset(x)), departures: [], layout: nil,
                                   personal: signs, now: now)?.section
        }
        XCTAssertEqual(section(1), "A")
        XCTAssertNil(section(15))
        XCTAssertEqual(section(29), "B")
        XCTAssertNil(section(70))
        XCTAssertEqual(PlatformLocator.label("12 A-C", rail: true), "12")
        XCTAssertEqual(PlatformLocator.label("12 A-C", rail: false), "12 A-C")
    }

    func testBluetoothRejectsWeakTransientAndUnrelatedSignals() {
        var signals = VehicleSignals()
        XCTAssertNil(VehicleSignals.candidate("AirPods 123"))
        XCTAssertNil(VehicleSignals.candidate("DVG"))
        signals.record("DVG BUS 002", rssi: -50, at: now)
        for t in [0.0, 2, 4, 6] {
            signals.record("DVG-Bus-1234", rssi: -60, at: now.addingTimeInterval(t))
            signals.record("DVG BUS 321", rssi: -91, at: now.addingTimeInterval(t))
        }
        XCTAssertEqual(signals.results(at: now.addingTimeInterval(6)), ["DVG BUS 1234"])
        XCTAssertTrue(signals.results(at: now.addingTimeInterval(15)).isEmpty)
    }
}
