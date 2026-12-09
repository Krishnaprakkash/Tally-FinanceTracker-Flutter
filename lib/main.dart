import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/router.dart';
import 'core/theme.dart';
import 'core/vault_time.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initVaultTime();
  // Supabase.initialize(Env.supabaseUrl, Env.supabasePublishableKey) is wired
  // in session 3.1 together with the session storage.
  runApp(const ProviderScope(child: FinanceApp()));
}

class FinanceApp extends StatelessWidget {
  const FinanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Finance Tracker',
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      routerConfig: appRouter,
    );
  }
}
