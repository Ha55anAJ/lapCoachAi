// RecordingUIHelpers.swift
// LapCoachAI - Pure, unit-testable helpers for the live recording screen.

import Foundation
import CoreLocation

/// Whether the live map should be dimmed / stop redrawing to shed GPU load.
/// Per the thermal policy (spec §8): dim at `.serious`, stay dimmed at `.critical`,
/// draw normally at `.nominal` / `.fair`. Recording itself is never shed here.
func shouldDimLiveMap(for state: ProcessInfo.ThermalState) -> Bool {
    switch state {
    case .serious, .critical:
        return true
    case .nominal, .fair:
        return false
    @unknown default:
        return false
    }
}

/// True only at .critical — surface a visible warning, not just map dimming.
func shouldWarnUser(for state: ProcessInfo.ThermalState) -> Bool { state == .critical }

/// The coordinate used to center a track's preview / start marker in the UI.
/// Derived from the seeded legacy start point (spec §5.1); nil until a track has one.
func displayCoordinate(for track: TrackModel) -> CLLocationCoordinate2D? {
    guard let lat = track.legacyStartLat, let lon = track.legacyStartLon else { return nil }
    return CLLocationCoordinate2D(latitude: lat, longitude: lon)
}
