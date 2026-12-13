import 'package:firebase_core/firebase_core.dart';

Future<void>? _firebaseReady;

/// Starts Firebase once and returns the same future to every caller.
///
/// main() kicks this off without waiting, so the first screen can draw
/// straight away; sign-in code awaits it before touching FirebaseAuth.
/// Never throws: a stuck or failing Firebase must not block the app.
Future<void> ensureFirebaseReady() {
  return _firebaseReady ??= Firebase.initializeApp()
      .timeout(const Duration(seconds: 10))
      .then((_) => print('🚀 [startup] Firebase initialized.'))
      .catchError((Object e) => print('🚀 [startup] ❌ Firebase init failed: $e'));
}
