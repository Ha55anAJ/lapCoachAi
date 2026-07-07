// LapPhraseBuilderTests.swift
// LapCoachAI — voice lap coach phrase construction (pure).

import Testing
import Foundation
@testable import lapCoachAi

struct LapPhraseBuilderTests {
    @Test func firstLapHasNoDelta() {
        #expect(LapPhraseBuilder.phrase(number: 1, lapTime: 41.8, previousBest: 0)
                == "Lap 1. 41.8 seconds.")
    }

    @Test func newBestIsCelebrated() {
        #expect(LapPhraseBuilder.phrase(number: 3, lapTime: 41.2, previousBest: 41.8)
                == "Lap 3. 41.2 seconds. New best!")
    }

    @Test func slowerLapSpeaksTenths() {
        #expect(LapPhraseBuilder.phrase(number: 2, lapTime: 42.2, previousBest: 41.8)
                == "Lap 2. 42.2 seconds. 4 tenths off your best.")
    }

    @Test func bigGapSpeaksSeconds() {
        #expect(LapPhraseBuilder.phrase(number: 2, lapTime: 43.9, previousBest: 41.8)
                == "Lap 2. 43.9 seconds. 2.1 seconds off your best.")
    }

    @Test func minuteLapsSpeakMinutes() {
        #expect(LapPhraseBuilder.spokenTime(95.32) == "1 minute 35.3")
    }
}
