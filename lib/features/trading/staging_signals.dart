import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/api_config.dart';
import '../../core/config/app_environment.dart';
import '../../core/network/app_exceptions.dart';
import '../auth/presentation/auth_providers.dart';
import '../licences/data/railway_licensing.dart';

/// This result describes Railway eligibility only. It grants no Render access.
String signalAccessMessage({
  required Map<String, dynamic> snapshot,
  required String userId,
  required String? deviceId,
  required DateTime now,
}) {
  if (snapshot['user_id'] != userId) throw const AuthorizationException();
  bool future(Object? value) =>
      value is String && DateTime.tryParse(value)?.isAfter(now) == true;
  if (!future(snapshot['fresh_until'])) {
    return 'Access check expired. Refresh to continue.';
  }
  final licence = snapshot['licence'];
  // Server-computed OWNER policy flag (access/service.ts isProtectedOwner);
  // the client never reads roles itself. Owners skip the customer licence
  // requirement; device binding and signal entitlement stay mandatory.
  if (snapshot['owner'] != true) {
    if (licence is! Map ||
        !licence.containsKey('expires_at') ||
        licence['status'] != 'ACTIVE' ||
        snapshot['licence_active'] != true ||
        (licence['expires_at'] != null && !future(licence['expires_at']))) {
      return 'An active Railway licence is required.';
    }
  }
  final device = snapshot['device'];
  if (deviceId == null ||
      deviceId.isEmpty ||
      device is! Map ||
      snapshot['device_authorized'] != true ||
      device['status'] != 'ACTIVE' ||
      device['id'] != deviceId) {
    return 'Activate this installation in Licence & Access.';
  }
  final grants = snapshot['entitlements'];
  if (grants is! List || !grants.contains('signals.receive')) {
    return 'Your licence does not include signals.';
  }
  return 'Railway signals entitlement verified.';
}

/// Mirrors the staging gateway's closed DTO (`src/modules/signals/market.ts`
/// in code-phantom-backend): exactly two bias rows and up to 50 alerts, with
/// nothing else accepted. Anything unexpected fails closed — private
/// context, balances, positions or account state can never render here even
/// if a future upstream regressed.
const _gatewaySymbols = {'XAUUSD', 'Germany 40'};
const _gatewayDirections = {'BULLISH', 'BEARISH', 'NEUTRAL'};
const _gatewaySides = {'BUY', 'SELL'};

final class MarketRow {
  const MarketRow({
    required this.symbol,
    required this.direction,
    required this.stale,
    this.decision,
    this.confidence,
  });
  final String symbol;
  final String direction;
  final bool stale;
  final String? decision;
  final double? confidence;
}

final class MarketAlert {
  const MarketAlert({
    required this.symbol,
    required this.side,
    required this.entry,
    required this.stop,
    required this.target,
    required this.openedAt,
  });
  final String symbol;
  final String side;
  final double entry;
  final double stop;
  final double target;
  final DateTime openedAt;
}

final class MarketSnapshot {
  const MarketSnapshot(this.bias, this.alerts);
  final List<MarketRow> bias;
  final List<MarketAlert> alerts;
}

const _unavailable = ServerException('Market feed unavailable.');

/// Strict, fail-closed parse of `GET /api/v1/signals/market`. Unknown keys
/// and out-of-range values reject the whole payload rather than rendering a
/// partial view of an unexpected response.
MarketSnapshot parseMarket(Map<String, dynamic> payload) {
  final bias = payload['bias'];
  final alerts = payload['alerts'];
  if (payload.length != 2 || bias is! List || alerts is! List) {
    throw _unavailable;
  }
  if (bias.length != 2 || alerts.length > 50) throw _unavailable;
  final rows = <MarketRow>[];
  for (final raw in bias) {
    if (raw is! Map<String, dynamic> || raw.length > 4) throw _unavailable;
    final symbol = raw['symbol'];
    final direction = raw['direction'];
    final stale = raw['stale'];
    final ai = raw['ai'];
    if (!_gatewaySymbols.contains(symbol) ||
        !_gatewayDirections.contains(direction) ||
        stale is! bool) {
      throw _unavailable;
    }
    if (rows.any((row) => row.symbol == symbol)) throw _unavailable;
    String? decision;
    double? confidence;
    if (ai != null) {
      // The gateway only ever attaches AI to a fresh NEUTRAL-free row and
      // forces stale rows to NEUTRAL without AI; mirror both rules.
      if (stale || direction != 'BULLISH' && direction != 'BEARISH') {
        throw _unavailable;
      }
      if (ai is! Map<String, dynamic> ||
          ai.length != 2 ||
          ai['decision'] != 'APPROVE' && ai['decision'] != 'VETO') {
        throw _unavailable;
      }
      final score = ai['confidence'];
      if (score is! num || score < 0 || score > 1) throw _unavailable;
      decision = ai['decision'] as String;
      confidence = score.toDouble();
    } else if (stale && direction != 'NEUTRAL') {
      throw _unavailable;
    }
    rows.add(MarketRow(
      symbol: symbol as String,
      direction: direction as String,
      stale: stale,
      decision: decision,
      confidence: confidence,
    ),);
  }
  final parsedAlerts = <MarketAlert>[];
  for (final raw in alerts) {
    if (raw is! Map<String, dynamic> || raw.length != 6) throw _unavailable;
    final symbol = raw['symbol'];
    final side = raw['side'];
    if (!_gatewaySymbols.contains(symbol) || !_gatewaySides.contains(side)) {
      throw _unavailable;
    }
    double positive(String key) {
      final value = raw[key];
      if (value is! num || value <= 0) throw _unavailable;
      return value.toDouble();
    }

    final openedAt = raw['opened_at'];
    if (openedAt is! num || openedAt <= 0) throw _unavailable;
    parsedAlerts.add(MarketAlert(
      symbol: symbol as String,
      side: side as String,
      entry: positive('entry'),
      stop: positive('stop'),
      target: positive('target'),
      openedAt: DateTime.fromMillisecondsSinceEpoch(
        (openedAt * 1000).round(),
      ),
    ),);
  }
  return MarketSnapshot(rows, parsedAlerts);
}

