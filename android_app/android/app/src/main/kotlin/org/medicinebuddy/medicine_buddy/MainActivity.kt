package org.medicinebuddy.medicine_buddy

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.medicinebuddy/speech_alarms",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "replaceAlarms" -> try {
                    val alarms = call.argument<List<Map<String, Any?>>>("alarms") ?: emptyList()
                    SpeechAlarmScheduler.replace(this, alarms)
                    result.success(null)
                } catch (error: Exception) {
                    result.error("SPEECH_ALARMS", error.message, null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.medicinebuddy/system_settings",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openBatteryOptimizationSettings" -> try {
                    startActivity(
                        android.content.Intent(
                            android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS,
                        ),
                    )
                    result.success(null)
                } catch (error: Exception) {
                    result.error("BATTERY_SETTINGS", error.message, null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
