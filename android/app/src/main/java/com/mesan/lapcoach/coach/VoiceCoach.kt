// VoiceCoach.kt — LapCoach Android
// Voice lap coach, parity with the iOS LapAnnouncer: speaks each completed lap (time + delta vs
// the best BEFORE that lap) and pulses haptics (distinct buzz on a new best). LapPhrases is pure
// and mirrors the iOS LapPhraseBuilder strings exactly; VoiceCoach wraps TextToSpeech with a
// transient-may-duck audio focus so music/nav dips while the coach talks.
package com.mesan.lapcoach.coach

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

object LapPhrases {
    /** Spoken phrase for a completed lap. `previousBest` is the best BEFORE this lap (0 = none). */
    fun phrase(number: Int, lapTimeS: Double, previousBestS: Double): String {
        val time = spokenTime(lapTimeS)
        if (previousBestS <= 0) return "Lap $number. $time."
        val delta = lapTimeS - previousBestS
        if (delta <= 0) return "Lap $number. $time. New best!"
        return "Lap $number. $time. ${spokenDelta(delta)} off your best."
    }

    /** 41.8 → "41.8 seconds"; 95.32 → "1 minute 35.3" */
    fun spokenTime(t: Double): String {
        if (t < 60) return "${oneDecimal(t)} seconds"
        val minutes = (t / 60).toInt()
        val seconds = t - minutes * 60
        return "$minutes minute${if (minutes == 1) "" else "s"} ${oneDecimal(seconds)}"
    }

    /** 0.43 → "4 tenths"; 0.1 → "1 tenth"; 1.6 → "1.6 seconds" */
    fun spokenDelta(d: Double): String {
        if (d < 0.95) {
            val tenths = maxOf(1, Math.round(d * 10).toInt())
            return "$tenths tenth${if (tenths == 1) "" else "s"}"
        }
        return "${oneDecimal(d)} seconds"
    }

    private fun oneDecimal(v: Double) = String.format(Locale.US, "%.1f", v)
}

class VoiceCoach(context: Context) {
    private val appContext = context.applicationContext
    private var ready = false
    private val tts = TextToSpeech(appContext) { status -> ready = status == TextToSpeech.SUCCESS }
    private val audio = appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
        )
        .build()

    init {
        tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {}
            override fun onDone(utteranceId: String?) { audio.abandonAudioFocusRequest(focusRequest) }
            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) { audio.abandonAudioFocusRequest(focusRequest) }
        })
    }

    /** Speak a completed lap + haptic pulse (double buzz on a new best). Failures never touch a run. */
    fun announceLap(number: Int, lapTimeS: Double, previousBestS: Double) {
        val isNewBest = previousBestS <= 0 || lapTimeS <= previousBestS
        vibrate(isNewBest)
        if (!ready) return
        runCatching {
            audio.requestAudioFocus(focusRequest)
            tts.speak(
                LapPhrases.phrase(number, lapTimeS, previousBestS),
                TextToSpeech.QUEUE_FLUSH, null, "lap-$number"
            )
        }
    }

    fun shutdown() {
        runCatching {
            audio.abandonAudioFocusRequest(focusRequest)
            tts.shutdown()
        }
    }

    private fun vibrate(newBest: Boolean) {
        runCatching {
            val vibrator: Vibrator = if (Build.VERSION.SDK_INT >= 31) {
                (appContext.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                appContext.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            val effect = if (newBest) {
                VibrationEffect.createWaveform(longArrayOf(0, 60, 80, 60), -1)
            } else {
                VibrationEffect.createOneShot(45, VibrationEffect.DEFAULT_AMPLITUDE)
            }
            vibrator.vibrate(effect)
        }
    }
}
