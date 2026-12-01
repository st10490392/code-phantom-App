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
import 'risk_controls_sheet.dart';

/// The Control Centre: enrol an EA-tracked MT5 account, start/pause trading,
/// change engine-enforced caps, and emergency-flatten. Every action is an
/// audited backend command or a backend config update forwarded to the engine
/// service - the app never contacts MT5 or a broker directly, and the backend
/// still enforces the `EA` entitlement and `ea.control` authorization per call.
///
/// Demo and live accounts live in ONE build: the broker server the engine
/// reports decides which kind an account is, and the engine decides whether a
/// live server may be provisioned. Switching accounts is a filter, not a
/// rebuild.
class EAControlScreen extends ConsumerWidget {
  const EAControlScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountsAsync = ref.watch(eaAccountListProvider);
    final accounts = ref.watch(filteredEAAccountsProvider);
    final filter = ref.watch(eaAccountFilterProvider);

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
      body: accountsAsync.when(
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(message: 'Could not load EA accounts.\n$e'),
        data: (_) => ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                PhantomChip(
                  label: 'All accounts',
                  selected: filter == null,
                  onTap: () => ref.read(eaAccountFilterProvider.notifier).state = null,
                ),
                for (final kind in EaAccountKind.values)
                  PhantomChip(
                    label: kind.label,
                    selected: filter == kind,
                    onTap: () => ref.read(eaAccountFilterProvider.notifier).state = kind,
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (accounts.isEmpty)
              EmptyView(
                icon: Icons.link_off,
                message: filter == null
                    ? 'No EA account connected yet. Use the link icon to enrol an MT5 account.'
                    : 'No ${filter.label.toLowerCase()} account connected. Change the filter or enrol one.',
              )
            else
              for (final account in accounts)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: _AccountControlCard(
                    account: account,
                    control: ref.read(eaControlServiceProvider),
                    onChanged: () => ref.invalidate(eaAccountListProvider),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSetupSheet(BuildContext context, WidgetRef ref) async {
    final created = await showPhantomModalSheet<EAAccount>(
      context: context,
      title: 'Connect EA account',
      builder: (sheetContext) => _SetupSheet(control: ref.read(eaControlServiceProvider)),);
    if (created == null || !context.mounted) return;
    ref.invalidate(eaAccountListProvider);
    // Registration already issued the audited RESUME_TRADING command; whether
    // the account may trade is the engine's decision, reported verbatim.
    final reason = created.gatewayReason;
    final suffix = reason == null ? '' : ' ($reason)';
    final message = created.gatewayStatus == EaGatewayStatus.provisioned
        ? '${created.nickname} provisioned on the engine · ${created.accountKind.label}. '
            'Trading starts when the engine reports a heartbeat.'
        : '${created.nickname} registered, but the engine refused provisioning$suffix. '
            'It stays monitoring-only until an operator allows it.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _AccountControlCard extends ConsumerWidget {
  const _AccountControlCard({
    required this.account,
    required this.control,
    required this.onChanged,
  });
  final EAAccount account;
  final EAControlService control;
  final VoidCallback onChanged;

  String get _metrics {
    if (!account.metricsKnown) {
      return 'Awaiting engine telemetry - no figures are estimated.';
    }
    final lock = account.engineLock ?? 'trading';
    final floating = account.dailyProfit >= 0 ? '+' : '';
    return 'Balance \$${account.balance.toStringAsFixed(2)} · '
        'Equity \$${account.equity.toStringAsFixed(2)} · '
        'Floating $floating\$${account.dailyProfit.toStringAsFixed(2)} · '
        'Open ${account.positions.length} · Closed ${account.closedTrades} · '
        'Risk ${account.riskPercentage.toStringAsFixed(2)}% · $lock';
  }

  String get _caps => '${account.capsLabel} · ${account.usedCapsLabel}';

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
                    Text(account.nickname, style: Theme.of(context).textTheme.titleMedium),
                    Text(
                      '${account.broker} · ${account.brokerServer ?? account.serverStatus} · ${account.accountKind.label}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              StatusBadge(
                label: account.engineLock ?? (account.tradingEnabled ? 'TRADING' : 'PAUSED'),
                color: account.engineLock == null && account.tradingEnabled
                    ? AppColors.success
                    : AppColors.mutedText,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(account.heartbeatLabel, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpacing.xs),
          Text(_metrics, style: AppTypography.mono(fontSize: 13)),
          const SizedBox(height: AppSpacing.xs),
          Text(_caps, style: Theme.of(context).textTheme.bodySmall),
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
                  onPressed: () => _toggle(context),
                ),
                PhantomButton(
                  label: 'Caps & risk',
                  variant: PhantomButtonVariant.secondary,
                  onPressed: () => showRiskControlsSheet(context, account,
                      control: control, onChanged: onChanged,),
                ),
                PhantomButton(
                  label: 'Flatten + pause',
                  variant: PhantomButtonVariant.secondary,
                  onPressed: () => _flatten(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(BuildContext context) async {
    try {
      await control.setTradingEnabled(account.accountId, !account.tradingEnabled);
      onChanged();
    } on Object catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Command rejected by the backend.')),);
      }
    }
  }

  Future<void> _flatten(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Emergency flatten',
      message: 'EMERGENCY_STOP closes every open position on ${account.nickname} and '
          'pauses the engine. A resume is refused while a risk cap is locked.',
      confirmLabel: 'Flatten all',
    );
    if (!confirmed || !context.mounted) return;
    try {
      await control.emergencyStop(account.accountId);
      onChanged();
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
/// Demo and live servers are both enterable in one build; the engine decides
/// whether a live server is allowed and returns the reason if it is not.
class _SetupSheet extends ConsumerStatefulWidget {
  const _SetupSheet({required this.control});
  final EAControlService control;

  @override
  ConsumerState<_SetupSheet> createState() => _SetupSheetState();
}

class _SetupSheetState extends ConsumerState<_SetupSheet> {
  final _label = TextEditingController();
  final _accountNumber = TextEditingController();
  final _brokerServer = TextEditingController(text: 'Deriv-Demo');
  final _risk = TextEditingController(text: '1');
  final _dailyCap = TextEditingController(text: '2.5');
  final _drawdownCap = TextEditingController(text: '7.5');
  RiskMode _mode = RiskMode.moderate;
  EaAccountKind _kind = EaAccountKind.demo;
  bool _busy = false;
  String? _error;

  static const _demoServers = ['Deriv-Demo', 'FTMO-Demo', 'ICMarketsSC-Demo'];
  static const _liveServers = ['Deriv-Server', 'ICMarketsSC-Live', 'MT5-Live'];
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

  void _useServer(EaAccountKind kind) {
    setState(() {
      _kind = kind;
      _brokerServer.text = (kind == EaAccountKind.live ? _liveServers : _demoServers).first;
    });
  }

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
          'between 0.01 and 100, a daily loss cap up to 2.5% and a drawdown cap '
          'up to 7.5% are required - the engine refuses anything beyond those '
          'limits.',);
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
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.78),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final kind in [EaAccountKind.demo, EaAccountKind.live])
                  PhantomChip(
                    label: '${kind.label} server',
                    selected: _kind == kind,
                    onTap: () => _useServer(kind),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _kind == EaAccountKind.live
                  ? 'A live server is provisioned only if the operator has enabled real '
                      'accounts; otherwise the engine refuses it and the account stays '
                      'monitoring-only.'
                  : 'Demo servers are always accepted by the engine.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.md),
            PhantomTextField(controller: _label, label: 'Account label'),
            PhantomTextField(controller: _accountNumber, label: 'MT5 account ID'),
            PhantomTextField(controller: _brokerServer, label: 'Broker server'),
            PhantomTextField(
              controller: _risk,
              label: 'Risk % per trade',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            PhantomTextField(
              controller: _dailyCap,
              label: 'Daily loss cap % (engine-enforced, max 2.5)',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            PhantomTextField(
              controller: _drawdownCap,
              label: 'Max drawdown cap % (engine-enforced, max 7.5)',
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
              onPressed: dailyCap <= 0 || drawdownCap <= 0 || _busy ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}
