import 'package:flutter/widgets.dart';

import '../data/visit_store.dart';

/// Hands the store down the tree and rebuilds what depends on it. One
/// [InheritedNotifier] instead of a state-management package: the app has one
/// piece of shared state.
class VisitScope extends InheritedNotifier<VisitStore> {
  const VisitScope({
    required VisitStore super.notifier,
    required super.child,
    super.key,
  });

  static VisitStore of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VisitScope>()!.notifier!;

  /// For callbacks that act but do not rebuild.
  static VisitStore read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<VisitScope>()!.notifier!;
}
