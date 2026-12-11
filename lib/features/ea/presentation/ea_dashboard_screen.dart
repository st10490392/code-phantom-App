import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/permissions/permission.dart';
import '../../../core/permissions/permission_gate.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/widgets.dart';
import '../../auth/presentation/auth_providers.dart';
import '../domain/ea_account.dart';
import '../domain/ea_enums.dart';
import 'ea_providers.dart';
import 'mt5_cloud_accounts_screen.dart';
import 'risk_controls_sheet.dart';

/// System-control interface, not a "flashy retail trading" screen — visual
/// priority goes to status/metrics/risk, brand glow reserved for the header
/// only (see docs/ARCHITECTURE.md "EA Branding").
class EADashboardScreen extends ConsumerWidget {
  const EADashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountAsync = ref.watch(selectedEAAccountProvider);
    final accounts = ref.watch(eaAccountListProvider).value ?? const <EAAccount>[];

    return Scaffold(
      appBar: AppBar(
        title: const Text('EA Monitor'),
        actions: [
          TextButton(
            onPressed: () => context.push('/ea/trading'),
            child: const Text('Trading control'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (ref.watch(currentUserProvider)?.isOwner == true)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Mt5CloudAccountsLink(),
            ),
          Expanded(child: accountAsync.when(
        loading: () => const LoadingView(),
        error: (e, _) => ErrorView(message: 'Could not load EA account.\n$e'),
        data: (account) => account == null
            ? const EmptyView(
                icon: Icons.monitor_heart_outlined,
                message: 'No EA account connected yet.',)
            : ListView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                children: [
                  if (accounts.length > 1)
                    _AccountSwitcher(
                      accounts: accounts,
                      selectedId: account.accountId,
                      onSelect: (id) => ref.read(selectedEAAccountIdProvider.notifier)
                          .state = id,
                    ),
                  _StatusHeader(account: account),
                  const SizedBox(height: AppSpacing.md),
                  _HeartbeatCard(account: account),
                  const SizedBox(height: AppSpacing.lg),
                  _MetricsGrid(account: account),
                  const SizedBox(height: AppSpacing.lg),
                  _PositionsCard(account: account),
                  const SizedBox(height: AppSpacing.lg),
                  _HistoryCard(account: account),
                  const SizedBox(height: AppSpacing.lg),
                  PermissionGate(
                    permission: Permission.eaControl,
                    child: PhantomButton(
                      label: 'Controls',
                      expand: true,
                      variant: PhantomButtonVariant.secondary,
                      onPressed: () => showRiskControlsSheet(context, account),
                    ),
                  ),
                ],
              ),
          ),),
        ],
      ),
    );
  }
}

/// Demo and live accounts are monitorable from one build; this picks which
/// one the screen shows.
class _AccountSwitcher extends StatelessWidget {
  const _AccountSwitcher({
    required this.accounts,
    required this.selectedId,
    required this.onSelect,
  });

  final List<EAAccount> accounts;
  final String selectedId;
  final void Function(String id) onSelect;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final account in accounts)
            PhantomChip(
              label: '${account.nickname} · ${account.accountKind.label}',
              selected: account.accountId == selectedId,
              onTap: () => onSelect(account.accountId),
            ),
        ],
      ),
    );
  }
}

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.account});
  final EAAccount account;

  @override
  Widget build(BuildContext context) {
    final isOnline = account.status == EAConnectionStatus.online;
    return PhantomCard(
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: isOnline ? AppColors.online : AppColors.offline,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(account.nickname, style: Theme.of(context).textTheme.titleMedium),
                Text(
                  '${account.broker} · ${account.brokerServer ?? account.serverStatus}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          StatusBadge(label: account.accountKind.label, color: AppColors.mutedText),
          const SizedBox(width: AppSpacing.sm),
          StatusBadge(
            label: account.status.wireValue,
            color: isOnline ? AppColors.online : AppColors.offline,
          ),
        ],
      ),
    );
  }
}

/// Heartbeat, caps and engine lock come from the engine's own clock — the app
/// never infers freshness from a local timer or invents a lock reason.
class _HeartbeatCard extends StatelessWidget {
  const _HeartbeatCard({required this.account});
  final EAAccount account;

  @override
  Widget build(BuildContext context) {
    final lock = account.engineLock;
    return PhantomCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(account.heartbeatLabel, style: AppTypography.mono(fontSize: 13)),
          const SizedBox(height: 4),
          Text(account.capsLabel, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text(account.usedCapsLabel, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text(
            '${account.gatewayStatus.label}'
            '${account.gatewayReason != null ? ' · ${account.gatewayReason}' : ''}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (lock != null) ...[
            const SizedBox(height: AppSpacing.sm),
            StatusBadge(label: lock, color: AppColors.error),
          ],
        ],
      ),
    );
  }
}

class _MetricsGrid extends StatelessWidget {
  const _MetricsGrid({required this.account});
  final EAAccount account;

