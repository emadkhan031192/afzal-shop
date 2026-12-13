/// Phase 4 — Money Plan: pure business logic for Afzal E Services Shop.
///
/// Everything here is a pure function (no Firebase, no Flutter widgets) so
/// it can be unit-tested in `test/money_test.dart`.
///
/// THE LOAD FORMULA (same for every company — never per-company special
/// cases):
/// * Buy Load: Bonus = Worth Received − Invested.
///   Example: invest Rs 5,000, receive worth Rs 5,120 → Bonus Rs 120.
/// * Sell Load (ONE end-of-day entry, TWO inputs only — Phase 4.1):
///   the user enters Load Sold and Commission Earned. Deducted =
///   Sold − Commission; Cash Received = Sold.
///   Example: Sold 2,500, Commission 200 → Deducted 2,300.
///   Effects: load balance −Deducted (NOT −Sold), Cash +Sold,
///   Profit +Commission. Commission may never exceed Sold.
/// * Normal load: Given = Deducted, Commission 0.
///
/// ONLINE ACCOUNTS (Easypaisa / JazzCash / UBL / Bank of Khyber + any
/// account the user adds in Settings):
/// * Send: linked account −Amount, Cash +Amount+Fee, Profit +Fee.
/// * Withdraw: linked account +Amount, Cash −(Amount−Fee), Profit +Fee.
///   (Money lands in the shop account; the shop hands the customer the
///   amount minus the fee it keeps.)
/// * ONLY the linked account ever moves. Fee default Rs 10 / Rs 1,000
///   send, Rs 20 / Rs 1,000 withdraw (same for UBL / Bank of Khyber),
///   editable in Settings.
///
/// CASH CLOSE (never double-counts Buy Load — it already moved
/// Cash −Invested and Load +Worth when it was bought):
/// * Total Money = Cash in Shop + Load Balance (all companies) +
///   Online Accounts total.
/// * Profit today = Total Earned today − Expenses today.
/// * Closing Cash = the live cash balance; the close snapshots it and
///   carries it as tomorrow's opening.
library;

/// Load companies (Buy Load / Sell Load).
const kLoadCompanies = ['Jazz', 'Telenor', 'Zong', 'Ufone'];

/// Default online accounts. The user can add more in Settings; UBL and
/// Bank of Khyber sit beside Easypaisa and JazzCash from the start.
const kDefaultOnlineAccounts = [
  'Easypaisa',
  'JazzCash',
  'UBL',
  'Bank of Khyber',
];

/// Payment pockets offered on invoices and expenses. 'Udhar' means the
/// customer takes it on khata (Balance Due up, no pocket moves).
const kMoneyPockets = [
  'Cash',
  'Easypaisa',
  'JazzCash',
  'UBL',
  'Bank of Khyber',
  'Udhar',
];

/// True when [name] is an online account pocket (not Cash / Udhar).
bool isOnlinePocket(String name) => kDefaultOnlineAccounts.contains(name);

/// Rounds money to 2 decimals (avoids 0.1 + 0.2 style drift in totals).
double roundMoney(double v) => double.parse(v.toStringAsFixed(2));

// ---------------------------------------------------------------------------
// Load — Buy
// ---------------------------------------------------------------------------

/// Result of a Buy Load: bonus and the worth received per Rs 1,000 invested.
class BuyLoadResult {
  final double bonus;
  final double ratePer1000;
  const BuyLoadResult({required this.bonus, required this.ratePer1000});
}

/// Buy Load maths. Invested Rs 5,000, worth Rs 5,120 → bonus Rs 120,
/// rate 1,024 per 1,000 invested.
BuyLoadResult buyLoadMath({required double invested, required double worth}) {
  final bonus = roundMoney(worth - invested);
  final rate = invested > 0 ? roundMoney(worth / invested * 1000) : 0.0;
  return BuyLoadResult(bonus: bonus, ratePer1000: rate);
}

// ---------------------------------------------------------------------------
// Load — Sell (end of day, one entry)
// ---------------------------------------------------------------------------

