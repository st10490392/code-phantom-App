import '../../../core/config/api_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/app_exceptions.dart';
import '../../auth/presentation/auth_providers.dart';
import '../data/railway_licensing.dart';

class LicenceAccessScreen extends ConsumerStatefulWidget {
  const LicenceAccessScreen({super.key});
  @override
  ConsumerState<LicenceAccessScreen> createState() => _LicenceAccessState();
}

class _LicenceAccessState extends ConsumerState<LicenceAccessScreen> {
  final input = TextEditingController();
  bool busy = false;
  String feedback = '';
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> submitActivation() async {
    if (busy || input.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      feedback = '';
    });
    try {
      await ref.read(railwayLicensing).activate(input.text);
      if (!mounted) return;
      input.clear();
      ref.invalidate(accessSnapshot);
      await ref.read(authControllerProvider.notifier).refreshAccount();
      if (mounted) setState(() => feedback = 'Device activation confirmed.');
    } catch (e) {
      if (mounted) {
        setState(
          () => feedback = e is AppException
              ? e.message
              : 'Activation could not be confirmed.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Licence & Access')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(ref.watch(appEnvironmentProvider).label),
            Text(ApiConfig.tradingAccount(ref.watch(appEnvironmentProvider)) ??
                'No production trading account assigned',),
            ref.watch(accessSnapshot).when(
                  skipLoadingOnRefresh: false,
                  loading: () => const LinearProgressIndicator(),
                  error: (_, __) => TextButton(
                    onPressed: () => ref.invalidate(accessSnapshot),
                    child: const Text('Access unavailable. Retry'),
                  ),
                  data: (d) {
                    final licence = d['licence'];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Licence: ${licence?['status'] ?? 'Unactivated'}'),
                        if (licence != null)
                          Text(
                            'Expiry: ${licence['expires_at'] ?? 'No expiry'}',
                          ),
                        Text(
                          d['device_authorized'] == true
                              ? 'Device authorized'
                              : 'Device not authorized',
                        ),
                        Text(
                          'Entitlements: ${(d['entitlements'] as List).join(', ')}',
                        ),
                      ],
                    );
                  },
                ),
            TextField(
              controller: input,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration:
                  const InputDecoration(labelText: 'Railway activation key'),
            ),
            FilledButton(
              onPressed: busy ? null : submitActivation,
              child: const Text('Activate on this device'),
            ),
            if (feedback.isNotEmpty) Text(feedback),
          ],
        ),
      );
}
