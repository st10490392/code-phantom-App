import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../auth/presentation/auth_providers.dart';
import '../data/mt5_cloud_accounts.dart';

final mt5CloudServiceProvider = Provider(
  (ref) => Mt5CloudAccountService(ref.watch(apiClientProvider)),
);
final _accounts = FutureProvider.autoDispose(
  (ref) => ref.watch(mt5CloudServiceProvider).fetchAccounts(),
);

class Mt5CloudAccountsLink extends StatelessWidget {
  const Mt5CloudAccountsLink({super.key});

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.cloud_outlined),
      title: const Text('Cloud MT5 (Auto-Trade)'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/ea/cloud-mt5'),
    ),
  );
}

class Mt5CloudAccountsScreen extends ConsumerStatefulWidget {
  const Mt5CloudAccountsScreen({super.key});

  @override
  ConsumerState<Mt5CloudAccountsScreen> createState() => _Mt5CloudAccountsState();
}

class _Mt5CloudAccountsState extends ConsumerState<Mt5CloudAccountsScreen> {
  bool _busy = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_busy) ref.invalidate(_accounts);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<bool> _confirm(String title, String detail) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title), content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm')),
          ],
        ),
      ) == true;

  Future<void> _action(Mt5CloudAccount account, {bool kill = false}) async {
    if (_busy) return;
    final enable = !account.active;
    final real = account.mode == 'REAL' && enable && !kill;
    if (kill && !await _confirm('Emergency kill switch',
        'Stop ${account.label} and request closure of worker-managed positions?')) return;
    if (real) {
      if (!await _confirm('REAL account', 'This account uses real money. Continue to confirmation?')) return;
      if (!mounted || !await _confirm('Confirm REAL start',
          'Request activation for ${account.label}? The server may block REAL sessions.')) return;
    }
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    final service = ref.read(mt5CloudServiceProvider);
    try {
      if (kill) {
        await service.triggerKillSwitch(accountId: account.id);
        if (mounted) _message('Close requested. Broker confirmation is pending.');
      } else {
        await service.setSessionActive(accountId: account.id, active: enable,
          confirmRealTrading: real);
      }
    } catch (_) {
      if (mounted) _message(real ? 'REAL activation was not accepted by the server.'
          : 'The server did not confirm the request. Refresh status before retrying.');
    } finally {
      if (mounted) {
        ref.invalidate(_accounts);
        setState(() => _busy = false);
      }
    }
  }

  void _message(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  Future<void> _add() async {
    final saved = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true,
      builder: (_) => Mt5ConnectSheet(service: ref.read(mt5CloudServiceProvider)),
    );
    if (mounted && saved == true) ref.invalidate(_accounts);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cloud MT5'), actions: [
      IconButton(onPressed: _busy ? null : () => ref.invalidate(_accounts),
        tooltip: 'Refresh', icon: const Icon(Icons.refresh)),
    ]),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _busy ? null : _add, icon: const Icon(Icons.add), label: const Text('Add MT5 Account'),
    ),
    body: ref.watch(_accounts).when(
      skipLoadingOnRefresh: false,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => const Center(child: Text('Cloud accounts unavailable')),
      data: (accounts) => ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 90), children: [
        if (accounts.isEmpty) const Text('No cloud MT5 accounts registered'),
        for (final account in accounts) Card(child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(account.label, style: Theme.of(context).textTheme.titleMedium),
            Text('${account.server} · ${account.maskedLogin}'),
            Wrap(spacing: 8, children: [Chip(label: Text(account.mode)), Chip(label: Text(account.status))]),
            Text('Balance ${account.balance ?? "Unavailable"} · Equity ${account.equity ?? "Unavailable"}'),
            Text('Open positions ${account.positions ?? "Unavailable"}'),
            Text(account.heartbeat == null ? 'Heartbeat unavailable'
                : 'Heartbeat ${DateTime.now().difference(account.heartbeat!).inMinutes.clamp(0, 1000000)} min ago'),
            if (account.lastError != null || account.status == 'ERROR')
              Text(account.lastError ?? 'Worker reported an error.'),
            Wrap(spacing: 8, children: [
              FilledButton(
                onPressed: _busy || (!account.active && account.mode != 'DEMO' && account.mode != 'REAL')
                    ? null : () => _action(account),
                child: Text(account.active ? 'Stop Trading' : 'Start Trading'),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                onPressed: _busy ? null : () => _action(account, kill: true),
                child: const Text('Emergency Kill Switch'),
              ),
            ]),
          ]),
        )),
      ]),
    ),
  );
}