/// Validates one end-of-day Sell Load entry.
///
/// Returns null when the entry is consistent, otherwise a plain-language
/// error. The caller MUST show the error and refuse to save — a mismatched
/// entry is never saved silently.
///
/// Rules (same for all companies):
/// * Given − Deducted must equal Commission.
/// * Cash Received must equal Given.
/// * Nothing may be negative.
String? validateSellLoad({
  required double given,
  required double deducted,
  required double commission,
  required double cashReceived,
}) {
  if (given < 0 || deducted < 0 || commission < 0 || cashReceived < 0) {
    return 'Amounts cannot be negative — check the numbers and try again.';
  }
  if ((given - deducted - commission).abs() > 0.01) {
    return 'Does not add up: Given (${given.toStringAsFixed(0)}) − '
        'Deducted (${deducted.toStringAsFixed(0)}) = '
        '${(given - deducted).toStringAsFixed(0)}, but Commission is '
        '${commission.toStringAsFixed(0)}. Fix one of the three numbers — '
        'Given must equal Deducted + Commission. Nothing was saved.';
  }
  if ((cashReceived - given).abs() > 0.01) {
    return 'Cash Received (${cashReceived.toStringAsFixed(0)}) must equal '
        'Load Given (${given.toStringAsFixed(0)}). Nothing was saved.';
  }
  return null;
}

/// Effects of a validated Sell Load entry.
/// Load goes down by [deducted] (NOT by [given]), cash goes up by the cash
/// received, profit goes up by the commission.
({double loadDelta, double cashDelta, double profitDelta}) sellLoadEffects({
  required double deducted,
  required double cashReceived,
  required double commission,
}) => (loadDelta: -deducted, cashDelta: cashReceived, profitDelta: commission);

// ---------------------------------------------------------------------------
// Load — Sell, two-input form (Phase 4.1)
// ---------------------------------------------------------------------------

/// Two-input Sell Load maths (pure — drives the live preview and the
/// tests). [loadBalance] is the company's CURRENT balance, so the preview
/// shows what is really left after this sale — never a hard-coded number.
///
/// Sold 2,500, Commission 200, balance 5,120 → Deducted 2,300,
/// 2,820 left, Cash +2,500, Profit +200.
({double deducted, double remainingLoad, double cashDelta, double profitDelta})
sellLoadSimpleMath({
  required double sold,
  required double commission,
  required double loadBalance,
}) {
  final deducted = roundMoney(sold - commission);
  return (
    deducted: deducted,
    remainingLoad: roundMoney(loadBalance - deducted),
    cashDelta: sold,
    profitDelta: commission,
  );
}

/// Validation for the two-input Sell Load form. One rule: 0 ≤ Commission
/// ≤ Sold. Returns null when OK, otherwise the single plain line the UI
/// shows and refuses to save on.
String? validateSellLoadSimple({
  required double sold,
  required double commission,
}) {
  if (sold < 0 || commission < 0) {
    return 'Amounts cannot be negative — check the numbers and try again.';
  }
  if (commission > sold + 0.01) {
    return 'Commission cannot be more than Load Sold';
  }
  return null;
}

// ---------------------------------------------------------------------------
// Online accounts — fees and effects
// ---------------------------------------------------------------------------

/// Fee on an online Send / Withdraw: Rs [ratePer1000] per Rs 1,000.
/// Defaults: send 10, withdraw 20 (same for UBL / Bank of Khyber).
double onlineFeeFor(double amount, double ratePer1000) {
  if (amount <= 0 || ratePer1000 <= 0) return 0;
  return roundMoney(amount / 1000 * ratePer1000);
}

/// Effects of one online transaction. ONLY the linked account moves.
///
/// * Send: account −amount, cash +(amount + fee), profit +fee.
///   (The shop sends from its account; the customer hands over the amount
///   plus the fee in cash.)
/// * Withdraw: account +amount, cash −(amount − fee), profit +fee.
///   (Money lands in the shop account; the shop hands the customer cash.)
/// * Deposit / Cash In: account +amount, cash −amount, no fee, no profit.
({double accountDelta, double cashDelta, double profitDelta}) onlineTxnEffects({
  required String kind, // 'send' | 'withdraw' | 'deposit'
  required double amount,
  required double fee,
}) {
  switch (kind) {
    case 'send':
      return (accountDelta: -amount, cashDelta: amount + fee, profitDelta: fee);
    case 'withdraw':
      return (accountDelta: amount, cashDelta: fee - amount, profitDelta: fee);
    case 'deposit':
      return (accountDelta: amount, cashDelta: -amount, profitDelta: 0);
    default:
      return (accountDelta: 0, cashDelta: 0, profitDelta: 0);
  }
}

