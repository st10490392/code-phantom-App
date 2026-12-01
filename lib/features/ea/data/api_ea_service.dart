import '../../../core/network/api_client.dart';
import '../domain/ea_account.dart';
import '../domain/ea_enums.dart';
import 'ea_services.dart';

/// Monitoring + control of the engine service through the CodePhantom API.
/// The app never contacts MT5 or a broker: every metric comes from the
/// backend's mirrored engine telemetry, and every action is an audited
/// command the backend forwards to the engine that owns the account.
class ApiEAService implements EAService, EAAccountService, EAControlService {
  ApiEAService(this._client);
  final ApiClient _client;

  static const _pollInterval = Duration(seconds: 15);

  @override
  Future<List<EAAccount>> listAccounts() async {
    final response = await _client.get('/ea/accounts', query: {'limit': 200});
    final rows = response['data'] as List<dynamic>;
    return Future.wait(rows.map((row) => _decode(row as Map<String, dynamic>)));
  }

  @override
  Future<EAAccount> getAccount(String accountId) async {
    final response = await _client.get('/ea/accounts/${Uri.encodeComponent(accountId)}');
    return _decode(response['data'] as Map<String, dynamic>);
  }

  @override
  Stream<EAAccount> watchAccount(String accountId) async* {
    yield await getAccount(accountId);
    yield* Stream.periodic(_pollInterval).asyncMap((_) => getAccount(accountId));
  }

  /// The account row already carries the mirrored engine snapshot
  /// (`GET /ea/accounts` and `GET /ea/accounts/{id}` join `ea_status`). Older
  /// deployments return no snapshot, so fall back to the status endpoint
  /// instead of rendering unknown metrics as zeroes.
  Future<EAAccount> _decode(Map<String, dynamic> row) async {
    final snapshot = row['snapshot'] as Map<String, dynamic>?;
    if (snapshot != null) return EAAccount.fromRow(row, snapshot);
    final status = await _client
        .get('/ea/accounts/${Uri.encodeComponent(row['id'] as String)}/status');
    return EAAccount.fromRow(row, status['data'] as Map<String, dynamic>?);
  }

  /// Engine credentials stay server-side; a client only ever sees whether the
  /// isolated engine account exists and, if not, why the engine refused it.
  EAAccount _withGateway(Map<String, dynamic> row, Map<String, dynamic>? gateway) {
    final snapshot = row['snapshot'] as Map<String, dynamic>?;
    if (gateway == null) return EAAccount.fromRow(row, snapshot);
    final provisioned = gateway['provisioned'] == true;
    return EAAccount.fromRow(
      <String, dynamic>{...row, 'gateway_status': provisioned ? 'PROVISIONED' : 'UNAVAILABLE'},
      snapshot,
    ).copyWith(gatewayReason: gateway['reason'] as String?);
  }

  @override
  Future<EAAccount> registerAccount({
    required String label,
    required String accountNumber,
    required String brokerServer,
    required TradingPlatform platform,
    required RiskMode mode,
    required double riskPercentage,
    required double dailyLossCapPct,
    required double maxDrawdownCapPct,
  }) async {
    final created = await _client.post('/ea/accounts', body: {
      'account_label': label,
      'account_number': accountNumber,
      'broker': brokerServer,
      'broker_server': brokerServer,
      'platform': platform.wireValue,
      'risk_mode': mode.wireValue,
      'risk_percentage': riskPercentage,
      'daily_loss_cap_pct': dailyLossCapPct,
      'max_dd_cap_pct': maxDrawdownCapPct,
    },);
    final data = created['data'] as Map<String, dynamic>;
    final id = data['id'] as String;
    // Provisioning alone never starts trading; an audited RESUME_TRADING
    // command does, and the engine still enforces licence + risk caps.
    await _client.post('/ea/accounts/${Uri.encodeComponent(id)}/commands',
        body: {'command_type': 'RESUME_TRADING', 'payload': {}},);
    return _withGateway(data, created['gateway'] as Map<String, dynamic>?);
  }

  /// Re-sync the engine binding after a refusal or an outage. Idempotent: the
  /// same MT5 login/server must still be bound.
  @override
  Future<EAAccount> provisionAccount(String accountId) async {
    final response = await _client.post(
        '/ea/accounts/${Uri.encodeComponent(accountId)}/provision',
        body: const <String, dynamic>{},);
    final data = response['data'] as Map<String, dynamic>;
    return _withGateway(data, response['gateway'] as Map<String, dynamic>?);
  }

  /// Caps are engine-side limits, so a change must reach the engine: the
  /// backend persists them and re-provisions the binding.
  @override
  Future<EAAccount> updateRiskCaps(
    String accountId, {
    required double dailyLossCapPct,
    required double maxDrawdownCapPct,
  }) async {
    await _client.patch('/ea/accounts/${Uri.encodeComponent(accountId)}', body: {
      'daily_loss_cap_pct': dailyLossCapPct,
      'max_dd_cap_pct': maxDrawdownCapPct,
    },);
    return getAccount(accountId);
  }

  Future<void> _command(String accountId, String commandType,
      {Map<String, dynamic> payload = const {},}) async {
    await _client.post(
      '/ea/accounts/${Uri.encodeComponent(accountId)}/commands',
      body: {'command_type': commandType, 'payload': payload},
    );
  }

  @override
  Future<void> setTradingEnabled(String accountId, bool enabled) => _command(
        accountId,
        enabled ? 'RESUME_TRADING' : 'PAUSE_TRADING',
      );

  @override
  Future<void> pauseTrading(String accountId) => _command(accountId, 'PAUSE_TRADING');

  @override
  Future<void> resumeTrading(String accountId) => _command(accountId, 'RESUME_TRADING');

  @override
  Future<void> setRiskMode(String accountId, RiskMode mode) =>
      _command(accountId, 'SET_RISK_MODE', payload: {'risk_mode': mode.wireValue});

  @override
  Future<void> setRiskPercentage(String accountId, double percentage) => _command(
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
  Future<void> emergencyStop(String accountId) => _command(accountId, 'EMERGENCY_STOP');
}

