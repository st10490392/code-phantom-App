import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:code_phantom_app/core/config/app_environment.dart';
import 'package:code_phantom_app/core/permissions/app_role.dart';
import 'package:code_phantom_app/core/permissions/permission_set.dart';
import 'package:code_phantom_app/core/routing/app_router.dart';
import 'package:code_phantom_app/features/auth/data/auth_service.dart';
import 'package:code_phantom_app/features/auth/domain/auth_session.dart';
import 'package:code_phantom_app/features/auth/domain/auth_user.dart';
import 'package:code_phantom_app/features/auth/presentation/auth_providers.dart';

import 'package:code_phantom_app/core/network/api_client.dart';
import 'package:code_phantom_app/features/ea/data/mt5_cloud_accounts.dart';
import 'package:code_phantom_app/features/ea/presentation/mt5_cloud_accounts_screen.dart';

const fixture = <String, dynamic>{
  'id': 'fixture', 'account_label': 'Demo fixture', 'mt5_login': '12345678',
  'broker_server': 'Deriv-Demo', 'account_mode': 'DEMO', 'worker_status': 'STOPPED',
  'session_active': false, 'balance': '123.45',
};

class FakeClient implements ApiClient {
  @override
  String baseUrl = 'https://example.invalid/api/v1';
  String? path;
  Map<String, dynamic>? body;
  Completer<Map<String, dynamic>>? pending;
  Map<String, dynamic> account = fixture;

  @override
  Future<Map<String, dynamic>> get(String path, {
    bool requiresAuth = true, Map<String, dynamic>? query,
  }) async => {'data': path == '/mt5-accounts' ? [account] : []};

  @override
  Future<Map<String, dynamic>> post(String path, {
    bool requiresAuth = true, Map<String, dynamic>? body,
  }) async {
    this.path = path;
    this.body = body;
    return pending == null ? {'data': account} : await pending!.future;
  }

  @override
  Future<Map<String, dynamic>> patch(String path, {
    bool requiresAuth = true, Map<String, dynamic>? body,
  }) async {
    this.path = path;
    this.body = body;
    return {'data': account};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OwnerSession implements AuthService {
  @override
  Future<AuthSession?> restoreSession() async => AuthSession(
    user: const AuthUser(
      id: 'owner',
      email: 'owner@example.invalid',
      displayName: 'Owner',
      role: AppRole.owner,
      permissions: PermissionSet.none,
    ),
    accessToken: 'fixture-token',
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('signed-in owner can reach ASTRO and Cloud MT5 from Home',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appEnvironmentProvider.overrideWithValue(AppEnvironment.mock),
          authServiceProvider.overrideWithValue(_OwnerSession()),
          apiClientProvider.overrideWithValue(FakeClient()),
        ],
        child: Consumer(builder: (context, ref, child) {
          return MaterialApp.router(routerConfig: ref.watch(appRouterProvider));
        },),
      ),
    );
    Future<void> settleRoute() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await settleRoute();
    expect(find.text('Welcome back'), findsOneWidget);
    final navigation = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      navigation.destinations.whereType<NavigationDestination>().map((item) => item.label),
      contains('ASTRO'),
    );
    final cloudLink = find.widgetWithText(ListTile, 'Cloud MT5 (Auto-Trade)');
    expect(cloudLink, findsOneWidget);
    await tester.tap(cloudLink.hitTestable());
    await settleRoute();
    expect(find.byType(Mt5CloudAccountsScreen), findsOneWidget);
    expect(find.text('Add MT5 Account'), findsOneWidget);

    await tester.pageBack();
    await settleRoute();
    await tester.tap(find.widgetWithText(ListTile, 'ASTRO').hitTestable());
    await settleRoute();
    await tester.tap(cloudLink.hitTestable());
    await settleRoute();
    expect(find.byType(Mt5CloudAccountsScreen), findsOneWidget);
  });

  test('maps numeric telemetry and masks the login', () async {
    final accounts = await Mt5CloudAccountService(FakeClient()).fetchAccounts();
    expect(accounts.single.balance, 123.45);
    expect(accounts.single.maskedLogin, '••••5678');
    expect(accounts.single.active, false);
  });

  test('rejects registration over HTTP before making a request', () async {
    final client = FakeClient()..baseUrl = 'http://example.invalid/api/v1';
    await expectLater(Mt5CloudAccountService(client).registerAccount(
      accountLabel: 'Demo', mt5Login: '123', mt5Password: 'fixture',
      brokerServer: 'Deriv-Demo', riskPerTradePct: 1, maxDailyLossPct: 3,
    ), throwsStateError);
    expect(client.path, isNull);
  });

  testWidgets('validates registration and clears password while POST is pending', (tester) async {
    final client = FakeClient()..pending = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Mt5ConnectSheet(service: Mt5CloudAccountService(client)),
    )));
    final fields = find.byType(TextFormField);
    final submit = find.widgetWithText(FilledButton, 'Register');
    Future<void> tapRegister() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit.hitTestable());
      await tester.pump();
    }

    await tapRegister();
    expect(find.text('Enter the MT5 password'), findsOneWidget);
    expect(client.path, isNull);
    for (final entry in {0: 'Demo', 1: '123', 2: 'fixture-password', 3: 'Broker-Custom', 4: '5.1'}.entries) {
      await tester.ensureVisible(fields.at(entry.key));
      await tester.enterText(fields.at(entry.key), entry.value);
    }
    await tapRegister();
    expect(find.text('Enter 0.1–5.0%'), findsOneWidget);
    await tester.ensureVisible(fields.at(4));
    await tester.enterText(fields.at(4), '1.0');
    await tapRegister();
    expect(client.path, '/mt5-accounts');
    expect(client.body?['mt5_password'], 'fixture-password');
    expect(client.body?['broker_server'], 'Broker-Custom');
    expect(client.body?['account_mode'], 'DEMO');
    expect(tester.widget<EditableText>(find.byType(EditableText).at(2)).controller.text, isEmpty);
    client.pending!.completeError(StateError('fixture failure'));
    await tester.pumpAndSettle();
  });

  testWidgets('DEMO start and confirmed kill switch dispatch to the account', (tester) async {
    final client = FakeClient();
    await tester.pumpWidget(ProviderScope(
      overrides: [mt5CloudServiceProvider.overrideWithValue(Mt5CloudAccountService(client))],
      child: const MaterialApp(home: Mt5CloudAccountsScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Trading'));
    await tester.pumpAndSettle();
    expect(client.path, '/mt5-accounts/fixture/session');
    expect(client.body?['session_active'], true);
    await tester.tap(find.text('Emergency Kill Switch'));
    await tester.pumpAndSettle();
    expect(client.path, '/mt5-accounts/fixture/session');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(client.path, '/mt5-accounts/fixture/kill-switch');
    expect(find.text('Close requested. Broker confirmation is pending.'), findsOneWidget);
  });

  testWidgets('REAL start requires both confirmations', (tester) async {
    final client = FakeClient()..account = {
      ...fixture, 'broker_server': 'Deriv-Server', 'account_mode': 'REAL',
    };
    await tester.pumpWidget(ProviderScope(
      overrides: [mt5CloudServiceProvider.overrideWithValue(Mt5CloudAccountService(client))],
      child: const MaterialApp(home: Mt5CloudAccountsScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Trading'));
    await tester.pumpAndSettle();
    expect(client.path, isNull);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(client.path, isNull);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(client.path, '/mt5-accounts/fixture/session');
    expect(client.body, {'session_active': true, 'confirm_real_trading': true});
  });
}
