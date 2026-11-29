import 'package:code_phantom_app/core/network/api_client.dart';
import 'package:code_phantom_app/core/network/app_exceptions.dart';
import 'package:code_phantom_app/core/storage/key_value_store.dart';
import 'package:code_phantom_app/core/storage/secure_storage.dart';
import 'package:code_phantom_app/core/storage/token_storage.dart';
import 'package:code_phantom_app/features/licences/data/railway_licensing.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import '../auth/fake_http_client_adapter.dart';

class MemoryStore implements KeyValueStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  test(
      'activation binds the returned device to the identity and uses it for access reads',
      () async {
    final memory = MemoryStore();
    final store = SecureStorage(store: memory, namespace: 'railway.staging.');
    final tokens = TokenStorage(store);
    await tokens.save(
      accessToken: 'test-token',
      userId: 'a',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://unit.invalid/api/v1'));
    var requests = 0;
    dio.httpClientAdapter = FakeHttpClientAdapter((o) {
      requests++;
      expect(o.headers['Authorization'], 'Bearer test-token');
      if (o.path == '/me/activation') {
        expect(o.method, 'POST');
        expect(o.data['activation_key'], 'sample-key');
        expect(
          o.data['device']['installation_id'],
          matches(
            RegExp(
              r'^[\da-f]{8}-[\da-f]{4}-4[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$',
            ),
          ),
        );
        return const FakeResponse(
          statusCode: 201,
          body: {
            'data': {
              'device': {'id': 'device-a'},
            },
          },
        );
      }
      expect(o.path, '/me/access');
      expect(o.headers['X-CP-Device-Id'], 'device-a');
      return const FakeResponse(
        statusCode: 200,
        body: {
          'data': {'user_id': 'a', 'licence_active': true},
        },
      );
    });
    final api = ApiClient(
      baseUrl: 'https://unit.invalid',
      tokenStorage: tokens,
      dio: dio,
    );
    final licensing = RailwayLicensing(api, store, 'a');
    await licensing.activate('sample-key');
    expect((await licensing.access())['licence_active'], true);
    expect(requests, 2);
    expect(memory.values.values, isNot(contains('sample-key')));
    final other = TokenStorage(
      SecureStorage(store: memory, namespace: 'railway.production.'),
    );
    expect(await other.readAccessToken(), isNull);
    await tokens.clear();
    await tokens.save(
      accessToken: 'other',
      userId: 'b',
      expiresAt: DateTime.now(),
    );
    expect(await tokens.readDeviceId(), isNull);
    expect(await store.read('device.a'), 'device-a');
    api.close();
  });

  test('issuance posts the Railway plan contract and propagates server denial',
      () async {
    final store = SecureStorage(store: MemoryStore());
    final tokens = TokenStorage(store);
    await tokens.save(
      accessToken: 'test',
      userId: 'owner',
      expiresAt: DateTime.now(),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://unit.invalid'));
    var permitted = false;
    dio.httpClientAdapter = FakeHttpClientAdapter((o) {
      expect(o.path, '/admin/platform/licences/keys');
      expect(o.data, {'plan_code': 'GOLD', 'count': 1, 'source': 'ADMIN'});
      return permitted
          ? const FakeResponse(
              statusCode: 201,
              body: {
                'data': [
                  {'activation_key': 'example'},
                ],
              },
            )
          : const FakeResponse(statusCode: 403);
    });
    final api = ApiClient(
      baseUrl: 'https://unit.invalid',
      tokenStorage: tokens,
      dio: dio,
    );
    final licensing = RailwayLicensing(api, store, 'owner');
    await expectLater(
      licensing.issue('GOLD'),
      throwsA(isA<AuthorizationException>()),
    );
    permitted = true;
    expect(await licensing.issue('GOLD'), 'example');
    api.close();
  });
}
