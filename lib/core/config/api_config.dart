import 'package:flutter/foundation.dart' show kIsWeb;
import 'app_environment.dart';

abstract final class ApiConfig {
  static const tradingBaseUrl = String.fromEnvironment(
    'TRADING_API_URL',
    defaultValue: String.fromEnvironment('RAILWAY_BACKEND_URL'),
  );
  /// Which backend this binary was *built* for
  /// (`--dart-define=APP_ENV=…`, see `.github/workflows/android-release.yml`).
  /// Customer-facing builds (staging/production) never switch environments at
  /// runtime; only internal dev/mock builds may, via `main.dart`.
  static const _buildEnvName = String.fromEnvironment('APP_ENV');
  static final buildEnvironment = AppEnvironment.fromString(_buildEnvName);
  static const stagingIdentity = 'https://code-phantom-backend-staging.up.railway.app/api/v1';
  // Trusted release input; customers cannot enter an arbitrary server.
  static const productionIdentity = String.fromEnvironment('PRODUCTION_IDENTITY_API_URL');

  static String identityUrl(AppEnvironment environment) {
    if (environment == AppEnvironment.staging) return stagingIdentity;
    final uri = Uri.tryParse(productionIdentity);
    if (environment == AppEnvironment.production && uri != null &&
        uri.scheme == 'https' && uri.host.isNotEmpty && !uri.hasPort &&
        uri.userInfo.isEmpty && !uri.hasQuery && !uri.hasFragment &&
        uri.path == '/api/v1' && uri.host != Uri.parse(stagingIdentity).host) {
      return productionIdentity;
    }
    throw StateError('No approved identity service for this environment.');
  }

  static String? tradingAccount(AppEnvironment environment) =>
      environment == AppEnvironment.staging ? 'verification_lab' : null;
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
