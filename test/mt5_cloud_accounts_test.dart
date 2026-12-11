import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/network/api_client.dart';
import '../lib/features/ea/data/mt5_cloud_accounts.dart';
import '../lib/features/ea/presentation/mt5_cloud_accounts_screen.dart';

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
  }) async => {'data': [account]};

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

void main() {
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
    for (final entry in {0: 'Demo', 1: '123', 2: 'fixture-password', 3: '5.1'}.entries) {
      await tester.ensureVisible(fields.at(entry.key));
      await tester.enterText(fields.at(entry.key), entry.value);
    }
    await tapRegister();
    expect(find.text('Enter 0.1–5.0%'), findsOneWidget);
    await tester.ensureVisible(fields.at(3));
    await tester.enterText(fields.at(3), '1.0');
    await tapRegister();
    expect(client.path, '/mt5-accounts');
    expect(client.body?['mt5_password'], 'fixture-password');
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
