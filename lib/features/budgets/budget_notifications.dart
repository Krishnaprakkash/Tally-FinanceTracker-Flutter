import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../data/budgets.dart';
import '../../data/providers.dart';
import '../auth/session_provider.dart';

/// The Android side of budget alerts.
class BudgetNotifications {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;
  bool _asked = false;

  /// Whether notifications may be shown, asking the first time if not.
  Future<bool> allowed() async {
    await (_ready ??= _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    ));
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return false;
    if (await android.areNotificationsEnabled() ?? false) return true;
    if (_asked) return false;
    _asked = true;
    return await android.requestNotificationsPermission() ?? false;
  }

  Future<bool> show(BudgetAlert alert) async {
    if (!await allowed()) return false;
    final over = alert.threshold >= 100;
    await _plugin.show(
      // One per category, so the 100% alert replaces the 80% one.
      id: alert.categoryId.hashCode & 0x7fffffff,
      title: over
          ? '${alert.categoryName} budget used up'
          : '${alert.categoryName} budget is ${alert.threshold}% used',
      body:
          '${formatPaise(alert.spentMinor)} of '
          '${formatPaise(alert.limitMinor)} spent this month',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'budgets',
          'Budget alerts',
          channelDescription: 'When spending nears or reaches a budget',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
    return true;
  }
}

final budgetNotificationsProvider = Provider<BudgetNotifications>(
  (ref) => BudgetNotifications(),
);

/// Checks budgets while this device is a member: on start, after every change to
/// the data they depend on (a local write or a pull), and on resume, since the
/// month may have turned.
final budgetAlertsProvider = Provider<void>((ref) {
  final memberId = ref.watch(sessionProvider.select((s) => s.value?.memberId));
  if (memberId == null) return;

  final db = ref.watch(databaseProvider);
  final alerter = BudgetAlerter(
    db,
    ref.watch(budgetNotificationsProvider).show,
  );
  Timer? pending;
  // A pull arrives table by table and page by page: wait for it to settle.
  void schedule() {
    pending?.cancel();
    pending = Timer(const Duration(seconds: 2), () {
      // A failed alert is not marked as sent, so the next change retries it.
      unawaited(alerter.check().catchError((Object _) {}));
    });
  }

  final changes = db
      .tableUpdates(
        TableUpdateQuery.onAllTables([
          db.budgets,
          db.transactions,
          db.categories,
        ]),
      )
      .listen((_) => schedule());
  final lifecycle = AppLifecycleListener(onShow: schedule);
  schedule();
  ref.onDispose(() {
    pending?.cancel();
    unawaited(changes.cancel());
    lifecycle.dispose();
  });
});
