import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/permissions/permission.dart';
import '../../auth/presentation/auth_providers.dart';
import '../../ea/presentation/mt5_cloud_accounts_screen.dart';
import '../data/astro_feed.dart';

final _astroApi = Provider((ref) => AstroFeedApi(ref.watch(apiClientProvider)));
final _signals = FutureProvider.autoDispose.family<List<AstroSignal>, String>(
  (ref, symbol) => ref.watch(_astroApi).signals(symbol),
);
final _accounts = FutureProvider.autoDispose<List<AstroAccount>>(
  (ref) => ref.watch(_astroApi).accounts(),
);

class AstroScreen extends ConsumerStatefulWidget {
  const AstroScreen({super.key});

  @override
  ConsumerState<AstroScreen> createState() => _AstroScreenState();
}

class _AstroScreenState extends ConsumerState<AstroScreen> {
  String _symbol = '';
  String? _accountId;
  bool _saving = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
  }

  void _refresh() {
    ref.invalidate(_signals(_symbol));
    ref.invalidate(_accounts);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _confirm(AstroAccount account, bool enabled) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(enabled ? 'Enable trading?' : 'Disable trading?'),
        content: Text('Apply this change to ${account.label}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (!mounted || confirmed != true || _saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(_astroApi).setTrading(account.accountId, enabled);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Trading status could not be updated.')),
        );
      }
    } finally {
      if (mounted) {
        ref.invalidate(_accounts);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canControl = ref.watch(hasPermissionProvider(Permission.eaControl));
    final canAccessEa = ref.watch(hasPermissionProvider(Permission.eaAccess));
    return Scaffold(
      appBar: AppBar(title: const Text('ASTRO'), actions: [
        IconButton(onPressed: _refresh, tooltip: 'Refresh', icon: const Icon(Icons.refresh)),
      ]),
      body: RefreshIndicator(
        onRefresh: () async {
          _refresh();
          await ref.read(_signals(_symbol).future);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
        if (canAccessEa) const Mt5CloudAccountsLink(),
        if (canAccessEa) ref.watch(_accounts).when(
          loading: () => const LinearProgressIndicator(),
          error: (_, __) => const Text('Account telemetry unavailable'),
          data: (accounts) {
            if (accounts.isEmpty) return const Text('No registered accounts');
            final account = accounts.firstWhere((a) => a.accountId == _accountId,
                orElse: () => accounts.first);
            final connected = account.terminalConnected;
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              DropdownButton<String>(
                value: account.accountId,
                isExpanded: true,
                items: accounts.map((a) => DropdownMenuItem(
                  value: a.accountId, child: Text(a.label),
                )).toList(),
                onChanged: _saving ? null : (value) => setState(() => _accountId = value),
              ),
              Text('${account.brokerServer ?? "Unavailable"} · ${connected ? "Connected" : "Disconnected"}'),
              Text('Equity ${connected ? account.equity ?? "Unavailable" : "Unavailable"}'),
              SwitchListTile(
                title: const Text('Trading enabled'),
                value: account.tradingEnabled,
                onChanged: _saving || !canControl || (!connected && !account.tradingEnabled)
                    ? null : (value) => _confirm(account, value),
              ),
            ]);
          },
        ),
        TextField(
          decoration: const InputDecoration(labelText: 'Filter by exact symbol'),
          onSubmitted: (value) => setState(() => _symbol = value.trim()),
        ),
        ...ref.watch(_signals(_symbol)).when<List<Widget>>(
          loading: () => [const LinearProgressIndicator()],
          error: (_, __) => [const Text('ASTRO feed unavailable')],
          data: (signals) => signals.isEmpty ? [const Text('No signals')] : signals.map((s) =>
            Card(child: ListTile(
              title: Text('${s.symbol} · ${s.direction.name} · ${s.timeframe}'),
              subtitle: Text('${s.sleeve} · ${s.sessionTag ?? 'Session unavailable'} · ${s.gateScore}/7 · ${s.promotionStatus}\n'
                '${s.biasSummary}\n'
                'Entry ${s.entryZone?.join(" – ") ?? "—"} · SL ${s.stopLoss ?? "—"} · '
                'TP ${s.takeProfit ?? "—"} · R:R ${s.rrRatio ?? "—"}'),
            )),
          ).toList(),
        ),
          ],
        ),
      ),
    );
  }
}
