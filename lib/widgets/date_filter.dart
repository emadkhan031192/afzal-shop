import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Phase 4.1 — one date bar, same place and same behaviour on every
/// money screen (Dashboard, Sales/Invoices, Load, Printing, Online,
/// Reports). Default = today. Shows the selected date clearly, with a
/// "Today" button to jump back. The screen filters its lists/summaries
/// by the picked date — never today's data mislabelled as another date.
class DateFilterBar extends StatelessWidget {
  const DateFilterBar({
    super.key,
    required this.dateKey,
    required this.onPick,
  });

  /// Selected date as 'yyyy-MM-dd'.
  final String dateKey;

  /// Called with the newly picked date.
  final ValueChanged<DateTime> onPick;

  @override
  Widget build(BuildContext context) {
    final isToday = Ui.isTodayKey(dateKey);
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: Ui.dateOfKey(dateKey),
                firstDate: DateTime(2024),
                lastDate: DateTime.now(),
              );
              if (picked != null) onPick(picked);
            },
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text(
              isToday
                  ? 'Showing: Today · ${Ui.displayDate(dateKey)}'
                  : 'Showing: ${Ui.displayDate(dateKey)}',
            ),
          ),
        ),
        if (!isToday) ...[
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => onPick(DateTime.now()),
            child: const Text('Today'),
          ),
        ],
      ],
    );
  }
}
