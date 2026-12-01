import 'package:code_phantom_app/core/config/app_environment.dart';
import 'package:code_phantom_app/core/permissions/app_role.dart';
import 'package:code_phantom_app/core/permissions/permission.dart';
import 'package:code_phantom_app/core/permissions/permission_set.dart';
import 'package:code_phantom_app/features/auth/data/auth_service.dart';
import 'package:code_phantom_app/features/auth/domain/auth_session.dart';
import 'package:code_phantom_app/features/auth/domain/auth_user.dart';
import 'package:code_phantom_app/features/auth/presentation/auth_providers.dart';
import 'package:code_phantom_app/features/ea/data/ea_services.dart';
import 'package:code_phantom_app/features/ea/domain/ea_account.dart';
import 'package:code_phantom_app/features/ea/domain/ea_enums.dart';
import 'package:code_phantom_app/features/ea/presentation/ea_dashboard_screen.dart';
import 'package:code_phantom_app/features/ea/presentation/ea_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _owner = AuthUser(
  id: 'u_owner',
  email: 'owner@codephantom.dev',
  displayName: 'Owner',
  role: AppRole.owner,
  permissions: PermissionSet.none,
);

const _eaClient = AuthUser(
  id: 'u_ea',
  email: 'ea.client@codephantom.dev',
  displayName: 'EA client',
  role: AppRole.eaClient,
  permissions: PermissionSet({Permission.eaAccess}),
);

class _StubAuth implements AuthService {
  _StubAuth(this.user);
  final AuthUser user;

  @override
  Future<AuthSession?> restoreSession() async => AuthSession(
        user: user,
        accessToken: 'test-token',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),);

  @override
  Future<void> logout() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// Engine-reported values: real metrics, positions, history and caps, plus a
/// second LIVE account so demo/live switching is exercised in one build.
final _accounts = <EAAccount>[
  EAAccount(
    accountId: 'ea_demo',
    nickname: 'Germany 40 demo',
    broker: 'Deriv',
    brokerServer: 'Deriv-Demo',
    accountKind: EaAccountKind.demo,
    gatewayStatus: EaGatewayStatus.provisioned,
    status: EAConnectionStatus.online,
    tradingEnabled: true,
    riskMode: RiskMode.moderate,
    riskPercentage: 0.5,
    balance: 98500,
    equity: 99120,
    dailyProfit: 620,
    dailyDrawdown: 1.4,
    dailyLossPct: 0.9,
    drawdownPct: 1.4,
    dailyLossCapPct: 2.5,
    maxDrawdownCapPct: 7.5,
    openTrades: 1,
    closedTrades: 3,
    lastHeartbeat: DateTime.now().subtract(const Duration(seconds: 30)),
    heartbeatAgeSeconds: 30,
    metricsKnown: true,
    serverStatus: 'Deriv-Demo trading',
    positions: [
      EaPosition(
        id: 'p1',
        symbol: 'Germany 40',
        strategy: 'GER40_EMA_VWAP',
        side: 'SELL',
        entry: 25000,
        stop: 25120,
        target: 24760,
        volume: 0.5,
        openedAt: DateTime.now().subtract(const Duration(minutes: 4)),
      ),
    ],
    tradeHistory: [
      EaClosedTrade(
        symbol: 'US Tech 100',
        strategy: 'US100_EMA_VWAP',
        side: 'BUY',
        entry: 20000,
        stop: 19800,
        target: 20400,
        volume: 0.4,
        netPnl: 420,
        reason: 'TARGET',
        openedAt: DateTime.now().subtract(const Duration(hours: 3)),
        closedAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),
    ],
  ),
  EAAccount(
    accountId: 'ea_live',
    nickname: 'Personal live',
    broker: 'IC Markets',
    brokerServer: 'ICMarketsSC-Live',
    accountKind: EaAccountKind.live,
    gatewayStatus: EaGatewayStatus.unavailable,
    gatewayReason: 'Demo server required',
    status: EAConnectionStatus.offline,
    tradingEnabled: false,
    riskMode: RiskMode.conservative,
    riskPercentage: 0.25,
    balance: 0,
    equity: 0,
    dailyProfit: 0,
    dailyDrawdown: 0,
    openTrades: 0,
    lastHeartbeat: DateTime.fromMillisecondsSinceEpoch(0),
    metricsKnown: false,
    serverStatus: 'No recent telemetry',
  ),
];

