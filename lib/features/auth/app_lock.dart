import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/secure_store.dart';
import 'session_provider.dart';

const relockAfter = Duration(seconds: 30);
const _enabledKey = 'app_lock_enabled';

class LockState {
  const LockState({required this.enabled, required this.locked});
  final bool enabled;
  final bool locked;

  LockState copyWith({bool? enabled, bool? locked}) => LockState(
    enabled: enabled ?? this.enabled,
    locked: locked ?? this.locked,
  );
}

/// Local-only app lock. On by default, per device, never synced.
class AppLockNotifier extends Notifier<LockState> {
  final _auth = LocalAuthentication();
  DateTime? _pausedAt;

  @override
  LockState build() {
    _load();
    return const LockState(enabled: true, locked: true);
  }

  Future<void> _load() async {
    final raw = await secureStorage.read(key: _enabledKey);
    final enabled = raw != 'false';
    state = state.copyWith(
      enabled: enabled,
      locked: enabled ? state.locked : false,
    );
  }

  void onPaused() => _pausedAt = DateTime.now();

  void onResumed() {
    final at = _pausedAt;
    _pausedAt = null;
    if (!state.enabled || at == null) return;
    if (DateTime.now().difference(at) >= relockAfter) {
      state = state.copyWith(locked: true);
    }
  }

  /// Unlocks if the phone's owner passes the check. Returns why it could not
  /// ask, or null when there is nothing to explain.
  Future<String?> unlock() async {
    if (!state.enabled) {
      state = state.copyWith(locked: false);
      return null;
    }
    try {
      // No screen lock set on the phone: nothing to check against.
      if (!await _auth.isDeviceSupported()) {
        state = state.copyWith(locked: false);
        return null;
      }
      final ok = await _auth.authenticate(
        localizedReason: 'Unlock Finance Tracker',
      );
      if (ok) state = state.copyWith(locked: false);
      return null;
    } on LocalAuthException catch (e) {
      switch (e.code) {
        // The screen lock was removed from the phone.
        case LocalAuthExceptionCode.noCredentialsSet:
          state = state.copyWith(locked: false);
          return null;
        // Backed out of the prompt, or one is already showing.
        case LocalAuthExceptionCode.userCanceled ||
            LocalAuthExceptionCode.systemCanceled ||
            LocalAuthExceptionCode.timeout ||
            LocalAuthExceptionCode.authInProgress:
          return null;
        case LocalAuthExceptionCode.temporaryLockout ||
            LocalAuthExceptionCode.biometricLockout:
          return 'Too many tries. Wait a moment, or lock and unlock your '
              'phone, then try again.';
        default:
          return "Couldn't check your fingerprint or PIN. Try again.";
      }
    }
  }

  Future<void> setEnabled(bool value) async {
    await secureStorage.write(key: _enabledKey, value: '$value');
    state = LockState(enabled: value, locked: false);
  }
}

final appLockProvider = NotifierProvider<AppLockNotifier, LockState>(
  AppLockNotifier.new,
);

/// Wraps the app: covers it with the lock screen while locked, but only for a
/// device that is set up.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final lock = ref.read(appLockProvider.notifier);
    if (s == AppLifecycleState.paused) lock.onPaused();
    if (s == AppLifecycleState.resumed) lock.onResumed();
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final isMember = ref.watch(sessionProvider).value != null;
    return Stack(
      children: [
        widget.child,
        if (isMember && lock.enabled && lock.locked) const _LockScreen(),
      ],
    );
  }
}

class _LockScreen extends ConsumerStatefulWidget {
  const _LockScreen();

  @override
  ConsumerState<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<_LockScreen> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _unlock();
    });
  }

  Future<void> _unlock() async {
    setState(() => _error = null);
    final error = await ref.read(appLockProvider.notifier).unlock();
    if (mounted) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, size: 64),
            const SizedBox(height: 16),
            const Text('Finance Tracker is locked'),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 12, 32, 0),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 24),
            FilledButton(onPressed: _unlock, child: const Text('Unlock')),
          ],
        ),
      ),
    );
  }
}
