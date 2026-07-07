// CarPlaySceneDelegate.swift
// LapCoachAI — CarPlay lap timer (driving-task template app). Shows the live run on the car screen:
// speed, lap time, Δ best, laps — with a Start/Finish action. Drives the SAME shared SessionViewModel
// as the phone UI, so a run started on either surface is live on both.
//
// NOTE: CarPlay requires the com.apple.developer.carplay-driving-task entitlement, which Apple grants
// per-app (developer.apple.com/carplay). lapCoachAi/CarPlay.entitlements is applied to SIMULATOR builds
// only (see project build settings), so this is fully testable in Xcode's CarPlay simulator today and
// device builds stay signable until the entitlement is granted.

import Foundation
import CarPlay
import Combine

final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var template: CPInformationTemplate?
    private var ticker: AnyCancellable?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        let tpl = CPInformationTemplate(title: "LapCoach",
                                        layout: .twoColumn,
                                        items: items(),
                                        actions: actions())
        template = tpl
        interfaceController.setRootTemplate(tpl, animated: true, completion: nil)
        ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        ticker = nil
        template = nil
        self.interfaceController = nil
    }

    // MARK: - Live content

    private func refresh() {
        template?.items = items()
        template?.actions = actions()
    }

    private func items() -> [CPInformationItem] {
        let vm = SessionViewModel.shared
        guard vm.isRecording else {
            return [CPInformationItem(title: "Ready", detail: "Start a Free Ride — the start/finish line is set where you begin.")]
        }
        let speed = "\(Int((vm.currentSpeed * 3.6).rounded())) km/h"
        var out = [
            CPInformationItem(title: "Speed", detail: speed),
            CPInformationItem(title: vm.totalLaps > 0 ? "Lap \(vm.totalLaps + 1)" : "Out lap",
                              detail: vm.currentLapTime.formattedTime())
        ]
        if vm.bestLapTime > 0 {
            out.append(CPInformationItem(title: "Δ best", detail: String(format: "%+.1f s", vm.deltaVsBest)))
            out.append(CPInformationItem(title: "Best", detail: vm.bestLapTime.formattedTime()))
        }
        return out
    }

    private func actions() -> [CPTextButton] {
        let vm = SessionViewModel.shared
        if vm.isRecording {
            return [CPTextButton(title: "Finish & Save", textStyle: .confirm) { _ in
                Task { @MainActor in await SessionViewModel.shared.saveSession() }
            }]
        }
        return [CPTextButton(title: "Start Free Ride", textStyle: .normal) { _ in
            Task { @MainActor in
                let vm = SessionViewModel.shared
                vm.beginFreeRide()
                vm.requestLocationPermission()
                if let track = vm.selectedTrack { vm.startSession(for: track) }
            }
        }]
    }
}
