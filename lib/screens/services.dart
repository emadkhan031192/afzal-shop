import 'package:flutter/material.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/store_scope.dart';
import '../widgets/thank_you.dart';

/// Services tab: the services list plus the TO-DO LIST.
///
/// To-do tasks have customer, service, price, priority High/Med/Low,
/// filters Today / All / Done / Tomorrow, a progress bar "X/Y done", an
/// Add-task input, and an "Add Order to To-Do" button. Creating an order
/// auto-adds a to-do; ticking a to-do done offers to mark its linked order
/// Completed (which then opens the Thank You flow).
class ServicesScreen extends StatefulWidget {
  const ServicesScreen({super.key, required this.store});
  final ShopStore store;

  @override
  State<ServicesScreen> createState() => _ServicesScreenState();
}

class _ServicesScreenState extends State<ServicesScreen> {
  String _filter = 'Today';
  final _task = TextEditingController();
  final _taskCustomer = TextEditingController();
  String _priority = 'Med';

  ShopStore get store => widget.store;

  List<Map<String, dynamic>> get _todos {
    final today = Ui.todayKey();
    final tmr = DateTime.now().add(const Duration(days: 1));
    final tomorrowKey =
        '${tmr.year}-${tmr.month.toString().padLeft(2, '0')}-${tmr.day.toString().padLeft(2, '0')}';
    return store.col('todos').where((t) {
      switch (_filter) {
        case 'Today':
          return t['date'] == today;
        case 'Tomorrow':
          return t['date'] == tomorrowKey;
        case 'Done':
          return t['done'] == true;
        case 'All':
        default:
          return true;
      }
    }).toList();
  }

  Future<void> _addTask() async {
    final text = _task.text.trim();
    if (text.isEmpty) return;
    final price = await Ui.moneyPrompt(context, title: 'Price — $text');
    await store.add('todos', {
      'customer': _taskCustomer.text.trim(),
      'service': text,
      'price': price ?? 0.0,
      'priority': _priority,
      'done': false,
      'date': Ui.todayKey(),
      'orderId': '',
    });
    _task.clear();
    _taskCustomer.clear();
    if (mounted) Ui.snack(context, 'Task added.');
  }

