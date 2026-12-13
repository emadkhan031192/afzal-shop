import 'package:flutter/material.dart';

/// Afzal E Services brand.
class ShopTheme {
  static const navy = Color(0xFF1C1B2E);
  static const green = Color(0xFF5ABF93);
  static const orange = Color(0xFFF05028);
  static const bg = Color(0xFFF4F5F7);
  static const card = Colors.white;
  static const ink = Color(0xFF1C1B2E);
  static const muted = Color(0xFF6B7280);

  /// Font options offered in Settings → Font. 'System' means the
  /// platform default (no family set). No font files are bundled in
  /// pubspec, so Poppins / Syne / Outfit / Inter fall back to the
  /// system font on a device without them — that is expected.
  static const fontOptions = ['Poppins', 'Syne', 'Outfit', 'Inter', 'System'];
  static const defaultFontFamily = 'Poppins';

  /// Live font choice. [MyApp] rebuilds its MaterialApp from this;
  /// the shop shell syncs it from `store.fontFamily` and Settings
  /// updates it when the user picks a font.
  static final ValueNotifier<String> fontFamilyNotifier = ValueNotifier<String>(
    defaultFontFamily,
  );

  /// Theme for one font choice. 'System' (or anything unknown) maps to
  /// a null family — the platform default. Only the family changes;
  /// sizes and layout stay exactly as they were.
  static ThemeData themeFor(String fontFamily) {
    final family = fontFamily == 'System' ? null : fontFamily;
    return ThemeData(
      useMaterial3: true,
      fontFamily: family,
      colorScheme: ColorScheme.fromSeed(
        seedColor: navy,
        primary: navy,
        secondary: green,
        tertiary: orange,
      ),
      scaffoldBackgroundColor: bg,
      appBarTheme: const AppBarTheme(
        backgroundColor: navy,
        foregroundColor: Colors.white,
        centerTitle: false,
      ),
      cardTheme: const CardThemeData(
        color: card,
        elevation: 1,
        margin: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: green,
        foregroundColor: Colors.white,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    );
  }

  static ThemeData theme = themeFor(defaultFontFamily);
}

/// Small shared UI helpers.
class Ui {
  // --- Pakistan time (Asia/Karachi, UTC+5, no DST) — v16.1c ---
  // The device clock is the source (phone clock, set from internet /
  // network time); it is read in Asia/Karachi, never UTC, never the
  // device zone. A fixed +5h offset is correct for PKT — no timezone
  // package is needed.
  static const _pktOffset = Duration(hours: 5);

  /// The current instant read as a Pakistan wall-clock time.
  static DateTime nowPk() => DateTime.now().toUtc().add(_pktOffset);

  /// The Pakistan calendar date ('yyyy-MM-dd') of [instant] (defaults
  /// to now). A sale at 02:00 PKT 13 Dec is dated 2026-12-13; one at
  /// 22:00 PKT 12 Dec stays 2026-12-12.
  static String pkDateKeyOf([DateTime? instant]) =>
      dateKeyOf((instant ?? DateTime.now()).toUtc().add(_pktOffset));

  static String dateKeyOf(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static String todayKey() => pkDateKeyOf();

  /// 12-hour PKT clock, e.g. '12:03 AM', '02:30 PM' (2-digit hour,
  /// like the web's Intl hour:'2-digit').
  static String pkTimeStr([DateTime? instant]) {
    final p = (instant ?? DateTime.now()).toUtc().add(_pktOffset);
    final h12 = p.hour % 12 == 0 ? 12 : p.hour % 12;
    final hh = h12.toString().padLeft(2, '0');
    final mm = p.minute.toString().padLeft(2, '0');
    final ap = p.hour < 12 ? 'AM' : 'PM';
    return '$hh:$mm $ap';
  }

  /// PKT time of a saved epoch-ms timestamp (a sale's own time), or ''
  /// when there is none — never an invented time.
  static String pkTimeOfTs(int? ts) {
    if (ts == null || ts <= 0) return '';
    return pkTimeStr(DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true));
  }

