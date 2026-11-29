import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/app_exceptions.dart';
import '../../../core/storage/secure_storage.dart';
import '../../auth/presentation/auth_providers.dart';

final railwayLicensing = Provider.autoDispose<RailwayLicensing>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) throw const SessionExpiredException();
  return RailwayLicensing(
    ref.watch(apiClientProvider),
    ref.watch(secureStorageProvider),
    user.id,
  );
});

final accessSnapshot =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  Timer? refresh;
  bool disposed = false;
  ref.onDispose(() {
    disposed = true;
    refresh?.cancel();
  });
  final data = await ref.watch(railwayLicensing).access();
  if (disposed) return data;
  final until = DateTime.tryParse(data['fresh_until']?.toString() ?? '');
  final remaining = until?.difference(DateTime.now());
  if (remaining == null || remaining <= Duration.zero) {
    throw const ServerException(
      'Access information has expired. Refresh to continue.',
    );
  }
  refresh = Timer(remaining, ref.invalidateSelf);
  return data;
});

class RailwayLicensing {
  RailwayLicensing(this.api, this.store, this.user);
  final ApiClient api;
  final SecureStorage store;
  final String user;

  Future<Map<String, dynamic>> access() async {
    final response = await api.get('/me/access');
    final data = response['data'] as Map<String, dynamic>;
    if (data['user_id'] != user) throw const AuthorizationException();
    return data;
  }

  Future<String> installation() async {
    final existing = await store.read('licensing.installation');
    if (existing != null) return existing;
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final id = [
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20),
    ].join('-');
    await store.write('licensing.installation', id);
    return id;
  }

  Future<void> activate(String key) async {
    final response = await api.post(
      '/me/activation',
      body: {
        'activation_key': key.trim(),
        'device': {
          'installation_id': await installation(),
          'platform': kIsWeb ? 'WEB' : defaultTargetPlatform.name.toUpperCase(),
        },
      },
    );
    final device = response['data']['device']['id'];
    if (device is! String || device.isEmpty) {
      throw const ServerException('Missing device confirmation.');
    }
    await store.write('device.$user', device);
  }

  /// Single-key convenience wrapper used by the licence screens; batch
  /// issuance with expiry/device limits goes through `issueKeys`.
  Future<String> issue(String plan) async {
    final response = await api.post(
      '/admin/platform/licences/keys',
      body: {'plan_code': plan.trim(), 'count': 1, 'source': 'ADMIN'},
    );
    final key = (response['data'] as List).single['activation_key'];
    if (key is! String || key.isEmpty) {
      throw const ServerException('Missing issuance confirmation.');
    }
    return key;
  }

  /// Owner-only catalog rows (`GET /admin/platform/plans`), including the
  /// non-sold `internal_full` plan — issuance needs a real catalog code, and
  /// ADMIN-sourced keys of a custom plan cost the recipient nothing.
  Future<List<Map<String, dynamic>>> planCatalog() async {
    final response = await api.get('/admin/platform/plans');
    return (response['data'] as List).cast<Map<String, dynamic>>();
  }

  Future<List<String>> issueKeys({
    required String planCode,
    required int count,
    required int deviceLimit,
    required String expiresAt,
    String? batchRef,
  }) async {
    final response = await api.post('/admin/platform/licences/keys', body: {
      'plan_code': planCode,
      'count': count,
      'device_limit': deviceLimit,
      'source': 'ADMIN',
      'expires_at': expiresAt,
      if (batchRef != null) 'batch_ref': batchRef,
    },);
    return (response['data'] as List)
        .map((row) => row['activation_key'] as String)
        .toList();
  }

  /// Issued keys as server-side rows (prefix + status only; plaintext keys
  /// are returned once at issuance and never stored).
  Future<List<Map<String, dynamic>>> issuedLicences() async {
    final response = await api.get('/admin/platform/licences',
        query: {'limit': 50},);
    return (response['data'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> revokeIssuedLicence(String id) =>
      api.post('/admin/platform/licences/${Uri.encodeComponent(id)}/revoke',
          body: {'reason': 'Issued by owner for invited tester.'},);

  Future<List<Map<String, dynamic>>> listDevices(String userId) async {
    final response = await api.get(
        '/admin/platform/users/${Uri.encodeComponent(userId)}/devices',);
    return ((response['data'] as Map<String, dynamic>)['devices'] as List)
        .cast<Map<String, dynamic>>();
  }

  /// Server-side rebind (`DELETE /admin/platform/users/:userId/devices/:id`)
  /// — the licence/device binding stays authoritative; no client-side unbind.
  Future<void> unbindDevice(String userId, String deviceId) async {
    await api.delete(
        '/admin/platform/users/${Uri.encodeComponent(userId)}/devices/'
        '${Uri.encodeComponent(deviceId)}',
        body: {'reason': 'ADMIN'},);
  }
}
