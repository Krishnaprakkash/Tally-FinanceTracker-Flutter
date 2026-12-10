import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/db/enums.dart';

/// A rule write that did not happen, with a message fit for the user.
class RuleFailure implements Exception {
  const RuleFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

const _offline = 'Could not reach the server. Recurring transactions can only '
    'be changed while online.';

const _messages = {
  'not_member': 'This phone is no longer a member of the vault.',
  'rule_not_found': 'This recurring transaction was already deleted.',
  'account_not_available':
      'That account is closed or not synced yet. Pick another, or wait for '
          'sync to finish.',
  'category_not_available':
      'That category is closed or not synced yet. Pick another, or wait for '
          'sync to finish.',
  'start_too_old': 'The start date can be at most one year back.',
  'rule_ended': 'The end date has passed. Edit the end date first.',
};

/// The full template and schedule, as both write RPCs take it.
class RuleInput {
  const RuleInput({
    required this.type,
    required this.amountMinor,
    required this.accountId,
    required this.toAccountId,
    required this.categoryId,
    required this.note,
    required this.freq,
    required this.interval,
    required this.dayOfMonth,
    required this.startOn,
    required this.endOn,
  });

  final TransactionType type;
  final int amountMinor;
  final String accountId;
  final String? toAccountId;
  final String? categoryId;
  final String? note;
  final RecurringFreq freq;
  final int interval;
  final int? dayOfMonth;
  final String startOn;
  final String? endOn;

  Map<String, Object?> params(String id) => {
        'p_id': id,
        'p_type': type.wire,
        'p_amount_minor': amountMinor,
        'p_account_id': accountId,
        'p_to_account_id': toAccountId,
        'p_category_id': categoryId,
        'p_note': note,
        'p_freq': freq.wire,
        'p_interval_n': interval,
        'p_day_of_month': dayOfMonth,
        'p_start_on': startOn,
        'p_end_on': endOn,
      };
}

/// Rules are written online only, through RPCs. The local copy changes when
/// the next pull brings it down.
class RulesRepository {
  RulesRepository(this._c);
  final SupabaseClient _c;

  /// [id] is made by the client, so a retry after a lost reply finds the rule
  /// already there and updates it instead of making a second one.
  Future<void> create(String id, RuleInput input) async {
    try {
      await _call('create_recurring_rule', input.params(id));
    } on _AlreadyExists {
      await update(id, input);
    }
  }

  Future<void> update(String id, RuleInput input) =>
      _call('update_recurring_rule', input.params(id));

  Future<void> setActive(String id, {required bool active}) =>
      _call('set_recurring_rule_active', {'p_id': id, 'p_active': active});

  Future<void> delete(String id) =>
      _call('delete_recurring_rule', {'p_id': id});

  Future<void> _call(String fn, Map<String, Object?> params) async {
    try {
      await _c
          .rpc<dynamic>(fn, params: params)
          .timeout(const Duration(seconds: 20));
    } on PostgrestException catch (e) {
      if (e.code == '23505' && e.message.contains('recurring_rules_pkey')) {
        throw const _AlreadyExists();
      }
      for (final MapEntry(:key, :value) in _messages.entries) {
        if (e.message.contains(key)) throw RuleFailure(value);
      }
      throw RuleFailure(e.message);
    } on Object {
      throw const RuleFailure(_offline);
    }
  }
}

class _AlreadyExists implements Exception {
  const _AlreadyExists();
}

final rulesRepositoryProvider = Provider<RulesRepository>(
    (ref) => RulesRepository(Supabase.instance.client));
