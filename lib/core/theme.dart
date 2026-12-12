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
  static String dateKeyOf(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static String todayKey() => dateKeyOf(DateTime.now());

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
    return DateTime.now();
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
    final n = d ?? DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}';
  }

  static String fmtDate(String ymd) => ymd; // stored as yyyy-MM-dd already

  static InputDecoration dec(String label, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint);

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
  }) async {
    final c = TextEditingController(text: initial ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          keyboardType: keyboard,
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
  }) async {
    final c = TextEditingController(
      text: initial == 0 ? '' : initial.toStringAsFixed(0),
    );
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: dec('Amount (Rs)'),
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
    if (v == null || v.isEmpty) return null;
    return double.tryParse(v);
  }

  static void snack(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
