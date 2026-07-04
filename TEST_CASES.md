# Test Cases Specification
**LapCoach AI - GPS Racing Performance Tracker**

**Document Version:** 1.0  
**Date:** November 2025  
**Status:** Final

---  

## 1. Introduction

### 1.1 Purpose
This document specifies the test cases for the LapCoach AI mobile application's Session Recording and GPS Tracking module. It provides detailed test procedures to verify functional requirements and acceptance criteria.

### 1.2 Scope
This specification covers:
- Session recording functionality
- GPS tracking and lap detection
- Real-time telemetry display
- Data persistence and retrieval
- User interface interactions

### 1.3 Document Conventions
- **TC-ID:** Test Case Identifier (Format: TC-XXX)
- **Priority:** Critical, High, Medium, Low
- **Type:** Functional, Integration, System

---

## 2. Test Environment

### 2.1 Hardware Requirements
- iPhone 12 or later (iOS 16.0+)
- Active GPS capability
- Minimum 4GB RAM
- Stable cellular/WiFi connection

### 2.2 Software Requirements
- iOS 16.0 or later
- Xcode 15.0+ (for development testing)
- SwiftData framework
- CoreLocation framework

### 2.3 Test Data
- Pre-configured tracks: ProKart Karachi, Dubai Kartdrome, Omni Karting Circuit
- Simulated GPS coordinates for automated testing
- Mock user accounts (authenticated and anonymous)

---

## 3. Test Cases

### 3.1 Session Initialization Tests

#### TC-001: Start Recording with Pre-configured Track
**Priority:** Critical  
**Type:** Functional  
**Related US:** US-2.1

**Preconditions:**
- User is authenticated
- Location permissions granted
- GPS signal available

**Test Steps:**
1. Navigate to Record Session tab
2. Select "ProKart Karachi" from track dropdown
3. Verify map displays track location with marker
4. Tap "Start Recording" button
5. Observe UI transitions to live telemetry view

**Expected Results:**
- ✓ Map centers on track coordinates (24.926100, 67.092800)
- ✓ Start/finish marker appears at correct location
- ✓ Recording button changes to "Stop Recording"
- ✓ Red "RECORDING" indicator pulses at top
- ✓ Current lap timer displays "00:00.0"
- ✓ Lap counter shows "Lap 1"
- ✓ GPS tracking begins (location updates received)

**Test Data:**
- Track: ProKart Karachi
- Expected Coordinates: 24.926100°N, 67.092800°E
- Geofence Radius: 15.0 meters

---

#### TC-002: Start Recording with Custom Start Line
**Priority:** High  
**Type:** Functional  
**Related US:** US-2.1

**Preconditions:**
- User is authenticated
- Location permissions granted
- Current GPS location available

**Test Steps:**
1. Navigate to Record Session tab
2. Tap "Use Current Location" button
3. Pan and zoom map to desired start line position
4. Tap-and-hold on map to place custom marker
5. Enter custom track name "Test Circuit A"
6. Tap "Start Recording" button

**Expected Results:**
- ✓ Map allows free panning and zooming
- ✓ Custom marker pins at tapped coordinate
- ✓ Marker displays with custom track name
- ✓ Recording starts with custom geofence
- ✓ Track name "Test Circuit A" appears in telemetry view
- ✓ Session data includes custom track metadata

**Test Data:**
- Custom Track Name: "Test Circuit A"
- Custom Coordinates: User-defined
- Default Geofence Radius: 10.0 meters

---

#### TC-003: GPS Permission Denied Handling
**Priority:** Critical  
**Type:** Functional  
**Related US:** US-2.1

**Preconditions:**
- User has denied location permissions
- App is freshly installed or permissions reset

**Test Steps:**
1. Open app for first time
2. Navigate to Record Session tab
3. Observe permission prompt
4. Select "Don't Allow" in system dialog
5. Observe app response

**Expected Results:**
- ✓ System permission dialog appears
- ✓ Alert displays: "Location access required for GPS tracking"
- ✓ "Open Settings" button shown
- ✓ Recording button remains disabled
- ✓ Map shows generic world view
- ✓ User can still browse tracks (read-only)

**Post-Test:**
- Enable permissions via Settings app
- Verify app detects permission change
- Confirm recording button becomes enabled

---