class Mt5ConnectSheet extends StatefulWidget {
  const Mt5ConnectSheet({super.key, required this.service});
  final Mt5CloudAccountService service;

  @override
  State<Mt5ConnectSheet> createState() => _Mt5ConnectSheetState();
}

class _Mt5ConnectSheetState extends State<Mt5ConnectSheet> {
  final _key = GlobalKey<FormState>();
  final _label = TextEditingController();
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _risk = TextEditingController(text: '1.0');
  final _loss = TextEditingController(text: '3.0');
  final _symbols = TextEditingController();
  final _server = TextEditingController(text: 'Deriv-Demo');
  bool _hidden = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.clear();
    for (final controller in [_label, _login, _password, _server, _risk, _loss, _symbols]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_key.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final pending = widget.service.registerAccount(
        accountLabel: _label.text.trim(), mt5Login: _login.text.trim(), mt5Password: _password.text,
        brokerServer: _server.text.trim(), accountMode: 'DEMO', riskPerTradePct: double.parse(_risk.text),
        maxDailyLossPct: double.parse(_loss.text),
        allowedSymbols: _symbols.text.split(',').map((value) => value.trim())
            .where((value) => value.isNotEmpty).toSet().toList(),
      );
      _password.clear();
      _password.clearComposing();
      await pending;
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => _error = 'Registration failed. Check your settings and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _percent(TextEditingController controller, String label, double minimum) {
    final value = double.tryParse(controller.text);
    return Column(children: [
      TextFormField(controller: controller, enabled: !_busy,
        decoration: InputDecoration(labelText: label),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        validator: (text) {
          final number = double.tryParse(text ?? '');
          return number == null || !number.isFinite || number < minimum || number > 5
              ? 'Enter $minimum–5.0%' : null;
        }),
      Slider(min: minimum, max: 5, divisions: ((5 - minimum) * 10).round(),
        value: value != null && value.isFinite ? value.clamp(minimum, 5).toDouble() : minimum,
        onChanged: _busy ? null : (v) => setState(() => controller.text = v.toStringAsFixed(1))),
    ]);
  }

  @override
  Widget build(BuildContext context) => SafeArea(child: SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
    child: Form(key: _key, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text('Connect MT5 Account', style: Theme.of(context).textTheme.titleLarge),
      TextFormField(controller: _label, enabled: !_busy, maxLength: 100,
        decoration: const InputDecoration(labelText: 'Account Label'),
        validator: (v) => v == null || v.trim().isEmpty ? 'Enter a label' : null),
      TextFormField(controller: _login, enabled: !_busy, keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'MT5 Login ID'),
        validator: (v) => RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(v?.trim() ?? '') ? null : 'Enter a valid login'),
      TextFormField(controller: _password, enabled: !_busy, obscureText: _hidden,
        autocorrect: false, enableSuggestions: false, maxLength: 256,
        decoration: InputDecoration(labelText: 'MT5 Password', suffixIcon: IconButton(
          tooltip: _hidden ? 'Show password' : 'Hide password',
          onPressed: _busy ? null : () => setState(() => _hidden = !_hidden),
          icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
        )),
        validator: (v) => v == null || v.isEmpty ? 'Enter the MT5 password' : null),
      TextFormField(
        controller: _server,
        enabled: !_busy,
        maxLength: 128,
        decoration: const InputDecoration(labelText: 'Demo Broker Server'),
        validator: (value) =>
            value == null || value.trim().isEmpty ? 'Enter a broker server' : null,
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          label: const Text('Deriv-Demo'),
          onPressed: _busy ? null : () => _server.text = 'Deriv-Demo',
        ),
      ),
      _percent(_risk, 'Risk per Trade (%)', 0.1),
      _percent(_loss, 'Max Daily Loss (%)', 0.5),
      TextFormField(controller: _symbols, enabled: !_busy,
        decoration: const InputDecoration(labelText: 'Allowed symbols (comma separated)'),
        validator: (v) {
          final symbols = (v ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty);
          return symbols.length > 30 || symbols.any((s) => s.length > 64) ? 'Enter up to 30 valid symbols' : null;
        }),
      if (_error != null) Text(_error!),
      FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Saving…' : 'Register')),
    ])),
  ));
}
