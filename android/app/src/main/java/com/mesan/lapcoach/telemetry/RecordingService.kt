// RecordingService.kt — LapCoach Android
// Foreground service (location type) that owns the sensors while a run records:
// FusedLocationProvider @ 1 Hz → RecordingEngine.onLocation; linear accel + gyro at the
// fastest rate (summary stats for now); a 5 Hz tick keeps the lap clock live. The activity
// starts/stops this service; the engine itself is a singleton the UIs observe.
package com.mesan.lapcoach.telemetry

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.IBinder
import android.os.Looper
import com.mesan.lapcoach.coach.VoiceCoach
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.sqrt

class RecordingService : Service(), SensorEventListener {

    private lateinit var fused: FusedLocationProviderClient
    private var sensorManager: SensorManager? = null
    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private var lastNotifiedLaps = -1
    private var voiceCoach: VoiceCoach? = null

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            result.locations.forEach { RecordingEngine.onLocation(it) }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val channel = NotificationChannel(
            CHANNEL_ID, "Recording", NotificationManager.IMPORTANCE_LOW
        )
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        fused = LocationServices.getFusedLocationProviderClient(this)
        sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager

        // Voice lap coach (parity with iOS): speaks each lap vs the prior best when enabled.
        voiceCoach = VoiceCoach(this)
        RecordingEngine.onLapCompleted = { n, lapTime, previousBest ->
            val enabled = getSharedPreferences("lapcoach", MODE_PRIVATE).getBoolean("voiceCoach", false)
            if (enabled) voiceCoach?.announceLap(n, lapTime, previousBest)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startInForeground()

        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L).build()
        try {
            fused.requestLocationUpdates(request, locationCallback, Looper.getMainLooper())
        } catch (_: SecurityException) {
            // Activity only starts us after the grant; if it was revoked mid-run, record nothing.
        }

        sensorManager?.let { sm ->
            sm.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)?.let {
                sm.registerListener(this, it, SensorManager.SENSOR_DELAY_FASTEST)
            }
            sm.getDefaultSensor(Sensor.TYPE_GYROSCOPE)?.let {
                sm.registerListener(this, it, SensorManager.SENSOR_DELAY_FASTEST)
            }
        }

        scope.launch {
            while (isActive) {
                RecordingEngine.tick()
                val laps = RecordingEngine.state.value.laps
                if (laps != lastNotifiedLaps) {
                    lastNotifiedLaps = laps
                    getSystemService(NotificationManager::class.java)
                        .notify(NOTIF_ID, buildNotification(laps))
                }
                delay(200)
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        fused.removeLocationUpdates(locationCallback)
        sensorManager?.unregisterListener(this)
        RecordingEngine.onLapCompleted = null
        voiceCoach?.shutdown()
        voiceCoach = null
        scope.cancel()
        super.onDestroy()
    }

    // MARK: Sensors

    override fun onSensorChanged(event: SensorEvent) {
        if (event.sensor.type == Sensor.TYPE_LINEAR_ACCELERATION) {
            val (x, y, z) = event.values
            RecordingEngine.onAccel(sqrt((x * x + y * y + z * z).toDouble()) / 9.81)
        }
        // Gyro stream registered for parity; full IMU analysis (lat/lon G, traction) is later scope.
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    // MARK: Notification

    private fun startInForeground() {
        val notification = buildNotification(0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun buildNotification(laps: Int): Notification =
        Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("LapCoach — recording")
            .setContentText(if (laps > 0) "Lap $laps complete" else "Waiting for laps…")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setOngoing(true)
            .build()

    companion object {
        private const val CHANNEL_ID = "recording"
        private const val NOTIF_ID = 1
    }
}
