// MainActivity.kt — LapCoach Android
// Single-activity Compose app with state-based navigation (Home / Record / Detail).
// Owns runtime permissions (location + notifications) and the RecordingService lifecycle;
// all recording state lives in the RecordingEngine singleton.
package com.mesan.lapcoach

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import com.mesan.lapcoach.data.Session
import com.mesan.lapcoach.data.SessionRepo
import com.mesan.lapcoach.telemetry.RecordingEngine
import com.mesan.lapcoach.telemetry.RecordingService
import com.mesan.lapcoach.ui.HomeScreen
import com.mesan.lapcoach.ui.LapCoachTheme
import com.mesan.lapcoach.ui.RecordScreen
import com.mesan.lapcoach.ui.SessionDetailScreen

private sealed interface AppScreen {
    data object Home : AppScreen
    data object Record : AppScreen
    data class Detail(val session: Session) : AppScreen
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            LapCoachTheme {
                LapCoachApp()
            }
        }
    }
}

@Composable
private fun LapCoachApp() {
    val context = LocalContext.current
    var screen by remember { mutableStateOf<AppScreen>(AppScreen.Home) }
    var refresh by remember { mutableIntStateOf(0) }
    val sessions = remember(refresh) { SessionRepo(context).list() }

    fun startRun() {
        RecordingEngine.start()
        ContextCompat.startForegroundService(context, Intent(context, RecordingService::class.java))
        screen = AppScreen.Record
    }

    fun stopService() {
        context.stopService(Intent(context, RecordingService::class.java))
    }

    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { grants ->
        if (grants[Manifest.permission.ACCESS_FINE_LOCATION] == true) startRun()
    }

    fun requestAndStart() {
        val fineGranted = ContextCompat.checkSelfPermission(
            context, Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (fineGranted) {
            startRun()
        } else {
            val perms = mutableListOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            )
            if (Build.VERSION.SDK_INT >= 33) perms.add(Manifest.permission.POST_NOTIFICATIONS)
            permissionLauncher.launch(perms.toTypedArray())
        }
    }

    when (val s = screen) {
        AppScreen.Home -> HomeScreen(
            sessions = sessions,
            onRecord = { requestAndStart() },
            onOpen = { screen = AppScreen.Detail(it) },
        )

        AppScreen.Record -> {
            // Swallow back while recording — leaving the HUD must be an explicit choice.
            BackHandler { }
            RecordScreen(
                onFinish = {
                    val saved = RecordingEngine.finish(context)
                    stopService()
                    refresh++
                    screen = saved?.let { AppScreen.Detail(it) } ?: AppScreen.Home
                },
                onDiscard = {
                    RecordingEngine.discard()
                    stopService()
                    screen = AppScreen.Home
                },
            )
        }

        is AppScreen.Detail -> {
            BackHandler { screen = AppScreen.Home }
            SessionDetailScreen(session = s.session, onBack = { screen = AppScreen.Home })
        }
    }
}
