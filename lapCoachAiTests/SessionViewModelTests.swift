//  SessionViewModelTests.swift
//  lapCoachAiTests
//
//  Verifies SessionViewModel mirrors RecordingCoordinator delegate callbacks
//  into its published UI surface. The coordinator is simulated by driving the
//  RecordingCoordinatorDelegate methods directly (the injection seam), so the
//  test needs no live GPS / motion / persistent store.

import Testing
import CoreLocation
@testable import lapCoachAi

@MainActor
@Suite struct SessionViewModelTests {

    @Test func lapCompletionUpdatesPublishedState() {
        let vm = SessionViewModel()
        #expect(vm.totalLaps == 0)
        #expect(vm.bestLapTime == 0)
        #expect(vm.lastLapTime == 0)

        vm.recordingDidCompleteLap(number: 1, lapTime: 45.2, best: 45.2, last: 45.2, total: 1)

        #expect(vm.totalLaps == 1)
        #expect(vm.bestLapTime == 45.2)
        #expect(vm.lastLapTime == 45.2)

        vm.recordingDidCompleteLap(number: 2, lapTime: 44.1, best: 44.1, last: 44.1, total: 2)

        #expect(vm.totalLaps == 2)
        #expect(vm.bestLapTime == 44.1)
        #expect(vm.lastLapTime == 44.1)
    }

    @Test func liveUpdateMirrorsAndComputesDelta() {
        let vm = SessionViewModel()
        vm.recordingDidCompleteLap(number: 1, lapTime: 44.0, best: 44.0, last: 44.0, total: 1)

        let coords = [
            CLLocationCoordinate2D(latitude: 24.9261, longitude: 67.0928),
            CLLocationCoordinate2D(latitude: 24.9262, longitude: 67.0929)
        ]
        let loc = CLLocation(latitude: 24.9262, longitude: 67.0929)

        vm.recordingLiveDidUpdate(lapTime: 45.0, speed: 30.5, location: loc, coordinates: coords)

        #expect(vm.currentLapTime == 45.0)
        #expect(vm.currentSpeed == 30.5)
        #expect(vm.lapCoordinates.count == 2)
        #expect(abs((vm.currentLocation?.coordinate.latitude ?? 0) - 24.9262) < 1e-6)
        #expect(abs(vm.deltaVsBest - 1.0) < 1e-4)   // 45.0 running vs 44.0 best
    }

    @Test func stateChangeAndErrorMirror() {
        let vm = SessionViewModel()

        #expect(vm.isRecording == false)
        vm.recordingStateDidChange(isRecording: true)
        #expect(vm.isRecording == true)
        vm.recordingStateDidChange(isRecording: false)
        #expect(vm.isRecording == false)

        vm.recordingDidError("GPS permission denied")
        #expect(vm.errorMessage == "GPS permission denied")

        vm.clearError()
        #expect(vm.errorMessage == nil)
    }

    @Test func deltaIsZeroWithoutBest() {
        let vm = SessionViewModel()
        vm.recordingLiveDidUpdate(lapTime: 12.5, speed: 10, location: nil, coordinates: [])
        #expect(vm.deltaVsBest == 0)
    }
}
