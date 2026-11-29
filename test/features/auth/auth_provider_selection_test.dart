import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:code_phantom_app/core/storage/secure_storage.dart';
import 'package:code_phantom_app/core/storage/token_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:code_phantom_app/core/config/api_config.dart';
import 'package:code_phantom_app/core/config/app_environment.dart';
import 'package:code_phantom_app/features/auth/data/api_auth_service.dart';
import 'package:code_phantom_app/features/auth/presentation/auth_providers.dart';

void main() {
  test('startup selects real staging identity and only the paper lab', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(appEnvironmentProvider), AppEnvironment.staging);
    expect(container.read(authServiceProvider), isA<ApiAuthService>());
    expect(
        ApiConfig.tradingAccount(AppEnvironment.staging), 'verification_lab',);
    expect(ApiConfig.tradingAccount(AppEnvironment.production), isNull);
    expect(() => ApiConfig.identityUrl(AppEnvironment.mock), throwsStateError);
    if (ApiConfig.productionIdentity.isEmpty) {
      expect(() => ApiConfig.identityUrl(AppEnvironment.production),
          throwsStateError,);
    }
  });
  testWidgets('environment switch requires fresh destination authentication',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Consumer(builder: (_, ref, __) {
        final status = ref.watch(authControllerProvider).status;
        return TextButton(
          onPressed: status != AuthStatus.unauthenticated
              ? null
              : () async {
                  await switchSignInEnvironment(ref, AppEnvironment.production);
                },
          child: Text(status.name),
        );
      },),),
    ),);
    await tester.pumpAndSettle();
    final source = container.read(tokenStorageProvider);
    final destination =
        TokenStorage(SecureStorage(namespace: 'railway.production.'));
    for (final store in [source, destination]) {
      await store.save(
          accessToken: 'fixture', userId: 'user', expiresAt: DateTime.now(),);
    }
    await tester.tap(find.text('unauthenticated'));
    await tester.pumpAndSettle();
    expect(container.read(appEnvironmentProvider), AppEnvironment.production);
    expect(await source.readAccessToken(), isNull);
    expect(await destination.readAccessToken(), isNull);
    expect(container.read(authControllerProvider).status,
        AuthStatus.unauthenticated,);
  }, skip: ApiConfig.productionIdentity.isEmpty,);
}
