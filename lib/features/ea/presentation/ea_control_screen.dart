import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/permissions/permission.dart';
import '../../../core/permissions/permission_gate.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/widgets.dart';
import '../data/ea_services.dart';
import '../domain/ea_account.dart';
import '../domain/ea_enums.dart';
import 'ea_providers.dart';

/// The Control Centre: enrol an EA-tracked MT5 account, start/pause trading,
/// and emergency-flatten. Every action is an audited backend command
/// (`POST /ea/accounts/:id/commands`) executed by the VPS-side EA — the app
/// never contacts MT5 or a broker directly, and the backend still enforces
/// the `EA` entitlement and `ea.control` authorization on every call.
///
/// Daily-loss and max-drawdown caps are entered for the operator's own
/// discipline; the backend registration schema has no cap columns yet, so
/// they are validated in the app only and are not sent to the server.
class EAControlScreen extends ConsumerWidget {
  const EAControlScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(eaAccountListProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('EA Control Centre'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_link),
            tooltip: 'Connect EA account',
            onPressed: () => _showSetupSheet(context, ref),
          ),
        ],
      ),
      body: accounts.when(
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(message: 'Could not load EA accounts.\n$e'),
        data: (list) => list.isEmpty
            ? const EmptyView(
                icon: Icons.link_off,
                message: 'No EA account connected yet. Use the link icon to '
                    'enrol a demo MT5 account.',)
            : ListView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                children: [
                  for (final account in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: _AccountControlCard(
                        account: account,
                        control: ref.read(eaControlServiceProvider),
                      ),),
                ],
              ),
      ),
    );
  }

  Future<void> _showSetupSheet(BuildContext context, WidgetRef ref) async {
    final created = await showPhantomModalSheet<EAAccount>(
      context: context,
      title: 'Connect EA account',
      builder: (sheetContext) =>
          _SetupSheet(control: ref.read(eaControlServiceProvider)),);
    if (created == null || !context.mounted) return;
    ref.invalidate(eaAccountListProvider);
    final confirmed = await showConfirmDialog(
      context,
      title: 'Start EA · ${created.nickname}',
      message: 'Sending RESUME_TRADING to ${created.broker}. The EA on the '
          'VPS executes it; nothing trades until it reports a heartbeat.',
      confirmLabel: 'Start EA',
    );
    if (!confirmed || !context.mounted) return;
    try {
      await ref.read(eaControlServiceProvider)
          .setTradingEnabled(created.accountId, true);
      ref.invalidate(eaAccountListProvider);
    } on Object catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Start command rejected.')),);
      }
    }
  }
}

class _AccountControlCard extends ConsumerWidget {
  const _AccountControlCard({required this.account, required this.control});
  final EAAccount account;
  final EAControlService control;

  String get _metrics {
    if (!account.metricsKnown) {
      return 'Awaiting engine telemetry — no figures are estimated.';
    }
    final lock = account.engineLock == null ? 'trading' : 'locked: ${account.engineLock}';
    return 'Balance \$${account.balance.toStringAsFixed(2)} · '
        'Equity \$${account.equity.toStringAsFixed(2)} · '
        'Floating ${account.dailyProfit >= 0 ? '+' : ''}'
        '\$${account.dailyProfit.toStringAsFixed(2)} · '
        'Open ${account.openTrades} · Closed ${account.closedTrades} · '
        'Risk ${account.riskPercentage.toStringAsFixed(2)}% · ${lock}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = account.status == EAConnectionStatus.online;
    return PhantomCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: online ? AppColors.online : AppColors.offline,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(account.nickname,
                        style: Theme.of(context).textTheme.titleMedium,),
                    Text('${account.broker} · ${account.serverStatus}',
                        style: Theme.of(context).textTheme.bodySmall,),
                  ],
                ),
              ),
              StatusBadge(
                label: account.tradingEnabled ? 'TRADING' : 'PAUSED',
                color: account.tradingEnabled
                    ? AppColors.success
                    : AppColors.mutedText,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(_metrics, style: AppTypography.mono(fontSize: 13)),
          const SizedBox(height: AppSpacing.md),
          PermissionGate(
            permission: Permission.eaControl,
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                PhantomButton(
                  label: account.tradingEnabled ? 'Pause' : 'Start',
                  variant: PhantomButtonVariant.secondary,
                  onPressed: () => _toggle(context, ref),
                ),
                PhantomButton(
                  label: 'Flatten + pause',
                  variant: PhantomButtonVariant.secondary,
                  onPressed: () => _flatten(context, ref),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref) async {
    try {
      await control.setTradingEnabled(
          account.accountId, !account.tradingEnabled,);
      ref.invalidate(eaAccountListProvider);
    } on Object catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Command rejected by the backend.')),);
      }
    }
  }

  Future<void> _flatten(BuildContext context, WidgetRef ref) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Emergency flatten',
      message: 'EMERGENCY_STOP closes every open position on '
          '${account.nickname} and pauses the EA. Demo/test accounts only.',
      confirmLabel: 'Flatten all',
    );
    if (!confirmed || !context.mounted) return;
    try {
      await control.emergencyStop(account.accountId);
      ref.invalidate(eaAccountListProvider);
    } on Object catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Command rejected by the backend.')),);
      }
    }
  }
}


