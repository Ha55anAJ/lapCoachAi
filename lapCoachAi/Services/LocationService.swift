//
//  LocationService.swift
//  lapCoachAi
//
//  Sole owner of the app's CLLocationManager. See design spec §7.
//

import Foundation
import CoreLocation

/// Pure, unit-testable check: does this Info.plist enable the *location* background
/// mode? iOS requires the exact lowercase string "location"; the capitalized
/// "Location" (the shipped bug, spec §3.7) is silently ignored, so the match is
/// case-sensitive. Setting `allowsBackgroundLocationUpdates = true` without this
/// entry throws `NSInvalidArgumentException`, so `start(clock:)` guards on it.
func bundleHasLocationBackgroundMode(_ plist: [String: Any]) -> Bool {
    guard let modes = plist["UIBackgroundModes"] as? [String] else { return false }
    return modes.contains("location")
}

/// Pure, unit-testable mapping from a `CLLocation` onto a session-timed `GPSSample`.
/// `arrivalUptime` (= `ProcessInfo.processInfo.systemUptime`) and `wallNow`
/// (= `Date().timeIntervalSince1970`) are sampled by the delegate the instant the
/// fix arrives and injected here so the session-time math (spec §6.2) is
/// deterministic under test. Every field is copied verbatim — the blob keeps all
/// fixes with their accuracy so downstream can re-filter (spec §5.2).
func makeGPSSample(from location: CLLocation,
                   clock: ClockSync,
                   arrivalUptime: Double,
                   wallNow: Double) -> GPSSample {
    let fixAge = wallNow - location.timestamp.timeIntervalSince1970
    let t = clock.sessionTimeForGPS(arrivalUptime: arrivalUptime, fixAge: fixAge)
    return GPSSample(
        t: t,
        latitude: location.coordinate.latitude,
        longitude: location.coordinate.longitude,
        altitude: location.altitude,
        speed: location.speed,
        speedAccuracy: location.speedAccuracy,
        course: location.course,
        courseAccuracy: location.courseAccuracy,
        horizontalAccuracy: location.horizontalAccuracy,
        verticalAccuracy: location.verticalAccuracy
    )
}

/// The recording foundation's location-source seam (spec §2.1 assumption 3). A BLE
/// GPS could conform later with no schema change; only `LocationService` is built now.
protocol LocationSampleSource: AnyObject {
    var onSample: ((GPSSample) -> Void)? { get set }
    var onEvent: ((TelemetryEventKind) -> Void)? { get set }   // gpsGap / stationary (derived by the coordinator)
    var onError: ((String) -> Void)? { get set }
    func start(clock: ClockSync)
    func stop()
    func requestAuthorization()
    var authorizationStatus: CLAuthorizationStatus { get }
}

/// Sole owner of the app's `CLLocationManager`, configured per spec §7 for karting:
/// best-for-navigation accuracy, no distance filter, automotive activity type,
/// Iterates *every* fix in `didUpdateLocations` (background delivery batches them)
/// and emits each as a session-timed `GPSSample`. Not `@MainActor`: created on the
/// main thread (coordinator init), so the delegate callbacks arrive on the main run
/// loop; the coordinator's closures forward to the writer actor / hop as needed.
final class LocationService: NSObject, LocationSampleSource, CLLocationManagerDelegate {
    var onSample: ((GPSSample) -> Void)?
    var onEvent: ((TelemetryEventKind) -> Void)?
    var onError: ((String) -> Void)?

    private let manager = CLLocationManager()
    private var clock: ClockSync?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
    }

    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    func requestAuthorization() {
        // When-in-use is sufficient with the corrected `location` background mode (spec §7).
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    func start(clock: ClockSync) {
        self.clock = clock
        // Enable background updates ONLY after asserting the plist declares the
        // "location" mode; otherwise iOS throws NSInvalidArgumentException (spec §7).
        if bundleHasLocationBackgroundMode(Bundle.main.infoDictionary ?? [:]) {
            manager.allowsBackgroundLocationUpdates = true
        } else {
            manager.allowsBackgroundLocationUpdates = false
            print("[LocationService] UIBackgroundModes missing 'location'; background GPS disabled.")
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        clock = nil
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let clock else { return }
        // One arrival instant for the whole batch; each fix's own timestamp gives its
        // age. Reading only `locations.last` (the shipped bug, spec §3.8) would drop
        // the other batched background fixes.
        let arrivalUptime = ProcessInfo.processInfo.systemUptime
        let wallNow = Date().timeIntervalSince1970
        for location in locations {
            // Drop stale fixes (spec §7 age gate): a fix older than 1.5 s is unreliable.
            let fixAge = wallNow - location.timestamp.timeIntervalSince1970
            guard fixAge <= 1.5 else { continue }
            let sample = makeGPSSample(from: location, clock: clock,
                                       arrivalUptime: arrivalUptime, wallNow: wallNow)
            onSample?(sample)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onError?("GPS error: \(error.localizedDescription)")
    }
}