  Future<void> _addOrderToTodo() async {
    final pending = store
        .col('orders')
        .where((o) => o['status'] != 'Completed')
        .toList();
    if (pending.isEmpty) {
      Ui.snack(context, 'No pending orders.');
      return;
    }
    final picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Add order to To-Do'),
        children: [
          for (final o in pending)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, o),
              child: Text(
                '${o['service']} — ${o['customer']} (${rs((o['total'] as num?)?.toDouble() ?? 0)})',
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await store.addTodoForOrder(picked);
    if (mounted) Ui.snack(context, 'Order added to To-Do.');
  }

  Future<void> _toggleTodo(Map<String, dynamic> t, bool done) async {
    await store.update('todos', t['id'] as String, {'done': done});
    final orderId = t['orderId'] as String? ?? '';
    if (done && orderId.isNotEmpty) {
      final orders = store.col('orders').where((o) => o['id'] == orderId);
      if (orders.isNotEmpty && orders.first['status'] != 'Completed') {
        final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Mark order Completed?'),
            content: Text(
              'This to-do is linked to order "${orders.first['service']}". '
              'Mark that order Completed too?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('No'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Yes, complete it'),
              ),
            ],
          ),
        );
        if (go == true && mounted) {
          await store.completeOrder(orderId);
          final o = orders.first;
          await showThankYou(
            context,
            store,
            orderId: orderId,
            customerName: (o['customer'] as String?)?.isNotEmpty == true
                ? o['customer'] as String
                : 'Customer',
            orderNo: orderId,
            total: (o['total'] as num?)?.toDouble() ?? 0,
            phone: (o['phone'] as String?) ?? '',
          );
        }
      }
    }
  }

  Future<void> _editService([Map<String, dynamic>? s]) async {
    final name = TextEditingController(text: s?['name'] as String? ?? '');
    var cat = (s?['cat'] as String?) ?? 'Other';
    const cats = [
      'Other',
      'Printing',
      'Design',
      'Online Services',
      'Videography',
      'Digital Marketing',
    ];
    if (!cats.contains(cat)) cat = 'Other';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(s == null ? 'Add service' : 'Edit service'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: Ui.dec('Service name'),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: cat,
                decoration: Ui.dec('Category'),
                items: [
                  for (final c in cats)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setDialogState(() => cat = v ?? 'Other'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    final price = await Ui.moneyPrompt(
      context,
      title: 'Default price — ${name.text.trim()}',
      initial: (s?['price'] as num?)?.toDouble() ?? 0,
    );
    if (s == null) {
      store.services.add({
        'id': ShopStore.newId('sv'),
        'name': name.text.trim(),
        'cat': cat,
        'price': price ?? 0.0,
      });
    } else {
      final i = store.services.indexWhere((e) => e['id'] == s['id']);
      if (i >= 0) {
        store.services[i] = {
          ...store.services[i],
          'name': name.text.trim(),
          'cat': cat,
          'price': price ?? 0.0,
        };
      }
    }
    await store.saveProfile();
    if (mounted && cat == 'Printing') {
      Ui.snack(
        context,
        'Printing service added — its price lives on the Printing tab.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final todos = _todos;
    final progress = todoProgress(
      store.col('todos').map((t) => t['done'] == true),
    );
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              'Services',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          // Web v16b part 1: printing services live on the Printing tab
          // (one price list) — this list shows non-printing only.
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              'Printing services live on the Printing tab — their prices '
              'are edited there.',
              style: TextStyle(color: ShopTheme.muted, fontSize: 12),
            ),
          ),
          ...store.nonPrintingServices().map(
            (s) => ListTile(
              leading: const Icon(Icons.design_services),
              title: Text(s['name'] as String),
              subtitle: Text(s['cat'] as String? ?? ''),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    rs((s['price'] as num?)?.toDouble() ?? 0),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    tooltip: 'Delete',
                    onPressed: () => confirmDeleteRecord(
                      context,
                      store,
                      'services',
                      s['id'] as String,
                    ),
                  ),
                ],
              ),
              onTap: () => _editService(s),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: OutlinedButton.icon(
              onPressed: () => _editService(),
              icon: const Icon(Icons.add),
              label: const Text('Add service'),
            ),
          ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'To-Do List',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${progress.done}/${progress.total} done'),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: todoProgressFraction(
                    store.col('todos').map((t) => t['done'] == true),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              children: [
                for (final f in ['Today', 'All', 'Done', 'Tomorrow'])
                  ChoiceChip(
                    label: Text(f),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                TextField(
                  controller: _taskCustomer,
                  decoration: Ui.dec('Customer (optional)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _task,
                  decoration: Ui.dec('New task — e.g. CV for Ahmed'),
                  onSubmitted: (_) => _addTask(),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    DropdownButton<String>(
                      value: _priority,
                      items: const [
                        DropdownMenuItem(value: 'High', child: Text('High')),
                        DropdownMenuItem(value: 'Med', child: Text('Med')),
                        DropdownMenuItem(value: 'Low', child: Text('Low')),
                      ],
                      onChanged: (v) => setState(() => _priority = v ?? 'Med'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: _addTask,
                        child: const Text('Add task'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _addOrderToTodo,
                      child: const Text('Add Order to To-Do'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (todos.isEmpty)
            Ui.empty('No tasks for this filter.')
          else
            ...todos.map((t) {
              final done = t['done'] == true;
              final pr = (t['priority'] as String?) ?? 'Med';
              return CheckboxListTile(
                value: done,
                title: Text(
                  t['service'] as String? ?? '',
                  style: TextStyle(
                    decoration: done ? TextDecoration.lineThrough : null,
                  ),
                ),
                subtitle: Text(
                  '${t['customer'] ?? ''} · ${rs((t['price'] as num?)?.toDouble() ?? 0)} · ${t['date'] ?? ''}',
                ),
                secondary: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Chip(
                      label: Text(pr),
                      backgroundColor: pr == 'High'
                          ? ShopTheme.orange
                          : pr == 'Low'
                          ? ShopTheme.green
                          : Colors.amber,
                      labelStyle: const TextStyle(color: Colors.white),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      tooltip: 'Delete',
                      onPressed: () => confirmDeleteRecord(
                        context,
                        store,
                        'todos',
                        t['id'] as String,
                      ),
                    ),
                  ],
                ),
                onChanged: (v) => _toggleTodo(t, v ?? false),
              );
            }),
        ],
      ),
    );
  }
}
