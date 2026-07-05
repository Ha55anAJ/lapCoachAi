// BrakingDetectorTests.swift
// LapCoachAI (SP3b) — deceleration-onset detection per corner (spec §5.3).

import Testing
@testable import lapCoachAi

@Suite struct BrakingDetectorTests {

    private func corner(apexS: Double) -> Corner {
        Corner(index: 0, side: .right, entryS: apexS - 30, apexS: apexS, exitS: apexS + 30,
               apexRadius: 40, minSpeed: 12, minSpeedS: apexS, radiusConfidence: .ok, resolution: .ok)
    }
    /// A dyn series on a 1 m grid: flat lonG=0 until `brakeStartS`, then a linear decel to `peak` at apex.
    private func series(apexS: Double, brakeStartS: Double, peak: Double) -> [DynSample] {
        (0...Int(apexS + 40)).map { si in
            let s = Double(si)
            var lon = 0.0
            if s >= brakeStartS && s <= apexS {
                lon = peak * (s - brakeStartS) / (apexS - brakeStartS)   // 0 → peak (peak negative)
            }
            return DynSample(t: s, s: s, lonG: lon, latG: 0, combinedG: abs(lon), vertG: 0, confidence: .ok)
        }
    }

    @Test func findsOnsetPeakAndDuration() {
        let c = corner(apexS: 200)
        let d = series(apexS: 200, brakeStartS: 150, peak: -0.8)
        let b = BrakingDetector.detect(dyn: d, corners: [c])[0]
        #expect(b != nil)
        #expect(abs(b!.onsetS - 150) < 8)         // onset near where braking began
        #expect(abs(b!.peakDecelG - (-0.8)) < 0.05)
        #expect(abs(b!.peakDecelS - 200) < 2)
        #expect(b!.brakeDurationS > 30)
    }

    @Test func constantSpeedKinkHasNoBraking() {
        let c = corner(apexS: 100)
        let flat = (0...140).map { DynSample(t: Double($0), s: Double($0), lonG: 0, latG: -0.3,
                                             combinedG: 0.3, vertG: 0, confidence: .ok) }
        #expect(BrakingDetector.detect(dyn: flat, corners: [c])[0] == nil)
    }

    @Test func briefThrottleBlipDoesNotSplitTheBrake() {
        let c = corner(apexS: 200)
        var d = series(apexS: 200, brakeStartS: 150, peak: -0.8)
        d[180].lonG = 0.05                         // a one-sample positive blip mid-brake
        let b = BrakingDetector.detect(dyn: d, corners: [c])[0]
        #expect(b != nil)
        #expect(abs(b!.onsetS - 150) < 8)          // onset unchanged; blip tolerated by hysteresis
    }
}
