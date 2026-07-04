//
//  LocationService.swift
//  lapCoachAi
//
//  Sole owner of the app's CLLocationManager. See design spec §7.
//

import Foundation
import CoreLocation

/// Pure, unit-testable check: does this Info.plist enable the *location* background
/// mode? iOS requires the exact lowercase string "location"; the capitalized
/// "Location" (the shipped bug, spec §3.7) is silently ignored, so the match is
/// case-sensitive. Setting `allowsBackgroundLocationUpdates = true` without this
/// entry throws `NSInvalidArgumentException`, so `start(clock:)` guards on it.
func bundleHasLocationBackgroundMode(_ plist: [String: Any]) -> Bool {
    guard let modes = plist["UIBackgroundModes"] as? [String] else { return false }
    return modes.contains("location")
}

/// Pure, unit-testable mapping from a `CLLocation` onto a session-timed `GPSSample`.
/// `arrivalUptime` (= `ProcessInfo.processInfo.systemUptime`) and `wallNow`
/// (= `Date().timeIntervalSince1970`) are sampled by the delegate the instant the
/// fix arrives and injected here so the session-time math (spec §6.2) is
/// deterministic under test. Every field is copied verbatim — the blob keeps all
/// fixes with their accuracy so downstream can re-filter (spec §5.2).
func makeGPSSample(from location: CLLocation,
                   clock: ClockSync,
                   arrivalUptime: Double,
                   wallNow: Double) -> GPSSample {
    let fixAge = wallNow - location.timestamp.timeIntervalSince1970
    let t = clock.sessionTimeForGPS(arrivalUptime: arrivalUptime, fixAge: fixAge)
    return GPSSample(
        t: t,
        latitude: location.coordinate.latitude,
        longitude: location.coordinate.longitude,
        altitude: location.altitude,
        speed: location.speed,
        speedAccuracy: location.speedAccuracy,
        course: location.course,
        courseAccuracy: location.courseAccuracy,
        horizontalAccuracy: location.horizontalAccuracy,
        verticalAccuracy: location.verticalAccuracy
    )
}
