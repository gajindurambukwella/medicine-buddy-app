package org.medicinebuddy.medicine_buddy

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

class SpeechAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val phrase = intent.getStringExtra("text") ?: return
        val voiceTag = intent.getStringExtra("voice") ?: "en"
        val pendingResult = goAsync()
        val handler = Handler(Looper.getMainLooper())
        val finished = AtomicBoolean(false)
        var engine: TextToSpeech? = null
        var timeout: Runnable? = null
        val finish = {
            if (finished.compareAndSet(false, true)) {
                timeout?.let(handler::removeCallbacks)
                engine?.stop()
                engine?.shutdown()
                pendingResult.finish()
            }
        }
        timeout = Runnable { finish() }
        handler.postDelayed(timeout!!, 9000)

        val created = TextToSpeech(context.applicationContext) { status ->
            handler.post {
                val tts = engine ?: return@post
                if (status != TextToSpeech.SUCCESS) {
                    finish()
                    return@post
                }
                val locale = Locale.forLanguageTag(voiceTag)
                if (tts.isLanguageAvailable(locale) < TextToSpeech.LANG_AVAILABLE) {
                    finish()
                    return@post
                }
                tts.language = locale
                tts.setSpeechRate(0.45f)
                tts.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) = Unit
                    override fun onDone(utteranceId: String?) = finish()
                    override fun onError(utteranceId: String?) = finish()
                })
                val result = tts.speak(
                    phrase,
                    TextToSpeech.QUEUE_FLUSH,
                    Bundle(),
                    "medicine-buddy-${intent.getIntExtra("id", 0)}",
                )
                if (result == TextToSpeech.ERROR) finish()
            }
        }
        engine = created
    }
}

class SpeechAlarmBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        SpeechAlarmScheduler.restore(context)
    }
}
