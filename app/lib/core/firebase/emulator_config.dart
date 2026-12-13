import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// Development against the local Firebase Emulator Suite.
///
/// Run with:
///   flutter run --dart-define=USE_EMULATOR=true --dart-define=EMULATOR_HOST=192.168.x.x
///
/// EMULATOR_HOST is your PC's LAN IP when testing on a real phone. Defaults:
/// 10.0.2.2 (host PC as seen from an Android emulator) or 127.0.0.1 on web.
/// The "demo-" project ID guarantees nothing ever reaches a real Firebase project.
class EmulatorConfig {
  static const bool enabled = bool.fromEnvironment('USE_EMULATOR');
  static const String _hostOverride = String.fromEnvironment('EMULATOR_HOST');

  static String get host =>
      _hostOverride.isNotEmpty ? _hostOverride : (kIsWeb ? '127.0.0.1' : '10.0.2.2');

  static const int authPort = 9099;
  static const int firestorePort = 8080;

  static const String projectId = 'demo-vendor-ledger';

  /// Placeholder options: valid only for the emulator. Not secrets, not real config.
  static FirebaseOptions get options => FirebaseOptions(
        apiKey: 'demo-api-key',
        appId: kIsWeb
            ? '1:000000000000:web:0000000000000000'
            : '1:000000000000:android:0000000000000000',
        messagingSenderId: '000000000000',
        projectId: projectId,
        authDomain: '$projectId.firebaseapp.com',
      );
}
