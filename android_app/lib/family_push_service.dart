import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud_alarm_service.dart';
import 'firebase_options.dart';

/// Optional FCM registration for a signed-in family phone.
///
/// Elder reminders remain local and continue to work when this is unconfigured.
class FamilyPushService {
  FamilyPushService._();

  static final FamilyPushService instance = FamilyPushService._();

  SupabaseClient? _client;
  String? _familyId;
  String? _installationId;
  String _language = 'en';
  CloudAlarmService? _alarms;
  StreamSubscription<String>? _registrationSubscription;
  StreamSubscription<String>? _unregistrationSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  bool _ready = false;
  bool _starting = false;
  bool _stopping = false;

  bool get isConfigured => MedicineBuddyFirebaseOptions.android != null;

  Future<bool> start({
    required SupabaseClient client,
    required CloudAlarmService alarms,
    required String familyId,
    required String language,
  }) async {
    if (!isConfigured) return false;
    if (_starting || _stopping) return false;
    if (_familyId != null && _familyId != familyId) await stop();

    _client = client;
    _familyId = familyId;
    _language = _supportedLanguage(language);
    _alarms = alarms;

    _starting = true;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: MedicineBuddyFirebaseOptions.android,
        );
      }
      _ready = true;
      final messaging = FirebaseMessaging.instance;
      _foregroundSubscription ??= FirebaseMessaging.onMessage.listen(
        (message) => unawaited(_showForegroundAlert(message)),
      );
      // Subscribe before registering: Firebase delivers the FID through this
      // stream after each successful registration.
      _registrationSubscription ??= messaging.onRegistered.listen(
        (installationId) => unawaited(_registerInstallationId(installationId)),
      );
      _unregistrationSubscription ??= messaging.onUnregistered.listen(
        (installationId) => unawaited(_removeInstallationId(installationId)),
      );

      // Register on each family app open so a stale server record is refreshed.
      await messaging.register();
      return true;
    } catch (_) {
      // Keep the family app usable if Firebase is absent or temporarily offline.
      return false;
    } finally {
      _starting = false;
    }
  }

  Future<void> updateLanguage(String language) async {
    _language = _supportedLanguage(language);
    final installationId = _installationId;
    if (_ready && installationId != null) {
      await _registerInstallationId(installationId);
    }
  }

  Future<void> stop() async {
    if (_stopping) return;
    _stopping = true;
    final installationId = _installationId;
    final client = _client;

    await _registrationSubscription?.cancel();
    await _unregistrationSubscription?.cancel();
    await _foregroundSubscription?.cancel();
    _registrationSubscription = null;
    _unregistrationSubscription = null;
    _foregroundSubscription = null;

    if (installationId != null && client != null) {
      await _removeDevice(client, installationId);
    }
    if (_ready) {
      try {
        await FirebaseMessaging.instance.unregister();
      } catch (_) {
        // Deregistration is best-effort; removing the server mapping is enough
        // to keep this phone from receiving family alerts after sign-out.
      }
    }

    _client = null;
    _familyId = null;
    _installationId = null;
    _alarms = null;
    _ready = false;
    _starting = false;
    _stopping = false;
  }

  Future<void> _registerInstallationId(String installationId) async {
    if (_stopping) return;
    final client = _client;
    final familyId = _familyId;
    if (client == null ||
        familyId == null ||
        client.auth.currentUser?.id != familyId ||
        client.auth.currentUser?.email == null) {
      return;
    }

    final previousInstallationId = _installationId;
    try {
      await client.rpc(
        'register_family_push_device',
        params: {'p_installation_id': installationId, 'p_language': _language},
      );
      _installationId = installationId;
      if (previousInstallationId != null &&
          previousInstallationId != installationId) {
        await _removeDevice(client, previousInstallationId);
      }
    } catch (_) {
      // Registration is retried on the next family app open or FID callback.
    }
  }

  Future<void> _removeInstallationId(String installationId) async {
    final client = _client;
    final familyId = _familyId;
    if (client != null &&
        familyId != null &&
        client.auth.currentUser?.id == familyId) {
      await _removeDevice(client, installationId);
    }
    if (_installationId == installationId) _installationId = null;
  }

  Future<void> _removeDevice(
    SupabaseClient client,
    String installationId,
  ) async {
    try {
      await client.rpc(
        'remove_family_push_device',
        params: {'p_installation_id': installationId},
      );
    } catch (_) {
      // A network failure must not prevent sign-out. The notification body
      // itself contains no medicine or elder details.
    }
  }

  Future<void> _showForegroundAlert(RemoteMessage message) async {
    final alarms = _alarms;
    if (alarms == null) return;
    final data = message.data;
    if (data['kind'] == 'pairing') {
      final requestId = data['request_id']?.toString();
      if (requestId != null && requestId.isNotEmpty) {
        await alarms.showPairingRequest(_language, requestId);
      }
      return;
    }
    final eventKey = data['event_key']?.toString();
    if (eventKey == null || eventKey.isEmpty) return;
    await alarms.showFamilyAlert(
      _language,
      eventKey,
      noResponse: data['status'] == 'missed',
    );
  }

  String _supportedLanguage(String language) =>
      const {'en', 'si', 'ta'}.contains(language) ? language : 'en';
}
