import '../../../core/network/api_client.dart';

class Mt5CloudAccount {
  Mt5CloudAccount.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        label = json['account_label'] as String,
        server = json['broker_server'] as String,
        mode = json['account_mode'] as String,
        status = json['worker_status'] as String,
        active = json['session_active'] == true,
        balance = _number(json['balance']),
        equity = _number(json['equity']),
        positions = (json['open_positions'] as num?)?.toInt(),
        heartbeat = DateTime.tryParse(json['last_heartbeat_at'] as String? ?? ''),
        lastError = _safeError(json['last_error']),
        maskedLogin = _mask(json['mt5_login'] as String);

  final String id, label, server, mode, status, maskedLogin;
  final bool active;
  final num? balance, equity;
  final int? positions;
  final DateTime? heartbeat;
  final String? lastError;

  static num? _number(Object? value) =>
      value is num ? value : num.tryParse(value?.toString() ?? '');

  static String _mask(String login) =>
      login.length <= 4 ? '••••' : '••••${login.substring(login.length - 4)}';

  static String? _safeError(Object? value) => switch (value) {
    'CONNECTION_FAILED' => 'Broker connection failed.',
    'ACCOUNT_MISMATCH' => 'Terminal account did not match the registration.',
    'TERMINAL_UNAVAILABLE' => 'Terminal unavailable.',
    _ => null,
  };
}

class Mt5CloudAccountService {
  Mt5CloudAccountService(this._client);
  final ApiClient _client;
  static const _path = '/mt5-accounts';

  Future<Mt5CloudAccount> registerAccount({
    required String accountLabel,
    required String mt5Login,
    required String mt5Password,
    required String brokerServer,
    String? accountMode,
    required double riskPerTradePct,
    required double maxDailyLossPct,
    List<String> allowedSymbols = const [],
  }) async {
    final uri = Uri.tryParse(_client.baseUrl);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw StateError('MT5 registration requires an HTTPS backend.');
    }
    final result = await _client.post(_path, body: {
      'account_label': accountLabel,
      'mt5_login': mt5Login,
      'mt5_password': mt5Password,
      'broker_server': brokerServer,
      if (accountMode != null) 'account_mode': accountMode,
      'risk_per_trade_pct': riskPerTradePct,
      'max_daily_loss_pct': maxDailyLossPct,
      'allowed_symbols': allowedSymbols,
    });
    return Mt5CloudAccount.fromJson(result['data'] as Map<String, dynamic>);
  }

  Future<List<Mt5CloudAccount>> fetchAccounts() async {
    final result = await _client.get(_path);
    return (result['data'] as List).cast<Map<String, dynamic>>()
        .map(Mt5CloudAccount.fromJson).toList();
  }

  Future<void> setSessionActive({
    required String accountId, required bool active, bool confirmRealTrading = false,
  }) async {
    await _client.patch('$_path/${Uri.encodeComponent(accountId)}/session', body: {
      'session_active': active, 'confirm_real_trading': confirmRealTrading,
    });
  }

  Future<void> triggerKillSwitch({required String accountId}) async {
    await _client.post('$_path/${Uri.encodeComponent(accountId)}/kill-switch');
  }
}
