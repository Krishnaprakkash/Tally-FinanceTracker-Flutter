import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'sync_engine.dart';

/// One event whenever the server may have something new: a change to a synced
/// table, or the channel (re)joining, since changes may have been missed before.
/// The event carries no data: the pull fetches it. Listening subscribes,
/// cancelling unsubscribes.
Stream<void> serverChanges(SupabaseClient client) {
  RealtimeChannel? channel;
  late final StreamController<void> events;
  void signal() {
    if (!events.isClosed) events.add(null);
  }

  events = StreamController<void>(
    onListen: () {
      final c = channel = client.channel('sync');
      for (final table in pulledTables) {
        c.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          callback: (_) => signal(),
        );
      }
      c.subscribe((status, _) {
        if (status == RealtimeSubscribeStatus.subscribed) signal();
      });
    },
    onCancel: () async {
      final c = channel;
      if (c != null) await client.removeChannel(c);
    },
  );
  return events.stream;
}

/// One event each time the phone gets a network connection (and one on listen
/// if it already has one).
Stream<void> networkRegained() => Connectivity()
    .onConnectivityChanged
    .map((results) => results.any((r) => r != ConnectivityResult.none))
    .distinct()
    .where((connected) => connected);
