import 'package:afzal_shop_app/core/firebase_ready.dart';
import 'package:flutter_test/flutter_test.dart';

/// AuthGate guard + sync-status logic (see the "app not opening on mobile"
/// fix). These are pure functions — they never touch Firebase, so they
/// prove the guard logic without initialising any plugin.
void main() {
  group('resolveAuthGateTarget — Firebase-not-ready never crashes', () {
    test('not ready + signed out -> login (offline mode)', () {
      expect(
        resolveAuthGateTarget(firebaseReady: false, signedIn: false),
        AuthGateTarget.login,
      );
    });

    test('not ready -> login even if a user was somehow signed in', () {
      // The old code called FirebaseAuth.instance.authStateChanges()
      // unconditionally here and threw core/no-app. The guard must route
      // to LoginPage instead of ever touching FirebaseAuth.
      expect(
        resolveAuthGateTarget(firebaseReady: false, signedIn: true),
        AuthGateTarget.login,
      );
    });

    test('ready + signed in -> shop', () {
      expect(
        resolveAuthGateTarget(firebaseReady: true, signedIn: true),
        AuthGateTarget.shop,
      );
    });

    test('ready + signed out -> login', () {
      expect(
        resolveAuthGateTarget(firebaseReady: true, signedIn: false),
        AuthGateTarget.login,
      );
    });
  });

  group('syncStatusFor — never fakes "synced"', () {
    test('demo mode is always Offline', () {
      expect(
        syncStatusFor(
          demo: true,
          firebaseReady: true,
          everSynced: true,
          lastSyncFailed: false,
        ),
        SyncStatus.offline,
      );
    });

    test('Firebase not ready is always Offline', () {
      expect(
        syncStatusFor(
          demo: false,
          firebaseReady: false,
          everSynced: true,
          lastSyncFailed: false,
        ),
        SyncStatus.offline,
      );
    });

    test('ready but never synced yet is Offline, not Synced', () {
      expect(
        syncStatusFor(
          demo: false,
          firebaseReady: true,
          everSynced: false,
          lastSyncFailed: false,
        ),
        SyncStatus.offline,
      );
    });

    test('ready + a real successful sync is Synced', () {
      expect(
        syncStatusFor(
          demo: false,
          firebaseReady: true,
          everSynced: true,
          lastSyncFailed: false,
        ),
        SyncStatus.synced,
      );
    });

    test('a sync failure is Failed, even after an earlier sync', () {
      expect(
        syncStatusFor(
          demo: false,
          firebaseReady: true,
          everSynced: true,
          lastSyncFailed: true,
        ),
        SyncStatus.failed,
      );
    });
  });

  group('resolveInitPlan — Android config first, web fallback second', () {
    test('native attempt comes before the web-options fallback', () {
      expect(resolveInitPlan(), [
        FirebaseInitAttempt.native,
        FirebaseInitAttempt.webOptions,
      ]);
    });

    test('sign-in is enabled exactly when Firebase is ready', () {
      // With a real google-services.json in the build, the native attempt
      // succeeds, ready becomes true, and the login page enables sign-in
      // (email/password) — AuthGate routes a signed-in user to the shop.
      expect(
        resolveAuthGateTarget(firebaseReady: true, signedIn: true),
        AuthGateTarget.shop,
      );
      // Without the file (or offline) ready stays false and sign-in stays
      // disabled — the login page offers Continue Offline instead.
      expect(
        resolveAuthGateTarget(firebaseReady: false, signedIn: true),
        AuthGateTarget.login,
      );
    });
  });

  group('lazy init — Firebase-not-ready never crashes the app', () {
    test(
      'ensureInitialized never throws and stays not-ready without Firebase',
      () async {
        // In the test environment there is no Firebase app (same as the
        // user's phone with the web appId): init must fail softly, never
        // throw, and ready must stay false so AuthGate shows LoginPage.
        await FirebaseReadiness.ensureInitialized();
        expect(FirebaseReadiness.ready, isFalse);
        expect(FirebaseReadiness.notifier.value, isFalse);
      },
    );

    test('ensureInitialized is safe to call twice (retry path)', () async {
      await FirebaseReadiness.ensureInitialized();
      await FirebaseReadiness.ensureInitialized();
      expect(FirebaseReadiness.ready, isFalse);
    });
  });
}
