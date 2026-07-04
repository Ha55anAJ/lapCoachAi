// TrackStore.swift
// LapCoachAI - Track & start/finish gate storage: sample seeding, gate lookup, drive-through calibration.

import Foundation
import SwiftData

@MainActor
final class TrackStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: - Sample seeding

    private struct SampleSeed {
        let name: String
        let lat: Double
        let lon: Double
    }

    private static let sampleSeeds: [SampleSeed] = [
        SampleSeed(name: "ProKart Karachi", lat: 24.9261, lon: 67.0928),
        SampleSeed(name: "Dubai Kartdrome", lat: 25.0502, lon: 55.2416),
        SampleSeed(name: "Bahrain Karting Circuit", lat: 26.0325, lon: 50.5106),
        SampleSeed(name: "Test Track (Current Location)", lat: 37.3352, lon: -122.0096)
    ]

    /// Longitudinal half-extent (~10 m) of the provisional placeholder line; irrelevant while `needsCalibration == true`.
    private static let placeholderHalfWidthDegrees = 0.00009

    /// Seeds the four sample tracks with provisional, uncalibrated start/finish gates. No-op if any track already exists.
    func seedSampleTracksIfNeeded() {
        guard allTracks().isEmpty else { return }
        for seed in Self.sampleSeeds {
            let track = TrackModel(name: seed.name,
                                   legacyStartLat: seed.lat,
                                   legacyStartLon: seed.lon)
            let gate = TrackGate(kind: 0,
                                 orderIndex: 0,
                                 aLat: seed.lat,
                                 aLon: seed.lon - Self.placeholderHalfWidthDegrees,
                                 bLat: seed.lat,
                                 bLon: seed.lon + Self.placeholderHalfWidthDegrees,
                                 expectedBearing: 0,
                                 needsCalibration: true)
            track.gates.append(gate)   // cascade relationship inserts the gate with the track
            context.insert(track)
        }
        do { try context.save() } catch { print("TrackStore: seed save failed - \(error)") }
    }

    // MARK: - Queries

    func allTracks() -> [TrackModel] {
        (try? context.fetch(FetchDescriptor<TrackModel>())) ?? []
    }

    private func track(with id: UUID) -> TrackModel? {
        allTracks().first { $0.id == id }
    }

    /// The calibrated start/finish line, or `nil` while the gate still needs a clean drive-through.
    func startFinishGate(for trackId: UUID) -> GateLine? {
        guard let track = track(with: trackId),
              let gate = track.gates.first(where: { $0.kind == 0 }),
              gate.needsCalibration == false else { return nil }
        return GateLine(aLat: gate.aLat, aLon: gate.aLon,
                        bLat: gate.bLat, bLon: gate.bLon,
                        expectedBearing: gate.expectedBearing)
    }

    // MARK: - Calibration

    /// Writes the real start/finish line from a clean drive-through: a `width`-metre gate centred on the
    /// crossing point and perpendicular to `courseDegrees`, and clears the calibration flag.
    func calibrateStartFinish(trackId: UUID,
                              crossingLat: Double,
                              crossingLon: Double,
                              courseDegrees: Double,
                              width: Double) {
        guard let track = track(with: trackId),
              let gate = track.gates.first(where: { $0.kind == 0 }) else { return }
        let ends = Self.gateEndpoints(centerLat: crossingLat,
                                      centerLon: crossingLon,
                                      courseDegrees: courseDegrees,
                                      width: width)
        gate.aLat = ends.aLat
        gate.aLon = ends.aLon
        gate.bLat = ends.bLat
        gate.bLon = ends.bLon
        gate.expectedBearing = courseDegrees
        gate.needsCalibration = false
        do { try context.save() } catch { print("TrackStore: calibrate save failed - \(error)") }
    }

    /// Endpoints of a `width`-metre line centred on `(centerLat, centerLon)` and perpendicular to `courseDegrees`.
    /// Endpoint A lies at bearing `course + 90°`, B at `course − 90°`, each `width/2` metres from the centre,
    /// using the local equirectangular projection of §6.1 (east = R·cosφ·Δλ, north = R·Δφ).
    private static func gateEndpoints(centerLat: Double,
                                      centerLon: Double,
                                      courseDegrees: Double,
                                      width: Double) -> (aLat: Double, aLon: Double, bLat: Double, bLon: Double) {
        let earthRadius = 6_378_137.0
        let halfWidth = width / 2.0
        let cosLat = cos(centerLat * .pi / 180.0)

        func destination(bearingDegrees: Double) -> (lat: Double, lon: Double) {
            let bearingRad = bearingDegrees * .pi / 180.0
            let dEast = halfWidth * sin(bearingRad)
            let dNorth = halfWidth * cos(bearingRad)
            let dLat = (dNorth / earthRadius) * 180.0 / .pi
            let dLon = (dEast / (earthRadius * cosLat)) * 180.0 / .pi
            return (centerLat + dLat, centerLon + dLon)
        }

        let a = destination(bearingDegrees: courseDegrees + 90.0)
        let b = destination(bearingDegrees: courseDegrees - 90.0)
        return (a.lat, a.lon, b.lat, b.lon)
    }
}
