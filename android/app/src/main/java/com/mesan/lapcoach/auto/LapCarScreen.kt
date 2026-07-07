// LapCarScreen.kt — LapCoach Android Auto live screen, parity with the Apple CarPlay template:
// idle → "Ready" + Start Free Ride action; live → Speed / Lap (or Out lap) / Δ best / Best with a
// Finish & Save action. Reads the same RecordingEngine state as the phone HUD, ~1 Hz refresh.
package com.mesan.lapcoach.auto

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.core.content.ContextCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.coroutineScope
import com.mesan.lapcoach.telemetry.RecordingEngine
import com.mesan.lapcoach.telemetry.RecordingService
import com.mesan.lapcoach.ui.asLapTime
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.math.roundToInt

class LapCarScreen(carContext: CarContext) : Screen(carContext), DefaultLifecycleObserver {

    private var ticker: Job? = null

    init {
        lifecycle.addObserver(this)
    }

    override fun onResume(owner: LifecycleOwner) {
        ticker = lifecycle.coroutineScope.launch {
            while (isActive) {
                delay(1000)
                invalidate()
            }
        }
    }

    override fun onPause(owner: LifecycleOwner) {
        ticker?.cancel()
        ticker = null
    }

    override fun onGetTemplate(): Template {
        val s = RecordingEngine.state.value

        val pane = Pane.Builder().apply {
            if (!s.isRecording) {
                addRow(
                    Row.Builder()
                        .setTitle("Ready")
                        .addText("Start a Free Ride — the start/finish line is set where you begin.")
                        .build()
                )
                addAction(
                    Action.Builder()
                        .setTitle("Start Free Ride")
                        .setOnClickListener { startFreeRide() }
                        .build()
                )
            } else {
                addRow(
                    Row.Builder()
                        .setTitle("Speed")
                        .addText("${(s.speedMps * 3.6).roundToInt()} km/h")
                        .build()
                )
                addRow(
                    Row.Builder()
                        .setTitle(if (s.laps > 0) "Lap ${s.laps + 1}" else "Out lap")
                        .addText(s.lapTimeS.asLapTime())
                        .build()
                )
                if (s.bestLapS > 0) {
                    addRow(
                        Row.Builder()
                            .setTitle("Δ best")
                            .addText(String.format(Locale.US, "%+.1f s", s.lapTimeS - s.bestLapS))
                            .build()
                    )
                    addRow(
                        Row.Builder()
                            .setTitle("Best")
                            .addText(s.bestLapS.asLapTime())
                            .build()
                    )
                }
                addAction(
                    Action.Builder()
                        .setTitle("Finish & Save")
                        .setOnClickListener {
                            RecordingEngine.finish(carContext.applicationContext)
                            carContext.applicationContext.stopService(
                                Intent(carContext.applicationContext, RecordingService::class.java)
                            )
                            CarToast.makeText(carContext, "Run saved", CarToast.LENGTH_SHORT).show()
                            invalidate()
                        }
                        .build()
                )
            }
        }.build()

        return PaneTemplate.Builder(pane)
            .setTitle("LapCoach")
            .setHeaderAction(Action.APP_ICON)
            .build()
    }

    /** Start a run from the car screen — same lifecycle as the phone's Start Free Ride. */
    private fun startFreeRide() {
        val app = carContext.applicationContext
        val granted = ContextCompat.checkSelfPermission(
            app, Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            CarToast.makeText(
                carContext, "Open LapCoach on your phone once to grant location.", CarToast.LENGTH_LONG
            ).show()
            return
        }
        RecordingEngine.start()
        try {
            ContextCompat.startForegroundService(app, Intent(app, RecordingService::class.java))
            CarToast.makeText(carContext, "Recording — drive!", CarToast.LENGTH_SHORT).show()
        } catch (e: Exception) {
            // FGS-from-background restriction on some OEM/OS combos: fall back to the phone.
            RecordingEngine.discard()
            CarToast.makeText(
                carContext, "Couldn't start from the car — start on your phone.", CarToast.LENGTH_LONG
            ).show()
        }
        invalidate()
    }
}
