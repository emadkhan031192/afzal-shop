import 'package:afzal_shop_app/widgets/thank_you.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
