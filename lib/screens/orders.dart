import 'package:flutter/material.dart';

import '../core/logic.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../widgets/store_scope.dart';
import '../widgets/thank_you.dart';

/// Orders: Pending / In Progress / Completed filter, status change, and
/// the Online Apply tracker fields per order (jobName, lastDate, cnic,
/// docsReceived, feePaid, applied). Completing an order is guarded — it
/// never creates a duplicate sale (see store.completeOrder).
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, required this.store});
  final ShopStore store;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String _filter = 'Pending';

  ShopStore get store => widget.store;

  Future<void> _openOrder(Map<String, dynamic> order) async {
    final jobName = TextEditingController(
      text: order['jobName'] as String? ?? '',
    );
    final lastDate = TextEditingController(
      text: order['lastDate'] as String? ?? '',
    );
    final cnic = TextEditingController(text: order['cnic'] as String? ?? '');
    var docs = order['docsReceived'] == true;
    var fee = order['feePaid'] == true;
    var applied = order['applied'] == true;
    var status = (order['status'] as String?) ?? 'Pending';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(order['service'] as String? ?? 'Order'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Customer: ${order['customer'] ?? ''}'),
                Text('Phone: ${order['phone'] ?? ''}'),
                Text('Total: ${rs((order['total'] as num?)?.toDouble() ?? 0)}'),
                Text(
                  'Balance: ${rs((order['balance'] as num?)?.toDouble() ?? 0)}',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Online Apply tracker',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                TextField(controller: jobName, decoration: Ui.dec('Job name')),
                const SizedBox(height: 8),
                TextField(
                  controller: lastDate,
                  decoration: Ui.dec('Last date (yyyy-mm-dd)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: cnic,
                  keyboardType: TextInputType.number,
                  decoration: Ui.dec('CNIC'),
                ),
                CheckboxListTile(
                  value: docs,
                  title: const Text('Documents received'),
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) => setD(() => docs = v ?? false),
                ),
                CheckboxListTile(
                  value: fee,
                  title: const Text('Fee paid'),
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) => setD(() => fee = v ?? false),
                ),
                CheckboxListTile(
                  value: applied,
                  title: const Text('Applied'),
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) => setD(() => applied = v ?? false),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  decoration: Ui.dec('Status'),
                  items: const [
                    DropdownMenuItem(value: 'Pending', child: Text('Pending')),
                    DropdownMenuItem(
                      value: 'In Progress',
                      child: Text('In Progress'),
                    ),
                    DropdownMenuItem(
                      value: 'Completed',
                      child: Text('Completed'),
                    ),
                  ],
                  onChanged: (v) => setD(() => status = v ?? status),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (result != 'save') return;
    final wasCompleted = order['status'] == 'Completed';
    await store.update('orders', order['id'] as String, {
      'jobName': jobName.text.trim(),
      'lastDate': lastDate.text.trim(),
      'cnic': cnic.text.trim(),
      'docsReceived': docs,
      'feePaid': fee,
      'applied': applied,
      'status': status,
    });
    if (status == 'Completed' && !wasCompleted) {
      await store.completeOrder(order['id'] as String);
      if (!mounted) return;
      await showThankYou(
        context,
        store,
        orderId: order['id'] as String,
        customerName: (order['customer'] as String?)?.isNotEmpty == true
            ? order['customer'] as String
            : 'Customer',
        orderNo: order['id'] as String,
        total: (order['total'] as num?)?.toDouble() ?? 0,
        phone: (order['phone'] as String?) ?? '',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders =
        store.col('orders').where((o) {
          if (_filter == 'All') return true;
          return o['status'] == _filter;
        }).toList()..sort(
          (a, b) => ((b['ts'] as num?) ?? 0).compareTo((a['ts'] as num?) ?? 0),
        );
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              children: [
                for (final f in ['Pending', 'In Progress', 'Completed', 'All'])
                  ChoiceChip(
                    label: Text(f),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
              ],
            ),
          ),
          Expanded(
            child: orders.isEmpty
                ? Ui.empty('No $_filter orders.')
                : ListView.builder(
                    itemCount: orders.length,
                    itemBuilder: (ctx, i) {
                      final o = orders[i];
                      final status = o['status'] as String? ?? 'Pending';
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: status == 'Completed'
                              ? ShopTheme.green
                              : status == 'In Progress'
                              ? ShopTheme.orange
                              : ShopTheme.navy,
                          child: Icon(
                            status == 'Completed'
                                ? Icons.check
                                : Icons.pending_actions,
                            color: Colors.white,
                          ),
                        ),
                        title: Text(o['service'] as String? ?? 'Order'),
                        subtitle: Text(
                          '${o['customer'] ?? ''} · ${rs((o['total'] as num?)?.toDouble() ?? 0)}'
                          '${(o['jobName'] as String?)?.isNotEmpty == true ? ' · Job: ${o['jobName']}' : ''}'
                          '${(o['lastDate'] as String?)?.isNotEmpty == true ? ' · Last date ${o['lastDate']}' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(status),
                            IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                color: Colors.red,
                              ),
                              tooltip: 'Delete',
                              onPressed: () => confirmDeleteRecord(
                                context,
                                store,
                                'orders',
                                o['id'] as String,
                              ),
                            ),
                          ],
                        ),
                        onTap: () => _openOrder(o),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
