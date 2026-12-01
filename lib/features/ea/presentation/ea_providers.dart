import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/app_environment.dart';
import '../../auth/presentation/auth_providers.dart';
import '../data/api_ea_service.dart';
import '../data/ea_services.dart';
import '../data/mock_ea_services.dart';
import '../domain/ea_account.dart';
import '../domain/ea_enums.dart';

final eaServiceProvider = Provider<EAService>((ref) =>
    ref.watch(appEnvironmentProvider) == AppEnvironment.mock
        ? MockEAService()
        : ApiEAService(ref.watch(apiClientProvider)),
);
final eaAccountServiceProvider = Provider<EAAccountService>((ref) =>
    ref.watch(appEnvironmentProvider) == AppEnvironment.mock
        ? MockEAAccountService()
        : ApiEAService(ref.watch(apiClientProvider)),
);
final eaControlServiceProvider = Provider<EAControlService>((ref) =>
    ref.watch(appEnvironmentProvider) == AppEnvironment.mock
        ? MockEAControlService()
        : ApiEAService(ref.watch(apiClientProvider)),
);

final eaAccountListProvider = FutureProvider<List<EAAccount>>((ref) {
  return ref.watch(eaServiceProvider).listAccounts();
});

/// Demo/live filter for the Control Centre: one build monitors and controls
/// both kinds, and the account's broker server decides which kind it is.
final eaAccountFilterProvider = StateProvider<EaAccountKind?>((ref) => null);

final filteredEAAccountsProvider = Provider<List<EAAccount>>((ref) {
  final accounts = ref.watch(eaAccountListProvider).value ?? const <EAAccount>[];
  final filter = ref.watch(eaAccountFilterProvider);
  if (filter == null) return accounts;
  return accounts.where((account) => account.accountKind == filter).toList();
});

/// Which account the monitor screen shows. Null means "the first account", so
/// an installation with a single account needs no extra choice.
final selectedEAAccountIdProvider = StateProvider<String?>((ref) => null);

final selectedEAAccountProvider = StreamProvider<EAAccount?>((ref) async* {
  final service = ref.watch(eaServiceProvider);
  final wanted = ref.watch(selectedEAAccountIdProvider);
  final accounts = await service.listAccounts();
  if (accounts.isEmpty) {
    yield null;
    return;
  }
  final account = accounts.firstWhere(
    (a) => a.accountId == wanted,
    orElse: () => accounts.first,
  );
  yield* service.watchAccount(account.accountId);
});

/// The main dashboard's EA tile uses this; it is the selected account, which
/// defaults to the first one. A new installation has no EA account yet.
final primaryEAAccountProvider = selectedEAAccountProvider;