  @override
  Widget build(BuildContext context) {
    String money(double value) =>
        account.metricsKnown ? '\$${value.toStringAsFixed(2)}' : '—';
    String percent(double? value) => value == null ? '—' : '${value.toStringAsFixed(2)}%';
    final tiles = [
      _Metric('Balance', money(account.balance)),
      _Metric('Equity', money(account.equity)),
      _Metric(
        'Floating P&L',
        account.metricsKnown
            ? '${account.dailyProfit >= 0 ? '+' : ''}\$${account.dailyProfit.toStringAsFixed(2)}'
            : '—',
        color: account.dailyProfit >= 0 ? AppColors.success : AppColors.error,
      ),
      _Metric('Daily loss used', percent(account.dailyLossPct)),
      _Metric('Drawdown used', percent(account.drawdownPct)),
      _Metric('Daily loss cap', percent(account.dailyLossCapPct)),
      _Metric('Max drawdown cap', percent(account.maxDrawdownCapPct)),
      _Metric('Open trades', account.metricsKnown ? '${account.openTrades}' : '—'),
      _Metric('Closed trades', '${account.closedTrades}'),
      _Metric('Heartbeat', account.heartbeatLabel),
      _Metric('Engine lock', account.engineLock ?? 'none',
          color: account.engineLock == null ? AppColors.success : AppColors.error,),
      _Metric('Server', account.brokerServer ?? account.serverStatus),
      _Metric('Account kind', account.accountKind.label),
      _Metric('Risk mode', account.riskMode.wireValue.replaceAll('_', ' ')),
      _Metric('Risk %', '${account.riskPercentage.toStringAsFixed(2)}%'),
      _Metric('Trading', account.tradingEnabled ? 'ENABLED' : 'DISABLED',
          color: account.tradingEnabled ? AppColors.success : AppColors.mutedText,),
    ];

    // Fixed tile height (not an aspect ratio) so tiles never clip on
    // narrow phones; wider windows simply fit more columns.
    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 260,
        mainAxisExtent: 108,
        mainAxisSpacing: AppSpacing.md,
        crossAxisSpacing: AppSpacing.md,
      ),
      children: [for (final t in tiles) _MetricTile(metric: t)],
    );
  }
}

class _Metric {
  const _Metric(this.label, this.value, {this.color});
  final String label;
  final String value;
  final Color? color;
}


class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.metric});
  final _Metric metric;

  @override
  Widget build(BuildContext context) {
    return PhantomCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Both lines shrink rather than wrap: a two-line label would push
          // the tile past its fixed mainAxisExtent on narrow phones.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(metric.label, maxLines: 1,
                style: Theme.of(context).textTheme.bodySmall,),
          ),
          const SizedBox(height: 4),
          // One line at any width: long balances shrink rather than wrap.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              metric.value,
              maxLines: 1,
              style: AppTypography.mono(fontSize: 16, color: metric.color ?? AppColors.ghostWhite),
            ),
          ),
        ],
      ),
    );
  }
}

/// Open positions as the engine ledger reported them. An empty ledger is
/// stated plainly; nothing is synthesized when the engine is unreachable.
class _PositionsCard extends StatelessWidget {
  const _PositionsCard({required this.account});
  final EAAccount account;

  @override
  Widget build(BuildContext context) {
    final positions = account.positions;
    return PhantomCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Open positions · ${positions.length}',
              style: Theme.of(context).textTheme.titleMedium,),
          const SizedBox(height: AppSpacing.sm),
          if (positions.isEmpty)
            Text(
              account.metricsKnown
                  ? 'No open positions on this account.'
                  : 'No engine snapshot received yet.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          for (final p in positions)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${p.symbol} · ${p.side} · ${p.volume} lots',
                      style: AppTypography.mono(fontSize: 13),),
                  Text(
                    '${p.strategy} · entry ${p.entry.toStringAsFixed(2)} · '
                    'stop ${p.stop.toStringAsFixed(2)} · '
                    'target ${p.target.toStringAsFixed(2)} · ${p.age}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Closed trade history from the engine's own ledger, newest first.
class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.account});
  final EAAccount account;

  static const _previewLimit = 12;

  @override
  Widget build(BuildContext context) {
    final trades = account.tradeHistory.take(_previewLimit).toList();
    return PhantomCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Trade history · ${account.closedTrades} closed',
              style: Theme.of(context).textTheme.titleMedium,),
          const SizedBox(height: AppSpacing.sm),
          if (trades.isEmpty)
            Text('No closed trades reported by the engine.',
                style: Theme.of(context).textTheme.bodySmall,),
          for (final t in trades)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${t.symbol} · ${t.side} · ${t.reason} · '
                    '${t.netPnl >= 0 ? '+' : ''}\$${t.netPnl.toStringAsFixed(2)}',
                    style: AppTypography.mono(
                      fontSize: 13,
                      color: t.netPnl >= 0 ? AppColors.success : AppColors.error,
                    ),
                  ),
                  Text('${t.strategy} · closed ${t.age}',
                      style: Theme.of(context).textTheme.bodySmall,),
                ],
              ),
            ),
          if (account.tradeHistory.length > trades.length)
            Text(
              '… ${account.closedTrades - trades.length} older trades in the engine ledger.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}