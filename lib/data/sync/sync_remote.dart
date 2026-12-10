/// A row as the server sends it: snake_case keys, ISO-8601 timestamps.
typedef WireRow = Map<String, dynamic>;

/// Position in a table ordered by `(updated_at, id)`.
typedef PageKey = ({String updatedAt, String id});

/// The server refused a write, and sending it again will not help. Anything else
/// a [SyncRemote] throws is treated as temporary and retried.
class RemoteRejected implements Exception {
  const RemoteRejected(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

/// What the sync engine needs from the server.
abstract interface class SyncRemote {
  /// Upserts one full row. Returns the row as stored (the server may have
  /// changed it), or null if it was ignored as older than what the server has.
  Future<WireRow?> upsert(String table, Map<String, dynamic> row);

  Future<WireRow?> fetchRow(String table, String id);

  /// Up to [limit] rows ordered by `(updated_at, id)`: those after [after], or
  /// else those with `updated_at > since`, or else from the beginning.
  Future<List<WireRow>> fetchPage(
    String table, {
    DateTime? since,
    PageKey? after,
    required int limit,
  });
}