/// Enrolment form. `PROP` is intentionally not offered: the backend's
/// registration schema accepts only CONSERVATIVE/MODERATE/AGGRESSIVE/CUSTOM.
class _SetupSheet extends ConsumerStatefulWidget {
  const _SetupSheet({required this.control});
  final EAControlService control;

  @override
  ConsumerState<_SetupSheet> createState() => _SetupSheetState();
}

class _SetupSheetState extends ConsumerState<_SetupSheet> {
  final _label = TextEditingController();
  final _accountNumber = TextEditingController();
  final _brokerServer = TextEditingController();
  final _risk = TextEditingController(text: '1');
  final _dailyCap = TextEditingController(text: '5');
  final _drawdownCap = TextEditingController(text: '10');
  RiskMode _mode = RiskMode.moderate;
  bool _busy = false;
  String? _error;

  static const _servers = ['Deriv-Demo', 'FTMO-Demo', 'ICMarketsSC-Demo'];
  static const _modes = [
    RiskMode.conservative,
    RiskMode.moderate,
    RiskMode.aggressive,
    RiskMode.custom,
  ];

  @override
  void dispose() {
    _label.dispose();
    _accountNumber.dispose();
    _brokerServer.dispose();
    _risk.dispose();
    _dailyCap.dispose();
    _drawdownCap.dispose();
    super.dispose();
  }

  double _percent(TextEditingController controller) =>
      double.tryParse(controller.text.trim()) ?? 0;

  Future<void> _submit() async {
    final label = _label.text.trim();
    final accountNumber = _accountNumber.text.trim();
    final server = _brokerServer.text.trim();
    final risk = _percent(_risk);
    final dailyCap = _percent(_dailyCap);
    final drawdownCap = _percent(_drawdownCap);
    if (label.isEmpty || accountNumber.isEmpty || server.isEmpty ||
        risk < 0.01 || risk > 100 || dailyCap < 0.1 || dailyCap > 2.5 ||
        drawdownCap < 0.1 || drawdownCap > 7.5) {
      setState(() => _error = 'Label, MT5 account ID, broker server, a risk % '
          'between 0.01 and 100, a daily loss cap up to 2.5% and a drawdown '
          'cap up to 7.5% are required — the engine refuses anything beyond '
          'those limits.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await widget.control.registerAccount(
        label: label,
        accountNumber: accountNumber,
        brokerServer: server,
        platform: TradingPlatform.mt5,
        mode: _mode,
        riskPercentage: risk,
        dailyLossCapPct: dailyCap,
        maxDrawdownCapPct: drawdownCap,
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } on Object catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The backend refused the registration (EA entitlement and '
            'account access are enforced server-side).';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dailyCap = _percent(_dailyCap);
    final drawdownCap = _percent(_drawdownCap);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        PhantomTextField(controller: _label, label: 'Account label'),
        PhantomTextField(
            controller: _accountNumber, label: 'MT5 account ID',),
        PhantomTextField(
            controller: _brokerServer,
            label: 'Broker server (demo only, e.g. ${_servers.join(', ')})',),
        PhantomTextField(
          controller: _risk,
          label: 'Risk % per trade',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        PhantomTextField(
          controller: _dailyCap,
          label: 'Daily loss cap % (advisory)',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        PhantomTextField(
          controller: _drawdownCap,
          label: 'Max drawdown cap % (advisory)',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final mode in _modes)
              PhantomChip(
                label: mode.wireValue.replaceAll('_', ' '),
                selected: _mode == mode,
                onTap: () => setState(() => _mode = mode),
              ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.md),
          Text(_error!, style: const TextStyle(color: AppColors.error)),
        ],
        const SizedBox(height: AppSpacing.lg),
        PhantomButton(
          label: _busy ? 'Registering…' : 'Register EA account',
          expand: true,
          isLoading: _busy,
          onPressed: dailyCap <= 0 || drawdownCap <= 0 || _busy
              ? null
              : _submit,
        ),
      ],
      ),
      ),
    );
  }
}

