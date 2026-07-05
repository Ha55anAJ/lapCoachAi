// SessionVideoRecorder.swift
// LapCoachAI (SP5) — optional phone capture alongside recording, fully isolated so a camera error can
// never crash a telemetry run. Offset from the start systemUptime vs the session anchorUptime (the manual
// align covers residual latency; sub-frame PTS precision is a refinement). Spec §5.3.

import Foundation
import AVFoundation

@MainActor
final class SessionVideoRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "video.capture")
    private(set) var relativePath: String?
    private(set) var startUptime: Double?
    /// Called on finish with the copied file name + the start systemUptime (caller computes the offset).
    var onFinish: ((_ relativePath: String, _ startUptime: Double) -> Void)?

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            if let cam = AVCaptureDevice.default(for: .video),
               let input = try? AVCaptureDeviceInput(device: cam), self.session.canAddInput(input) {
                self.session.addInput(input)
            }
            if self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
            self.session.commitConfiguration()
            self.session.startRunning()
            let name = "\(UUID().uuidString).mov"
            let url = VideoLibrary.videosDir().appendingPathComponent(name)
            Task { @MainActor in
                self.relativePath = name
                self.startUptime = ProcessInfo.processInfo.systemUptime
                self.output.startRecording(to: url, recordingDelegate: self)
            }
        }
    }

    func stop() { if output.isRecording { output.stopRecording() } }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in
            self.session.stopRunning()
            if error == nil, let name = self.relativePath, let up = self.startUptime {
                self.onFinish?(name, up)
            }
        }
    }
}
