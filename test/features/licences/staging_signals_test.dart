import 'package:code_phantom_app/core/config/app_environment.dart';
import 'package:code_phantom_app/core/network/api_client.dart';
import 'package:code_phantom_app/core/network/app_exceptions.dart';
import 'package:code_phantom_app/core/storage/token_storage.dart';
import 'package:code_phantom_app/features/auth/presentation/auth_providers.dart';
import 'package:code_phantom_app/features/licences/data/railway_licensing.dart';
import 'package:code_phantom_app/features/trading/staging_signals.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import '../auth/fake_http_client_adapter.dart';
import '../auth/fake_secure_storage.dart';

void main() {
  final now = DateTime.utc(2026);
  final active = {'status': 'ACTIVE', 'expires_at': null};
  final snapshot = {
    'user_id': 'u',
    'fresh_until': '2026-01-02T00:00:00Z',
    'licence_active': true,
    'licence': active,
    'device_authorized': true,
    'device': {'id': 'd', 'status': 'ACTIVE'},
    'entitlements': ['signals.receive'],
  };
  String check([
    Map<String, dynamic> changes = const {},
    String? device = 'd',
  ]) =>
      signalAccessMessage(
        snapshot: {...snapshot, ...changes},
        userId: 'u',
        deviceId: device,
        now: now,
      );

  test('eligible device proceeds to the server-gated paper feed', () {
    expect(check(), contains('Railway signals entitlement verified'));
  });

  test('expired snapshots and inactive or expired licences deny eligibility',
      () {
    expect(check({'fresh_until': now.toIso8601String()}), contains('expired'));
    expect(
      check({
        'licence': {...active, 'status': 'REVOKED'},
      }),
      contains('active Railway licence'),
    );
    expect(
      check({
        'licence': {...active, 'expires_at': now.toIso8601String()},
      }),
      contains('active Railway licence'),
    );
  });

  test('device, user and signal entitlement must match', () {
    expect(check({}, 'other'), contains('Activate this installation'));
    expect(check({}, null), contains('Activate this installation'));
    expect(
      check({'device_authorized': false}),
      contains('Activate this installation'),
    );
    expect(
      check({
        'entitlements': ['ea.monitoring'],
      }),
      contains('does not include signals'),
    );
    expect(
      () => check({'user_id': 'other'}),
      throwsA(isA<AuthorizationException>()),
    );
  });

  test('server-flagged OWNER skips the licence check only', () {
    expect(
      check({'owner': true, 'licence': null, 'licence_active': false}),
      contains('Railway signals entitlement verified'),
    );
    expect(
      check({'owner': true, 'licence': null, 'entitlements': []}),
      contains('does not include signals'),
    );
    expect(
      check({'owner': true, 'licence': null}, 'other'),
      contains('Activate this installation'),
    );
    expect(
      check({'owner': true, 'licence': null, 'device_authorized': false}),
      contains('Activate this installation'),
    );
    expect(
      () => check({'owner': true, 'user_id': 'other'}),
      throwsA(isA<AuthorizationException>()),
    );
  });

  for (final environment in AppEnvironment.values) {
    test(
        'environment and session gate before access lookup: ${environment.name}',
        () async {
      final container = ProviderContainer(
        overrides: [
          appEnvironmentProvider.overrideWithValue(environment),
          currentUserProvider.overrideWithValue(null),
          accessSnapshot
              .overrideWith((ref) => fail('Unexpected access lookup')),
        ],
      );
      addTearDown(container.dispose);
      final status = container.read(stagingSignalStatus.future);
      if (environment == AppEnvironment.staging) {
        await expectLater(status, throwsA(isA<SessionExpiredException>()));
      } else {
        expect(await status, contains('unavailable'));
      }
    });
  }

  testWidgets('paper signals screen exposes only a read-only refresh',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.staging),
          stagingSignalStatus.overrideWith((ref) async => check()),
          marketSnapshot.overrideWith(
            (ref) async => const MarketSnapshot(
              [
                MarketRow(symbol: 'XAUUSD', direction: 'NEUTRAL', stale: true),
              ],
              [],
            ),
          ),
        ],
        child: const MaterialApp(home: StagingSignalsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Paper feed · read-only'), findsOneWidget);
    expect(find.text(check()), findsOneWidget);
    expect(find.text('XAUUSD · NEUTRAL · stale'), findsOneWidget);
    expect(find.text('No active alerts.'), findsOneWidget);
    expect(
      find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
      findsOneWidget,
    );
    expect(find.text('Refresh access'), findsOneWidget);
  });

  Map<String, dynamic> gatewayPayload() => {
        'bias': [
          {
            'symbol': 'XAUUSD',
            'direction': 'BULLISH',
            'stale': false,
            'ai': {'decision': 'APPROVE', 'confidence': 0.7},
          },
          {'symbol': 'Germany 40', 'direction': 'NEUTRAL', 'stale': true},
        ],
        'alerts': [
          {
            'symbol': 'XAUUSD',
            'side': 'BUY',
            'entry': 2600.5,
            'stop': 2590,
            'target': 2640,
            'opened_at': 1760000000,
          },
        ],
      };

  test('the closed gateway DTO parses exactly as the backend schema', () {
    final snapshot = parseMarket(gatewayPayload());
    expect(snapshot.bias.length, 2);
    final gold = snapshot.bias.firstWhere((r) => r.symbol == 'XAUUSD');
    expect(gold.direction, 'BULLISH');
    expect(gold.stale, isFalse);
    expect(gold.decision, 'APPROVE');
    expect(gold.confidence, 0.7);
    final de = snapshot.bias.firstWhere((r) => r.symbol == 'Germany 40');
    expect(de.stale, isTrue);
    expect(de.direction, 'NEUTRAL');
    expect(de.decision, isNull);
    final alert = snapshot.alerts.single;
    expect(alert.side, 'BUY');
    expect(alert.entry, 2600.5);
    expect(alert.openedAt, DateTime.fromMillisecondsSinceEpoch(1760000000000));
  });

  test('unexpected payloads fail closed', () {
    for (final bad in [
      {...gatewayPayload(), 'extra': 1},
      {'bias': [], 'alerts': []},
      {
        ...gatewayPayload(),
        'bias': [
          {'symbol': 'US30', 'direction': 'BULLISH', 'stale': false},
          {'symbol': 'XAUUSD', 'direction': 'BULLISH', 'stale': false},
        ],
      },
      {
        ...gatewayPayload(),
        'bias': [
          {'symbol': 'XAUUSD', 'direction': 'BULLISH', 'stale': true},
          {'symbol': 'Germany 40', 'direction': 'NEUTRAL', 'stale': false},
        ],
      },
    ]) {
      expect(() => parseMarket(bad), throwsA(isA<ServerException>()));
    }
  });

  Future<ApiClient> gatedClient(List<RequestOptions> requests) async {
    final storage = TokenStorage(FakeSecureStorage());
    await storage.save(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        userId: 'u',);
    final dio = Dio(BaseOptions(baseUrl: 'http://test.local/api/v1'));
    dio.httpClientAdapter = FakeHttpClientAdapter((o) {
      requests.add(o);
      return const FakeResponse(statusCode: 200, body: {});
    });
    return ApiClient(
        baseUrl: 'http://test.local/api/v1', tokenStorage: storage, dio: dio,);
  }

  test('non-staging environments never reach the gateway', () async {
    final requests = <RequestOptions>[];
    final container = ProviderContainer(overrides: [
      appEnvironmentProvider.overrideWithValue(AppEnvironment.development),
      currentUserProvider.overrideWithValue(null),
      accessSnapshot.overrideWith((ref) => fail('Unexpected access lookup')),
      apiClientProvider.overrideWithValue(await gatedClient(requests)),
    ],);
    addTearDown(container.dispose);
    await expectLater(
        container.read(marketSnapshot.future), throwsA(isA<ServerException>()),);
    expect(requests, isEmpty);
  });

  test('ineligible sessions never call the gateway', () async {
    final requests = <RequestOptions>[];
    final container = ProviderContainer(overrides: [
      appEnvironmentProvider.overrideWithValue(AppEnvironment.staging),
      currentUserProvider.overrideWithValue(null),
      stagingSignalStatus.overrideWith(
          (ref) async => 'Your licence does not include signals.',),
      apiClientProvider.overrideWithValue(await gatedClient(requests)),
    ],);
    addTearDown(container.dispose);
    await expectLater(
        container.read(marketSnapshot.future), throwsA(isA<ServerException>()),);
    expect(requests, isEmpty);
  });

  test('upstream failures render as a closed message', () async {
    final storage = TokenStorage(FakeSecureStorage());
    await storage.save(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        userId: 'u',);
    final dio = Dio(BaseOptions(baseUrl: 'http://test.local/api/v1'));
    dio.httpClientAdapter =
        FakeHttpClientAdapter((o) => const FakeResponse(statusCode: 503, body: {
              'error': {
                'code': 'SERVICE_UNAVAILABLE',
                'message': 'Paper signals unavailable.',
              },
            },),);
    final container = ProviderContainer(overrides: [
      appEnvironmentProvider.overrideWithValue(AppEnvironment.staging),
      currentUserProvider.overrideWithValue(null),
      stagingSignalStatus
          .overrideWith((ref) async => 'Railway signals entitlement verified.'),
      apiClientProvider.overrideWithValue(ApiClient(
          baseUrl: 'http://test.local/api/v1',
          tokenStorage: storage,
          dio: dio,),),
    ],);
    addTearDown(container.dispose);
    await expectLater(
        container.read(marketSnapshot.future), throwsA(isA<ServerException>()),);
  });

  testWidgets('bias and alerts display; failures fail closed', (tester) async {
    final eligible = [
      appEnvironmentProvider.overrideWithValue(AppEnvironment.staging),
      stagingSignalStatus
          .overrideWith((ref) async => 'Railway signals entitlement verified.'),
    ];
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('feed-data'),
        overrides: [
          ...eligible,
          marketSnapshot
              .overrideWith((ref) async => parseMarket(gatewayPayload())),
        ],
        child: const MaterialApp(home: StagingSignalsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('XAUUSD · BULLISH · APPROVE 70%'), findsOneWidget);
    expect(find.text('Germany 40 · NEUTRAL · stale'), findsOneWidget);
    expect(find.textContaining('XAUUSD · BUY · entry 2600.5'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('feed-error'),
        overrides: [
          ...eligible,
          marketSnapshot.overrideWith((ref) async =>
              throw const ServerException('Paper signals unavailable.'),),
        ],
        child: const MaterialApp(home: StagingSignalsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Paper signals unavailable.'), findsOneWidget);
    expect(find.textContaining('entry'), findsNothing);
  });
}
