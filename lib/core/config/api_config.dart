import 'package:flutter/foundation.dart' show kIsWeb;
import 'app_environment.dart';

abstract final class ApiConfig {
  /// The identity/API base URL compiled into the binary
  /// (`--dart-define=API_BASE_URL=https://<host>/api/v1`). This is the name
  /// every build path uses — `.github/workflows/*`, `deploy/web/Dockerfile`
  /// and `deploy/web/check_build_config.sh` — so a release build always has a
  /// backend to talk to; `APP_ENV` only says *which* tier it is.
  static const _apiBaseUrl = String.fromEnvironment('API_BASE_URL');
  /// Legacy alias for local development builds.
  static const _legacyIdentity = String.fromEnvironment('RAILWAY_BACKEND_URL');
  /// Production-only override (`--dart-define=PRODUCTION_IDENTITY_API_URL=…`)
  /// for pointing a release build at a custom production host. Trusted
  /// release input; customers cannot enter an arbitrary server.
  static const productionIdentity = String.fromEnvironment('PRODUCTION_IDENTITY_API_URL');
  /// Same idea for staging, so a QA build can be repointed without a rebuild
  /// of the release pipeline.
  static const stagingIdentityOverride = String.fromEnvironment('STAGING_IDENTITY_API_URL');
  /// The public staging deployment. Compiled in only for non-production
  /// builds: a production bundle carries no staging URL at all, so it cannot
  /// even contain the string it must never point at. A production build still
  /// refuses a staging-shaped `API_BASE_URL` via `approvedIdentity`, and
  /// `identityUrl` refuses it there.
  static const _isProductionBuild =
      _buildEnvName == 'production' || _buildEnvName == 'prod';
  static const stagingIdentity = _isProductionBuild
      ? ''
      : 'https://code-phantom-backend-staging.up.railway.app/api/v1';
  static const stagingIdentityHost = _isProductionBuild
      ? ''
      : 'code-phantom-backend-staging.up.railway.app';

  /// The engine (Render) service the licence/EA flows talk to. Separate from
  /// the identity API, and never defaulted to the staging identity host.
  static const tradingBaseUrl = String.fromEnvironment(
    'TRADING_API_URL',
    defaultValue: String.fromEnvironment(
      'RENDER_API_URL',
      defaultValue: String.fromEnvironment('RAILWAY_BACKEND_URL'),
    ),
  );

  /// Which backend this binary was *built* for
  /// (`--dart-define=APP_ENV=…`, see `.github/workflows/android-release.yml`).
  /// Customer-facing builds (staging/production) never switch environments at
  /// runtime; only internal dev/mock builds may, via `main.dart`.
  static const _buildEnvName = String.fromEnvironment('APP_ENV');
  static final buildEnvironment = AppEnvironment.fromString(_buildEnvName);

  /// An approved identity URL for [environment], or null. Requires an HTTPS
  /// origin serving `/api/v1`, and refuses the other tier's host so a build
  /// cannot be wired to the wrong database.
  static String? approvedIdentity(String raw, AppEnvironment environment) {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.path != '/api/v1') {
      return null;
    }
    final host = uri.host.toLowerCase();
    final isStagingHost = host == stagingIdentityHost ||
        host.contains('staging') ||
        host.contains('stage');
    return switch (environment) {
      AppEnvironment.production => isStagingHost ? null : raw,
      AppEnvironment.staging => isStagingHost ? raw : null,
      AppEnvironment.development => raw,
      AppEnvironment.mock => null,
    };
  }

  /// Order matters: an explicit `API_BASE_URL` wins, tier-specific overrides
  /// next, and only a staging/development build may use the default staging
  /// URL. Production has no default, so a mis-built release fails loudly at
  /// startup (`main.dart`) instead of silently signing users into staging.
  static String identityUrl(AppEnvironment environment) {
    final candidates = switch (environment) {
      AppEnvironment.production => <String>[_apiBaseUrl, productionIdentity],
      AppEnvironment.staging => <String>[
          _apiBaseUrl,
          stagingIdentityOverride,
          stagingIdentity,
        ],
      AppEnvironment.development => <String>[
          _apiBaseUrl,
          _legacyIdentity,
          stagingIdentity,
        ],
      AppEnvironment.mock => const <String>[],
    };
    for (final raw in candidates) {
      final approved = approvedIdentity(raw, environment);
      if (approved != null) return approved;
    }
    throw StateError(environment == AppEnvironment.production
        ? 'A production build needs --dart-define=API_BASE_URL=https://<production host>/api/v1.'
        : 'No approved identity service for this environment.',);
  }

  /// The staging paper-signal account the Signals screen reads. Configurable
  /// at build time so an operator is never forced to rebuild for a renamed
  /// engine account; production builds have no paper feed at all.
  static const paperSignalsAccount = String.fromEnvironment(
    'PAPER_SIGNALS_ACCOUNT',
    defaultValue: 'verification_lab',
  );
  static String? tradingAccount(AppEnvironment environment) =>
      environment == AppEnvironment.staging ? paperSignalsAccount : null;
  static const String _explicitAuthRedirectUrl = String.fromEnvironment('AUTH_REDIRECT_URL');

  /// Where Supabase auth emails (verification, password reset, email
  /// change) send the user back to.
  ///
  /// - Android/iOS: the app's custom scheme `codephantom://auth-callback`.
  /// - Web: an HTTPS page of the deployed web app, never the custom scheme.
  ///   `--dart-define=AUTH_REDIRECT_URL=https://<web host>/auth/callback`
  ///   pins it; otherwise it is derived from the page's own origin, so one
  ///   build works on whichever host serves it. The backend only honours
  ///   URLs on its `AUTH_REDIRECT_ALLOWLIST`.
  static String get authRedirectUrl {
    if (!kIsWeb) return mobileAuthRedirectUrl;
    if (_explicitAuthRedirectUrl.isNotEmpty) return _explicitAuthRedirectUrl;
    return webAuthRedirectUrlFor(Uri.base);
  }

  static String callbackFor(AppEnvironment environment) {
    if (environment != AppEnvironment.production) return authRedirectUrl;
    return Uri.parse(authRedirectUrl).replace(queryParameters: {'environment': 'production'}).toString();
  }

  static const String mobileAuthRedirectUrl = 'codephantom://auth-callback';

  /// Path of the web auth-callback route.
  static const String webAuthCallbackPath = '/auth/callback';

  static String webAuthRedirectUrlFor(Uri pageUrl) => '${pageUrl.origin}$webAuthCallbackPath';

  /// Public build flag: `--dart-define=SCANNER_REVIEW_ACTIONS=true` turns on
  /// the real Scanner approve/reject/edit calls. Off by default while the
  /// Scanner backtest is unvalidated; the backend still requires
  /// `scanner.review` for every action.
  static const bool scannerReviewActionsEnabled = bool.fromEnvironment('SCANNER_REVIEW_ACTIONS');

}
