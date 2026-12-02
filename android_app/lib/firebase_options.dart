import 'package:firebase_core/firebase_core.dart';

/// Firebase Android identifiers are public configuration values, not secrets.
/// Leave them empty for local-only builds, or provide them with
/// --dart-define-from-file=firebase-config.json when an FCM project is ready.
abstract final class MedicineBuddyFirebaseOptions {
  static const _apiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const _senderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

  static FirebaseOptions? get android {
    if (_apiKey.isEmpty ||
        _appId.isEmpty ||
        _senderId.isEmpty ||
        _projectId.isEmpty) {
      return null;
    }
    return const FirebaseOptions(
      apiKey: _apiKey,
      appId: _appId,
      messagingSenderId: _senderId,
      projectId: _projectId,
    );
  }
}
