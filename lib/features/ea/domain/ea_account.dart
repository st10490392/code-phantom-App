import 'ea_enums.dart';

/// Engine numbers arrive as Postgres numerics (strings) or JSON numbers.
double _num(Object? value) =>
    value == null ? 0 : value is num ? value.toDouble() : double.tryParse(value as String) ?? 0;

double? _optionalNum(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return value is String ? double.tryParse(value) : null;
}

/// Engine timestamps are Unix seconds; API timestamps are ISO strings.
DateTime? _timestamp(Object? value) {
  if (value == null) return null;
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt() * 1000);
  if (value is String) return DateTime.tryParse(value);
  return null;
}

String _age(Duration gap) {
  if (gap.isNegative) return 'just now';
  if (gap.inSeconds < 60) return '${gap.inSeconds}s ago';
  if (gap.inMinutes < 60) return '${gap.inMinutes}min ago';
  if (gap.inHours < 24) return '${gap.inHours}h ago';
  return '${gap.inDays}d ago';
}

/// One open position, exactly as the engine ledger reported it. Nothing here
/// is computed on the device: price, volume and levels come from the server.
class EaPosition {
  const EaPosition({
    required this.id,
    required this.symbol,
    required this.strategy,
    required this.side,
    required this.entry,
    required this.stop,
    required this.target,
    required this.volume,
    required this.openedAt,
    this.exitRule,
  });

  final String id;
  final String symbol;
  final String strategy;
  final String side;
  final double entry;
  final double stop;
  final double target;
  final double volume;
  final DateTime openedAt;
  /// How the engine closes it: null (target/stop), `be`, or `partialtrail`.
  final String? exitRule;

  double get riskDistance => (entry - stop).abs();
  String get age => _age(DateTime.now().difference(openedAt));

