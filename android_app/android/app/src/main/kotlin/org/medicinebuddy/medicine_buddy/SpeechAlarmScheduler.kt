package org.medicinebuddy.medicine_buddy

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

internal object SpeechAlarmScheduler {
    private const val PREFERENCES = "medicine_buddy_speech_alarms"
    private const val ALARM_LIST = "alarms"
    private const val ACTION = "org.medicinebuddy.SPEECH_REMINDER"

    fun replace(context: Context, alarms: List<Map<String, Any?>>) {
        cancelSaved(context)
        val saved = JSONArray()
        val now = System.currentTimeMillis()
        alarms.forEach { values ->
            val id = (values["id"] as? Number)?.toInt() ?: return@forEach
            val time = (values["timeMillis"] as? Number)?.toLong() ?: return@forEach
            val language = values["language"] as? String ?: "en"
            val voice = values["voice"] as? String ?: language
            val phrase = values["text"] as? String ?: return@forEach
            val exact = values["exact"] as? Boolean ?: false
            if (time <= now || phrase.isBlank()) return@forEach
            val alarm = JSONObject()
                .put("id", id)
                .put("timeMillis", time)
                .put("language", language)
                .put("voice", voice)
                .put("text", phrase)
                .put("exact", exact)
            schedule(context, alarm)
            saved.put(alarm)
        }
        save(context, saved)
    }

    fun restore(context: Context) {
        val previous = read(context)
        val future = JSONArray()
        val now = System.currentTimeMillis()
        for (index in 0 until previous.length()) {
            val alarm = previous.optJSONObject(index) ?: continue
            if (alarm.optLong("timeMillis") <= now) continue
            schedule(context, alarm)
            future.put(alarm)
        }
        save(context, future)
    }

    private fun cancelSaved(context: Context) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val previous = read(context)
        for (index in 0 until previous.length()) {
            val alarm = previous.optJSONObject(index) ?: continue
            val id = alarm.optInt("id", Int.MIN_VALUE)
            if (id == Int.MIN_VALUE) continue
            manager.cancel(pendingIntent(context, id, alarm))
        }
    }

    private fun schedule(context: Context, alarm: JSONObject) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val id = alarm.optInt("id")
        val time = alarm.optLong("timeMillis")
        val pending = pendingIntent(context, id, alarm)
        if (alarm.optBoolean("exact")) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, pending)
                } else {
                    manager.setExact(AlarmManager.RTC_WAKEUP, time, pending)
                }
                return
            } catch (_: SecurityException) {
                // Keep the spoken prompt scheduled when exact-alarm access is unavailable.
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, pending)
        } else {
            manager.set(AlarmManager.RTC_WAKEUP, time, pending)
        }
    }

    private fun pendingIntent(context: Context, id: Int, alarm: JSONObject): PendingIntent {
        val intent = Intent(context, SpeechAlarmReceiver::class.java)
            .setAction(ACTION)
            .setData(Uri.parse("medicinebuddy://speech/$id"))
            .putExtra("id", id)
            .putExtra("language", alarm.optString("language", "en"))
            .putExtra("voice", alarm.optString("voice", "en"))
            .putExtra("text", alarm.optString("text"))
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        return PendingIntent.getBroadcast(
            context,
            id,
            intent,
            flags,
        )
    }

    private fun read(context: Context): JSONArray {
        val serialized = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .getString(ALARM_LIST, "[]") ?: "[]"
        return try {
            JSONArray(serialized)
        } catch (_: Exception) {
            JSONArray()
        }
    }

    private fun save(context: Context, alarms: JSONArray) {
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .edit()
            .putString(ALARM_LIST, alarms.toString())
            .apply()
    }
}
