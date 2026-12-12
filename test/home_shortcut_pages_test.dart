import 'package:afzal_shop_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression test for the "Something went wrong" crash on Home shortcut
/// pages (2026-12-11).
///
/// Root cause: the Home shortcuts push pages with `const InvoicePage()`,
/// `const LoadPage()`, … — no store passed — and those pages read the
/// store via `StoreScope.of(context).store`. `StoreScope` is installed
/// INSIDE `ShopShell`'s build, below `MaterialApp`'s `Navigator`, so a
/// pushed route's builder context is NOT a descendant of the scope:
/// `of()` returns null and the `!` throws.
///
/// This test reproduces production exactly: it pumps the real `ShopShell`
/// in demo/offline mode, taps a Home shortcut, and asserts the pushed
/// page renders. It deliberately does NOT wrap anything in `StoreScope`
/// itself — `money_widget_test.dart` passes only because it does.
void main() {
  Future<void> pumpShell(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: ShopShell(demo: true)));
    await tester.pumpAndSettle();
    // The shell opens on Home: AppBar title is always built (the Home
    // ListView builds lazily, so below-the-fold texts are not in the
    // tree yet — do not assert on them here).
    expect(find.text('Afzal E Services'), findsWidgets);
  }

  /// Tap a Home shortcut and assert the pushed page shows [marker].
  /// Returns to Home afterwards so the next shortcut can be tapped,
  /// unless [stay] is true (for tests that keep interacting with the
  /// pushed page, e.g. its FAB).
  Future<void> openShortcut(
    WidgetTester tester,
    String shortcut,
    String marker, {
    bool stay = false,
  }) async {
    // The Home ListView builds lazily — scroll its own ListView until
    // the shortcut tile exists, then tap it. Target the ListTile
    // specifically: 'Online Accounts' also names a money box above.
    final tile = find.widgetWithText(ListTile, shortcut);
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    // The pushed page's ListView builds lazily: scroll the top route's
    // scrollable until the marker exists (AppBar titles are already in
    // the tree, so this is a no-op for those).
    if (find.text(marker).evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text(marker),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
    }
    expect(
      find.text(marker),
      findsWidgets,
      reason: 'Home shortcut "$shortcut" must open its page, not crash',
    );
    if (stay) return;
    await tester.pageBack();
    await tester.pumpAndSettle();
  }

  testWidgets('Home shortcut New Sale (Invoice) opens InvoicePage', (
    tester,
  ) async {
    await pumpShell(tester);
    await openShortcut(tester, 'New Sale (Invoice)', 'New Sale — Invoice');
  });

  testWidgets('Home shortcut Invoices opens InvoicesPage', (tester) async {
    await pumpShell(tester);
    await openShortcut(tester, 'Invoices', 'No invoices on this date');
  });

  testWidgets('Home shortcut Load opens LoadPage', (tester) async {
    await pumpShell(tester);
    await openShortcut(tester, 'Load', 'Sell Load — end of day, ONE entry');
  });

  testWidgets('Home shortcut Online Accounts opens OnlineAccountsPage', (
    tester,
  ) async {
    await pumpShell(tester);
    // 'Total online' sits in the accounts card at the top of the page —
    // above the fold, unlike the 'Send / Withdraw / Deposit' heading.
    await openShortcut(tester, 'Online Accounts', 'Total online');
  });

  testWidgets('Home shortcut Customers & Khata opens CustomersPage', (
    tester,
  ) async {
    await pumpShell(tester);
    await openShortcut(
      tester,
      'Customers & Khata',
      'No customers yet — they are added from a sale, or with + below.',
    );
  });

  testWidgets('Home shortcut Reports opens ReportsPage', (tester) async {
    await pumpShell(tester);
    await openShortcut(
      tester,
      'Reports',
      'By category — earned / cash received / udhar given / commission or fee',
    );
  });

  testWidgets('More hub opens LoadPage with the store', (tester) async {
    await pumpShell(tester);
    await tester.tap(
      find.byTooltip('More — Customers, Cash, Reports, Settings'),
    );
    await tester.pumpAndSettle();
    expect(find.text('More'), findsWidgets);
    // The Home route is still in the tree underneath, so take the hub's
    // own 'Load' tile (the last match).
    await tester.tap(find.widgetWithText(ListTile, 'Load').last);
    await tester.pumpAndSettle();
    expect(find.text('Sell Load — end of day, ONE entry'), findsWidgets);
  });

  testWidgets('InvoicesPage FAB opens InvoicePage with the store', (
    tester,
  ) async {
    await pumpShell(tester);
    await openShortcut(
      tester,
      'Invoices',
      'No invoices on this date',
      stay: true,
    );
    await tester.tap(find.byTooltip('New Sale (Invoice)'));
    await tester.pumpAndSettle();
    expect(find.text('New Sale — Invoice'), findsWidgets);
  });

  testWidgets('Home shortcut Cash Register opens CashPage', (tester) async {
    await pumpShell(tester);
    await openShortcut(tester, 'Cash Register', 'Cash Register — Close Day');
  });

  testWidgets('Home shortcut Settings opens SettingsPage', (tester) async {
    await pumpShell(tester);
    await openShortcut(
      tester,
      'Settings',
      'Shop profile (shown on invoices & Thank You cards)',
    );
  });
}
