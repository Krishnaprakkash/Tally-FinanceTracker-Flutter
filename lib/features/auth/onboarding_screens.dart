import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_repository.dart';
import 'session_provider.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Icon(
                Icons.account_balance_wallet_outlined,
                size: 72,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'Family Finance Tracker',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => context.push('/welcome/join'),
                child: const Text('Join with invite code'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => context.push('/welcome/relink'),
                child: const Text('Link this phone with a re-link code'),
              ),
              TextButton(
                onPressed: () => context.push('/welcome/create'),
                child: const Text('First time? Create the family vault'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _errorText(Object e) {
  if (e is AuthFailure) return e.message;
  if (e is PostgrestException) return e.message;
  if (e is AuthException) return e.message;
  return 'No connection or server error. Check internet and retry.';
}

/// Shared form: busy state, error text, submit button.
class _OnboardingForm extends ConsumerStatefulWidget {
  const _OnboardingForm({
    required this.title,
    required this.fields,
    required this.submitLabel,
    required this.submit,
    this.hint,
  });

  final String title;
  final String? hint;
  final List<_Field> fields;
  final String submitLabel;
  final Future<void> Function(Map<String, String> values) submit;

  @override
  ConsumerState<_OnboardingForm> createState() => _OnboardingFormState();
}

class _Field {
  const _Field(this.key, this.label, {this.caps = false});
  final String key;
  final String label;
  final bool caps;
}

class _OnboardingFormState extends ConsumerState<_OnboardingForm> {
  late final Map<String, TextEditingController> _c = {
    for (final f in widget.fields) f.key: TextEditingController(),
  };
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _go() async {
    final values = {for (final e in _c.entries) e.key: e.value.text.trim()};
    if (values.values.any((v) => v.isEmpty)) {
      setState(() => _error = 'Fill in every field.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.submit(values);
      await ref.read(sessionProvider.notifier).refreshAfterSetup();
      // The router redirect moves to /home once the session has a member.
    } on Object catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (widget.hint != null) ...[
            Text(widget.hint!),
            const SizedBox(height: 16),
          ],
          for (final f in widget.fields) ...[
            TextField(
              controller: _c[f.key],
              enabled: !_busy,
              textCapitalization: f.caps
                  ? TextCapitalization.characters
                  : TextCapitalization.words,
              decoration: InputDecoration(labelText: f.label),
            ),
            const SizedBox(height: 16),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          FilledButton(
            onPressed: _busy ? null : _go,
            child: _busy
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(widget.submitLabel),
          ),
        ],
      ),
    );
  }
}

class CreateVaultScreen extends ConsumerWidget {
  const CreateVaultScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _OnboardingForm(
      title: 'Create family vault',
      hint: 'Only works once, for the very first person. You become admin.',
      fields: const [
        _Field('vault', 'Vault name (e.g. Our Family)'),
        _Field('name', 'Your name'),
      ],
      submitLabel: 'Create',
      submit: (v) => ref
          .read(authRepositoryProvider)
          .createVault(
            vaultName: v['vault']!,
            displayName: v['name']!,
            timezone: 'Asia/Kolkata',
          ),
    );
  }
}

class JoinScreen extends ConsumerWidget {
  const JoinScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _OnboardingForm(
      title: 'Join with invite code',
      hint: 'Ask an admin for a code. It works once and lasts 24 hours.',
      fields: const [
        _Field('code', 'Invite code', caps: true),
        _Field('name', 'Your name'),
      ],
      submitLabel: 'Join',
      submit: (v) =>
          ref.read(authRepositoryProvider).redeemInvite(v['code']!, v['name']!),
    );
  }
}

class RelinkScreen extends ConsumerWidget {
  const RelinkScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _OnboardingForm(
      title: 'Re-link this phone',
      hint:
          'New or reinstalled phone? An admin can issue a re-link code '
          'for you. Your old phone stops working.',
      fields: const [_Field('code', 'Re-link code', caps: true)],
      submitLabel: 'Link phone',
      submit: (v) => ref.read(authRepositoryProvider).redeemRelink(v['code']!),
    );
  }
}
