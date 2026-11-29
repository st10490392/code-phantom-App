import 'package:code_phantom_app/core/config/app_environment.dart';
import 'package:code_phantom_app/core/network/api_client.dart';
import 'package:code_phantom_app/core/permissions/app_role.dart';
import 'package:code_phantom_app/core/permissions/permission.dart';
import 'package:code_phantom_app/core/permissions/permission_set.dart';
import 'package:code_phantom_app/core/storage/token_storage.dart';
import 'package:code_phantom_app/features/auth/domain/auth_user.dart';
import 'package:code_phantom_app/features/auth/presentation/auth_providers.dart';
import 'package:code_phantom_app/features/licences/data/railway_licensing.dart';
import 'package:code_phantom_app/features/trading/owner_licenses.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../auth/fake_secure_storage.dart';

const _owner = AuthUser(
  id: 'u_owner',
  email: 'owner@codephantom.dev',
  displayName: 'Owner',
  role: AppRole.owner,
  permissions: PermissionSet({Permission.licenceAdmin}),
);

const _client = AuthUser(
  id: 'u_client',
  email: 'client@codephantom.dev',
  displayName: 'Client',
  role: AppRole.client,
  permissions: PermissionSet.none,
);

class StubLicensing extends RailwayLicensing {
  StubLicensing({this.catalogFailure = false})
      : super(
          ApiClient(
              baseUrl: 'http://test.local/api/v1',
              tokenStorage: TokenStorage(FakeSecureStorage()),),
          FakeSecureStorage(),
          'u_owner',);

  final bool catalogFailure;
  Map<String, dynamic>? lastIssueRequest;
  String? revokedId;
  String? unboundDevice;

  static const _catalog = [
    {'code': 'signals_starter', 'name': 'Signals Starter', 'enabled': true},
    {'code': 'ea_only', 'name': 'EA Only', 'enabled': true},
    {'code': 'internal_full', 'name': 'Internal Full', 'enabled': true},
    {'code': 'signals_standard', 'name': 'Signals Standard', 'enabled': false},
  ];

  @override
  Future<List<Map<String, dynamic>>> planCatalog() async {
    if (catalogFailure) throw Exception('network');
    return _catalog;
  }

  @override
  Future<List<String>> issueKeys({
    required String planCode,
    required int count,
    required int deviceLimit,
    required String expiresAt,
    String? batchRef,
  }) async {
    lastIssueRequest = {
      'plan_code': planCode,
      'count': count,
      'batch_ref': batchRef,
    };
    return List.generate(count, (i) => 'CP-KEY-$i');
  }

  @override
  Future<List<Map<String, dynamic>>> issuedLicences() async => [
    {'id': 'l1', 'key_prefix': 'CP-AB', 'plan_code': 'signals_starter',
      'status': 'UNUSED', 'batch_ref': 'Mama', 'expires_at': null,},
  ];

  @override
  Future<void> revokeIssuedLicence(String id) async => revokedId = id;

  @override
  Future<List<Map<String, dynamic>>> listDevices(String userId) async => [
    {'id': 'd1', 'installation_id': 'inst-1', 'status': 'ACTIVE',
      'activated_at': '2026-11-01T00:00:00Z',},
  ];

  @override
  Future<void> unbindDevice(String userId, String deviceId) async =>
      unboundDevice = deviceId;
}

Future<StubLicensing> pumpScreen(WidgetTester tester, AuthUser user,
    StubLicensing licensing,) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      appEnvironmentProvider.overrideWithValue(AppEnvironment.staging),
      currentUserProvider.overrideWithValue(user),
      railwayLicensing.overrideWithValue(licensing),
    ],
    child: const MaterialApp(home: OwnerLicenses()),),);
  await tester.pumpAndSettle();
  return licensing;
}

void main() {
  testWidgets('owner sees plain-language scopes and can issue a batch',
      (tester) async {
    final licensing = await pumpScreen(tester, _owner, StubLicensing());
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Signals Only · Friends & Family'), findsWidgets);
    expect(find.text('Full Access · internal (not for sale)'), findsWidgets);
    expect(find.text('EA Only'), findsWidgets);
    expect(find.text('Signals Standard'), findsNothing);

    // Choose the friend/family scope, which also dismisses the menu.
    await tester.tap(find.text('Signals Only · Friends & Family').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(2), '0');
    await tester.tap(find.text('Issue keys'));
    await tester.pumpAndSettle();
    expect(find.textContaining('count 1-200'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(2), '3');
    await tester.enterText(find.byType(TextField).at(0), 'Mama');
    await tester.tap(find.text('Issue keys'));
    await tester.pumpAndSettle();

    expect(licensing.lastIssueRequest?['plan_code'], 'signals_starter');
    expect(licensing.lastIssueRequest?['count'], 3);
    expect(licensing.lastIssueRequest?['batch_ref'], 'Mama');
    expect(find.text('CP-KEY-0'), findsOneWidget);
    expect(find.text('Copy keys'), findsOneWidget);
    expect(find.text('Share keys'), findsOneWidget);
  });

  testWidgets('issued keys can be revoked and devices unbound',
      (tester) async {
    final licensing = await pumpScreen(tester, _owner, StubLicensing());
    await tester.tap(find.text('Revoke'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revoke').last);
    await tester.pumpAndSettle();
    expect(licensing.revokedId, 'l1');

    await tester.tap(find.text('Unbind'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unbind').last);
    await tester.pumpAndSettle();
    expect(licensing.unboundDevice, 'd1');
  });

  testWidgets('a non-owner sees no issuance surface', (tester) async {
    await pumpScreen(tester, _client, StubLicensing());
    expect(find.text('Issue keys'), findsNothing);
    expect(find.text('Owner licence administration is required.'),
        findsOneWidget,);
  });

  testWidgets('catalog failure fails closed', (tester) async {
    await pumpScreen(tester, _owner, StubLicensing(catalogFailure: true));
    expect(find.text('Plan catalog unavailable.'), findsOneWidget);
    expect(find.text('Issue keys'), findsNothing);
  });
}
