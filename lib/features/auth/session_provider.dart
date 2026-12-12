import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_repository.dart';

/// The membership of this device: null means not set up (show onboarding).
/// Starts from the cached membership so the app opens offline, then confirms
/// with the server in the background.
class SessionNotifier extends AsyncNotifier<MemberInfo?> {
  @override
  Future<MemberInfo?> build() async {
    final repo = ref.read(authRepositoryProvider);
    if (!repo.hasSession) {
      await repo.cacheMembership(null);
      return null;
    }
    final cached = await repo.readCachedMembership();
    if (cached != null) {
      unawaited(_confirm());
      return cached;
    }
    // Session but no cache: setup may have been interrupted after redeem.
    try {
      final m = await repo.fetchMembership();
      await repo.cacheMembership(m);
      return m;
    } on Object {
      return null;
    }
  }

  Future<void> _confirm() async {
    final repo = ref.read(authRepositoryProvider);
    try {
      final m = await repo.fetchMembership();
      await repo.cacheMembership(m);
      state = AsyncData(m);
    } on Object {
      // Offline or server hiccup: keep the cached membership.
    }
  }

  /// Call after a successful create/redeem RPC.
  Future<void> refreshAfterSetup() async {
    final repo = ref.read(authRepositoryProvider);
    final m = await repo.fetchMembership();
    await repo.cacheMembership(m);
    state = AsyncData(m);
  }
}

final sessionProvider = AsyncNotifierProvider<SessionNotifier, MemberInfo?>(
  SessionNotifier.new,
);