### 3.2 Lap Detection Tests

#### TC-004: Automatic Lap Completion Detection
**Priority:** Critical  
**Type:** Integration  
**Related US:** US-2.3

**Preconditions:**
- Recording session active
- User is at start/finish line
- At least one complete lap recorded

**Test Steps:**
1. Start recording session at ProKart Karachi
2. Move 20 meters away from start line (exit geofence)
3. Complete circuit and return to within 15m of start marker
4. Observe lap completion trigger
5. Repeat for 3 consecutive laps

**Expected Results:**
- ✓ First geofence entry triggers "Lap 1 Complete"
- ✓ Current lap timer resets to 00:00.0
- ✓ Lap counter increments to "Lap 2"
- ✓ Completed lap appears in session history
- ✓ Best lap indicator (crown) appears on fastest lap
- ✓ Average speed calculated correctly
- ✓ Max speed recorded for completed lap

**Test Data:**
- Geofence Radius: 15.0 meters
- Expected Lap Count: 3
- Distance Threshold: Must exit and re-enter geofence

**Formula Verification:**
```
Lap Time = (Lap End Timestamp - Lap Start Timestamp)
Average Speed = Total Distance / Lap Time
Max Speed = Highest recorded speed during lap
```

---

#### TC-005: False Positive Lap Prevention
**Priority:** High  
**Type:** Functional  
**Related US:** US-2.3

**Preconditions:**
- Recording session active
- User standing still at start line

**Test Steps:**
1. Start recording at start/finish line
2. Remain within geofence (no movement)
3. Wait 30 seconds
4. Walk 5 meters away (still inside geofence)
5. Return to exact start position

**Expected Results:**
- ✓ No lap completion triggered while inside geofence
- ✓ Lap counter remains at "Lap 1"
- ✓ No lap data added to session history
- ✓ Current lap timer continues counting
- ✓ Only increments when exiting AND re-entering geofence

**Edge Case:**
- Rapid entry/exit of geofence (GPS jitter) should not trigger multiple laps
- Debounce mechanism prevents false positives

---

### 3.3 Real-Time Telemetry Tests

#### TC-006: Live Speed Display Accuracy
**Priority:** High  
**Type:** Functional  
**Related US:** US-2.4

**Preconditions:**
- Recording session active
- GPS accuracy ≤ 10 meters
- Moving at constant speed

**Test Steps:**
1. Start recording session
2. Move at walking pace (~5 km/h)
3. Observe current speed display
4. Increase speed to running pace (~12 km/h)
5. Stop movement (0 km/h)
6. Compare displayed speed with GPS reported speed

**Expected Results:**
- ✓ Speed updates every 0.5 seconds or less
- ✓ Speed accuracy within ±2 km/h of GPS measurement
- ✓ Speed displays in km/h with one decimal place
- ✓ Speed reaches 0 km/h when stationary
- ✓ Max speed recorded correctly per lap
- ✓ Average speed calculated: Total Distance / Lap Time

**Test Data:**
- Walking Speed: 4-6 km/h
- Running Speed: 10-14 km/h
- Stationary: 0 km/h
- Acceptable Variance: ±2 km/h

---

#### TC-007: Delta vs Best Lap Indicator
**Priority:** Medium  
**Type:** Functional  
**Related US:** US-2.4

**Preconditions:**
- At least 2 complete laps recorded
- Best lap time established

**Test Steps:**
1. Complete first lap in 90 seconds (best lap)
2. Start second lap
3. Observe delta indicator at 45-second mark
4. Maintain slower pace than first lap
5. Observe delta color and value changes

**Expected Results:**
- ✓ Delta shows "+0.0" initially (green)
- ✓ Delta turns RED when behind best lap pace
- ✓ Delta value increases (e.g., "+2.3s")
- ✓ Down arrow (↓) indicates slower pace
- ✓ If faster than best: GREEN with up arrow (↑)
- ✓ Delta updates in real-time every second

**Test Data:**
- Best Lap: 90.0 seconds
- Current Lap (slower): 95.0 seconds → RED, +5.0s, ↓
- Current Lap (faster): 85.0 seconds → GREEN, -5.0s, ↑

---

#### TC-008: Live Mini-Map GPS Trace
**Priority:** Medium  
**Type:** Visual  
**Related US:** US-2.4

