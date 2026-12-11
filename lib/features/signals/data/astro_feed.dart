import '../../../core/network/api_client.dart';

class AstroSignal {
  AstroSignal.fromJson(Map<String, dynamic> json)
      : signalId = json['signal_id'] as String,
        symbol = json['symbol'] as String,
        assetClass = json['asset_class'] as String,
        sleeve = json['sleeve'] as String,
        timeframe = json['timeframe'] as String,
        sessionTag = json['session_tag'] as String?,
        direction = AstroDirection.values.byName(json['direction'] as String),
        biasSummary = json['bias_summary'] as String,
        entryZone = (json['entry_zone'] as List?)?.cast<num>(),
        stopLoss = json['stop_loss'] as num?,
        takeProfit = json['take_profit'] as num?,
        rrRatio = json['rr_ratio'] as num?,
        gateScore = json['gate_score'] as int,
        promotionStatus = json['promotion_status'] as String,
        executionMode = json['execution_mode'] as String,
        timestampUtc = DateTime.parse(json['timestamp_utc'] as String).toUtc();

  final String signalId, symbol, assetClass, sleeve, timeframe, biasSummary;
  final AstroDirection direction;
  final String? sessionTag;
  final List<num>? entryZone;
  final num? stopLoss, takeProfit, rrRatio;
  final int gateScore;
  final String promotionStatus, executionMode;
  final DateTime timestampUtc;
}

enum AstroDirection { BUY, SELL, NEUTRAL }

class AstroAccount {
  AstroAccount.fromJson(Map<String, dynamic> json)
      : accountId = json['account_id'] as String,
        label = json['account_label'] as String,
        tradingEnabled = json['trading_enabled'] == true,
        heartbeat = DateTime.tryParse(json['last_heartbeat_at'] as String? ?? ''),
        running = json['last_runtime_state'] == 'RUNNING',
        telemetry = json['telemetry'] as Map<String, dynamic>?;

  final String accountId, label;
  final bool tradingEnabled, running;
  final DateTime? heartbeat;
  final Map<String, dynamic>? telemetry;
  String? get brokerServer => telemetry?['server_name'] as String?;
  num? get balance => telemetry?['balance'] as num?;
  num? get equity => telemetry?['equity'] as num?;
  int? get openPositions => telemetry?['open_positions'] as int?;
  bool get terminalConnected {
    final at = heartbeat;
    if (!running || at == null) return false;
    final age = DateTime.now().difference(at);
    return !age.isNegative && age < const Duration(minutes: 3);
  }
}

class AstroFeedApi {
  AstroFeedApi(this.client);
  final ApiClient client;

  Future<List<AstroSignal>> signals(String symbol) async {
    final result = await client.get('/signals/feed',
      query: symbol.isEmpty ? null : {'symbol': symbol});
    return (result['data'] as List).cast<Map<String, dynamic>>()
        .map(AstroSignal.fromJson).toList();
  }

  Future<List<AstroAccount>> accounts() async {
    final result = await client.get('/accounts');
    return (result['data'] as List).cast<Map<String, dynamic>>()
        .map(AstroAccount.fromJson).toList();
  }

  Future<void> setTrading(String id, bool enabled) async {
    await client.patch('/accounts/${Uri.encodeComponent(id)}/trading',
      body: {'trading_enabled': enabled, 'confirmed': true});
  }
}
