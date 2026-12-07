import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Copy or regenerate via FlutterFire CLI (`flutterfire configure`) or
/// `firebase apps:sdkconfig ANDROID` to create `lib/firebase_options.dart`.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions is configured for Android in this mobile deliverable.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions is configured for Android ($defaultTargetPlatform not configured).',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'REPLACE_WITH_FIREBASE_ANDROID_API_KEY',
    appId: 'REPLACE_WITH_FIREBASE_ANDROID_APP_ID',
    messagingSenderId: 'REPLACE_WITH_MESSAGING_SENDER_ID',
    projectId: 'cattle-moniter',
    databaseURL:
        'https://cattle-moniter-default-rtdb.asia-southeast1.firebasedatabase.app',
    storageBucket: 'cattle-moniter.firebasestorage.app',
  );
}