**Preconditions:**
- Recording session active
- Moving around track

**Test Steps:**
1. Start recording session
2. Move in a rectangular path
3. Observe mini-map in top-right corner
4. Complete one full lap
5. Zoom and pan mini-map manually

**Expected Results:**
- ✓ Cyan polyline appears showing GPS path
- ✓ Red marker shows current position
- ✓ Map auto-centers on user location
- ✓ Completed lap trace visible
- ✓ Start/finish marker displays correctly
- ✓ Smooth 60 FPS animation

**Visual Verification:**
- Path accuracy within 5-meter tolerance
- No significant GPS drift or jitter
- Polyline follows actual driven path

---

### 3.4 Session Stop & Save Tests

#### TC-009: Stop Recording with Save Confirmation
**Priority:** Critical  
**Type:** Functional  
**Related US:** US-2.2

**Preconditions:**
- Active recording session
- At least 1 complete lap
- Session duration > 10 seconds

**Test Steps:**
1. Tap "Stop Recording" button
2. Observe confirmation alert
3. Review session summary data
4. Tap "Save Session" button
5. Navigate to Home tab
6. Verify session appears in history

**Expected Results:**
- ✓ Alert displays: "End Session?"
- ✓ Summary shows: Total laps, best lap, total time
- ✓ Save button is enabled (green)
- ✓ Cancel button returns to recording
- ✓ Saved session appears in Home tab list
- ✓ Session data persists across app restarts (SwiftData)

**Data Verification:**
```swift
// Verify SwiftData persistence
let context = modelContext
let sessions = try? context.fetch(FetchDescriptor<Session>())
XCTAssertTrue(sessions?.contains(where: { $0.id == savedSessionId }))
```

---

#### TC-010: Cancel Session Without Saving
**Priority:** High  
**Type:** Functional  
**Related US:** US-2.2

**Preconditions:**
- Active recording session
- Multiple laps recorded

**Test Steps:**
1. Tap "Cancel" button during recording
2. Observe discard confirmation alert
3. Tap "Discard Session" button
4. Verify return to track selection screen
5. Check Home tab for session existence

**Expected Results:**
- ✓ Alert displays: "Discard this session?"
- ✓ Warning message about data loss
- ✓ "Discard" button is red (destructive)
- ✓ "Keep Recording" button returns to session
- ✓ Session data is NOT saved to database
- ✓ No session appears in Home tab history

**Rollback Verification:**
- Confirm no orphaned lap data exists
- Verify GPS tracking stops immediately
- Check memory cleanup (no leaks)

---

### 3.5 Data Persistence Tests

#### TC-011: Session Data Integrity After Save
**Priority:** Critical  
**Type:** Integration  
**Related US:** US-2.2, US-2.3

**Preconditions:**
- Completed recording session
- Session saved successfully

**Test Steps:**
1. Record 3-lap session at ProKart Karachi
2. Stop and save session
3. Force quit app
4. Relaunch app
5. Navigate to Home tab
6. Tap on saved session to view details

**Expected Results:**
- ✓ All 3 laps appear in session details
- ✓ Each lap has: time, max speed, avg speed
- ✓ Best lap highlighted with crown icon
- ✓ Track name matches: "ProKart Karachi"
- ✓ Session date/time correct
- ✓ GPS trace data preserved
- ✓ No data loss or corruption

**Data Fields to Verify:**
```swift
struct Session {
    var id: UUID
    var trackName: String
    var date: Date
    var laps: [Lap]
    var bestLapTime: TimeInterval
    var totalTime: TimeInterval
}

struct Lap {
    var number: Int
    var time: TimeInterval
    var maxSpeed: Double
    var avgSpeed: Double
    var coordinates: [CLLocationCoordinate2D]
}
```

---

### 3.6 Edge Case Tests

#### TC-012: Recording with Poor GPS Signal
**Priority:** High  
**Type:** Negative  
**Related US:** US-2.1, US-2.3

**Preconditions:**
- Indoors or under heavy tree cover
- GPS accuracy > 50 meters

**Test Steps:**
1. Start recording in poor GPS conditions
2. Attempt to record a lap
3. Observe speed and lap detection behavior
4. Move to area with better GPS signal
5. Observe recovery behavior

