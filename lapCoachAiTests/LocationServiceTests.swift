//
//  LocationServiceTests.swift
//  lapCoachAiTests
//

import Testing
import Foundation
import CoreLocation
@testable import lapCoachAi

@Suite struct LocationServiceTests {

    @Test func lowercaseLocationModeIsValid() {
        let plist: [String: Any] = ["UIBackgroundModes": ["location"]]
        #expect(bundleHasLocationBackgroundMode(plist) == true)
    }

    @Test func capitalizedLocationModeIsInvalid() {
        // The shipped bug (spec §3.7): iOS ignores the capitalized value entirely.
        let plist: [String: Any] = ["UIBackgroundModes": ["Location"]]
        #expect(bundleHasLocationBackgroundMode(plist) == false)
    }

    @Test func missingBackgroundModesKeyIsInvalid() {
        let plist: [String: Any] = [:]
        #expect(bundleHasLocationBackgroundMode(plist) == false)
    }

    @Test func emptyBackgroundModesIsInvalid() {
        let plist: [String: Any] = ["UIBackgroundModes": [String]()]
        #expect(bundleHasLocationBackgroundMode(plist) == false)
    }

    @Test func locationAlongsideOtherModesIsValid() {
        let plist: [String: Any] = ["UIBackgroundModes": ["audio", "location"]]
        #expect(bundleHasLocationBackgroundMode(plist) == true)
    }

    @Test func mapsCLLocationFieldsAndSessionTime() {
        // Anchor: uptime 100 s, wall 1_000_000 s.
        let clock = ClockSync(anchorWallEpoch: 1_000_000.0, anchorUptime: 100.0)
        let fixTimestamp = Date(timeIntervalSince1970: 1_000_000.0)
        let location = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 51.25, longitude: -1.5),
            altitude: 42.0,
            horizontalAccuracy: 5.0,
            verticalAccuracy: 8.0,
            course: 270.0,
            courseAccuracy: 3.0,
            speed: 28.5,
            speedAccuracy: 1.0,
            timestamp: fixTimestamp
        )
        // The fix arrives at uptime 150 s, 0.5 s of wall time after its timestamp.
        let sample = makeGPSSample(from: location, clock: clock,
                                   arrivalUptime: 150.0, wallNow: 1_000_000.5)
        // sessionT = (arrivalUptime − anchorUptime) − fixAge = (150 − 100) − 0.5 = 49.5
        #expect(sample.t == 49.5)
        #expect(sample.latitude == 51.25)
        #expect(sample.longitude == -1.5)
        #expect(sample.altitude == 42.0)
        #expect(sample.speed == 28.5)
        #expect(sample.speedAccuracy == 1.0)
        #expect(sample.course == 270.0)
        #expect(sample.courseAccuracy == 3.0)
        #expect(sample.horizontalAccuracy == 5.0)
        #expect(sample.verticalAccuracy == 8.0)
    }

    @MainActor
    @Test func dropsStaleFixesOlderThan1_5s() {
        let service = LocationService()
        service.start(clock: ClockSync(anchorWallEpoch: 0, anchorUptime: 0))
        var emitted: [GPSSample] = []
        service.onSample = { emitted.append($0) }

        let manager = CLLocationManager()
        let now = Date()
        let stale = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 1, longitude: 1),
            altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
            course: 0, courseAccuracy: 1, speed: 10, speedAccuracy: 1,
            timestamp: now.addingTimeInterval(-5))
        let fresh = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 2, longitude: 2),
            altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
            course: 0, courseAccuracy: 1, speed: 10, speedAccuracy: 1,
            timestamp: now)

        service.locationManager(manager, didUpdateLocations: [stale, fresh])
        #expect(emitted.count == 1)
        #expect(emitted.first?.latitude == 2)
    }
}
