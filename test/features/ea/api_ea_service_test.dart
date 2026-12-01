import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:code_phantom_app/core/network/api_client.dart';
import 'package:code_phantom_app/core/storage/token_storage.dart';
import 'package:code_phantom_app/features/ea/data/api_ea_service.dart';
import 'package:code_phantom_app/features/ea/domain/ea_enums.dart';
import '../auth/fake_http_client_adapter.dart';
import '../auth/fake_secure_storage.dart';

typedef _Route = FakeResponse Function(RequestOptions options);

Future<({ApiEAService service, void Function(String, String, _Route) mock})> _build() async {
  final tokenStorage = TokenStorage(FakeSecureStorage());
  // Every EA route requires an authenticated session on the real backend
  // (`eaRouter.use(requireAuth)`) — seed a still-valid token so these tests
  // exercise the actual request/decode path instead of failing on auth.
  await tokenStorage.save(
    accessToken: 'test-access-token',
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  );
  final routes = <String, _Route>{};

  void mock(String method, String path, _Route route) {
    routes['$method $path'] = route;
  }

  final dio = Dio(BaseOptions(baseUrl: 'http://test.local/api/v1'));
  dio.httpClientAdapter = FakeHttpClientAdapter((options) {
    final key = '${options.method} ${options.path}';
    final route = routes[key];
    if (route == null) throw StateError('No fake route registered for $key');
    return route(options);
  });

  final client = ApiClient(baseUrl: 'http://test.local/api/v1', tokenStorage: tokenStorage, dio: dio);
  return (service: ApiEAService(client), mock: mock);
}

