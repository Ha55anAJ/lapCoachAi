// LapCarScreen.kt — LapCoach Android Auto live screen.
// PaneTemplate mirroring the phone HUD: speed / lap time / best / laps from the shared
// RecordingEngine state, refreshed ~1 Hz while visible, plus a "Finish run" action.
package com.mesan.lapcoach.auto

import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.coroutineScope
import com.mesan.lapcoach.telemetry.RecordingEngine
import com.mesan.lapcoach.ui.asLapTime
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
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
                        .setTitle("No active run")
                        .addText("Start a Free Ride on your phone — live laps show up here.")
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
                        .setTitle(if (s.laps > 0) "Lap time" else "Elapsed")
                        .addText(s.lapTimeS.asLapTime())
                        .build()
                )
                addRow(
                    Row.Builder()
                        .setTitle("Best")
                        .addText(s.bestLapS.asLapTime())
                        .build()
                )
                addRow(
                    Row.Builder()
                        .setTitle("Laps")
                        .addText("${s.laps}")
                        .build()
                )
                addAction(
                    Action.Builder()
                        .setTitle("Finish run")
                        .setOnClickListener {
                            RecordingEngine.finish(carContext.applicationContext)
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
}
