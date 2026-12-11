import 'package:flutter/material.dart';

import '../data/store.dart';

/// Inherited holder for the [ShopStore] so pushed pages can find it.
/// (Lives here — not in screens/more.dart — so the Money screens and the
/// More hub can both use it without a circular import.)
class StoreScope extends InheritedWidget {
  const StoreScope({super.key, required this.store, required super.child});
  final ShopStore store;

  static StoreScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StoreScope>()!;

  @override
  bool updateShouldNotify(StoreScope oldWidget) => store != oldWidget.store;
}

/// The More pages are pushed without the store in scope, so they read it
/// from the nearest [StoreScope] ancestor (installed by the app shell).
ShopStore storeOf(BuildContext context) => StoreScope.of(context).store;
