import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/app_environment.dart';
import '../data/api_licence_service.dart';
import '../data/licence_service.dart';
import '../data/mock_licence_service.dart';
import '../domain/licence.dart';
import '../../auth/presentation/auth_providers.dart' show appEnvironmentProvider, apiClientProvider;

final licenceServiceProvider = Provider<LicenceService>((ref) {
  final env = ref.watch(appEnvironmentProvider);
  if (env == AppEnvironment.mock) return MockLicenceService();
  return ApiLicenceService(ref.watch(apiClientProvider));
});

final licenceListProvider = StreamProvider<List<Licence>>((ref) {
  return ref.watch(licenceServiceProvider).watchLicences();
});
