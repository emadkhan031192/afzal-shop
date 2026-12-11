import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Firebase readiness — the fix for "app not opening on mobile".
///
/// ROOT CAUSE (verified 2026-12-11, lib/main.dart): `main()` initialised
/// Firebase inside a try/catch, but `AuthGate` then UNCONDITIONALLY called
/// `FirebaseAuth.instance.authStateChanges()`, and `ShopStore` used
/// `FirebaseFirestore.instance` unconditionally. On Android,
/// `Firebase.initializeApp` fails because the options below carry a **WEB**
/// appId (`1:707734039881:web:...`), which is not valid for Android — so
/// every later `FirebaseAuth.instance` / `FirebaseFirestore.instance` call
/// throws `core/no-app` and the app crashes or sticks on the white loading
/// spinner.
///
/// FIX (Phase 2): [ready] is true ONLY after a successful `initializeApp`.
/// Nothing in the app touches `FirebaseAuth` / `FirebaseFirestore` while
/// [ready] is false — `AuthGate` shows the login page in offline mode
/// instead, and `ShopStore` uses in-memory/local data only.
///
/// FIX (Phase 3 — lazy init): `main()` used to `await
/// ensureInitialized()` BEFORE `runApp`. On the user's phone (Vgotel Note
/// 23, Android 14) the app still said "keeps stopping" on open: a
/// slow/failing Firebase init before the first frame leaves a blank screen
/// long enough for Android to report the app as not responding. Startup
/// therefore must NOT depend on Firebase at all: `main()` calls `runApp`
/// immediately and kicks `ensureInitialized()` off in the background
/// (unawaited). [notifier] lets `AuthGate` / `LoginPage` rebuild the moment
/// Firebase does connect, so sign-in lights up without a restart. Firebase
/// is only ever *attempted* at startup in the background; the only
/// user-triggered attempts are "Retry connection" / "Sign in".
///
/// ---------------------------------------------------------------------------
/// ANDROID REGISTRATION — STILL REQUIRED FOR REAL SYNC:
/// The Android app `com.afzaleservices.shop` must be registered in the
/// Firebase Console under project `afzal-shop-a49ad` to get a real Android
/// appId (and a `google-services.json`). Until that is done, the web options
/// below are only a best-effort attempt inside try/catch and OFFLINE is the
/// reliable path. There is no way to derive a valid Android appId from the
/// web appId — the `web:` segment is web-only by construction.
/// ---------------------------------------------------------------------------
const firebaseOptions = FirebaseOptions(
  apiKey: 'AIzaSyADel5UxuxScycBJ6ezJephQev6NSpgdhk',
  authDomain: 'afzal-shop-a49ad.firebaseapp.com',
  projectId: 'afzal-shop-a49ad',
  storageBucket: 'afzal-shop-a49ad.firebasestorage.app',
  messagingSenderId: '707734039881',
  // WEB appId — valid for web only, NOT for Android. See the comment above.
  appId: '1:707734039881:web:86451ac01f781624897e98',
);

/// Tracks whether Firebase actually initialised. Set true ONLY on success.
class FirebaseReadiness {
  static bool _ready = false;

  /// True only after a successful `Firebase.initializeApp`.
  static bool get ready => _ready;

  /// Notifies listeners (AuthGate, LoginPage) when readiness changes, so
  /// the UI can enable sign-in the moment a background init succeeds —
  /// without a restart and without polling.
  static final ValueNotifier<bool> notifier = ValueNotifier<bool>(false);

  static void _setReady(bool value) {
    if (_ready == value) return;
    _ready = value;
    notifier.value = value;
  }

  /// Best-effort initialisation. Never throws: on failure [ready] stays
  /// false and the app runs fully offline. Safe to call again (retry) —
  /// a second call is a no-op once initialised, and re-attempts while not
  /// ready. A 10 s timeout bounds a hung init so it can never stall the
  /// app: a timeout is treated exactly like a failure (offline mode).
  static Future<void> ensureInitialized() async {
    if (_ready) return;
    if (Firebase.apps.isNotEmpty) {
      _setReady(true);
      return;
    }
    try {
      await Firebase.initializeApp(options: firebaseOptions)
          .timeout(const Duration(seconds: 10));
      // Offline-first: Firestore persistent cache enabled.
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: true,
      );
      _setReady(true);
    } catch (_) {
      // No Firebase (offline / wrong appId for this platform / timeout):
      // the app still opens in offline mode; sign-in is retried from the
      // login page.
      _setReady(false);
    }
  }
}

/// Which screen `AuthGate` must show. Pure function so it is unit-testable
/// without touching Firebase at all.
enum AuthGateTarget { login, shop }

AuthGateTarget resolveAuthGateTarget({
  required bool firebaseReady,
  required bool signedIn,
}) {
  // Firebase not ready: NEVER touch FirebaseAuth — show LoginPage, which
  // offers offline mode. (Previously this called authStateChanges()
  // unconditionally and threw core/no-app.)
  if (!firebaseReady) return AuthGateTarget.login;
  return signedIn ? AuthGateTarget.shop : AuthGateTarget.login;
}

/// Honest sync state for the AppBar pill. "Synced" is only ever shown after
/// a real successful Firestore read/write — offline/demo never fakes it.
enum SyncStatus { synced, offline, failed }

SyncStatus syncStatusFor({
  required bool demo,
  required bool firebaseReady,
  required bool everSynced,
  required bool lastSyncFailed,
}) {
  if (demo || !firebaseReady) return SyncStatus.offline;
  if (lastSyncFailed) return SyncStatus.failed;
  if (everSynced) return SyncStatus.synced;
  return SyncStatus.offline;
}
