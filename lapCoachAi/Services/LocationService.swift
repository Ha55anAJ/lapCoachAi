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
