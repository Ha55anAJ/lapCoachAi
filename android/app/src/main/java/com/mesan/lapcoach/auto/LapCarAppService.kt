// LapCarAppService.kt — LapCoach Android Auto entry point.
// Template car app exposing the live run on the head unit. Category note: declared under
// IOT in the manifest — Play Store category review is a distribution gate for companion
// apps like this; the Desktop Head Unit / developer mode runs it regardless.
package com.mesan.lapcoach.auto

import android.content.Intent
import androidx.car.app.CarAppService
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.validation.HostValidator

class LapCarAppService : CarAppService() {
    // Dev posture: accept any host (Android Auto, DHU). Tighten to the platform allowlist for release.
    override fun createHostValidator(): HostValidator = HostValidator.ALLOW_ALL_HOSTS_VALIDATOR

    override fun onCreateSession(): Session = LapCarSession()
}

class LapCarSession : Session() {
    override fun onCreateScreen(intent: Intent): Screen = LapCarScreen(carContext)
}
