import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Phase 4.1 — one date bar, same place and same behaviour on every
/// money screen (Dashboard, Sales/Invoices, Load, Printing, Online,
/// Reports). Default = today. Shows the selected date clearly, with a
/// "Today" button to jump back. The screen filters its lists/summaries
/// by the picked date — never today's data mislabelled as another date.
///
/// Dates are Pakistan dates (Asia/Karachi, v16.1c). When [showTime] is
/// set (Dashboard only, v16.1d), today's label also carries the current
/// PKT time — "Showing: Today · 13 Dec 2026 · 12:03 AM". A past date
/// never shows "now".
class DateFilterBar extends StatelessWidget {
  const DateFilterBar({
    super.key,
    required this.dateKey,
    required this.onPick,
    this.showTime = false,
  });

  /// Selected date as 'yyyy-MM-dd'.
  final String dateKey;

  /// Called with the newly picked date.
  final ValueChanged<DateTime> onPick;

  /// Show the current PKT time next to today's date (Dashboard only).
  final bool showTime;

  @override
  Widget build(BuildContext context) {
    final isToday = Ui.isTodayKey(dateKey);
    final label = isToday
        ? 'Showing: Today · ${Ui.displayDate(dateKey)}'
              '${showTime ? ' · ${Ui.pkTimeStr()}' : ''}'
        : 'Showing: ${Ui.displayDate(dateKey)}';
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: Ui.dateOfKey(dateKey),
                firstDate: DateTime(2024),
                lastDate: Ui.nowPk(),
              );
              if (picked != null) onPick(picked);
            },
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text(label),
          ),
        ),
        if (!isToday) ...[
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => onPick(Ui.nowPk()),
            child: const Text('Today'),
          ),
        ],
      ],
    );
  }
}
