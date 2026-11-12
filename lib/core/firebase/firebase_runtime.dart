import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

class FirebaseRuntime {
  static bool ready = false;
  // The identity bridge and migration are deployed. Normal builds include login
  // options; an explicit false define still permits a legacy-only build.
  static const authEnabled = bool.fromEnvironment(
    'FIREBASE_AUTH_ENABLED',
    defaultValue: true,
  );

  static Future<void> initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Firebase.initializeApp();
      ready = true;
    } catch (_) {
      // A missing native configuration must not prevent existing users signing in.
      debugPrint(
        'Firebase initialization unavailable; existing login retained.',
      );
    }
  }
}
