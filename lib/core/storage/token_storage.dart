import 'dart:convert';
import 'secure_storage.dart';

/// Persists exactly the session fields a client needs and nothing else:
/// access token, refresh token, and expiry. Built on [SecureStorage]
/// (`flutter_secure_storage`), so nothing here ever touches
/// `shared_preferences` or plain disk storage.
///
/// Deliberately never stores: the account password, Supabase's service-role
/// key, the database URL/password, `LICENCE_KEY_PEPPER`, or any WhatsApp
/// secret — none of those ever appear in a backend response the client
/// receives, so there is nothing to accidentally persist here.
class TokenStorage {
  TokenStorage(this._secureStorage);

  final SecureStorage _secureStorage;

  int _revision = 0;
  int get revision => _revision;

  Future<String?> activeUser() => _secureStorage.read('session.user');

  Future<void> save({
    required String accessToken,
    String? refreshToken,
    required DateTime expiresAt,
    String? userId,
    int? expectedRevision,
  }) async {
    if (expectedRevision != null && expectedRevision != revision) return;
    final previous = await activeUser();
    final user = userId ?? previous ?? 'session';
    if (previous != null && previous != user) {
      await _secureStorage.delete('session.$previous');
    }
    await _secureStorage.write(
      'session.$user',
      jsonEncode({
        'access': accessToken,
        'refresh': refreshToken,
        'expiry': expiresAt.toIso8601String(),
      }),
    );
    if (expectedRevision == null || expectedRevision == revision) {
      await _secureStorage.write('session.user', user);
    }
  }

  Future<Map<String, dynamic>> _session() async {
    final user = await activeUser();
    final raw =
        user == null ? null : await _secureStorage.read('session.$user');
    return raw == null ? {} : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<String?> readAccessToken() async =>
      (await _session())['access'] as String?;
  Future<String?> readRefreshToken() async =>
      (await _session())['refresh'] as String?;
  Future<DateTime?> readExpiresAt() async =>
      DateTime.tryParse((await _session())['expiry'] as String? ?? '');
  Future<String?> readDeviceId() async {
    final user = await activeUser();
    return user == null ? null : _secureStorage.read('device.$user');
  }

  Future<bool> hasStoredSession() async => await readAccessToken() != null;
  Future<void> clear() async {
    _revision++;
    final user = await activeUser();
    await _secureStorage.delete('session.user');
    if (user != null) await _secureStorage.delete('session.$user');
  }
}
