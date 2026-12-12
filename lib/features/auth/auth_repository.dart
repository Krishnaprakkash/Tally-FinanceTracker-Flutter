import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/secure_store.dart';

enum MemberRole { admin, member }

class MemberInfo {
  const MemberInfo({
    required this.vaultId,
    required this.memberId,
    required this.displayName,
    required this.role,
  });

  final String vaultId;
  final String memberId;
  final String displayName;
  final MemberRole role;

  bool get isAdmin => role == MemberRole.admin;

  Map<String, Object?> toJson() => {
    'vault_id': vaultId,
    'member_id': memberId,
    'display_name': displayName,
    'role': role.name,
  };

  static MemberInfo fromJson(Map<String, dynamic> j) => MemberInfo(
    vaultId: j['vault_id'] as String,
    memberId: j['member_id'] as String,
    displayName: j['display_name'] as String,
    role: j['role'] == 'admin' ? MemberRole.admin : MemberRole.member,
  );
}

/// Outcome of a redeem RPC that did not succeed.
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

const _membershipKey = 'membership';

class AuthRepository {
  AuthRepository(this._client);
  final SupabaseClient _client;

  bool get hasSession => _client.auth.currentSession != null;

  Future<void> _ensureSignedIn() async {
    if (_client.auth.currentSession == null) {
      await _client.auth.signInAnonymously();
    }
  }

  Future<MemberInfo?> readCachedMembership() async {
    final raw = await secureStorage.read(key: _membershipKey);
    if (raw == null) return null;
    return MemberInfo.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> cacheMembership(MemberInfo? m) async {
    if (m == null) {
      await secureStorage.delete(key: _membershipKey);
    } else {
      await secureStorage.write(
        key: _membershipKey,
        value: jsonEncode(m.toJson()),
      );
    }
  }

  /// The active member row of this device, or null. Throws on network errors.
  Future<MemberInfo?> fetchMembership() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return null;
    final row = await _client
        .from('members')
        .select('id, vault_id, display_name, role')
        .eq('auth_uid', uid)
        .eq('active', true)
        .maybeSingle();
    if (row == null) return null;
    return MemberInfo(
      vaultId: row['vault_id'] as String,
      memberId: row['id'] as String,
      displayName: row['display_name'] as String,
      role: row['role'] == 'admin' ? MemberRole.admin : MemberRole.member,
    );
  }

  Future<void> createVault({
    required String vaultName,
    required String displayName,
    required String timezone,
  }) async {
    await _ensureSignedIn();
    try {
      await _client.rpc<dynamic>(
        'create_vault',
        params: {
          'p_vault_name': vaultName.trim(),
          'p_display_name': displayName.trim(),
          'p_timezone': timezone,
        },
      );
    } on PostgrestException catch (e) {
      if (e.message.contains('vault_exists')) {
        // This phone made it on an earlier try whose reply was lost.
        if (await fetchMembership() != null) return;
        throw const AuthFailure(
          'A vault already exists. Ask an admin for an invite code.',
        );
      }
      rethrow;
    }
  }

  Future<void> redeemInvite(String code, String displayName) async {
    await _ensureSignedIn();
    final res = await _client.rpc<dynamic>(
      'redeem_invite',
      params: {'p_code': code.trim(), 'p_display_name': displayName.trim()},
    );
    _checkStatus(res);
  }

  Future<void> redeemRelink(String code) async {
    await _ensureSignedIn();
    final res = await _client.rpc<dynamic>(
      'redeem_relink',
      params: {'p_code': code.trim()},
    );
    _checkStatus(res);
  }

  void _checkStatus(dynamic res) {
    final status = (res as Map<String, dynamic>)['status'] as String;
    switch (status) {
      // Already linked: an earlier try worked but the app didn't hear back.
      case 'ok' || 'already_member':
        return;
      case 'invalid_code':
        throw const AuthFailure('Code is wrong, used or expired.');
      case 'rate_limited':
        throw const AuthFailure('Too many tries. Wait a while and retry.');
      default:
        throw AuthFailure('Unexpected answer: $status');
    }
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(Supabase.instance.client),
);
