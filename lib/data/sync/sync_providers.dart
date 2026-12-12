import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/auth/session_provider.dart';
import '../providers.dart';
import 'supabase_remote.dart';
import 'sync_engine.dart';
import 'sync_remote.dart';
import 'sync_triggers.dart';

final syncRemoteProvider = Provider<SyncRemote>(
  (ref) => SupabaseRemote(Supabase.instance.client),
);

final syncEngineProvider = Provider<SyncEngine>(
  (ref) =>
      SyncEngine(ref.watch(databaseProvider), ref.watch(syncRemoteProvider)),
);

class SyncStatus {
  const SyncStatus({
    this.online = true,
    this.syncing = false,
    this.pending = 0,
    this.rejected = 0,
    this.lastSyncedAt,
    this.rejectedError,
    this.notice,
  });

  /// False after a sync failed to reach the server.
  final bool online;
  final bool syncing;

  /// Local changes waiting to be pushed.
  final int pending;

  /// Local changes the server refused.
  final int rejected;
  final DateTime? lastSyncedAt;
  final String? rejectedError;

  /// A change the server undid during the last sync.
  final String? notice;

  SyncStatus copyWith({
    bool? online,
    bool? syncing,
    int? pending,
    int? rejected,
    DateTime? lastSyncedAt,
    String? Function()? rejectedError,
    String? Function()? notice,
  }) => SyncStatus(
    online: online ?? this.online,
    syncing: syncing ?? this.syncing,
    pending: pending ?? this.pending,
    rejected: rejected ?? this.rejected,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    rejectedError: rejectedError != null ? rejectedError() : this.rejectedError,
    notice: notice != null ? notice() : this.notice,
  );
}

/// Wait before retry number [failures] (1-based): 2s, 4s, 8s … up to 5 min.
Duration retryDelay(int failures) =>
    Duration(seconds: min(300, 1 << min(failures, 9)));

/// Runs the engine while this device is a member: on start (the initial full
/// sync after joining), after each local write, and with backoff after a failure.
/// While the app is in the foreground it also syncs on realtime changes and when
/// the network returns. In the background it listens to nothing; coming back
/// syncs everything since the cursor.
class SyncController extends Notifier<SyncStatus> {
  Timer? _retry;
  Timer? _changed;
  StreamSubscription<void>? _server;
  StreamSubscription<void>? _network;
  bool _foreground = true;
  int _failures = 0;
  bool _running = false;
  bool _again = false;

  @override
  SyncStatus build() {
    final memberId = ref.watch(
      sessionProvider.select((s) => s.value?.memberId),
    );
    if (memberId == null) return const SyncStatus();

    final db = ref.watch(databaseProvider);
    var newestSeen = 0;
    final sub = db.select(db.outbox).watch().listen((entries) {
      final waiting = entries.where((e) => e.parkedAt == null).toList();
      final rejected = entries.where((e) => e.parkedAt != null).toList();
      state = state.copyWith(
        pending: waiting.length,
        rejected: rejected.length,
        rejectedError: () => rejected.firstOrNull?.lastError,
      );
      // Only a new entry starts a sync; the engine's own updates do not.
      final newest = entries.fold(0, (m, e) => max(m, e.id));
      if (newest > newestSeen) {
        newestSeen = newest;
        unawaited(syncNow());
      }
    });
    final lifecycle = AppLifecycleListener(
      onShow: () {
        _foreground = true;
        _listen();
        _wake();
      },
      onHide: () {
        _foreground = false;
        _stopListening();
      },
    );
    final appState = WidgetsBinding.instance.lifecycleState;
    _foreground =
        appState == null ||
        appState == AppLifecycleState.resumed ||
        appState == AppLifecycleState.inactive;
    if (_foreground) _listen();
    ref.onDispose(() {
      unawaited(sub.cancel());
      lifecycle.dispose();
      _stopListening();
    });

    Future.microtask(() async {
      await _loadLastSynced();
      await syncNow();
    });
    return const SyncStatus();
  }

  void _listen() {
    _stopListening();
    // Errors are ignored: without these the app still syncs on writes and resume.
    _server = serverChanges(Supabase.instance.client).listen(
      // A burst of changes (a first sync, another phone catching up) is one pull.
      (_) => _changed ??= Timer(const Duration(seconds: 1), () {
        _changed = null;
        unawaited(syncNow());
      }),
      onError: (Object _) {},
    );
    _network = networkRegained().listen((_) => _wake(), onError: (Object _) {});
  }

  void _stopListening() {
    unawaited(_server?.cancel());
    unawaited(_network?.cancel());
    _changed?.cancel();
    _retry?.cancel();
    _server = _network = null;
    _changed = null;
  }

  /// Sync because things may have improved, so any backoff starts over.
  void _wake() {
    _failures = 0;
    unawaited(syncNow());
  }

  Future<void> _loadLastSynced() async {
    final db = ref.read(databaseProvider);
    final rows =
        await (db.select(db.syncState)
              ..where((s) => s.lastPulledAt.isNotNull())
              ..orderBy([(s) => OrderingTerm.asc(s.lastPulledAt)])
              ..limit(1))
            .get();
    if (!ref.mounted || rows.isEmpty) return;
    state = state.copyWith(lastSyncedAt: rows.single.lastPulledAt);
  }

  /// Also called while one is running, in which case another follows it.
  Future<void> syncNow() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    _retry?.cancel();
    try {
      do {
        _again = false;
        if (!ref.mounted) return;
        state = state.copyWith(syncing: true, notice: () => null);
        final notices = await ref.read(syncEngineProvider).sync();
        if (!ref.mounted) return;
        _failures = 0;
        state = state.copyWith(
          online: true,
          lastSyncedAt: DateTime.now(),
          notice: () => notices.firstOrNull,
        );
      } while (_again);
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(online: false);
      // No retries in the background: coming back syncs anyway.
      if (_foreground) {
        _retry = Timer(retryDelay(++_failures), () => unawaited(syncNow()));
      }
    } finally {
      _running = false;
      if (ref.mounted) state = state.copyWith(syncing: false);
    }
  }

  Future<void> retryRejected() async {
    await ref.read(syncEngineProvider).retryParked();
    await syncNow();
  }
}

final syncProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);
