// GPXBuilderTests.swift
// LapCoachAI — GPX 1.1 export document construction (pure).

import Testing
import Foundation
@testable import lapCoachAi

struct GPXBuilderTests {
    private func sample(t: Double, lat: Double, lon: Double, hAcc: Double = 5) -> GPSSample {
        GPSSample(t: t, latitude: lat, longitude: lon, altitude: 12, speed: 10, speedAccuracy: 1,
                  course: 90, courseAccuracy: 5, horizontalAccuracy: hAcc, verticalAccuracy: 8)
    }

    @Test func buildsTrackpointsWithAbsoluteTime() {
        let gpx = GPXBuilder.document(trackName: "Karachi loop",
                                      samples: [sample(t: 0, lat: 24.86, lon: 67.01),
                                                sample(t: 1, lat: 24.861, lon: 67.011)],
                                      anchorWallEpoch: 1_750_000_000)
        #expect(gpx.contains(#"<gpx version="1.1""#))
        #expect(gpx.contains("<name>Karachi loop</name>"))
        #expect(gpx.contains(#"lat="24.86""#))
        #expect(gpx.contains(#"lon="67.011""#))
        #expect(gpx.contains("<time>"))       // absolute ISO8601 timestamps present
        #expect(gpx.components(separatedBy: "<trkpt").count - 1 == 2)
    }

    @Test func skipsInvalidFixesAndEscapesName() {
        let gpx = GPXBuilder.document(trackName: "A & B <loop>",
                                      samples: [sample(t: 0, lat: 1, lon: 2, hAcc: -1),
                                                sample(t: 1, lat: 3, lon: 4)],
                                      anchorWallEpoch: 0)
        #expect(gpx.components(separatedBy: "<trkpt").count - 1 == 1)
        #expect(gpx.contains("A &amp; B &lt;loop&gt;"))
    }
}
