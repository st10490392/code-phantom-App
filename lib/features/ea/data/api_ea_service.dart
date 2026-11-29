import '../../../core/network/api_client.dart';
import '../domain/ea_account.dart';
import '../domain/ea_enums.dart';
import 'ea_services.dart';

/// Account monitoring only. The EA remains on its VPS and no commands are
/// issued by this app while strategy validation is pending.
class ApiEAService implements EAService, EAAccountService, EAControlService {
  ApiEAService(this._client);
  final ApiClient _client;

  @override
  Future<List<EAAccount>> listAccounts() async {
    final response = await _client.get('/ea/accounts', query: {'limit': 200});
    final rows = response['data'] as List<dynamic>;
    return Future.wait(rows.map((row) => _withStatus(row as Map<String, dynamic>)));
  }

  @override
  Future<EAAccount> getAccount(String accountId) async {
    final response = await _client.get('/ea/accounts/${Uri.encodeComponent(accountId)}');
    return _withStatus(response['data'] as Map<String, dynamic>);
  }

  @override
  Stream<EAAccount> watchAccount(String accountId) async* {
    yield await getAccount(accountId);
    yield* Stream.periodic(const Duration(seconds: 30))
        .asyncMap((_) => getAccount(accountId));
  }

  Future<EAAccount> _withStatus(Map<String, dynamic> account) async {
    final id = account['id'] as String;
    final response = await _client.get('/ea/accounts/${Uri.encodeComponent(id)}/status');
    final metrics = response['data'] as Map<String, dynamic>;
    final heartbeat = metrics['last_heartbeat_at'] as String?;
    final isRecent = heartbeat != null &&
        DateTime.now().difference(DateTime.parse(heartbeat)).inMinutes < 5;
    return EAAccount(
      accountId: id,
      nickname: account['account_label'] as String? ?? id,
      broker: account['broker'] as String? ?? 'Unknown broker',
      status: isRecent ? EAConnectionStatus.online : EAConnectionStatus.offline,
      tradingEnabled: account['trading_enabled'] as bool? ?? false,
      riskMode: RiskMode.fromWire(account['risk_mode'] as String? ?? ''),
      riskPercentage: _number(account['risk_percentage']),
      balance: _number(metrics['balance']),
      equity: _number(metrics['equity']),
      dailyProfit: _number(metrics['daily_pl']),
      dailyDrawdown: _number(metrics['drawdown_percentage']),
      openTrades: metrics['open_trades_count'] as int? ?? 0,
      lastHeartbeat: heartbeat == null
          ? DateTime.fromMillisecondsSinceEpoch(0)
          : DateTime.parse(heartbeat),
      serverStatus: isRecent ? 'Connected' : 'No recent heartbeat',
    );
  }

  double _number(Object? value) =>
      value == null ? 0 : value is num ? value.toDouble() : double.parse(value as String);

  @override
  Future<EAAccount> registerAccount({
    required String label,
    required String accountNumber,
    required String brokerServer,
    required TradingPlatform platform,
    required RiskMode mode,
    required double riskPercentage,
  }) async {
    final created = await _client.post('/ea/accounts', body: {
      'account_label': label,
      'account_number': accountNumber,
      'broker': brokerServer,
      'platform': platform.wireValue,
      'risk_mode': mode.wireValue,
      'risk_percentage': riskPercentage,
    },);
    final id = (created['data'] as Map<String, dynamic>)['id'] as String;
    // Start = audited RESUME_TRADING command; the backend rejects it
    // without EA_CONTROL + EA entitlement, and the VPS-side EA picks up
    // the command — the app never talks to MT5 or a broker directly.
    await _client.post('/ea/accounts/${Uri.encodeComponent(id)}/commands',
        body: {'command_type': 'RESUME_TRADING', 'payload': {}},);
    return _withStatus(created['data'] as Map<String, dynamic>);
  }

  @override
  Future<void> setTradingEnabled(String accountId, bool enabled) async {
    await _client.post(
      '/ea/accounts/${Uri.encodeComponent(accountId)}/commands',
      body: {
        'command_type': enabled ? 'RESUME_TRADING' : 'PAUSE_TRADING',
        'payload': {},
      },
    );
  }

  Future<void> _command(
    String accountId,
    String commandType, {
    Map<String, dynamic> payload = const {},
  }) async {
    await _client.post(
      '/ea/accounts/${Uri.encodeComponent(accountId)}/commands',
      body: {
        'command_type': commandType,
        'payload': payload,
      },
    );
  }

  @override
  Future<void> pauseTrading(String accountId) =>
      _command(accountId, 'PAUSE_TRADING');

  @override
  Future<void> resumeTrading(String accountId) =>
      _command(accountId, 'RESUME_TRADING');

  @override
  Future<void> setRiskMode(String accountId, RiskMode mode) =>
      _command(
        accountId,
        'SET_RISK_MODE',
        payload: {'risk_mode': mode.wireValue},
      );

  @override
  Future<void> setRiskPercentage(String accountId, double percentage) =>
      _command(
        accountId,
        'SET_RISK_PERCENTAGE',
        payload: {
          'risk_percentage': percentage,
          if (percentage > 5) 'extreme_risk_acknowledged': true,
        },
      );

  @override
  Future<void> disableNewEntries(String accountId) =>
      _command(accountId, 'DISABLE_NEW_ENTRIES');

  @override
  Future<void> emergencyStop(String accountId) =>
      _command(accountId, 'EMERGENCY_STOP');
}