void main() {
  group('ApiEAService.listAccounts — decodes real backend rows, not fixtures', () {
    test('maps snake_case account + status rows into an EAAccount with a live heartbeat', () async {
      final b = await _build();
      b.mock('GET', '/ea/accounts', (_) => const FakeResponse(
            statusCode: 200,
            body: {
              'data': [
                {
                  'id': 'ea_real_001',
                  'account_label': 'Client — Staging QA',
                  'broker': 'Staging Broker Ltd',
                  'trading_enabled': true,
                  'risk_mode': 'PROP_FIRM',
                  'risk_percentage': '1.25',
                },
              ],
            },
          ),);
      b.mock('GET', '/ea/accounts/ea_real_001/status', (_) => FakeResponse(
            statusCode: 200,
            body: {
              'data': {
                'balance': '25430.10',
                'equity': '25510.55',
                'daily_pl': '80.45',
                'drawdown_percentage': '0.3',
                'open_trades_count': 1,
                'last_heartbeat_at': DateTime.now().toIso8601String(),
              },
            },
          ),);

      final accounts = await b.service.listAccounts();

      expect(accounts, hasLength(1));
      final account = accounts.single;
      expect(account.accountId, 'ea_real_001');
      expect(account.nickname, 'Client — Staging QA',
          reason: 'must reflect the real account_label from the backend row, not a fixture name',);
      expect(account.broker, 'Staging Broker Ltd');
      expect(account.riskMode, RiskMode.prop);
      expect(account.balance, 25430.10);
      expect(account.equity, 25510.55);
      expect(account.status, EAConnectionStatus.online,
          reason: 'a heartbeat within the last 5 minutes must read as online',);

      // None of the known mock fixture values (see mock_ea_services.dart's
      // seed data: 'FTMO Challenge #1' / 'ea_001' / balance 10000, or
      // 'Live — Personal' / 'ea_002' / balance 4200) ever appear.
      expect(account.nickname, isNot('FTMO Challenge #1'));
      expect(account.nickname, isNot('Live — Personal'));
      expect(account.balance, isNot(10000));
      expect(account.balance, isNot(4200));
    });

    test('a stale heartbeat (>5 minutes old) reads as offline', () async {
      final b = await _build();
      b.mock('GET', '/ea/accounts', (_) => const FakeResponse(
            statusCode: 200,
            body: {
              'data': [
                {'id': 'ea_x', 'account_label': 'X', 'trading_enabled': false, 'risk_mode': 'STANDARD'},
              ],
            },
          ),);
      b.mock('GET', '/ea/accounts/ea_x/status', (_) => FakeResponse(
            statusCode: 200,
            body: {
              'data': {
                'balance': 0,
                'equity': 0,
                'daily_pl': 0,
                'drawdown_percentage': 0,
                'open_trades_count': 0,
                'last_heartbeat_at': DateTime.now().subtract(const Duration(hours: 2)).toIso8601String(),
              },
            },
          ),);

      final account = (await b.service.listAccounts()).single;

      expect(account.status, EAConnectionStatus.offline);
      expect(account.serverStatus, 'No recent telemetry');
    });

    test('an engine telemetry snapshot replaces the zeroed placeholder', () async {
      final b = await _build();
      b.mock('GET', '/ea/accounts', (_) => const FakeResponse(
            statusCode: 200,
            body: {
              'data': [
                {
                  'id': 'ea_live',
                  'account_label': 'Friend demo',
                  'broker': 'Deriv',
                  'broker_server': 'Deriv-Demo',
                  'trading_enabled': true,
                  'risk_mode': 'MODERATE',
                  'risk_percentage': '0.5',
                },
              ],
            },
          ),);
      b.mock('GET', '/ea/accounts/ea_live/status', (_) => FakeResponse(
            statusCode: 200,
            body: {
              'data': {
                'balance': '98500.00',
                'equity': '99120.00',
                'floating_pnl': '620.00',
                'daily_pl': '620.00',
                'drawdown_pct': '1.40',
                'open_trades_count': 1,
                'closed_trades_count': 3,
                'locked_reason': 'PAUSED',
                'last_telemetry_at': DateTime.now().toIso8601String(),
              },
            },
          ),);

      final account = (await b.service.listAccounts()).single;
      expect(account.metricsKnown, isTrue);
      expect(account.balance, 98500.00);
      expect(account.equity, 99120.00);
      expect(account.dailyProfit, 620.00, reason: 'floating P&L must reach the UI');
      expect(account.dailyDrawdown, 1.40);
      expect(account.openTrades, 1);
      expect(account.closedTrades, 3, reason: 'closed trade history must be visible');
      expect(account.engineLock, 'PAUSED');
      expect(account.brokerServer, 'Deriv-Demo');
      expect(account.status, EAConnectionStatus.online);
      expect(account.serverStatus, 'Deriv-Demo · PAUSED');
    });

    test('unreported metrics stay unknown instead of a fabricated \$0.00', () async {
      final b = await _build();
      b.mock('GET', '/ea/accounts', (_) => const FakeResponse(
            statusCode: 200,
            body: {
              'data': [
                {'id': 'ea_new', 'account_label': 'Just registered', 'trading_enabled': false, 'risk_mode': 'MODERATE'},
              ],
            },
          ),);
      b.mock('GET', '/ea/accounts/ea_new/status', (_) => const FakeResponse(
            statusCode: 200,
            body: {'data': {'balance': null, 'equity': null, 'open_trades_count': 0}},
          ),);

      final account = (await b.service.listAccounts()).single;
      expect(account.metricsKnown, isFalse);
      expect(account.balance, 0);
      expect(account.lastHeartbeat.millisecondsSinceEpoch, 0);
    });

    test('no accounts registered yields an empty list, not fixture accounts', () async {
      final b = await _build();
      b.mock('GET', '/ea/accounts', (_) => const FakeResponse(statusCode: 200, body: {'data': []}));

      expect(await b.service.listAccounts(), isEmpty);
    });
  });

  group('ApiEAService trading controls — backend command queue', () {
    test('control methods issue only allow-listed EA commands', () async {
      final b = await _build();
      final seen = <Map<String, dynamic>>[];

      b.mock('POST', '/ea/accounts/ea_1/commands', (options) {
        seen.add(Map<String, dynamic>.from(options.data as Map));
        return const FakeResponse(
          statusCode: 201,
          body: {'data': {'id': 'cmd_1', 'status': 'PENDING'}},
        );
      });

      await b.service.pauseTrading('ea_1');
      await b.service.resumeTrading('ea_1');
      await b.service.setRiskMode('ea_1', RiskMode.moderate);
      await b.service.setRiskPercentage('ea_1', 0.5);
      await b.service.disableNewEntries('ea_1');
      await b.service.emergencyStop('ea_1');

      expect(
        seen.map((x) => x['command_type']),
        [
          'PAUSE_TRADING',
          'RESUME_TRADING',
          'SET_RISK_MODE',
          'SET_RISK_PERCENTAGE',
          'DISABLE_NEW_ENTRIES',
          'EMERGENCY_STOP',
        ],
      );
      expect(seen[2]['payload'], {'risk_mode': RiskMode.moderate.wireValue});
      expect(seen[3]['payload'], {'risk_percentage': 0.5});
      expect(seen[0]['payload'], isEmpty);
    });
  });

  group('ApiEAService.registerAccount — provisioning through the backend', () {
    test('registration carries the broker server and both risk caps, then starts trading', () async {
      final b = await _build();
      final registrations = <Map<String, dynamic>>[];
      final commands = <Map<String, dynamic>>[];

      b.mock('POST', '/ea/accounts', (options) {
        registrations.add(Map<String, dynamic>.from(options.data as Map));
        return const FakeResponse(
          statusCode: 201,
          body: {
            'data': {
              'id': 'ea_provisioned',
              'account_label': 'Friend demo',
              'broker': 'Deriv',
              'broker_server': 'Deriv-Demo',
              'trading_enabled': true,
              'risk_mode': 'MODERATE',
              'risk_percentage': '0.5',
            },
            'gateway': {'provisioned': true, 'engine_account': 'ea_provisioned'},
          },
        );
      });
      b.mock('POST', '/ea/accounts/ea_provisioned/commands', (options) {
        commands.add(Map<String, dynamic>.from(options.data as Map));
        return const FakeResponse(statusCode: 201, body: {'data': {'id': 'cmd_1', 'status': 'EXECUTED'}});
      });
      b.mock('GET', '/ea/accounts/ea_provisioned/status', (_) => const FakeResponse(
            statusCode: 200,
            body: {'data': {'balance': null, 'equity': null, 'open_trades_count': 0}},
          ),);

      final created = await b.service.registerAccount(
        label: 'Friend demo',
        accountNumber: '1234567',
        brokerServer: 'Deriv-Demo',
        platform: TradingPlatform.mt5,
        mode: RiskMode.moderate,
        riskPercentage: 0.5,
        dailyLossCapPct: 2.5,
        maxDrawdownCapPct: 7.5,
      );

      expect(registrations, hasLength(1));
      expect(registrations.single, {
        'account_label': 'Friend demo',
        'account_number': '1234567',
        'broker': 'Deriv-Demo',
        'broker_server': 'Deriv-Demo',
        'platform': TradingPlatform.mt5.wireValue,
        'risk_mode': RiskMode.moderate.wireValue,
        'risk_percentage': 0.5,
        'daily_loss_cap_pct': 2.5,
        'max_dd_cap_pct': 7.5,
      });
      expect(commands.map((x) => x['command_type']), ['RESUME_TRADING'],
          reason: 'provisioning alone never starts trading; an audited command does',);
      expect(created.accountId, 'ea_provisioned');
      expect(created.metricsKnown, isFalse,
          reason: 'a freshly provisioned account has no metrics yet',);
    });
  });
}
