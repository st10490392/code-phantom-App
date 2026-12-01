enum EAConnectionStatus {
  online,
  offline;

  String get wireValue => this == EAConnectionStatus.online ? 'ONLINE' : 'OFFLINE';
  static EAConnectionStatus fromWire(String v) =>
      v == 'ONLINE' ? EAConnectionStatus.online : EAConnectionStatus.offline;
}

enum TradingPlatform {
  mt4,
  mt5;

  String get wireValue => this == TradingPlatform.mt5 ? 'MT5' : 'MT4';
  static TradingPlatform fromWire(String v) =>
      v == 'MT4' ? TradingPlatform.mt4 : TradingPlatform.mt5;
}

/// Which kind of broker account an EA record points at. Derived from the
/// broker server the *server* reported, never guessed by the user, so one
/// build can monitor and control demo and live accounts side by side.
enum EaAccountKind {
  demo,
  live,
  unknown;

  static EaAccountKind fromServer(String? server) {
    final name = server?.toLowerCase() ?? '';
    if (name.contains('demo') || name.contains('test')) return EaAccountKind.demo;
    if (name.contains('live') || name.contains('real') || name.contains('std')) {
      return EaAccountKind.live;
    }
    return EaAccountKind.unknown;
  }

  String get label => switch (this) {
        EaAccountKind.demo => 'DEMO',
        EaAccountKind.live => 'LIVE',
        EaAccountKind.unknown => 'UNKNOWN',
      };
}

/// Whether the engine service has an isolated execution account for this
/// record. `local` means monitoring only; `unavailable` means the engine
/// refused (e.g. a live server without the operator override) or was
/// unreachable, and the app must say so rather than imply trading.
enum EaGatewayStatus {
  local,
  provisioned,
  unavailable,
  unknown;

  static EaGatewayStatus fromWire(String? v) => switch (v) {
        'PROVISIONED' => EaGatewayStatus.provisioned,
        'UNAVAILABLE' => EaGatewayStatus.unavailable,
        'LOCAL' => EaGatewayStatus.local,
        _ => EaGatewayStatus.unknown,
      };

  String get label => switch (this) {
        EaGatewayStatus.provisioned => 'Engine account ready',
        EaGatewayStatus.unavailable => 'Engine provisioning refused',
        EaGatewayStatus.local => 'Monitoring only',
        EaGatewayStatus.unknown => 'Engine status unknown',
      };
}

enum RiskMode {
  conservative,
  moderate,
  aggressive,
  prop,
  custom;

  String get wireValue => switch (this) {
        RiskMode.conservative => 'CONSERVATIVE',
        RiskMode.moderate => 'MODERATE',
        RiskMode.aggressive => 'AGGRESSIVE',
        RiskMode.prop => 'PROP',
        RiskMode.custom => 'CUSTOM',
      };

  static RiskMode fromWire(String v) => switch (v) {
        'CONSERVATIVE' => RiskMode.conservative,
        'AGGRESSIVE' => RiskMode.aggressive,
        'PROP' || 'PROP_FIRM' => RiskMode.prop,
        'CUSTOM' => RiskMode.custom,
        _ => RiskMode.moderate,
      };
}