  factory EaPosition.fromJson(Map<String, dynamic> json) => EaPosition(
        id: (json['id'] as String?) ?? '',
        symbol: (json['symbol'] as String?) ?? 'Unknown',
        strategy: (json['strategy'] as String?) ?? 'Unknown',
        side: (json['side'] as String?) ?? '',
        entry: _num(json['entry']),
        stop: _num(json['stop']),
        target: _num(json['target']),
        volume: _num(json['volume']),
        openedAt: _timestamp(json['opened_at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
        exitRule: json['exit_rule'] as String?,
      );
}

/// One closed trade from the engine's own history.
class EaClosedTrade {
  const EaClosedTrade({
    required this.symbol,
    required this.strategy,
    required this.side,
    required this.entry,
    required this.stop,
    required this.target,
    required this.volume,
    required this.netPnl,
    required this.reason,
    required this.openedAt,
    required this.closedAt,
  });

  final String symbol;
  final String strategy;
  final String side;
  final double entry;
  final double stop;
  final double target;
  final double volume;
  final double netPnl;
  /// Why the engine closed it: TARGET, STOP, SESSION_END, PARTIAL_1R,
  /// EMERGENCY, MAX_DRAWDOWN, DAILY_LOSS, PAUSED.
  final String reason;
  final DateTime openedAt;
  final DateTime closedAt;

  String get age => _age(DateTime.now().difference(closedAt));

  factory EaClosedTrade.fromJson(Map<String, dynamic> json) => EaClosedTrade(
        symbol: (json['symbol'] as String?) ?? 'Unknown',
        strategy: (json['strategy'] as String?) ?? 'Unknown',
        side: (json['side'] as String?) ?? '',
        entry: _num(json['entry']),
        stop: _num(json['stop']),
        target: _num(json['target']),
        volume: _num(json['volume']),
        netPnl: _num(json['net_pnl']),
        reason: (json['reason'] as String?) ?? 'CLOSED',
        openedAt: _timestamp(json['opened_at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
        closedAt: _timestamp(json['closed_at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      );
}

/// Engine ledger rows (open positions / closed trades) as mirrored by the API.
List<Map<String, dynamic>> _rows(Object? value) {
  if (value is! List) return const [];
  return value.whereType<Map<String, dynamic>>().toList();
}

List<EaPosition> eaPositionsFrom(Object? rows) =>
    _rows(rows).map(EaPosition.fromJson).toList(growable: false);

List<EaClosedTrade> eaClosedTradesFrom(Object? rows) =>
    _rows(rows).map(EaClosedTrade.fromJson).toList(growable: false);

class EAAccount {
  const EAAccount({
    required this.accountId,
    required this.nickname,
    required this.broker,
    required this.status,
    required this.tradingEnabled,
    required this.riskMode,
    required this.riskPercentage,
    required this.balance,
    required this.equity,
    required this.dailyProfit,
    required this.dailyDrawdown,
    required this.openTrades,
    required this.lastHeartbeat,
    required this.serverStatus,
    this.weeklyDrawdown,
    this.brokerServer,
    this.engineLock,
    this.closedTrades = 0,
    this.metricsKnown = false,
    this.dailyLossPct,
    this.drawdownPct,
    this.dailyLossCapPct,
    this.maxDrawdownCapPct,
    this.heartbeatAgeSeconds,
    this.accountKind = EaAccountKind.unknown,
    this.gatewayStatus = EaGatewayStatus.unknown,
    this.gatewayReason,
    this.positions = const [],
    this.tradeHistory = const [],
  });

  final String accountId;
  final String nickname;
  final String broker;
  final EAConnectionStatus status;
  final bool tradingEnabled;
  final RiskMode riskMode;
  final double riskPercentage;
  final double balance;
  final double equity;
  /// Marked floating P&L reported by the engine (equity minus balance).
  final double dailyProfit;
  final double dailyDrawdown;
  final double? weeklyDrawdown;
  final int openTrades;
  final int closedTrades;
  final DateTime lastHeartbeat;
  /// Engine-enforced limits and how much of them is already used. Null means
  /// the server has not reported them; the UI shows "—" instead of a guess.
  final double? dailyLossPct;
  final double? drawdownPct;
  final double? dailyLossCapPct;
  final double? maxDrawdownCapPct;
  /// Seconds since the engine's last heartbeat/quote, measured server-side.
  final double? heartbeatAgeSeconds;
  final EaAccountKind accountKind;
  final EaGatewayStatus gatewayStatus;
  /// Closed set of engine refusal reasons (e.g. "Demo server required").
  final String? gatewayReason;
  final List<EaPosition> positions;
  final List<EaClosedTrade> tradeHistory;
  /// Broker server reported by the engine service, e.g. "Deriv-Demo".
  final String? brokerServer;
  /// Why the engine refuses new trades: PAUSED, DAILY_LOSS, MAX_DRAWDOWN,
  /// EMERGENCY, or null when it is trading. Client-side text never invents it.
  final String? engineLock;
  /// False until the engine (or a heartbeat) has actually reported metrics, so
  /// the UI shows "—" instead of a fabricated $0.00.
  final bool metricsKnown;

  /// e.g. "VPS-LON-02 · Healthy" — free text describing the hosting server.
  final String serverStatus;

  String get heartbeatLabel {
    if (heartbeatAgeSeconds == null && lastHeartbeat.millisecondsSinceEpoch == 0) {
      return 'No heartbeat received';
    }
    final seconds = heartbeatAgeSeconds ??
        DateTime.now().difference(lastHeartbeat).inSeconds.toDouble();
    return 'Heartbeat ${_age(Duration(seconds: seconds.round()))}';
  }

  bool get heartbeatFresh =>
      heartbeatAgeSeconds != null && heartbeatAgeSeconds! <= 60;

  String get capsLabel {
    final daily = dailyLossCapPct;
    final drawdown = maxDrawdownCapPct;
    if (daily == null && drawdown == null) return 'Server caps not reported';
    final parts = <String>[
      if (daily != null) 'daily loss ${daily.toStringAsFixed(2)}%',
      if (drawdown != null) 'max drawdown ${drawdown.toStringAsFixed(2)}%',
    ];
    return 'Server caps: ${parts.join(' · ')}';
  }

  String get usedCapsLabel {
    final daily = dailyLossPct;
    final drawdown = drawdownPct;
    if (daily == null && drawdown == null) return 'Caps unused (no marks yet)';
    return 'Used: ${daily?.toStringAsFixed(2) ?? '—'}% daily · '
        '${drawdown?.toStringAsFixed(2) ?? '—'}% drawdown';
  }

  EAAccount copyWith({
    EAConnectionStatus? status,
    bool? tradingEnabled,
    RiskMode? riskMode,
    double? riskPercentage,
    double? dailyLossCapPct,
    double? maxDrawdownCapPct,
    EaGatewayStatus? gatewayStatus,
    String? gatewayReason,
  }) {
    return EAAccount(
      accountId: accountId,
      nickname: nickname,
      broker: broker,
      status: status ?? this.status,
      tradingEnabled: tradingEnabled ?? this.tradingEnabled,
      riskMode: riskMode ?? this.riskMode,
      riskPercentage: riskPercentage ?? this.riskPercentage,
      balance: balance,
      equity: equity,
      dailyProfit: dailyProfit,
      dailyDrawdown: dailyDrawdown,
      weeklyDrawdown: weeklyDrawdown,
      openTrades: openTrades,
      closedTrades: closedTrades,
      lastHeartbeat: lastHeartbeat,
      serverStatus: serverStatus,
      brokerServer: brokerServer,
      engineLock: engineLock,
      metricsKnown: metricsKnown,
      dailyLossPct: dailyLossPct,
      drawdownPct: drawdownPct,
      dailyLossCapPct: dailyLossCapPct ?? this.dailyLossCapPct,
      maxDrawdownCapPct: maxDrawdownCapPct ?? this.maxDrawdownCapPct,
      heartbeatAgeSeconds: heartbeatAgeSeconds,
      accountKind: accountKind,
      gatewayStatus: gatewayStatus ?? this.gatewayStatus,
      gatewayReason: gatewayReason ?? this.gatewayReason,
      positions: positions,
      tradeHistory: tradeHistory,
    );
  }

  /// Decodes an API account row plus its mirrored engine snapshot. The
  /// snapshot is what makes the numbers real: without it, metrics stay
  /// unknown rather than being invented as $0.00.
  factory EAAccount.fromRow(Map<String, dynamic> row, Map<String, dynamic>? snapshot) {
    final server = row['broker_server'] as String?;
    final metrics = snapshot ?? const <String, dynamic>{};
    final balance = _optionalNum(metrics['balance']);
    final equity = _optionalNum(metrics['equity']);
    final stamp = metrics['last_telemetry_at'] ?? metrics['last_heartbeat_at'];
    final heartbeat = _timestamp(stamp);
    final age = _optionalNum(metrics['heartbeat_age_seconds']);
    final fresh = heartbeat != null && DateTime.now().difference(heartbeat).inMinutes < 5;
    return EAAccount(
      accountId: row['id'] as String,
      nickname: (row['account_label'] as String?) ?? row['id'] as String,
      broker: (row['broker'] as String?) ?? 'Unknown broker',
      brokerServer: server ?? row['gateway_server'] as String?,
      accountKind: EaAccountKind.fromServer(server ?? row['gateway_server'] as String?),
      gatewayStatus: EaGatewayStatus.fromWire(row['gateway_status'] as String?),
      status: fresh ? EAConnectionStatus.online : EAConnectionStatus.offline,
      tradingEnabled: row['trading_enabled'] as bool? ?? false,
      riskMode: RiskMode.fromWire((row['risk_mode'] as String?) ?? ''),
      riskPercentage: _num(row['risk_percentage']),
      balance: balance ?? 0,
      equity: equity ?? 0,
      dailyProfit: _optionalNum(metrics['floating_pnl']) ?? _optionalNum(metrics['daily_pl']) ?? 0,
      dailyDrawdown: _optionalNum(metrics['drawdown_pct']) ??
          _optionalNum(metrics['drawdown_percentage']) ?? 0,
      openTrades: metrics['open_trades_count'] as int? ?? 0,
      closedTrades: metrics['closed_trades_count'] as int? ?? 0,
      lastHeartbeat: heartbeat ?? DateTime.fromMillisecondsSinceEpoch(0),
      heartbeatAgeSeconds: age ??
          (heartbeat == null ? null : DateTime.now().difference(heartbeat).inSeconds.toDouble()),
      metricsKnown: balance != null || equity != null,
      engineLock: metrics['locked_reason'] as String?,
      dailyLossPct: _optionalNum(metrics['daily_loss_pct']),
      drawdownPct: _optionalNum(metrics['drawdown_pct']) ?? _optionalNum(metrics['drawdown_percentage']),
      dailyLossCapPct: _optionalNum(row['daily_loss_cap_pct']),
      maxDrawdownCapPct: _optionalNum(row['max_dd_cap_pct']),
      positions: eaPositionsFrom(metrics['open_positions']),
      tradeHistory: eaClosedTradesFrom(metrics['closed_trades']),
      serverStatus: server != null
          ? '$server · ${metrics['locked_reason'] ?? 'trading'}'
          : fresh ? 'Connected' : 'No recent telemetry',
    );
  }

  factory EAAccount.fromJson(Map<String, dynamic> json) =>
      EAAccount.fromRow(json, json['snapshot'] as Map<String, dynamic>?);
}