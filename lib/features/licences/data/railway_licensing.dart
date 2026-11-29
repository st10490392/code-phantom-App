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
}