  /// '13 Dec 2026 · 12:03 AM' — date + current PKT time (v16.1d).
  /// pkTimeStr shifts its argument itself, so pass the original
  /// instant — passing the already-shifted `p` would add +5h twice.
  static String pkDateTimeLabel([DateTime? instant]) {
    final p = (instant ?? DateTime.now()).toUtc().add(_pktOffset);
    return '${displayDate(dateKeyOf(p))} · ${pkTimeStr(instant)}';
  }

  /// '2026-12-10' → DateTime (falls back to today on bad input).
  static DateTime dateOfKey(String ymd) {
    final parts = ymd.split('-');
    if (parts.length == 3) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y != null && m != null && d != null) {
        return DateTime(y, m, d);
      }
    }
    return nowPk();
  }

  static bool isTodayKey(String ymd) => ymd == todayKey();

  /// '2026-12-10' → '10 Dec 2026' (the format shown by every date bar).
  static String displayDate(String ymd) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final d = dateOfKey(ymd);
    if (ymd.split('-').length != 3) return ymd;
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  static String monthKey([DateTime? d]) {
    final n = d ?? nowPk();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}';
  }

  /// 'This month (1–13 Dec)' — the dynamic month range for the Sales
  /// month boxes (v16.1b). [todayKey] defaults to today's PKT date.
  static String monthRangeLabel([String? todayKey]) {
    final t = todayKey ?? Ui.todayKey();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final d = dateOfKey(t);
    return 'This month (1–${d.day} ${months[d.month - 1]})';
  }

  static String fmtDate(String ymd) => ymd; // stored as yyyy-MM-dd already

  static InputDecoration dec(String label, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint);

  /// Amount chips (web v16.1e fix 10a): Rs 100 / 200 / 500 / 1000
  /// quick amounts for the money forms. Tapping one fills [controller]
  /// and calls [onPick] so the form's live preview updates.
  static Widget amountChips(
    TextEditingController controller, {
    required VoidCallback onPick,
  }) => Wrap(
    spacing: 8,
    children: [
      for (final v in [100, 200, 500, 1000])
        ActionChip(
          label: Text('Rs $v'),
          onPressed: () {
            controller.text = '$v';
            onPick();
          },
        ),
    ],
  );

  static Widget empty(String text) => Padding(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: Text(
        text,
        style: const TextStyle(color: ShopTheme.muted),
        textAlign: TextAlign.center,
      ),
    ),
  );

  static Future<String?> textPrompt(
    BuildContext context, {
    required String title,
    String? initial,
    String label = 'Value',
    TextInputType keyboard = TextInputType.text,
    bool obscure = false,
  }) async {
    final c = TextEditingController(text: initial ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          keyboardType: keyboard,
          obscureText: obscure,
          decoration: dec(label),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    return v;
  }

  static Future<double?> moneyPrompt(
    BuildContext context, {
    required String title,
    double initial = 0,
    // Fix 10a: when set, a "Full (Rs X)" chip fills the whole amount
    // (Pay Udhar).
    double? fullAmount,
  }) async {
    final c = TextEditingController(
      text: initial == 0 ? '' : initial.toStringAsFixed(0),
    );
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: c,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: dec('Amount (Rs)'),
              autofocus: true,
            ),
            const SizedBox(height: 8),
            // Fix 10a amount chips: Rs 100 / 200 / 500 / 1000.
            Wrap(
              spacing: 8,
              children: [
                if (fullAmount != null && fullAmount > 0)
                  ActionChip(
                    label: Text('Full (Rs ${fullAmount.toStringAsFixed(0)})'),
                    onPressed: () => c.text = fullAmount.toStringAsFixed(0),
                  ),
                for (final amt in [100, 200, 500, 1000])
                  ActionChip(
                    label: Text('Rs $amt'),
                    onPressed: () => c.text = '$amt',
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (v == null || v.isEmpty) return null;
    return double.tryParse(v);
  }

  static void snack(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