**Expected Results:**
- ✓ Warning message: "Poor GPS accuracy detected"
- ✓ Speed displays "---" or last known valid speed
- ✓ Lap detection may be delayed or inaccurate
- ✓ App does NOT crash or freeze
- ✓ Recording continues (best effort)
- ✓ Recovers automatically when GPS improves

**Graceful Degradation:**
- Show GPS accuracy indicator in UI
- Warn user if accuracy drops below 20m
- Filter out erroneous speed spikes

---

#### TC-013: App Backgrounding During Recording
**Priority:** High  
**Type:** System  
**Related US:** US-2.1, US-2.3

**Preconditions:**
- Active recording session
- Background location mode enabled

**Test Steps:**
1. Start recording session
2. Press Home button (app goes to background)
3. Wait 2 minutes
4. Return to app (foreground)
5. Verify recording state preserved

**Expected Results:**
- ✓ Recording continues in background
- ✓ GPS tracking remains active
- ✓ Lap timer continues counting
- ✓ Lap detection works in background
- ✓ Telemetry data updates when foregrounded
- ✓ No data loss during background period

**iOS Background Modes:**
```xml
<key>UIBackgroundModes</key>
<array>
    <string>location</string>
</array>
```

---

#### TC-014: Maximum Session Duration (Stress Test)
**Priority:** Low  
**Type:** Performance  
**Related US:** US-2.1, US-2.3

**Preconditions:**
- Device fully charged
- Stable GPS signal
- Sufficient storage space

**Test Steps:**
1. Start recording session
2. Record continuously for 2 hours
3. Complete 50+ laps
4. Monitor memory usage and battery drain
5. Stop and save session

**Expected Results:**
- ✓ App remains responsive throughout
- ✓ No memory leaks (max 200MB RAM)
- ✓ All 50+ laps saved correctly
- ✓ GPS trace data manageable size (<10MB)
- ✓ Battery drain < 30% per hour
- ✓ Save operation completes within 5 seconds

**Performance Metrics:**
- RAM Usage: ≤ 200 MB
- CPU Usage: ≤ 40% average
- Battery Drain: ≤ 30%/hour
- Storage per Session: ≤ 10 MB

---

## 4. Traceability Matrix

| Test Case | User Story | Priority | Status |
|-----------|------------|----------|--------|
| TC-001 | US-2.1 | Critical | ✅ Ready |
| TC-002 | US-2.1 | High | ✅ Ready |
| TC-003 | US-2.1 | Critical | ✅ Ready |
| TC-004 | US-2.3 | Critical | ✅ Ready |
| TC-005 | US-2.3 | High | ✅ Ready |
| TC-006 | US-2.4 | High | ✅ Ready |
| TC-007 | US-2.4 | Medium | ✅ Ready |
| TC-008 | US-2.4 | Medium | ✅ Ready |
| TC-009 | US-2.2 | Critical | ✅ Ready |
| TC-010 | US-2.2 | High | ✅ Ready |
| TC-011 | US-2.2, US-2.3 | Critical | ✅ Ready |
| TC-012 | US-2.1, US-2.3 | High | ✅ Ready |
| TC-013 | US-2.1, US-2.3 | High | ✅ Ready |
| TC-014 | US-2.1, US-2.3 | Low | ✅ Ready |

---

## 5. Test Execution Schedule

### Phase 1: Core Functionality (Week 1)
- TC-001, TC-003, TC-004, TC-009 (Critical path)

### Phase 2: Lap Detection & Telemetry (Week 2)
- TC-005, TC-006, TC-007, TC-008

### Phase 3: Data Persistence (Week 3)
- TC-010, TC-011

### Phase 4: Edge Cases & Performance (Week 4)
- TC-012, TC-013, TC-014

---

## 6. Defect Reporting

Defects discovered during testing should be logged with:
- **Severity:** Blocker, Critical, Major, Minor, Trivial
- **Priority:** P1 (fix immediately), P2 (fix soon), P3 (backlog)
- **Steps to Reproduce**
- **Expected vs Actual Result**
- **Logs/Screenshots**
- **Device & iOS Version**

---

**Document Control:**
- **Author:** LapCoach AI Development Team
- **Reviewers:** QA Lead, Product Owner
- **Approved By:** Project Manager
- **Next Review:** After implementation completion
