import 'package:afzal_shop_app/main.dart';
import 'package:afzal_shop_app/widgets/thank_you.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('AuthGate shows LoginPage offline when Firebase is not ready', (
    tester,
  ) async {
    // Phase 3 startup path: Firebase never initialised (web appId on
    // Android) — the app must still open to Login with Continue Offline,
    // never a white screen or a crash.
    await tester.pumpWidget(const MaterialApp(home: AuthGate()));
    await tester.pump();
    expect(find.text('Afzal E Services'), findsWidgets);
    expect(find.text('Sign in'), findsOneWidget);
    // Brand logo on the login screen (falls back to the "A" avatar if the
    // asset is missing, so this must never be a blank screen either).
    // Assert before scrolling: the ListView lazily unbuilds the top.
    expect(find.byType(Image), findsOneWidget);
    // The "Continue Offline" button is below the fold in the login
    // ListView (lazily built) — scroll until it is visible.
    await tester.scrollUntilVisible(
      find.text('Continue Offline'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Continue Offline'), findsOneWidget);
  });

  testWidgets('Thank You card renders customer, order and total', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ThankYouCard(
            template: 'classic',
            customerName: 'Ahmed',
            orderNo: 'ord-1',
            total: 1500,
            date: '2026-12-11',
            shopName: 'Afzal E Services',
            shopPhone: '03161185662',
          ),
        ),
      ),
    );
    expect(find.text('Ahmed'), findsOneWidget);
    expect(find.text('ord-1'), findsOneWidget);
    expect(find.text('Rs 1,500'), findsOneWidget);
    expect(find.text('Thank You!'), findsOneWidget);
  });

  testWidgets('Minimal template shows the Urdu line', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ThankYouCard(
            template: 'minimal',
            customerName: 'Ahmed',
            orderNo: 'ord-1',
            total: 500,
            date: '2026-12-11',
            shopName: 'Afzal E Services',
            shopPhone: '03161185662',
          ),
        ),
      ),
    );
    expect(find.text('Shukriya! Dobara tashreef layein.'), findsOneWidget);
  });
}
