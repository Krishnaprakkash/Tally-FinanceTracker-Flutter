import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/env.dart';
import 'core/router.dart';
import 'core/secure_store.dart';
import 'core/theme.dart';
import 'core/vault_time.dart';
import 'data/sync/sync_providers.dart';
import 'features/auth/app_lock.dart';
import 'features/budgets/budget_notifications.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initVaultTime();
  if (!Env.isConfigured) {
    runApp(const _MissingEnvApp());
    return;
  }
  await Supabase.initialize(
    url: Env.supabaseUrl,
    publishableKey: Env.supabasePublishableKey,
    authOptions: const FlutterAuthClientOptions(
      localStorage: SecureSessionStorage(),
      detectSessionInUri: false,
    ),
  );
  runApp(const ProviderScope(child: FinanceApp()));
}

class FinanceApp extends ConsumerWidget {
  const FinanceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keeps sync running for as long as the app is open.
    ref.listen(syncProvider, (_, _) {});
    ref.listen(budgetAlertsProvider, (_, _) {});
    return MaterialApp.router(
      title: 'Finance Tracker',
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => AppLockGate(child: child!),
    );
  }
}

class _MissingEnvApp extends StatelessWidget {
  const _MissingEnvApp();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: Center(child: Text('Build with --dart-define-from-file=env.json')),
    ),
  );
}
