// VideoSyncTests.swift
// LapCoachAI (SP5) — session↔video time mapping + offset estimators (spec §5.1).

import Testing
@testable import lapCoachAi

@Suite struct VideoSyncTests {
    @Test func mapsAndRoundTrips() {
        let v = VideoSync.videoTime(sessionTime: 10, offset: 5, duration: 60)
        #expect(v == 15)
        #expect(VideoSync.sessionTime(videoTime: 15, offset: 5) == 10)
    }
    @Test func outOfClipIsNil() {
        #expect(VideoSync.videoTime(sessionTime: 100, offset: 5, duration: 60) == nil)
        #expect(VideoSync.videoTime(sessionTime: -10, offset: 5, duration: 60) == nil)
    }
    @Test func captureOffsetNegatesFirstFrame() {
        let off = VideoSync.offsetFromCapture(firstFrameSessionTime: 2)
        #expect(off == -2)
        #expect(VideoSync.sessionTime(videoTime: 0, offset: off) == 2)
    }
    @Test func importEstimateFromEpochs() {
        #expect(VideoSync.estimateOffset(anchorWallEpoch: 1000, videoCreationEpoch: 997) == 3)
    }
    @Test func alignmentOffsetFromMatchedPair() {
        #expect(VideoSync.offsetFromAlignment(sessionTime: 8, videoTime: 12) == 4)
    }
}
