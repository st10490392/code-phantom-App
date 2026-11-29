import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../auth/presentation/auth_providers.dart';
import '../licences/data/railway_licensing.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/widgets.dart';

/// Owner key issuance for people you invite yourself (friends, family,
/// internal testing). The backend's `POST /admin/platform/licences/keys` is
/// OWNER-only and `source: ADMIN` issues keys without any purchase, so a
/// friend's phone activates exactly like a paid customer's — same entitlement
/// and device checks, no client-side bypass.
final ownerPlans = FutureProvider.autoDispose<List<Map<String, dynamic>>>(
    (ref) async {
  final data = await ref.watch(railwayLicensing).planCatalog();
  return data.where((plan) => plan['enabled'] == true).toList();
});

final ownerIssuedKeys =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final data = await ref.watch(railwayLicensing).issuedLicences();
  return data.map((row) => Map<String, dynamic>.from(row)).toList();
});

final ownerDevices =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return const [];
  final data = await ref.watch(railwayLicensing).listDevices(user.id);
  return data.map((row) => Map<String, dynamic>.from(row)).toList();
});

/// Friendly name for the seeded catalog codes, so the dropdown reads as
/// "what this key unlocks" rather than a bare code. Unknown/new catalog rows
/// fall back to their stored `name`.
String planLabel(Map<String, dynamic> plan) {
  final code = plan['code'] as String? ?? '';
  const friendly = {
    'signals_starter': 'Signals Only · Friends & Family',
    'signals_standard': 'Signals Standard',
    'ea_only': 'EA Only',
    'internal_full': 'Full Access · internal (not for sale)',
  };
  return friendly[code] ?? (plan['name'] as String? ?? code);
}

class OwnerLicenses extends ConsumerStatefulWidget {
  const OwnerLicenses({super.key});

  @override
  ConsumerState<OwnerLicenses> createState() => _OwnerLicensesState();
}

class _OwnerLicensesState extends ConsumerState<OwnerLicenses> {
  String? _plan;
  final _recipient = TextEditingController();
  final _days = TextEditingController(text: '365');
  final _count = TextEditingController(text: '1');
  final _deviceLimit = TextEditingController(text: '1');
  String? _error;
  bool _busy = false;
  List<String> _issued = const [];

  @override
  void dispose() {
    _recipient.dispose();
    _days.dispose();
    _count.dispose();
    _deviceLimit.dispose();
    super.dispose();
  }

  int _positive(TextEditingController controller, int fallback) =>
      int.tryParse(controller.text.trim()) ?? fallback;

