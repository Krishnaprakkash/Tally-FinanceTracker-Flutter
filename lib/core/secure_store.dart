import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const secureStorage = FlutterSecureStorage();

const _sessionKey = 'supabase_session';

/// Keeps the Supabase session in the Android keystore-backed secure storage.
class SecureSessionStorage extends LocalStorage {
  const SecureSessionStorage();

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async =>
      await secureStorage.containsKey(key: _sessionKey);

  @override
  Future<String?> accessToken() => secureStorage.read(key: _sessionKey);

  @override
  Future<void> removePersistedSession() =>
      secureStorage.delete(key: _sessionKey);

  @override
  Future<void> persistSession(String persistSessionString) =>
      secureStorage.write(key: _sessionKey, value: persistSessionString);
}
