import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/network/app_exceptions.dart';
import '../auth/presentation/auth_providers.dart';
import '../licences/data/railway_licensing.dart';

class OwnerLicenses extends ConsumerStatefulWidget {
  const OwnerLicenses({super.key});
  @override
  ConsumerState<OwnerLicenses> createState() => _OwnerState();
}

class _OwnerState extends ConsumerState<OwnerLicenses> {
  String plan = '', keyText = '', error = '';
  bool busy = false;
  Future<void> issue() async {
    if (busy ||
        plan.trim().isEmpty ||
        ref.read(currentUserProvider)?.isOwner != true) {
      return;
    }
    setState(() {
      busy = true;
      keyText = '';
      error = '';
    });
    try {
      final value = await ref.read(railwayLicensing).issue(plan);
      if (mounted) setState(() => keyText = value);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is AppException
              ? e.message
              : 'Key generation could not be confirmed.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(currentUserProvider)?.isOwner != true) {
      return const Scaffold(
        body: Center(child: Text('Owner access required.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Owner License Key Generator')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            onChanged: (v) => plan = v,
            decoration: const InputDecoration(labelText: 'Railway plan code'),
          ),
          FilledButton(
            onPressed: busy ? null : issue,
            child: const Text('Generate activation key'),
          ),
          if (keyText.isNotEmpty) ...[
            const Text('New activation key (shown once)'),
            SelectableText(keyText),
            TextButton(
              onPressed: () => setState(() => keyText = ''),
              child: const Text('Hide key'),
            ),
          ],
          TextButton(
            onPressed: () => context.go('/access'),
            child: const Text('Licence & Access'),
          ),
          if (error.isNotEmpty) Text(error),
        ],
      ),
    );
  }
}
