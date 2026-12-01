import 'package:code_phantom_app/core/config/app_environment.dart';
import 'package:code_phantom_app/core/network/app_exceptions.dart';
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
import 'package:code_phantom_app/features/ea/presentation/ea_control_screen.dart';
import 'package:code_phantom_app/features/ea/presentation/ea_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _account = EAAccount(
  accountId: 'ea_1',
  nickname: 'Friend demo',
  broker: 'Deriv-Demo',
  brokerServer: 'Deriv-Demo',
  status: EAConnectionStatus.offline,
  tradingEnabled: false,
  riskMode: RiskMode.moderate,
  riskPercentage: 1,
  balance: 1000,
  equity: 1000,
  dailyProfit: 0,
  dailyDrawdown: 0,
  openTrades: 0,
  lastHeartbeat: DateTime.fromMillisecondsSinceEpoch(0),
  serverStatus: 'No recent telemetry',
  metricsKnown: true,
);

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

class StubEA implements EAService, EAControlService {
  StubEA(this.accounts);
  final List<EAAccount> accounts;
  final List<String> commands = [];
  EAAccount? registered;

  @override
  Future<List<EAAccount>> listAccounts() async => accounts;

  @override
  Stream<EAAccount> watchAccount(String accountId) => Stream.value(_account);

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
    registered = _account.copyWith(riskPercentage: riskPercentage);
    return registered!;
  }

  @override
  Future<void> setTradingEnabled(String accountId, bool enabled) async =>
      commands.add(enabled ? 'RESUME' : 'PAUSE');

  @override
  Future<void> pauseTrading(String accountId) async => commands.add('PAUSE');
  @override
  Future<void> resumeTrading(String accountId) async => commands.add('RESUME');
  @override
  Future<void> emergencyStop(String accountId) async => commands.add('STOP');
  @override
  Future<void> disableNewEntries(String accountId) async =>
      commands.add('NO_ENTRIES');
  @override
  Future<void> setRiskMode(String accountId, RiskMode mode) async =>
      commands.add('MODE');
  @override
  Future<void> setRiskPercentage(String accountId, double percentage) async =>
      commands.add('RISK');

  /// Caps are engine-side limits: the stub records the re-sync the backend
  /// performs after persisting them.
  @override
  Future<EAAccount> updateRiskCaps(
    String accountId, {
    required double dailyLossCapPct,
    required double maxDrawdownCapPct,
  }) async {
    commands.add('CAPS');
    return _account.copyWith(
      dailyLossCapPct: dailyLossCapPct,
      maxDrawdownCapPct: maxDrawdownCapPct,
    );
  }

  @override
  Future<EAAccount> provisionAccount(String accountId) async {
    commands.add('PROVISION');
    return _account.copyWith(gatewayReason: null);
  }
}

class _RejectingEA extends StubEA {
  _RejectingEA() : super(const []);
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
    throw const AuthorizationException();
  }
}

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

Future<StubEA> pumpControl(
    WidgetTester tester, AuthUser user, List<EAAccount> accounts,
    {StubEA? stub,}) async {
  final fake = stub ?? StubEA(accounts);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      appEnvironmentProvider.overrideWithValue(AppEnvironment.staging),
      authServiceProvider.overrideWithValue(_StubAuth(user)),
      eaServiceProvider.overrideWithValue(fake),
      eaControlServiceProvider.overrideWithValue(fake),
    ],
    child: const MaterialApp(home: EAControlScreen()),),);
  await tester.pumpAndSettle();
  return fake;
}

Future<void> fillSetup(WidgetTester tester, {String risk = '1.5'}) async {
  await tester.tap(find.byIcon(Icons.add_link));
  await tester.pumpAndSettle();
  final fields = find.byType(TextFormField);
  final sheet = find.byType(SingleChildScrollView);
  await tester.enterText(fields.at(0), 'Friend demo',);
  await tester.enterText(fields.at(1), '70012345',);
  await tester.enterText(fields.at(2), 'Deriv-Demo',);
  await tester.enterText(fields.at(3), risk,);
  await tester.dragUntilVisible(
      find.text('Register EA account'), sheet, const Offset(0, -60),);
  await tester.tap(find.text('Register EA account'));
  await tester.pumpAndSettle();
}


void main() {
  testWidgets('licensed EA operator sees start/pause and flatten controls',
      (tester) async {
    final stub = await pumpControl(tester, _owner, [_account]);
    expect(find.text('EA Control Centre'), findsOneWidget);
    expect(find.text('Friend demo'), findsOneWidget);
    expect(find.textContaining('Balance \$1000.00'), findsOneWidget);
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('Flatten + pause'), findsOneWidget);

    await tester.tap(find.text('Flatten + pause'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flatten all'));
    await tester.pumpAndSettle();
    expect(stub.commands, contains('STOP'));
  });

  testWidgets('a user without ea.control gets monitoring, not commands',
      (tester) async {
    await pumpControl(tester, _eaClient, [_account]);
    expect(find.text('Friend demo'), findsOneWidget);
    expect(find.text('Flatten + pause'), findsNothing);
    expect(find.text('Start'), findsNothing);
  });

  testWidgets('enrolment refuses an out-of-range risk, then registers it',
      (tester) async {
    final stub = await pumpControl(tester, _owner, const []);
    expect(find.textContaining('No EA account connected'), findsOneWidget);

    await fillSetup(tester, risk: '900');
    expect(find.textContaining('risk % between'), findsOneWidget);
    expect(stub.registered, isNull);
    Navigator.of(tester.element(find.text('Connect EA account'))).pop();
    await tester.pumpAndSettle();

    await fillSetup(tester);
    expect(stub.registered?.riskPercentage, 1.5);
  });

  testWidgets('a rejected registration fails closed', (tester) async {
    final stub = await pumpControl(tester, _owner, const [],
        stub: _RejectingEA(),);
    await fillSetup(tester);
    expect(find.textContaining('refused the registration'), findsOneWidget);
    expect(stub.commands, isEmpty);
  });
}
