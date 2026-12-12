import 'package:flutter/material.dart';

import '../core/crash_log.dart';
import '../data/store.dart';

/// Inherited holder for the [ShopStore] so pushed pages can find it.
/// (Lives here — not in screens/more.dart — so the Money screens and the
/// More hub can both use it without a circular import.)
class StoreScope extends InheritedWidget {
  StoreScope({super.key, required this.store, required super.child}) {
    // Safety net (2026-12-11 Home-shortcut crash): a page pushed by
    // MaterialApp's Navigator sits ABOVE the shell that installs this
    // scope, so its build context has no scope ancestor. Remember the
    // most recently installed store so [storeOf] can still resolve it
    // instead of crashing. There is exactly one live shop store at a
    // time, and every scope in the app carries that same store.
    _current = store;
  }
  final ShopStore store;

  static ShopStore? _current;

  /// The store of the most recently built scope, if any.
  static ShopStore? get current => _current;

  /// Nullable lookup — never throws.
  static StoreScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StoreScope>();

  /// The nearest scope. Throws a READABLE error — recorded in CrashLog
  /// for Settings → Diagnostics — instead of a bare null-check crash
  /// when the page has no scope ancestor at all.
  static StoreScope of(BuildContext context) {
    final scope = maybeOf(context);
    if (scope != null) return scope;
    final error = StateError(
      'No StoreScope above this page: the page was opened without a '
      'store in scope and no shop shell is running. This is a bug — '
      'please report it from Settings → Diagnostics.',
    );
    CrashLog.record(error, StackTrace.current);
    throw error;
  }

  @override
  bool updateShouldNotify(StoreScope oldWidget) => store != oldWidget.store;
}

/// The More pages are pushed without the store in scope, so they read it
/// from the nearest [StoreScope] ancestor (installed by the app shell).
///
/// Falls back to the last installed store ([StoreScope.current]) — the
/// safety net for routes pushed above the shell's scope, where no scope
/// ancestor exists. Only when no store exists at all does this throw,
/// with a readable message recorded in CrashLog for Settings →
/// Diagnostics, never a bare "Null check operator used on a null value".
ShopStore storeOf(BuildContext context) {
  final scope = StoreScope.maybeOf(context);
  if (scope != null) return scope.store;
  final current = StoreScope.current;
  if (current != null) return current;
  final error = StateError(
    'No ShopStore found: the page was opened without a store and no '
    'shop shell is running. This is a bug — please report it from '
    'Settings → Diagnostics.',
  );
  CrashLog.record(error, StackTrace.current);
  throw error;
}

/// Push a store-backed page the way the shop does it: the store travels
/// with the page BOTH as an explicit constructor argument (callers pass
/// `store:`) and as a [StoreScope] around the pushed route, so the page
/// and everything inside it (fields, dialogs) can resolve it. Use this
/// for every Navigator.push of a store-backed page so a future page can
/// never hit the missing-scope crash again.
Future<T?> pushStorePage<T>(
  BuildContext context,
  ShopStore store,
  Widget page,
) {
  return Navigator.push<T>(
    context,
    MaterialPageRoute(
      builder: (_) => StoreScope(store: store, child: page),
    ),
  );
}
