import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'app_strings.dart';

const _speechAlarmChannel = MethodChannel('org.medicinebuddy/speech_alarms');

class CloudAlarmService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _exactAllowed = false;

  Future<void> initialize() async {
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Colombo'));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('medicine_buddy_notification'),
      ),
    );
    final android = _android;
    _exactAllowed = await android?.canScheduleExactNotifications() ?? false;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  Future<bool> requestPermissions() async {
    final android = _android;
    if (android == null) return false;
    final notifications =
        await android.requestNotificationsPermission() ?? false;
    if (!notifications) return false;
    if (!_exactAllowed) await android.requestExactAlarmsPermission();
    _exactAllowed = await android.canScheduleExactNotifications() ?? false;
    return true;
  }

  Future<bool> requestFamilyNotifications() async {
    final android = _android;
    if (android == null) return false;
    return await android.requestNotificationsPermission() ?? false;
  }

  Future<void> ensureFamilyNotificationChannel(String language) async {
    await _android?.createNotificationChannel(
      AndroidNotificationChannel(
        'medicine_buddy_family_updates',
        tr(language, 'family_alert_channel'),
        description: tr(language, 'family_alert_channel_description'),
        importance: Importance.high,
      ),
    );
  }

  Future<void> refresh(
    List<Map<String, dynamic>> schedules,
    List<Map<String, dynamic>> events,
    String language, {
    List<Map<String, dynamic>> medicines = const [],
  }) async {
    await _plugin.cancelAll();
    final now = DateTime.now();
    final medicineById = {
      for (final medicine in medicines) medicine['id'].toString(): medicine,
    };
    final spokenAlarms = <Map<String, Object>>[];
    final eventsByDue = <String, Map<String, dynamic>>{};
    for (final event in events) {
      final due = DateTime.parse(event['due_at'] as String)
          .toUtc()
          .millisecondsSinceEpoch;
      eventsByDue['${event['schedule_id']}|$due'] = event;
    }
    for (var offset = 0; offset < 14; offset++) {
      final day = DateTime(now.year, now.month, now.day + offset);
      final dayKey = _dateKey(day);
      for (final schedule in schedules) {
        if (schedule['is_active'] != true) continue;
        final days = (schedule['days_of_week'] as List<dynamic>? ?? const [])
            .map((value) => (value as num).toInt())
            .toSet();
        if (!days.contains(day.weekday)) continue;
        final starts = (schedule['start_date'] as String?) ?? '0000-01-01';
        final ends = schedule['end_date'] as String?;
        if (dayKey.compareTo(starts) < 0 ||
            (ends != null && dayKey.compareTo(ends) > 0)) {
          continue;
        }
        final parts = (schedule['time_local'] as String).split(':');
        final due = DateTime(
          day.year,
          day.month,
          day.day,
          int.parse(parts[0]),
          int.parse(parts[1]),
        );
        final key = '${schedule['id']}|$dayKey';
        final event = eventsByDue[
            '${schedule['id']}|${due.toUtc().millisecondsSinceEpoch}'];
        final status = event?['status']?.toString();
        if (status == 'taken' ||
            status == 'not_taken' ||
            status == 'skipped' ||
            status == 'missed') {
          continue;
        }
        var reminderStart = due;
        if (status == 'later') {
          final remindAt = DateTime.tryParse(
            event?['remind_at']?.toString() ?? '',
          );
          final respondedAt = DateTime.tryParse(
            event?['responded_at']?.toString() ?? '',
          );
          if (remindAt != null) {
            reminderStart = remindAt.toLocal();
          } else if (respondedAt != null) {
            reminderStart = respondedAt
                .toLocal()
                .add(const Duration(minutes: 5));
          } else {
            continue;
          }
        }
        if (reminderStart.add(const Duration(minutes: 4)).isBefore(now)) {
          continue;
        }
        final medicine = medicineById[schedule['medicine_id'].toString()];
        if (medicine == null) continue;
        final name = medicine['name']?.toString() ?? '';
        final dose = medicine['dose_label']?.toString() ?? '';
        final form = medicine['dosage_form']?.toString() ?? 'unspecified';
        final formText = form == 'unspecified'
            ? ''
            : tr(language, 'form_$form');
        final foodInstruction = medicine['food_instruction']?.toString() ?? '';
        final instructions = medicine['instructions']?.toString() ?? '';
        final notice = [
          name,
          dose,
        ].where((part) => part.isNotEmpty).join(' · ');
        final spokenText = [
          tr(language, 'reminder_body'),
          name,
          dose,
          if (formText.isNotEmpty) formText,
          if (foodInstruction.isNotEmpty)
            '${tr(language, 'food_prefix')}: $foodInstruction',
          if (instructions.isNotEmpty) instructions,
        ].where((part) => part.isNotEmpty).join('. ');

        // Prompt once per minute through the five-minute response window.
        // Later starts a new five-minute window at the saved remind_at time.
        final cycle = status == 'later'
            ? 'later:${event?['responded_at'] ?? event?['remind_at']}'
            : 'initial';
        for (var repeat = 0; repeat < 5; repeat++) {
          final reminderAt = reminderStart.add(Duration(minutes: repeat));
          if (!reminderAt.isAfter(now)) continue;
          final reminderKey = '$key|$cycle|$repeat';
          final alarmId = _id('speech:$reminderKey');
          await _plugin.zonedSchedule(
            id: _id('notification:$reminderKey'),
            title: tr(language, 'reminder_title'),
            body: notice.isEmpty ? tr(language, 'reminder_body') : notice,
            scheduledDate: tz.TZDateTime.from(reminderAt, tz.local),
            notificationDetails: NotificationDetails(
              android: AndroidNotificationDetails(
                'medicine_buddy_dose_reminders',
                tr(language, 'reminder_channel'),
                channelDescription: tr(
                  language,
                  'reminder_channel_description',
                ),
                importance: Importance.max,
                priority: Priority.high,
                category: AndroidNotificationCategory.alarm,
                enableVibration: true,
                visibility: NotificationVisibility.private,
              ),
            ),
            androidScheduleMode: _exactAllowed
                ? AndroidScheduleMode.exactAllowWhileIdle
                : AndroidScheduleMode.inexactAllowWhileIdle,
            payload: key,
          );
          spokenAlarms.add({
            'id': alarmId,
            'timeMillis': reminderAt.toUtc().millisecondsSinceEpoch,
            'language': language,
            'voice': language,
            'text': spokenText,
            'exact': _exactAllowed,
          });
        }
      }
    }
    await _speechAlarmChannel.invokeMethod<void>('replaceAlarms', {
      'alarms': spokenAlarms,
    });
  }

  Future<void> showFamilyAlert(
    String language,
    String eventId, {
    bool noResponse = false,
    bool skipped = false,
  }) async {
    final bodyKey = noResponse
        ? 'family_no_response_body'
        : skipped
        ? 'family_skipped_body'
        : 'family_alert_body';
    await _plugin.show(
      id: _id(eventId),
      title: tr(language, 'family_alert_title'),
      body: tr(language, bodyKey),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'medicine_buddy_family_updates',
          tr(language, 'family_alert_channel'),
          channelDescription: tr(language, 'family_alert_channel_description'),
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: eventId,
    );
  }

  Future<void> showPairingRequest(String language, String requestId) async {
    await _plugin.show(
      id: _id('pair:$requestId'),
      title: tr(language, 'pair_request_title'),
      body: tr(language, 'pair_request_body'),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'medicine_buddy_family_updates',
          tr(language, 'family_alert_channel'),
          channelDescription: tr(language, 'family_alert_channel_description'),
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: requestId,
    );
  }

  static String _dateKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  static int _id(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffc0;
    }
    return hash;
  }
}