// ---------------------------------------------------------------------------
// Invoices
// ---------------------------------------------------------------------------

/// Invoice number: INV-2026-12-11-001 (sequence restarts each day).
String invoiceNumber(String dateKey, int seqOfDay) =>
    'INV-$dateKey-${seqOfDay.toString().padLeft(3, '0')}';

/// Next invoice sequence for a day, from the invoice numbers already used
/// that day (max + 1, starting at 1).
int nextInvoiceSeq(Iterable<String> todaysNumbers, String dateKey) {
  var max = 0;
  for (final n in todaysNumbers) {
    final m = RegExp('^INV-$dateKey-(\\d+)\$').firstMatch(n);
    if (m != null) {
      final v = int.tryParse(m.group(1)!);
      if (v != null && v > max) max = v;
    }
  }
  return max + 1;
}

/// One mixed-invoice line: stock / printing / service / custom / online /
/// recharge. Load and Online used to be invoice lines only on their own
/// screens; an invoice may now carry them too (online Send / recharge lines
/// post money exactly like their own screens do). A 'custom' line is a
/// free-text line (name + price + qty) that exists only on its invoice —
/// it never creates a permanent service and never touches stock.
class InvoiceLine {
  final String
  kind; // 'product' | 'printing' | 'service' | 'custom' | 'online' | 'recharge'
  final String name;
  final double price;
  final int qty;
  final String? productId; // stock line only
  /// Online line only: the provider account the money leaves/enters
  /// (e.g. 'Easypaisa'); recharge line only: the network (e.g. 'Jazz').
  final String? provider;

  /// Online line only: the actual amount transferred. [price] is the fee
  /// (commission) on an online line; the transferred amount is [txnAmount].
  /// When null, [price] is treated as the transferred amount and the fee
  /// is computed from it.
  final double? txnAmount;
  const InvoiceLine({
    required this.kind,
    required this.name,
    required this.price,
    this.qty = 1,
    this.productId,
    this.provider,
    this.txnAmount,
  });

  double get total => roundMoney(price * qty);
}

/// Commission on a recharge of [amount] at the standard Rs 10 / Rs 1,000.
double rechargeCommissionFor(double amount) =>
    amount <= 0 ? 0 : roundMoney(amount / 1000 * 10);

/// Splits a Paid-now amount across invoice line groups, proportional to
/// each group's total. The last group takes the rounding remainder, so the
/// split always adds up to [paid]. [paid] is clamped to [0, group total].
///
/// Each group: (cat, total, profit). Each share: (cat, total, profit,
/// paid, udhar).
List<({String cat, double total, double profit, double paid, double udhar})>
allocPaid(
  List<({String cat, double total, double profit})> groups,
  double paid,
) {
  final tot = groups.fold(0.0, (a, g) => a + g.total);
  final p = roundMoney(paid.clamp(0, tot));
  var assigned = 0.0;
  final out =
      <
        ({String cat, double total, double profit, double paid, double udhar})
      >[];
  for (var i = 0; i < groups.length; i++) {
    final g = groups[i];
    double share;
    if (i == groups.length - 1) {
      share = roundMoney(p - assigned);
    } else {
      share = tot > 0 ? roundMoney(p * g.total / tot) : 0;
      assigned = roundMoney(assigned + share);
    }
    out.add((
      cat: g.cat,
      total: roundMoney(g.total),
      profit: roundMoney(g.profit),
      paid: share,
      udhar: roundMoney(g.total - share),
    ));
  }
  return out;
}

({double subtotal, double total, double due}) invoiceTotals(
  Iterable<InvoiceLine> lines,
  double paidNow,
) {
  final total = roundMoney(lines.fold(0.0, (a, l) => a + l.total));
  final due = roundMoney((total - paidNow).clamp(0, double.infinity));
  return (subtotal: total, total: total, due: due);
}

// ---------------------------------------------------------------------------
// Printing — small (quick) vs linked jobs
// ---------------------------------------------------------------------------

