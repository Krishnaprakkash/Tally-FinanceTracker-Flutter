import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_repository.dart';

class MemberRow {
  const MemberRow({
    required this.id,
    required this.displayName,
    required this.role,
    required this.active,
  });
  final String id;
  final String displayName;
  final MemberRole role;
  final bool active;
}

class PendingCode {
  const PendingCode({
    required this.codeHash,
    required this.kind,
    required this.memberId,
    required this.expiresAt,
  });
  final String codeHash;
  final String kind; // join | relink
  final String? memberId;
  final DateTime expiresAt;
}

/// A freshly issued code. The plain code is never stored, so show it once.
class IssuedCode {
  const IssuedCode(this.code, this.expiresAt);
  final String code;
  final DateTime expiresAt;
}

/// Server error with a message fit for the user.
class MemberActionFailure implements Exception {
  const MemberActionFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

String friendlyMemberError(Object e) {
  if (e is MemberActionFailure) return e.message;
  return 'No connection or server error. Check internet and retry.';
}

class MembersRepository {
  MembersRepository(this._c);
  final SupabaseClient _c;

  Future<List<MemberRow>> fetchMembers() async {
    final rows = await _c
        .from('members')
        .select('id, display_name, role, active')
        .order('active', ascending: false)
        .order('created_at');
    return [
      for (final r in rows)
        MemberRow(
          id: r['id'] as String,
          displayName: r['display_name'] as String,
          role: r['role'] == 'admin' ? MemberRole.admin : MemberRole.member,
          active: r['active'] as bool,
        ),
    ];
  }

  /// Admin only (RLS). Unused, unrevoked, unexpired codes.
  Future<List<PendingCode>> fetchPendingCodes() async {
    final rows = await _c
        .from('invite_codes')
        .select('code_hash, kind, member_id, expires_at')
        .isFilter('used_at', null)
        .eq('revoked', false)
        .gt('expires_at', DateTime.now().toUtc().toIso8601String())
        .order('created_at', ascending: false);
    return [
      for (final r in rows)
        PendingCode(
          codeHash: r['code_hash'] as String,
          kind: r['kind'] as String,
          memberId: r['member_id'] as String?,
          expiresAt: DateTime.parse(r['expires_at'] as String).toLocal(),
        ),
    ];
  }

  Future<IssuedCode> createInvite() async =>
      _issued(await _call('create_invite', const {}));

  Future<IssuedCode> createRelinkCode(String memberId) async =>
      _issued(await _call('create_relink_code', {'p_member_id': memberId}));

  Future<void> revokeCode(String codeHash) async {
    await _call('revoke_invite', {'p_code_hash': codeHash});
  }

  Future<void> setRole(String memberId, MemberRole role) async {
    await _call('set_member_role', {
      'p_member_id': memberId,
      'p_role': role.name,
    });
  }

  Future<void> removeMember(String memberId) async {
    await _call('remove_member', {'p_member_id': memberId});
  }

  IssuedCode _issued(dynamic res) {
    final m = res as Map<String, dynamic>;
    return IssuedCode(
      m['code'] as String,
      DateTime.parse(m['expires_at'] as String).toLocal(),
    );
  }

  Future<dynamic> _call(String fn, Map<String, Object?> params) async {
    try {
      return await _c.rpc<dynamic>(fn, params: params);
    } on PostgrestException catch (e) {
      final m = e.message;
      if (m.contains('last_admin')) {
        throw const MemberActionFailure(
          'There must be at least one active admin. Make someone else '
          'admin first.',
        );
      }
      if (m.contains('not_admin')) {
        throw const MemberActionFailure('Only admins can do this.');
      }
      if (m.contains('member_not_found')) {
        throw const MemberActionFailure('Member not found. Refresh the list.');
      }
      if (m.contains('code_not_found')) {
        throw const MemberActionFailure('Code is gone already. Refresh.');
      }
      throw MemberActionFailure(m);
    }
  }
}

final membersRepositoryProvider = Provider<MembersRepository>(
  (ref) => MembersRepository(Supabase.instance.client),
);

final membersProvider = FutureProvider.autoDispose<List<MemberRow>>(
  (ref) => ref.watch(membersRepositoryProvider).fetchMembers(),
);

final pendingCodesProvider = FutureProvider.autoDispose<List<PendingCode>>(
  (ref) => ref.watch(membersRepositoryProvider).fetchPendingCodes(),
);
