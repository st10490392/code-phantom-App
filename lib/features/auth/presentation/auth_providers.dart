import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/api_config.dart';
import '../../../core/config/app_environment.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/app_exceptions.dart';
import '../../../core/permissions/permission.dart';
import '../../../core/storage/secure_storage.dart';
import '../../../core/storage/token_storage.dart';
import '../../../core/utilities/startup_trace.dart';
import '../../notifications/push/phone_push_providers.dart';
import '../data/api_auth_service.dart';
import '../data/auth_service.dart';

import '../domain/auth_session.dart';
import '../domain/auth_user.dart';

final selectedEnvironmentProvider =
    StateProvider<AppEnvironment>((ref) => AppEnvironment.staging);
final installationStoreProvider =
    Provider<SecureStorage>((ref) => SecureStorage());

/// Switch only at the sign-in screen, after logout. Retain each user's device binding.
Future<void> switchSignInEnvironment(
    WidgetRef ref, AppEnvironment target,) async {
  if (ref.read(authControllerProvider).status != AuthStatus.unauthenticated) {
    throw StateError('Sign out before switching.');
  }
  ApiConfig.identityUrl(target);
  final destination = SecureStorage(namespace: 'railway.${target.name}.');
  await ref.read(tokenStorageProvider).clear();
  await TokenStorage(destination).clear();
  await ref
      .read(installationStoreProvider)
      .write('selected.environment', target.name);
  ref.read(selectedEnvironmentProvider.notifier).state = target;
}

final appEnvironmentProvider =
    Provider<AppEnvironment>((ref) => ref.watch(selectedEnvironmentProvider));
final secureStorageProvider = Provider<SecureStorage>(
  (ref) => SecureStorage(
      namespace: 'railway.${ref.watch(appEnvironmentProvider).name}.',),
);
final tokenStorageProvider = Provider<TokenStorage>(
    (ref) => TokenStorage(ref.watch(secureStorageProvider)),);
final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(
    baseUrl: ApiConfig.identityUrl(ref.watch(appEnvironmentProvider)),
    tokenStorage: ref.watch(tokenStorageProvider),
  );
  ref.onDispose(client.close);
  return client;
});
final authServiceProvider = Provider<AuthService>(
  (ref) => ApiAuthService(
    ref.watch(apiClientProvider),
    ref.watch(tokenStorageProvider),
    authRedirectUrl: ApiConfig.callbackFor(ref.watch(appEnvironmentProvider)),
  ),
);

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthState {
  const AuthState({required this.status, this.session, this.errorMessage});

  final AuthStatus status;
  final AuthSession? session;
  final String? errorMessage;

  AuthUser? get user => session?.user;

  static const initial = AuthState(status: AuthStatus.unknown);

  AuthState copyWith({
    AuthStatus? status,
    AuthSession? session,
    String? errorMessage,
  }) {
    return AuthState(
      status: status ?? this.status,
      session: session ?? this.session,
      errorMessage: errorMessage,
    );
  }
}

class AuthController extends StateNotifier<AuthState> {
  AuthController(this._authService, {this.beforeLogout})
      : super(AuthState.initial) {
    _restore();
  }

  final AuthService _authService;
  final Future<void> Function()? beforeLogout;

  Future<void> _restore() async {
    // Whole splash-to-first-screen gate, end to end — see
    // `ApiAuthService.restoreSession` for the finer-grained breakdown
    // (secure-storage reads vs. the `/me` network call) when this is slow.
    AuthSession? session;
    try {
      session = await traceStartup(
          'AuthController._restore', _authService.restoreSession,);
    } catch (_) {
      if (mounted) {
        state = const AuthState(
            status: AuthStatus.unauthenticated,
            errorMessage: 'Saved session unavailable. Reconnect and sign in.',);
      }
      return;
    }
    if (!mounted) return;
    state = session != null
        ? AuthState(status: AuthStatus.authenticated, session: session)
        : const AuthState(status: AuthStatus.unauthenticated);
  }

  Future<void> login(String email, String password) async {
    try {
      final session =
          await _authService.login(email: email, password: password);
      state = AuthState(status: AuthStatus.authenticated, session: session);
    } on AppException catch (e) {
      state = AuthState(
        status: AuthStatus.unauthenticated,
        errorMessage: e.message,
      );
      rethrow;
    }
  }

  /// The server rejected the session and it could not be refreshed (the
  /// stored tokens are already cleared). The router sends the user to
  /// sign-in, remembering the page they were on.
  void sessionExpired() {
    if (state.status != AuthStatus.authenticated) return;
    state = const AuthState(
      status: AuthStatus.unauthenticated,
      errorMessage: 'Your session has expired. Please sign in again.',
    );
  }

  Future<void> logout() async {
    try {
      await beforeLogout?.call();
    } finally {
      try {
        await _authService.logout();
      } finally {
        if (mounted) {
          state = const AuthState(status: AuthStatus.unauthenticated);
        }
      }
    }
  }

  /// Refreshes the current server-authoritative account snapshot after a
  /// purchase or entitlement change without making the user sign in again.
  Future<void> refreshAccount() async {
    final current = state.session;
    if (current == null) return;
    try {
      final refreshed = await _authService.restoreSession();
      if (!mounted || state.session != current) return;
      if (refreshed != null && refreshed.user.id == current.user.id) {
        state = AuthState(status: AuthStatus.authenticated, session: refreshed);
      } else {
        sessionExpired();
      }
    } on AppException {
      // Keep the already-authenticated session on transient refresh failure.
      // Normal API authorization still happens server-side.
    }
  }

  Future<void> requestPasswordReset(String email) =>
      _authService.requestPasswordReset(email: email);

  Future<void> confirmPasswordReset({
    required String accessToken,
    required String newPassword,
  }) =>
      _authService.confirmPasswordReset(
        accessToken: accessToken,
        newPassword: newPassword,
      );

  /// Never touches [state] — a new registration has no session to hold
  /// (email verification is required first). Errors propagate to the
  /// caller (the Create Account screen) as-is.
  Future<void> register({
    required String displayName,
    required String username,
    required String email,
    required String password,
  }) =>
      _authService.register(
        displayName: displayName,
        username: username,
        email: email,
        password: password,
      );

  Future<void> resendVerificationEmail(String email) =>
      _authService.resendVerificationEmail(email: email);
}

final authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) {
  final controller = AuthController(
    ref.watch(authServiceProvider),
    beforeLogout: () => ref.read(phonePushControllerProvider).beforeLogout(),
  );
  if (ref.watch(authServiceProvider) is ApiAuthService) {
    final sub = ref
        .watch(apiClientProvider)
        .sessionExpired
        .listen((_) => controller.sessionExpired());
    ref.onDispose(sub.cancel);
  }
  return controller;
});

final currentUserProvider = Provider<AuthUser?>(
  (ref) => ref.watch(authControllerProvider).user,
);

/// Central permission check used by [PermissionGate] and route guards.
/// OWNER always evaluates to `true` regardless of stored grants.
final hasPermissionProvider =
    Provider.family<bool, Permission>((ref, permission) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return false;
  if (user.isOwner) return true;
  return user.permissions.has(permission);
});
