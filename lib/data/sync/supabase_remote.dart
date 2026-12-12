import 'package:supabase_flutter/supabase_flutter.dart';

import 'sync_remote.dart';

class SupabaseRemote implements SyncRemote {
  SupabaseRemote(this._client);
  final SupabaseClient _client;

  static const _timeout = Duration(seconds: 30);

  /// Without a session the request would go out as `anon` and come back as
  /// "permission denied", which must not be mistaken for a rejected row.
  void _requireSession() {
    if (_client.auth.currentSession == null) {
      throw StateError('Not signed in');
    }
  }

  @override
  Future<WireRow?> upsert(String table, Map<String, dynamic> row) async {
    _requireSession();
    try {
      return await _client
          .from(table)
          .upsert(row)
          .select()
          .maybeSingle()
          .timeout(_timeout);
    } on PostgrestException catch (e) {
      if (isPermanentCode(e.code)) {
        throw RemoteRejected(e.message, code: e.code);
      }
      rethrow;
    }
  }

  @override
  Future<WireRow?> fetchRow(String table, String id) async {
    _requireSession();
    return _client
        .from(table)
        .select()
        .eq('id', id)
        .maybeSingle()
        .timeout(_timeout);
  }

  @override
  Future<List<WireRow>> fetchPage(
    String table, {
    DateTime? since,
    PageKey? after,
    required int limit,
  }) async {
    _requireSession();
    var query = _client.from(table).select();
    if (after != null) {
      final at = '"${after.updatedAt}"';
      query = query.or(
        'updated_at.gt.$at,and(updated_at.eq.$at,id.gt.${after.id})',
      );
    } else if (since != null) {
      query = query.gt('updated_at', since.toUtc().toIso8601String());
    }
    return query
        .order('updated_at', ascending: true)
        .order('id', ascending: true)
        .limit(limit)
        .timeout(_timeout);
  }
}

/// SQLSTATE classes that mean the row itself is unacceptable: bad data (22),
/// broken constraint (23), no permission or unknown column (42), raised by a
/// trigger (P0). PGRST1xx/2xx are malformed requests and schema mismatches.
/// Everything else (expired token, server busy, 5xx) is worth retrying.
bool isPermanentCode(String? code) {
  if (code == null) return false;
  return const [
    '22',
    '23',
    '42',
    'P0',
    'PGRST1',
    'PGRST2',
  ].any(code.startsWith);
}
