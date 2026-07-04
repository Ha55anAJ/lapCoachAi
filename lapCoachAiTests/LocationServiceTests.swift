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
}
