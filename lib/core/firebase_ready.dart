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
/// ANDROID REGISTRATION — DONE 2026-12-12:
/// The Android app `com.afzaleservices.shop` is registered in the Firebase
/// Console under project `afzal-shop-a49ad`, and its `google-services.json`
/// is wired into CI builds from the `GOOGLE_SERVICES_JSON` GitHub secret
/// (see APP_FIREBASE_android_v17.md — the file itself is NEVER committed;
/// the repo is public). `ensureInitialized` therefore tries the NATIVE
/// Android config first (`Firebase.initializeApp()` with no options, which
/// reads the config the google-services Gradle plugin generated from that
/// file). Only if that fails — e.g. a local debug build without the file —
/// does it fall back to the web options below, and only then to offline.
/// ---------------------------------------------------------------------------
const firebaseOptions = FirebaseOptions(
  apiKey: 'AIzaSyADel5UxuxScycBJ6ezJephQev6NSpgdhk',
  authDomain: 'afzal-shop-a49ad.firebaseapp.com',
  projectId: 'afzal-shop-a49ad',
  storageBucket: 'afzal-shop-a49ad.firebasestorage.app',
  messagingSenderId: '707734039881',
  // WEB appId — valid for web only, NOT for Android. Now only the
  // fallback for builds without google-services.json (see above).
  appId: '1:707734039881:web:86451ac01f781624897e98',
);

/// One attempt [ensureInitialized] makes, in order. Pure data so the
/// init plan is unit-testable without touching Firebase at all.
enum FirebaseInitAttempt { native, webOptions }

/// The init plan: native Android config first (real `google-services.json`
/// present in CI builds), web options second (local builds without the
/// file). A missing file can never break startup — it just falls back,
/// and sign-in stays disabled until a real init succeeds.
List<FirebaseInitAttempt> resolveInitPlan() => const [
  FirebaseInitAttempt.native,
  FirebaseInitAttempt.webOptions,
];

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
  ///
  /// Order (see [resolveInitPlan]): native Android config first — with a
  /// real `google-services.json` in the build, `Firebase.initializeApp()`
  /// with no options reads the Android appId the google-services plugin
  /// generated, Firebase connects, and sign-in is ENABLED (email /
  /// password, live app<->web sync). Only if that fails (no file in the
  /// build) does it fall back to the web options, and only then to
  /// offline mode with "Continue Offline".
  static Future<void> ensureInitialized() async {
    if (_ready) return;
    if (Firebase.apps.isNotEmpty) {
      _setReady(true);
      return;
    }
    try {
      for (final attempt in resolveInitPlan()) {
        try {
          if (attempt == FirebaseInitAttempt.native) {
            // Native Android config from google-services.json.
            await Firebase.initializeApp().timeout(const Duration(seconds: 10));
          } else {
            // Fallback: web options (local builds without the file).
            await Firebase.initializeApp(options: firebaseOptions)
                .timeout(const Duration(seconds: 10));
          }
          break; // Initialised — stop trying.
        } catch (_) {
          // A timed-out native attempt may still finish in the background
          // and create the default app: if it did, we are ready.
          if (Firebase.apps.isNotEmpty) break;
          // Otherwise try the next attempt (web fallback / give up).
        }
      }
      if (Firebase.apps.isEmpty) {
        // No Firebase (offline / no config for this platform / timeout):
        // the app still opens in offline mode; sign-in is retried from
        // the login page.
        _setReady(false);
        return;
      }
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
/// "Saving…" shows while a Firestore write is in flight (v1.1.0+9).
enum SyncStatus { synced, offline, failed, saving }

SyncStatus syncStatusFor({
  required bool demo,
  required bool firebaseReady,
  required bool everSynced,
  required bool lastSyncFailed,
  int pendingWrites = 0,
}) {
  if (demo || !firebaseReady) return SyncStatus.offline;
  if (pendingWrites > 0) return SyncStatus.saving;
  if (lastSyncFailed) return SyncStatus.failed;
  if (everSynced) return SyncStatus.synced;
  return SyncStatus.offline;
}