  Future<void> _issue() async {
    final plan = _plan;
    if (plan == null) {
      setState(() => _error = 'Choose a plan first.');
      return;
    }
    final days = _positive(_days, 365);
    final count = _positive(_count, 1);
    final deviceLimit = _positive(_deviceLimit, 1);
    if (days < 1 || days > 3650 || count < 1 || count > 200 ||
        deviceLimit < 1 || deviceLimit > 10) {
      setState(() => _error = 'Expiry 1-3650 days, count 1-200, device limit 1-10.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final keys = await ref.read(railwayLicensing).issueKeys(
        planCode: plan,
        count: count,
        deviceLimit: deviceLimit,
        expiresAt: DateTime.now().add(Duration(days: days)).toUtc().toIso8601String(),
        batchRef: _recipient.text.trim().isEmpty ? null : _recipient.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _issued = keys;
      });
      ref.invalidate(ownerIssuedKeys);
    } on Object catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The backend refused issuance (owner-only endpoint).';
      });
    }
  }

  Future<void> _share(List<String> keys) => SharePlus.instance
      .share(ShareParams(text: keys.join('\n'), subject: 'CodePhantom keys'));

  Future<void> _copy(List<String> keys) =>
      Clipboard.setData(ClipboardData(text: keys.join('\n')));
  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(currentUserProvider)?.isOwner ?? false;
    if (!owner) {
      return Scaffold(
        appBar: AppBar(title: const Text('Owner License Key Generator')),
        body: const Center(
            child: Text('Owner licence administration is required.'),),
      );
    }
    final plans = ref.watch(ownerPlans);
    final keys = ref.watch(ownerIssuedKeys);
    final devices = ref.watch(ownerDevices);
    return Scaffold(
      appBar: AppBar(title: const Text('Owner License Key Generator')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          plans.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => const Text('Plan catalog unavailable.',
                style: TextStyle(color: AppColors.error),),
            data: (catalog) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButton<String>(
                  value: _plan ??
                      (catalog.isEmpty ? null : catalog.first['code'] as String),
                  isExpanded: true,
                  hint: const Text('Choose a plan'),
                  items: [
                    for (final plan in catalog)
                      DropdownMenuItem(
                        value: plan['code'] as String,
                        child: Text(planLabel(plan)),
                      ),
                  ],
                  onChanged: (code) => setState(() => _plan = code),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _recipient,
                  decoration: const InputDecoration(
                    labelText: 'Recipient label (stored as batch reference)',
                  ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: TextField(
                    controller: _days,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Expiry days'),
                  ),),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(
                    controller: _count,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Keys (1-200)'),
                  ),),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(
                    controller: _deviceLimit,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Device limit'),
                  ),),
                ],),
                const SizedBox(height: 16),
                PhantomButton(
                  label: _busy ? 'Issuing…' : 'Issue keys',
                  expand: true,
                  isLoading: _busy,
                  onPressed: _busy ? null : _issue,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: AppColors.error)),
                ],
                if (_issued.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Shown once — the server keeps only a hash.',
                      style: Theme.of(context).textTheme.bodySmall,),
                  for (final key in _issued)
                    SelectableText(key, style: AppTypography.mono(fontSize: 15)),
                  const SizedBox(height: 8),
                  PhantomButton(
                    label: 'Copy keys',
                    variant: PhantomButtonVariant.secondary,
                    onPressed: () => _copy(_issued),
                  ),
                  PhantomButton(
                    label: 'Share keys',
                    variant: PhantomButtonVariant.ghost,
                    onPressed: () => _share(_issued),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 40),
          Text('Issued licences', style: Theme.of(context).textTheme.titleMedium),
          keys.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => const Text('Licence list unavailable.'),
            data: (rows) => Column(
              children: [
                for (final row in rows)
                  ListTile(
                    title: SelectableText(
                      '${row['key_prefix']} · ${row['plan_code']} · ${row['status']}',
                      style: AppTypography.mono(fontSize: 13),),
                    subtitle: Text('batch ${row['batch_ref'] ?? '-'} · '
                        'expires ${row['expires_at'] ?? 'never'}'),
                    trailing: row['status'] == 'REVOKED' ||
                        row['status'] == 'ACTIVE'
                        ? const SizedBox.shrink()
                        : TextButton(
                            onPressed: () => _revoke(row),
                            child: const Text('Revoke',
                                style: TextStyle(color: AppColors.error),),),
                  ),
              ],
            ),
          ),

          const Divider(height: 40),
          Text('My devices', style: Theme.of(context).textTheme.titleMedium),
          devices.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => const Text('Device list unavailable.'),
            data: (rows) => Column(
              children: [
                for (final device in rows)
                  ListTile(
                    title: Text('${device['installation_id'] ?? device['id']} '
                        '· ${device['status']}'),
                    subtitle: Text('bound ${device['activated_at'] ?? '-'}'),
                    trailing: device['status'] == 'ACTIVE'
                        ? TextButton(
                            onPressed: () => _unbind(device),
                            child: const Text('Unbind'),)
                        : const Text('inactive'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _revoke(Map<String, dynamic> row) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Revoke key',
      message: 'Revoking ${row['key_prefix']} makes an unredeemed key '
          'unredeemable; an already-activated licence is suspended instead.',
      confirmLabel: 'Revoke',
    );
    if (!confirmed || !mounted) return;
    try {
      await ref.read(railwayLicensing).revokeIssuedLicence(row['id'] as String);
      ref.invalidate(ownerIssuedKeys);
    } on Object catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Revocation rejected.')),);
      }
    }
  }

  Future<void> _unbind(Map<String, dynamic> device) async {
    final user = ref.read(currentUserProvider);
    if (user == null) return;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Unbind device',
      message: 'This stops ${device['installation_id']} from reaching this '
          'licence. Issue a one-time device-binding key if the phone is only '
          'being reinstalled.',
      confirmLabel: 'Unbind',
    );
    if (!confirmed || !mounted) return;
    try {
      await ref.read(railwayLicensing)
          .unbindDevice(user.id, device['id'] as String);
      ref.invalidate(ownerDevices);
    } on Object catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Unbind rejected.')),);
      }
    }
  }
}

