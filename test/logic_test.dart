import 'package:afzal_shop_app/core/logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('QR code format AES-####', () {
    test('formats numbers as AES-1001', () {
      expect(qrCodeFor(1001), 'AES-1001');
      expect(qrCodeFor(42), 'AES-0042');
    });

    test('validates the format', () {
      expect(isValidQrCode('AES-1001'), isTrue);
      expect(isValidQrCode('aes-1001'), isTrue);
      expect(isValidQrCode('AES-101'), isFalse);
      expect(isValidQrCode('1001'), isFalse);
      expect(isValidQrCode(''), isFalse);
    });

    test('next number follows the highest existing code', () {
      expect(nextQrNumber([]), 1001);
      expect(nextQrNumber(['AES-1001', 'AES-1007']), 1008);
    });
  });

  group('profit vs turnover', () {
    test('online send: full amount is turnover, only commission is profit', () {
      final tp = turnoverProfitFor(
        kind: 'online',
        amount: 5000,
        ratePer1000: 10,
      );
      expect(tp.turnover, 5000);
      expect(tp.profit, 50); // 5000/1000 * 10
    });

    test('online withdraw at Rs 20/1000', () {
      final tp = turnoverProfitFor(
        kind: 'online',
        amount: 5000,
        ratePer1000: 20,
      );
      expect(tp.turnover, 5000);
      expect(tp.profit, 100);
    });

    test('recharge: turnover is the top-up, profit is the commission', () {
      final tp = turnoverProfitFor(
        kind: 'recharge',
        amount: 1000,
        ratePer1000: 10,
      );
      expect(tp.turnover, 1000);
      expect(tp.profit, 10);
    });

    test('product: profit is the margin', () {
      final tp = turnoverProfitFor(
        kind: 'product',
        amount: 0,
        buy: 800,
        sell: 1000,
        qty: 2,
      );
      expect(tp.turnover, 2000);
      expect(tp.profit, 400);
    });

    test('service: whole fee is profit', () {
      final tp = turnoverProfitFor(kind: 'service', amount: 1500);
      expect(tp.turnover, 1500);
      expect(tp.profit, 1500);
    });

    test('commissionFor matches v15 defaults', () {
      expect(commissionFor(5000, 10), 50);
      expect(commissionFor(5000, 20), 100);
      expect(commissionFor(0, 10), 0);
    });
  });

  group('duplicate-sale guard', () {
    test('blocks a second sale for the same orderId', () {
      expect(canCreateSaleForOrder('ord-1', ['ord-1']), isFalse);
      expect(canCreateSaleForOrder('ord-2', ['ord-1']), isTrue);
      expect(canCreateSaleForOrder('', ['ord-1']), isTrue);
    });
  });

  group('to-do progress', () {
    test('done/total and fraction', () {
      expect(todoProgress([true, false, true]), (done: 2, total: 3));
      expect(todoProgressFraction([true, false, true]), closeTo(2 / 3, 0.001));
      expect(todoProgress([]), (done: 0, total: 0));
      expect(todoProgressFraction([]), 0);
    });
  });

  group('stock rules', () {
    test('low stock is qty <= 2', () {
      expect(isLowStock(2), isTrue);
      expect(isLowStock(3), isFalse);
      expect(isLowStock(0), isTrue);
    });

    test('dead stock is no sale in 90 days', () {
      final now = DateTime(2026, 12, 11);
      expect(isDeadStock(DateTime(2026, 9, 1), now: now), isTrue);
      expect(isDeadStock(DateTime(2026, 11, 1), now: now), isFalse);
    });
  });

  group('cash register', () {
    test('closing = opening + income - expenses', () {
      expect(
        closingAmount(opening: 5000, income: 12000, expenses: 3000),
        14000,
      );
    });
  });

  group('WhatsApp helpers', () {
    test('03xx converts to 92', () {
      expect(waNumber('03161185662'), '923161185662');
      expect(waLink('03161185662', 'hi'), contains('wa.me/923161185662'));
    });
  });
}
