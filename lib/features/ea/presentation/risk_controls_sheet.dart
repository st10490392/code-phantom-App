import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import '../data/ea_services.dart';
import '../domain/ea_account.dart';
import '../domain/ea_enums.dart';
import 'ea_providers.dart';

/// OWNER controls: pause/resume, engine-enforced caps, risk mode/%, disable
/// new entries, emergency stop, and retrying a refused provisioning. A
/// calling screen must gate visibility behind `Permission.eaControl`
/// (see `ea_dashboard_screen.dart` / `ea_control_screen.dart`).
///
/// Caps are engine limits, not device hints: saving them PATCHes the backend,
/// which persists them and re-syncs the engine binding. The engine keeps its
/// own maxima (2.5% daily loss, 7.5% drawdown) and refuses anything above them.
Future<void> showRiskControlsSheet(
  BuildContext context,
  EAAccount account, {
  EAControlService? control,
  VoidCallback? onChanged,
}) {
  return showPhantomModalSheet(
    context: context,
    title: 'Controls · ${account.nickname}',
    builder: (context) => _RiskControlsBody(
      account: account,
      control: control,
      onChanged: onChanged,
    ),
  );
}

class _RiskControlsBody extends ConsumerStatefulWidget {
  const _RiskControlsBody({required this.account, this.control, this.onChanged});
  final EAAccount account;
  final EAControlService? control;
  final VoidCallback? onChanged;

  @override
  ConsumerState<_RiskControlsBody> createState() => _RiskControlsBodyState();
}

class _RiskControlsBodyState extends ConsumerState<_RiskControlsBody> {
  bool _busy = false;

  /// A caller with its own service (the Control Centre) also supplies a
  /// refresh callback; the monitor screen falls back to the provider and to
  /// list invalidation, so one sheet serves both screens.
  EAControlService get _service =>
      widget.control ?? ref.read(eaControlServiceProvider);

