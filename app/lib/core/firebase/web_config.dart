import 'package:firebase_core/firebase_core.dart';

/// Firebase web config for the real project, passed in at build time:
///
///   flutter build web --dart-define-from-file=firebase-web.local.json
///
/// On Vercel, tools/vercel-build.sh writes that file from the project's environment
/// variables. These values identify the project; they are not passwords. Access is
/// controlled by firestore.rules and the Auth "authorized domains" list. They are still
/// kept out of git so the repository never points at the live project by itself.
class WebFirebaseConfig {
  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  static const _storageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');

  static bool get isSet => _apiKey.isNotEmpty && _appId.isNotEmpty && _projectId.isNotEmpty;

  static FirebaseOptions get options => const FirebaseOptions(
        apiKey: _apiKey,
        appId: _appId,
        messagingSenderId: _senderId,
        projectId: _projectId,
        authDomain: _authDomain,
        storageBucket: _storageBucket,
      );
}
