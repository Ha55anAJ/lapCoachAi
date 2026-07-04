//
//  TrackStoreTests.swift
//  lapCoachAiTests
//
//  TrackStore: sample-track seeding (idempotent) and start/finish gate calibration geometry.

import Testing
import Foundation
import CoreLocation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("TrackStore", .serialized)   // each test builds its own SwiftData mainContext; serialize so the two
                                    // @MainActor tests don't interleave concurrent mainContext access (SwiftData SIGTRAPs).
struct TrackStoreTests {

    private func makeInMemoryStore() throws -> TrackStore {
        // Use the full app schema (all four @Models), matching the production container in
        // PersistenceController. A 2-model subset container (TrackModel + TrackGate only) traps
        // inside SwiftData on the first TrackModel fetch under this toolchain, so build the
        // container the same way production does.
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: config)
        // Use a fresh ModelContext (matches the working Task-2 pattern). Fetching from a
        // just-created in-memory container's `mainContext` traps inside SwiftData here.
        return TrackStore(context: ModelContext(container))
    }

    @Test("Seeding is idempotent and the start/finish gate stays hidden until calibrated")
    func seedingIsIdempotentAndGateHiddenUntilCalibrated() throws {
        let store = try makeInMemoryStore()

        store.seedSampleTracksIfNeeded()
        #expect(store.allTracks().count == 4)

        // Second call must not duplicate the seed rows.
        store.seedSampleTracksIfNeeded()
        let tracks = store.allTracks()
        #expect(tracks.count == 4)

        // Provisional gates are uncalibrated, so no GateLine is exposed yet.
        for track in tracks {
            #expect(store.startFinishGate(for: track.id) == nil)
        }

        // Legacy points survive on each row for later calibration/derivation.
        for track in tracks {
            #expect(track.legacyStartLat != nil)
            #expect(track.legacyStartLon != nil)
        }

        let names = Set(tracks.map(\.name))
        #expect(names.contains("ProKart Karachi"))
        #expect(names.contains("Dubai Kartdrome"))
        #expect(names.contains("Bahrain Karting Circuit"))
        #expect(names.contains("Test Track (Current Location)"))
    }

    @Test("Calibration writes a gate perpendicular to the course and centred on the crossing point")
    func calibrationProducesPerpendicularCentredGate() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)

        let crossingLat = 25.0502
        let crossingLon = 55.2416
        let course = 30.0   // degrees, direction of travel through the line
        let width = 20.0    // metres

        store.calibrateStartFinish(trackId: track.id,
                                   crossingLat: crossingLat, crossingLon: crossingLon,
                                   courseDegrees: course, width: width)

        // A calibrated gate is now exposed.
        let gate = try #require(store.startFinishGate(for: track.id))

        // expectedBearing is exactly the crossing course.
        #expect(abs(gate.expectedBearing - course) < 1e-9)

        // Centred: the midpoint of the two endpoints is the crossing point.
        #expect(abs((gate.aLat + gate.bLat) / 2 - crossingLat) < 1e-9)
        #expect(abs((gate.aLon + gate.bLon) / 2 - crossingLon) < 1e-9)

        // Correct physical width, measured on WGS-84 independently of the projection used to build the line.
        let a = CLLocation(latitude: gate.aLat, longitude: gate.aLon)
        let b = CLLocation(latitude: gate.bLat, longitude: gate.bLon)
        let centre = CLLocation(latitude: crossingLat, longitude: crossingLon)
        #expect(abs(a.distance(from: b) - width) < 0.5)
        #expect(abs(a.distance(from: centre) - width / 2) < 0.5)
        #expect(abs(b.distance(from: centre) - width / 2) < 0.5)

        // Perpendicular: the centre→A vector is orthogonal to the course direction (dot product ≈ 0).
        let east = (gate.aLon - crossingLon) * cos(crossingLat * .pi / 180)
        let north = gate.aLat - crossingLat
        let mag = (east * east + north * north).squareRoot()
        let courseEast = sin(course * .pi / 180)
        let courseNorth = cos(course * .pi / 180)
        let dot = (east / mag) * courseEast + (north / mag) * courseNorth
        #expect(abs(dot) < 0.01)   // within ~0.5° of perpendicular
    }
}
