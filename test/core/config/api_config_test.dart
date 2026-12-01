import 'package:flutter_test/flutter_test.dart';
import 'package:code_phantom_app/core/config/api_config.dart';
import 'package:code_phantom_app/core/config/app_environment.dart';

/// Build-time tier rules. A release build must be unable to reach the other
/// tier's backend, and a production build must not carry a staging URL at all.
void main() {
  const productionHost = 'https://api.codephantom.example/api/v1';
  const stagingHost = 'https://code-phantom-backend-staging.up.railway.app/api/v1';

  group('approvedIdentity', () {
    test('requires an https origin serving exactly /api/v1', () {
      for (final rejected in [
        'http://api.codephantom.example/api/v1',
        'https://api.codephantom.example:8443/api/v1',
        'https://api.codephantom.example',
        'https://api.codephantom.example/api/v1?x=1',
        'https://api.codephantom.example/api/v1#frag',
        'https://user@api.codephantom.example/api/v1',
        'https://api.codephantom.example/api/v1/backend',
        '',
      ]) {
        expect(ApiConfig.approvedIdentity(rejected, AppEnvironment.production),
            isNull,
            reason: '$rejected must not be accepted',);
      }
      expect(ApiConfig.approvedIdentity(productionHost, AppEnvironment.production),
          productionHost,);
    });

    test('production refuses a staging-shaped host', () {
      expect(ApiConfig.approvedIdentity(stagingHost, AppEnvironment.production), isNull);
      expect(
          ApiConfig.approvedIdentity('https://stage.example.com/api/v1', AppEnvironment.production),
          isNull,);
    });

    test('staging refuses a production host and mock has no identity at all', () {
      expect(ApiConfig.approvedIdentity(stagingHost, AppEnvironment.staging), stagingHost);
      expect(ApiConfig.approvedIdentity(productionHost, AppEnvironment.staging), isNull);
      expect(ApiConfig.approvedIdentity(productionHost, AppEnvironment.mock), isNull);
      expect(ApiConfig.approvedIdentity(productionHost, AppEnvironment.development), productionHost);
    });
  });

  group('identityUrl', () {
    test('a staging build may fall back to the staging default', () {
      // Test runs compile without APP_ENV/API_BASE_URL, so the default applies.
      if (ApiConfig.buildEnvironment != AppEnvironment.mock) {
        expect(ApiConfig.identityUrl(AppEnvironment.staging), isNotEmpty);
      }
    });

    test('a production build with no compiled URL fails loudly', () {
      if (ApiConfig.productionIdentity.isEmpty &&
          ApiConfig.buildEnvironment != AppEnvironment.mock) {
        expect(() => ApiConfig.identityUrl(AppEnvironment.production), throwsStateError);
      }
    });

    test('a production build carries no staging URL', () {
      if (ApiConfig.buildEnvironment == AppEnvironment.production) {
        expect(ApiConfig.stagingIdentity, isEmpty);
        expect(ApiConfig.stagingIdentityHost, isEmpty);
      }
      // The constant is compile-time folded, so even a non-production build
      // can never route production through it.
      expect(ApiConfig.approvedIdentity(stagingHost, AppEnvironment.production), isNull);
    });
  });

  group('paper feed', () {
    test('production has no paper signal account; staging uses the configured name', () {
      expect(ApiConfig.tradingAccount(AppEnvironment.production), isNull);
      expect(ApiConfig.tradingAccount(AppEnvironment.mock), isNull);
      expect(ApiConfig.tradingAccount(AppEnvironment.staging), ApiConfig.paperSignalsAccount);
      expect(ApiConfig.paperSignalsAccount, isNotEmpty);
    });
  });
}