/// Splits printing rows into Quick (small / unknown customer) vs Linked
/// totals for a day. A row counts as linked when it has a customer name.
({double smallTotal, double linkedTotal, int smallCount, int linkedCount})
printingDaySplit(Iterable<Map<String, dynamic>> rows) {
  var smallTotal = 0.0;
  var linkedTotal = 0.0;
  var smallCount = 0;
  var linkedCount = 0;
  for (final r in rows) {
    final amt = (r['amount'] as num?)?.toDouble() ?? 0;
    final linked = ((r['customer'] as String?) ?? '').trim().isNotEmpty;
    if (linked) {
      linkedTotal += amt;
      linkedCount++;
    } else {
      smallTotal += amt;
      smallCount++;
    }
  }
  return (
    smallTotal: roundMoney(smallTotal),
    linkedTotal: roundMoney(linkedTotal),
    smallCount: smallCount,
    linkedCount: linkedCount,
  );
}

/// WhatsApp message sent when a linked print job is Done.
String printReadyMessage({required double amount}) =>
    'Assalam o Alaikum, your print is ready. '
    'Afzal E Services, Rs ${amount.toStringAsFixed(0)}';

// ---------------------------------------------------------------------------
// Dashboard money boxes + Cash Close
// ---------------------------------------------------------------------------

/// Total Money = Cash in Shop + Load Balance (all companies) + Online
/// Accounts total.
double totalMoney({
  required double cash,
  required double loadTotal,
  required double onlineTotal,
}) => roundMoney(cash + loadTotal + onlineTotal);

/// Today's Profit = Total Earned today − Expenses today.
/// [earnedToday] is the sum of today's sales 'profit' (product margin,
/// full service/printing fee, load commission, online fee).
double profitToday({
  required double earnedToday,
  required double expensesToday,
}) => roundMoney(earnedToday - expensesToday);

/// Cash Close snapshot. [closingCash] is the live cash balance (already
/// reflects Buy Load, sales, expenses — Buy Load is NOT subtracted again).
/// [total] = Cash + Load + Online. Profit = earned − expenses.
class CashClose {
  final double cashStarted;
  final double closingCash;
  final double loadTotal;
  final double onlineTotal;
  final double total;
  final double earnedToday;
  final double expensesToday;
  final double profit;
  const CashClose({
    required this.cashStarted,
    required this.closingCash,
    required this.loadTotal,
    required this.onlineTotal,
    required this.total,
    required this.earnedToday,
    required this.expensesToday,
    required this.profit,
  });
}

CashClose cashClose({
  required double cashStarted,
  required double closingCash,
  required double loadTotal,
  required double onlineTotal,
  required double earnedToday,
  required double expensesToday,
}) {
  final total = totalMoney(
    cash: closingCash,
    loadTotal: loadTotal,
    onlineTotal: onlineTotal,
  );
  return CashClose(
    cashStarted: cashStarted,
    closingCash: closingCash,
    loadTotal: loadTotal,
    onlineTotal: onlineTotal,
    total: total,
    earnedToday: earnedToday,
    expensesToday: expensesToday,
    profit: profitToday(earnedToday: earnedToday, expensesToday: expensesToday),
  );
}

// ---------------------------------------------------------------------------
// Reports — best / slowest category
// ---------------------------------------------------------------------------

/// Best (highest earned) and slowest (lowest earned, among categories with
/// any earning) category. Returns ('—', '—') when there is nothing.
({String best, String slowest}) bestSlowestCategory(
  Map<String, double> earnedByCategory,
) {
  final nonEmpty = earnedByCategory.entries.where((e) => e.value > 0).toList();
  if (nonEmpty.isEmpty) return (best: '—', slowest: '—');
  nonEmpty.sort((a, b) => b.value.compareTo(a.value));
  return (best: nonEmpty.first.key, slowest: nonEmpty.last.key);
}

/// Fallback rate for the other print types (Photocopy / Photo / Scanning /
/// ID Card …): the stored per-type rate when set (> 0), otherwise the flat
/// B&W rate (Rs 20). No fixed rate is invented for these types.
double otherPrintRate({
  required String type,
  required Map<String, dynamic> storedRates,
  double bwRate = 20,
}) {
  final stored = (storedRates[type] as num?)?.toDouble() ?? 0;
  return stored > 0 ? stored : bwRate;
}
