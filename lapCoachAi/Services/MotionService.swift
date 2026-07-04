//
//  MotionService.swift
//  lapCoachAi
//
//  100 Hz CoreMotion DeviceMotion capture. See design spec §6.3.
//

import Foundation
import CoreMotion
import UIKit

/// Near-sensor-limit threshold in g. iPhone accelerometers saturate around ±8 g; a
/// `userAcceleration` axis at/above this is counted as clipped so downstream can
/// distrust that window (spec §6.3 quality metrics).
let motionClipThresholdG: Float = 7.5

/// Pure, unit-testable quality math for one motion batch. `vibrationRMS` is the RMS
/// of the DC-removed `userAccel` magnitude — an AC/vibration-energy proxy for mount
/// quality (spec §5.2 quality record): a steady signal yields ~0, a vibrating one
/// grows with amplitude. `clipCount` is the number of samples with any axis at/above
/// the sensor limit. `t` is the batch's first sample time (the record's `firstT`).
func computeQuality(samples: [MotionSample], backgrounded: Bool, thermal: UInt8) -> QualityRecord {
    guard !samples.isEmpty else {
        return QualityRecord(t: 0, vibrationRMS: 0, clipCount: 0,
                             backgrounded: backgrounded, thermalState: thermal)
    }

    let magnitudes: [Float] = samples.map { sample in
        let v = sample.userAccel
        return (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
    }
    let mean = magnitudes.reduce(0, +) / Float(magnitudes.count)
    let sumSquares = magnitudes.reduce(Float(0)) { acc, m in
        let d = m - mean
        return acc + d * d
    }
    let vibrationRMS = (sumSquares / Float(magnitudes.count)).squareRoot()

    var clips = 0
    for sample in samples {
        let v = sample.userAccel
        if abs(v.x) >= motionClipThresholdG
            || abs(v.y) >= motionClipThresholdG
            || abs(v.z) >= motionClipThresholdG {
            clips += 1
        }
    }

    return QualityRecord(
        t: samples[0].t,
        vibrationRMS: vibrationRMS,
        clipCount: UInt16(clamping: clips),
        backgrounded: backgrounded,
        thermalState: thermal
    )
}

/// Runs `CMMotionManager` DeviceMotion at 100 Hz on a dedicated serial queue (never
/// main), buffering samples and emitting ~1 Hz batches each with one quality record.
/// Stores raw device-frame values under reference frame `.xArbitraryZVertical` (no
/// magnetometer); orientation is resolved offline (spec §6.3). No 2nd IMU is in
/// scope, so this is a concrete class, not a protocol. `onBatch` fires on the motion
/// queue — the coordinator forwards to the writer actor and hops to main for the UI.
final class MotionService {
    var onBatch: (([MotionSample], QualityRecord) -> Void)?

    private let motionManager = CMMotionManager()
    private let queue: OperationQueue
    private var clock: ClockSync?
    private var buffer: [MotionSample] = []
    private var lastFlushT: SessionTime = 0
    private let flushInterval: SessionTime = 1.0

    private let backgroundLock = NSLock()
    private var backgroundedFlag = false
    private var lifecycleObservers: [NSObjectProtocol] = []

    init() {
        queue = OperationQueue()
        queue.name = "MesanTechnologies.lapCoachAi.motion"
        queue.maxConcurrentOperationCount = 1   // serial; never main
        queue.qualityOfService = .userInitiated
        motionManager.deviceMotionUpdateInterval = 0.01   // 100 Hz

        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.setBackgrounded(true) })
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.setBackgrounded(false) })
    }

    deinit {
        let center = NotificationCenter.default
        for observer in lifecycleObservers { center.removeObserver(observer) }
    }

    var isAvailable: Bool { motionManager.isDeviceMotionAvailable }

    func start(clock: ClockSync) {
        guard motionManager.isDeviceMotionAvailable else {
            print("[MotionService] DeviceMotion unavailable; recording GPS-only.")
            return
        }
        // Confine the session-state reset to the same serial queue that the motion
        // handler and stop()'s tail-flush run on. This serializes it after any
        // still-pending tail-flush from a rapid prior stop() (pause/resume), so that
        // flush can't clobber this session's fresh buffer/clock after the fact.
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.clock = clock
            self.buffer.removeAll(keepingCapacity: true)
            self.lastFlushT = 0
        }
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                print("[MotionService] Motion error: \(error.localizedDescription)")
                return
            }
            guard let motion, let clock = self.clock else { return }
            // CMDeviceMotion.timestamp is uptime-domain (spec §6.2).
            let t = clock.sessionTimeForMotion(motionTimestamp: motion.timestamp)
            let sample = MotionSample(
                t: t,
                userAccel: SIMD3<Float>(Float(motion.userAcceleration.x),
                                        Float(motion.userAcceleration.y),
                                        Float(motion.userAcceleration.z)),
                rotationRate: SIMD3<Float>(Float(motion.rotationRate.x),
                                           Float(motion.rotationRate.y),
                                           Float(motion.rotationRate.z)),
                attitude: SIMD4<Float>(Float(motion.attitude.quaternion.w),
                                       Float(motion.attitude.quaternion.x),
                                       Float(motion.attitude.quaternion.y),
                                       Float(motion.attitude.quaternion.z))
            )
            self.buffer.append(sample)
            if t - self.lastFlushT >= self.flushInterval {
                self.flush(currentT: t)
            }
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        // Flush the tail on the same serial queue so it can't race an in-flight update.
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.flush(currentT: self.buffer.last?.t ?? self.lastFlushT)
            self.clock = nil
        }
    }

    private func flush(currentT: SessionTime) {
        guard !buffer.isEmpty else { return }
        let batch = buffer
        buffer.removeAll(keepingCapacity: true)
        lastFlushT = currentT
        let quality = computeQuality(
            samples: batch,
            backgrounded: currentBackgrounded(),
            thermal: UInt8(clamping: ProcessInfo.processInfo.thermalState.rawValue)
        )
        onBatch?(batch, quality)
    }

    private func setBackgrounded(_ value: Bool) {
        backgroundLock.lock()
        backgroundedFlag = value
        backgroundLock.unlock()
    }

    private func currentBackgrounded() -> Bool {
        backgroundLock.lock()
        defer { backgroundLock.unlock() }
        return backgroundedFlag
    }
}
