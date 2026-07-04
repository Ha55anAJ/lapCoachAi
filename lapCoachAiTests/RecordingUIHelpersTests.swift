// RecordingUIHelpersTests.swift
// LapCoachAI - Unit tests for the pure live-recording UI helpers
// (thermal-based map dimming + track display coordinate derivation).

import Testing
import Foundation
import CoreLocation
@testable import lapCoachAi

@Suite struct RecordingUIHelpersTests {

    @Test func dimsLiveMapAtSeriousAndCritical() {
        #expect(shouldDimLiveMap(for: .serious) == true)
        #expect(shouldDimLiveMap(for: .critical) == true)
    }

    @Test func keepsLiveMapAtNominalAndFair() {
        #expect(shouldDimLiveMap(for: .nominal) == false)
        #expect(shouldDimLiveMap(for: .fair) == false)
    }

    @Test func warnsOnlyAtCritical() {
        #expect(shouldWarnUser(for: .critical) == true)
        #expect(shouldWarnUser(for: .serious) == false)
        #expect(shouldWarnUser(for: .fair) == false)
        #expect(shouldWarnUser(for: .nominal) == false)
    }

    @MainActor
    @Test func displayCoordinateUsesLegacyStartPoint() throws {
        let track = TrackModel(name: "ProKart Karachi",
                               legacyStartLat: 24.926100,
                               legacyStartLon: 67.092800)
        let coordinate = try #require(displayCoordinate(for: track))
        #expect(abs(coordinate.latitude - 24.926100) < 1e-9)
        #expect(abs(coordinate.longitude - 67.092800) < 1e-9)
    }

    @MainActor
    @Test func displayCoordinateIsNilWithoutLegacyStartPoint() {
        let track = TrackModel(name: "Uncalibrated",
                               legacyStartLat: nil,
                               legacyStartLon: nil)
        #expect(displayCoordinate(for: track) == nil)
    }
}
