# LapCoach — Android

Native Kotlin / Jetpack Compose port of the LapCoach iOS app. Core-parity MVP:

- **Record a run** — foreground service, FusedLocation @ 1 Hz + IMU (linear accel / gyro,
  summary stats for now), screen-on live HUD (cyan speed hero, REC pulse, GPS-accuracy pill,
  LAP TIME / DIST / BEST band, live trace canvas).
- **Free Ride lap timing** — faithful port of the iOS `GateGeometry` + `LapTimingEngine`
  (equirectangular projection, directional segment intersection, constant-accel crossing-time
  interpolation, accuracy/speed/direction/debounce acceptance with the degraded latch). The
  start/finish gate auto-plants at the first moving fix, perpendicular to the course.
- **Sessions** — local-first JSON per session in `filesDir/sessions/`; Home list + detail
  (stat trio, speed-tinted trace, lap table).
- **Android Auto** — car-app-library `PaneTemplate` mirroring the live HUD (speed / lap time /
  best / laps + "Finish run"), refreshed 1 Hz.
- **Design system** — the exact iOS Theme tokens (papaya actions, cyan live data, carbon
  grounds, gain/loss/warn semantics), dark + light.

## Build

```bash
cd android
./gradlew :app:assembleDebug     # APK at app/build/outputs/apk/debug/app-debug.apk
```

or open `android/` in Android Studio (it reads the same Gradle config). Requires JDK 17 and
the Android SDK (platform 35 + build-tools 35) — `local.properties` points at the SDK and is
machine-local (gitignored).

**Verified:** `:app:assembleDebug` builds green (Gradle 8.13, AGP 8.7.3, Kotlin 2.0.21) on this
machine, 2026-07-07. Not yet run on an Android device/emulator — runtime behavior (permissions
flow, service lifecycle, live GPS) needs a device pass.

## Android Auto testing & distribution

Dev testing works with the [Desktop Head Unit](https://developer.android.com/training/cars/testing)
or a head unit in developer mode — the manifest declares the `IOT` category and
`ALLOW_ALL_HOSTS_VALIDATOR` (dev posture; tighten for release). **Play Store distribution note:**
Google reviews car-app categories; a lap-timing companion doesn't fit the classic categories
cleanly, so store approval for the Auto surface is a gate to resolve at submission time. The
phone app is unaffected.

## Not ported yet (later scope)

Analysis engine (corners / braking / traction), AI coaching (NIM), video sync + vision,
Firebase auth/leaderboard, saved tracks. The recording format here is app-local JSON, not `.lct`.
