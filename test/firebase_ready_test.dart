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
}