class _StubEA implements EAService {
  _StubEA(this.accounts);
  final List<EAAccount> accounts;

  @override
  Future<List<EAAccount>> listAccounts() async => accounts;

  @override
  Stream<EAAccount> watchAccount(String accountId) =>
      Stream.value(accounts.firstWhere((a) => a.accountId == accountId));
}

Future<void> _pump(WidgetTester tester, AuthUser user, EAService service) async {
  tester.view.physicalSize = const Size(1200, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      appEnvironmentProvider.overrideWithValue(AppEnvironment.staging),
      authServiceProvider.overrideWithValue(_StubAuth(user)),
      eaServiceProvider.overrideWithValue(service),
    ],
    child: const MaterialApp(home: EADashboardScreen()),),);
  await tester.pumpAndSettle();
}


void main() {
  testWidgets('the monitor shows engine metrics, positions and history',
      (tester) async {
    await _pump(tester, _owner, _StubEA(_accounts));

    expect(find.text('Germany 40 demo'), findsOneWidget);
    expect(find.text('Balance'), findsOneWidget);
    expect(find.text('\$98500.00'), findsOneWidget,
        reason: 'balance must come from the engine snapshot',);
    expect(find.text('\$99120.00'), findsOneWidget,
        reason: 'equity must come from the engine snapshot',);
    expect(find.text('+\$620.00'), findsOneWidget,
        reason: 'floating P&L must be shown',);
    expect(find.textContaining('Heartbeat 30s ago'), findsAtLeastNWidgets(1),
        reason: 'the engine heartbeat must be shown',);
    expect(find.textContaining('daily loss 2.50%'), findsOneWidget,
        reason: 'the server-enforced daily loss cap must be shown',);
    expect(find.textContaining('max drawdown 7.50%'), findsOneWidget,
        reason: 'the server-enforced drawdown cap must be shown',);
    expect(find.textContaining('Used: 0.90% daily'), findsOneWidget,
        reason: 'cap usage must be shown',);
    expect(find.textContaining('Germany 40'), findsAtLeastNWidgets(1));
    expect(find.textContaining('SELL'), findsOneWidget,
        reason: 'open positions must be listed',);
    expect(find.textContaining('0.5 lots'), findsOneWidget);
    expect(find.textContaining('TARGET'), findsOneWidget,
        reason: 'closed trade history must be listed',);
    expect(find.textContaining('+\$420.00'), findsOneWidget);
    expect(find.text('Controls'), findsOneWidget);
  });

  testWidgets('a fresh account reports unknown metrics instead of a zeroed \$0.00',
      (tester) async {
    await _pump(tester, _owner, _StubEA([_accounts[1]]));
    expect(find.textContaining('No engine snapshot received yet'), findsOneWidget);
    expect(find.text('—'), findsAtLeastNWidgets(3),
        reason: 'unknown values render as —, never a fabricated number',);
    expect(find.textContaining('Engine provisioning refused'), findsOneWidget,
        reason: 'the engine refusal must be surfaced verbatim',);
    expect(find.textContaining('Demo server required'), findsOneWidget);
  });

  testWidgets('demo and live accounts switch without a rebuild', (tester) async {
    await _pump(tester, _owner, _StubEA(_accounts));
    expect(find.textContaining('Germany 40 demo'), findsAtLeastNWidgets(1));
    expect(find.textContaining('DEMO'), findsAtLeastNWidgets(1));
    expect(find.textContaining('LIVE'), findsAtLeastNWidgets(1));

    await tester.tap(find.textContaining('Personal live'));
    await tester.pumpAndSettle();
    expect(find.text('Personal live'), findsAtLeastNWidgets(1));
    expect(find.textContaining('ICMarketsSC-Live'), findsAtLeastNWidgets(1));
    expect(find.textContaining('No engine snapshot received yet'), findsOneWidget);
  });

  testWidgets('a client without ea.control gets monitoring, not commands',
      (tester) async {
    await _pump(tester, _eaClient, _StubEA(_accounts));
    expect(find.text('Controls'), findsNothing);
    expect(find.text('\$98500.00'), findsOneWidget);
  });
}