/// Staging-only paper feed. Never fetched until Railway eligibility passed,
/// and any failure renders as a closed message — never a retry loop.
final marketSnapshot = FutureProvider.autoDispose<MarketSnapshot>((ref) async {
  final eligibility = await ref.watch(stagingSignalStatus.future);
  if (!eligibility.startsWith('Railway signals entitlement verified.')) {
    throw const ServerException('Paper signals unavailable.');
  }
  return parseMarket(await ref.watch(apiClientProvider).get('/signals/market'));
});

final stagingSignalStatus = FutureProvider.autoDispose<String>((ref) async {
  final environment = ref.watch(appEnvironmentProvider);
  if (environment != AppEnvironment.staging ||
      ApiConfig.tradingAccount(environment) != 'verification_lab') {
    return 'Paper signals are unavailable.';
  }
  final user = ref.watch(currentUserProvider);
  if (user == null) throw const SessionExpiredException();
  final storage = ref.watch(secureStorageProvider);
  final snapshot = await ref.watch(accessSnapshot.future);
  final device = await storage.read('device.${user.id}');
  return signalAccessMessage(
    snapshot: snapshot,
    userId: user.id,
    deviceId: device,
    now: DateTime.now(),
  );
});

class StagingSignalsScreen extends ConsumerWidget {
  const StagingSignalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('Market direction & signals')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (ref.watch(appEnvironmentProvider) == AppEnvironment.staging)
              const Text('Paper feed · read-only'),
            ref.watch(stagingSignalStatus).when(
                  skipLoadingOnRefresh: false,
                  loading: () => const LinearProgressIndicator(),
                  data: (message) => Text(message),
                  error: (error, _) => Text(
                    error is AppException
                        ? error.message
                        : 'Access check unavailable.',
                  ),
                ),
            if (ref.watch(stagingSignalStatus).value != null)
              const _MarketFeedSection(),
            TextButton(
              onPressed: () {
                ref.invalidate(accessSnapshot);
                ref.invalidate(stagingSignalStatus);
                ref.invalidate(marketSnapshot);
              },
              child: const Text('Refresh access'),
            ),
          ],
        ),
      );
}

/// Renders only the validated gateway DTO; every state other than a
/// successful snapshot is a closed message, never partial data.
class _MarketFeedSection extends ConsumerWidget {
  const _MarketFeedSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(marketSnapshot);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        const Text('Market bias',
            style: TextStyle(fontWeight: FontWeight.bold),),
        snapshot.when(
          skipLoadingOnRefresh: false,
          loading: () => const LinearProgressIndicator(),
          error: (error, _) => Text(
            error is AppException ? error.message : 'Market feed unavailable.',
          ),
          data: (data) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final row in data.bias)
                Text('${row.symbol} · ${row.direction}'
                    '${row.stale ? ' · stale' : ''}'
                    '${row.decision == null ? '' : ' · ${row.decision} '
                        '${(row.confidence! * 100).round()}%'}'),
              if (data.bias.isEmpty) const Text('No bias available.'),
              const SizedBox(height: 12),
              const Text('Signal alerts',
                  style: TextStyle(fontWeight: FontWeight.bold),),
              if (data.alerts.isEmpty) const Text('No active alerts.'),
              for (final alert in data.alerts)
                Text('${alert.symbol} · ${alert.side} · '
                    'entry ${alert.entry} · stop ${alert.stop} · '
                    'target ${alert.target} · ${alert.openedAt.toIso8601String()}'),
            ],
          ),
        ),
      ],
    );
  }
}
