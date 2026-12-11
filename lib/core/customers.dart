/// Permanent-customer helpers — pure functions, unit-tested in
/// `test/customers_test.dart`.
///
/// A permanent customer is saved from a sale (tick box "Save this customer
/// permanently", ticked by default) or added manually on the Customers page.
/// Customers are MERGED BY PHONE NUMBER: saving a sale for a phone that
/// already exists updates that customer instead of creating a duplicate.
/// (A customer with no phone merges by exact name instead.)
library;

/// Search permanent customers by name or phone.
///
/// Returns matches only when [query] has at least 2 characters (typing a
/// name from 2 letters shows the dropdown). Matches on name substring
/// (case-insensitive) or on phone digits — so typing part of a phone number
/// finds the customer too. Phone matching ignores spaces/dashes and a
/// leading 0 / 92 country code on either side.
List<Map<String, dynamic>> searchCustomers(
  List<Map<String, dynamic>> customers,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.length < 2) return [];
  final qDigits = _digits(q);
  return customers.where((c) {
    final name = (c['name'] as String? ?? '').toLowerCase();
    if (name.contains(q)) return true;
    if (qDigits.length >= 2) {
      final phone = _digits((c['phone'] as String?) ?? '');
      if (phone.isEmpty) return false;
      // Match raw digits, or digits with the leading 0 / 92 stripped, so
      // "161185662", "03161185662" and "923161185662" all find each other.
      if (phone.contains(qDigits)) return true;
      if (_stripPrefix(phone).contains(_stripPrefix(qDigits))) return true;
    }
    return false;
  }).toList();
}

String _digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

String _stripPrefix(String digits) {
  var d = digits;
  if (d.startsWith('92')) d = d.substring(2);
  if (d.startsWith('0')) d = d.substring(1);
  return d;
}

/// Normalised phone key for merging: digits with any leading 0 / 92
/// stripped, so "03161185662" and "923161185662" are the same customer.
/// Empty when the customer has no usable phone number.
String customerPhoneKey(String? phone) {
  final d = _stripPrefix(_digits(phone ?? ''));
  return d.length >= 2 ? d : '';
}

/// Finds the existing customer that [incoming] merges into, if any:
/// same phone key first, otherwise the same name (case-insensitive) when
/// there is no phone. Returns null when this is a genuinely new customer.
Map<String, dynamic>? findMergeTarget(
  List<Map<String, dynamic>> customers,
  Map<String, dynamic> incoming,
) {
  final key = customerPhoneKey(incoming['phone'] as String?);
  if (key.isNotEmpty) {
    for (final c in customers) {
      if (customerPhoneKey(c['phone'] as String?) == key) return c;
    }
    return null;
  }
  final name = (incoming['name'] as String? ?? '').trim().toLowerCase();
  if (name.isEmpty) return null;
  for (final c in customers) {
    if ((c['name'] as String? ?? '').trim().toLowerCase() == name) return c;
  }
  return null;
}

/// Merges [incoming] into [existing] (both plain maps) and returns the
/// merged record. Non-empty incoming name/address/payment win; balance and
/// total spent ADD (a new sale's balance/spent accumulate on the khata);
/// last visit / last payment are stamped from the new sale. The id is
/// always the existing customer's — a merge never creates a second row.
Map<String, dynamic> mergeCustomerRecord(
  Map<String, dynamic> existing,
  Map<String, dynamic> incoming,
) {
  final out = Map<String, dynamic>.from(existing);
  final name = (incoming['name'] as String? ?? '').trim();
  if (name.isNotEmpty) out['name'] = name;
  final phone = (incoming['phone'] as String? ?? '').trim();
  if (phone.isNotEmpty) out['phone'] = phone;
  final address = (incoming['address'] as String? ?? '').trim();
  if (address.isNotEmpty) out['address'] = address;
  out['balance'] =
      ((existing['balance'] as num?)?.toDouble() ?? 0) +
      ((incoming['balance'] as num?)?.toDouble() ?? 0);
  out['totalSpent'] =
      ((existing['totalSpent'] as num?)?.toDouble() ?? 0) +
      ((incoming['totalSpent'] as num?)?.toDouble() ?? 0);
  final payment = (incoming['lastPayment'] as String? ?? '').trim();
  if (payment.isNotEmpty) out['lastPayment'] = payment;
  final lastVisit = incoming['lastVisit'] as String?;
  if (lastVisit != null && lastVisit.isNotEmpty) out['lastVisit'] = lastVisit;
  return out;
}