  void _failed(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _done() {
    if (!mounted) return;
    Navigator.of(context).pop();
    if (widget.control == null) ref.invalidate(eaAccountListProvider);
    widget.onChanged?.call();
  }

  Future<void> _run(Future<void> Function() action, String failure) async {
    setState(() => _busy = true);
    try {
      await action();
      _done();
    } on Object catch (_) {
      _failed(failure);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleTrading() {
    final enabled = widget.account.tradingEnabled;
    return _run(
      () => enabled
          ? _service.pauseTrading(widget.account.accountId)
          : _service.resumeTrading(widget.account.accountId),
      'Command rejected by the backend.',
    );
  }

  Future<void> _setRiskPercentage(double selected) {
    return _run(
      () => _service.setRiskPercentage(widget.account.accountId, selected),
      'Command rejected by the backend.',
    );
  }

  Future<void> _saveCaps(double daily, double drawdown) {
    return _run(
      () => _service.updateRiskCaps(widget.account.accountId,
          dailyLossCapPct: daily, maxDrawdownCapPct: drawdown,),
      'The engine refused these caps.',
    );
  }

  Future<void> _retryProvisioning() {
    return _run(
      () => _service.provisionAccount(widget.account.accountId),
      'The engine refused provisioning for this account.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final reason = account.gatewayReason;
    final suffix = reason == null ? '' : ' · $reason';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${account.gatewayStatus.label}$suffix',
            style: Theme.of(context).textTheme.bodySmall,),
        const SizedBox(height: AppSpacing.sm),
        Text(account.capsLabel, style: Theme.of(context).textTheme.bodySmall,),
        const SizedBox(height: AppSpacing.xs),
        Text(account.usedCapsLabel, style: Theme.of(context).textTheme.bodySmall,),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: PhantomButton(
                label: account.tradingEnabled ? 'Pause trading' : 'Resume trading',
                variant: PhantomButtonVariant.secondary,
                isLoading: _busy,
                onPressed: _busy ? null : _toggleTrading,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        _CapsEditor(account: account, busy: _busy, onSave: _saveCaps),
        if (account.gatewayStatus != EaGatewayStatus.provisioned) ...[
          const SizedBox(height: AppSpacing.md),
          PhantomButton(
            label: 'Retry engine provisioning',
            variant: PhantomButtonVariant.secondary,
            isLoading: _busy,
            onPressed: _busy ? null : _retryProvisioning,
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Text('Risk mode', style: Theme.of(context).textTheme.bodySmall,),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final mode in RiskMode.values)
              PhantomChip(
                label: mode.wireValue.replaceAll('_', ' '),
                selected: account.riskMode == mode,
                onTap: _busy
                    ? null
                    : () => _run(
                        () => _service.setRiskMode(account.accountId, mode),
                        'Command rejected by the backend.',
                      ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        PhantomButton(
          label: 'Set risk % · current \$${account.riskPercentage.toStringAsFixed(2)}%',
          variant: PhantomButtonVariant.secondary,
          isLoading: _busy,
          onPressed: _busy ? null : _editRisk,
        ),
        const SizedBox(height: AppSpacing.md),
        PhantomButton(
          label: 'Disable new entries',
          variant: PhantomButtonVariant.secondary,
          isLoading: _busy,
          onPressed: _busy
              ? null
              : () => _run(
                  () => _service.disableNewEntries(account.accountId),
                  'Command rejected by the backend.',
                ),
        ),
        const SizedBox(height: AppSpacing.md),
        PhantomButton(
          label: 'Emergency stop',
          variant: PhantomButtonVariant.secondary,
          isLoading: _busy,
          onPressed: _busy ? null : _emergencyStop,
        ),
      ],
    );
  }

  /// Asks for a new risk %, then warns on aggressive values before sending
  /// the audited command. The engine, not the device, applies it.
  Future<void> _editRisk() async {
    final controller = TextEditingController(text: widget.account.riskPercentage.toString());
    final selected = await showDialog<double>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Custom risk per trade'),
        content: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Risk %',
            helperText: 'Allowed range: 0.01% to 100%',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final value = double.tryParse(controller.text.trim());
              if (value == null || value < 0.01 || value > 100) return;
              Navigator.of(dialogContext).pop(value);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (selected == null || !mounted) return;

    if (selected > 5) {
      final warning = selected >= 50
          ? 'This setting is extremely aggressive. A single stopped trade can remove most or all usable account equity within seconds or minutes.'
          : 'This risk setting is highly aggressive. Losses can accumulate very quickly.';
      final confirmed = await showConfirmDialog(
        context,
        title: 'Extreme risk warning',
        message: '$warning\n\nSelected risk: ${selected.toStringAsFixed(2)}% per trade.',
        confirmLabel: 'I understand the risk',
      );
      if (!confirmed || !mounted) return;
    }
    await _setRiskPercentage(selected);
  }

  Future<void> _emergencyStop() async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Emergency stop',
      message: 'This closes every open position on ${widget.account.nickname} and pauses the '
          'engine. A resume is refused while a risk cap is locked.',
      confirmLabel: 'Emergency stop',
    );
    if (!confirmed || !mounted) return;
    await _run(
      () => _service.emergencyStop(widget.account.accountId),
      'Command rejected by the backend.',
    );
  }
}

/// Editing the caps the *engine* enforces. Values above the engine's maxima
/// are refused locally so the request never arrives as an avoidable 422.
class _CapsEditor extends StatefulWidget {
  const _CapsEditor({required this.account, required this.busy, required this.onSave});
  final EAAccount account;
  final bool busy;
  final Future<void> Function(double daily, double drawdown) onSave;

  @override
  State<_CapsEditor> createState() => _CapsEditorState();
}

class _CapsEditorState extends State<_CapsEditor> {
  late final TextEditingController _daily;
  late final TextEditingController _drawdown;

  @override
  void initState() {
    super.initState();
    _daily = TextEditingController(text: (widget.account.dailyLossCapPct ?? 2.5).toString());
    _drawdown = TextEditingController(text: (widget.account.maxDrawdownCapPct ?? 7.5).toString());
  }

  @override
  void dispose() {
    _daily.dispose();
    _drawdown.dispose();
    super.dispose();
  }

  double? _percent(TextEditingController controller) =>
      double.tryParse(controller.text.trim());

  Future<void> _save() async {
    final daily = _percent(_daily);
    final drawdown = _percent(_drawdown);
    if (daily == null || drawdown == null || daily < 0.1 || daily > 2.5 ||
        drawdown < 0.1 || drawdown > 7.5) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Daily loss cap must be 0.1-2.5% and drawdown cap 0.1-7.5%.'),),);
      return;
    }
    await widget.onSave(daily, drawdown);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Engine-enforced caps', style: Theme.of(context).textTheme.bodySmall,),
        const SizedBox(height: AppSpacing.sm),
        PhantomTextField(
          controller: _daily,
          label: 'Daily loss cap %',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: AppSpacing.sm),
        PhantomTextField(
          controller: _drawdown,
          label: 'Max drawdown cap %',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: AppSpacing.md),
        PhantomButton(
          label: widget.busy ? 'Saving…' : 'Save caps on the engine',
          variant: PhantomButtonVariant.secondary,
          isLoading: widget.busy,
          onPressed: widget.busy ? null : _save,
        ),
      ],
    );
  }
}