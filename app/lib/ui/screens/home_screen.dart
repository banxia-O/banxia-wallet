import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/money_date.dart';
import '../../services/wallet_controller.dart';
import '../widgets/entry_editor_sheet.dart';

/// 首页：月度已记录收入、生活支出、生活结余 + 快捷「记一笔」（不显示账户可用余额）。
class HomeScreen extends StatelessWidget {
  final WalletController controller;
  final VoidCallback onJumpToEntries;

  const HomeScreen({
    super.key,
    required this.controller,
    required this.onJumpToEntries,
  });

  @override
  Widget build(BuildContext context) {
    final summary = controller.summary;
    final currentBjMonth = MoneyDateUtils.currentMonthBeijingStr();
    final isCurrentMonth = controller.selectedMonth == currentBjMonth;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('半夏钱包'),
        actions: [
          _SyncBadge(controller: controller),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          if (controller.syncConfig.isConfigured) {
            await controller.syncNow(silent: false);
          } else {
            await controller.refreshLocalState();
          }
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            // 月份切换条
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: '上个月',
                      onPressed: () => controller.shiftSelectedMonth(-1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(
                      MoneyDateUtils.formatMonthDisplay(
                        controller.selectedMonth,
                      ),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    IconButton(
                      tooltip: '下个月',
                      onPressed: () => controller.shiftSelectedMonth(1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
                if (!isCurrentMonth)
                  TextButton(
                    onPressed: () =>
                        controller.setSelectedMonth(currentBjMonth),
                    child: const Text('回到本月'),
                  ),
              ],
            ),
            const SizedBox(height: 8),

            // 月度收支结余主卡（严格不展示账户余额）
            Card(
              elevation: 0,
              color: cs.primaryContainer.withValues(alpha: 0.65),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '本月生活结余（收入 － 生活支出）',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            color: cs.onPrimaryContainer.withValues(alpha: 0.8),
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      MoneyDateUtils.formatCents(
                        summary?.balanceCents ?? 0,
                        showPlus: true,
                      ),
                      style:
                          Theme.of(context).textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: cs.onPrimaryContainer,
                              ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: _MetricTile(
                            label: '已记录收入',
                            value: MoneyDateUtils.formatCents(
                              summary?.incomeCents ?? 0,
                            ),
                            valueColor: Colors.teal.shade800,
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 36,
                          color: cs.onPrimaryContainer.withValues(alpha: 0.15),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _MetricTile(
                            label: '生活支出',
                            value: MoneyDateUtils.formatCents(
                              summary?.netExpenseCents ?? 0,
                            ),
                            valueColor: cs.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                    if ((summary?.refundCents ?? 0) > 0) ...[
                      const SizedBox(height: 10),
                      Text(
                        '注：当月消费 ${MoneyDateUtils.formatCents(summary!.grossExpenseCents)}，'
                        '已冲减退款 ${MoneyDateUtils.formatCents(summary.refundCents)}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color:
                                  cs.onPrimaryContainer.withValues(alpha: 0.75),
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // 快捷记一笔大按钮
            FilledButton.icon(
              onPressed: () => EntryEditorSheet.show(context, controller),
              icon: const Icon(Icons.add_circle_outline),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  '记一笔',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(height: 22),

            // 支出分类汇总
            Text(
              '本月支出分类构成',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 8),
            if (summary == null || summary.expenseByCategory.isEmpty)
              Card(
                elevation: 0,
                color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
                child: const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('当月暂无生活支出记录'),
                ),
              )
            else
              Card(
                elevation: 0,
                color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Column(
                    children: summary.expenseByCategory.map((cat) {
                      final positiveTotal = summary.expenseByCategory
                          .where((e) => e.netExpenseCents > 0)
                          .fold<int>(0, (s, e) => s + e.netExpenseCents);
                      final ratio =
                          (positiveTotal > 0 && cat.netExpenseCents > 0)
                              ? (cat.netExpenseCents / positiveTotal)
                                  .clamp(0.0, 1.0)
                              : 0.0;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  cat.categoryName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  MoneyDateUtils.formatCents(
                                    cat.netExpenseCents,
                                  ),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: cat.netExpenseCents < 0
                                        ? Colors.teal.shade700
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                            if (cat.refundCents > 0)
                              Text(
                                '含退款冲减 ${MoneyDateUtils.formatCents(cat.refundCents)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: ratio,
                                minHeight: 6,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),

            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '本月最近记录',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                TextButton(
                  onPressed: onJumpToEntries,
                  child: const Text('查看全部'),
                ),
              ],
            ),
            if (controller.monthEntries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('本月还没有流水，点上方「记一笔」开始记录。'),
              )
            else
              ...controller.monthEntries.take(5).map((e) {
                final catName = controller.categoryNameOf(e.categoryId);
                final srcLabel =
                    WalletConstants.sourceLabels[e.source] ?? e.source;
                final amountPrefix = e.entryType == 'income'
                    ? '+'
                    : (e.entryType == 'refund' ? '退 ' : '-');
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  onTap: () => EntryEditorSheet.show(
                    context,
                    controller,
                    existing: e,
                  ),
                  title: Row(
                    children: [
                      Text(
                        catName,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 6),
                      if (e.source != 'manual')
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: cs.secondaryContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            srcLabel,
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSecondaryContainer,
                            ),
                          ),
                        ),
                    ],
                  ),
                  subtitle: Text(
                    [
                      e.entryDate,
                      if (e.note.isNotEmpty) e.note,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    '$amountPrefix${MoneyDateUtils.formatCents(e.amountCents)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: e.entryType == 'income' || e.entryType == 'refund'
                          ? Colors.teal.shade700
                          : null,
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;

  const _MetricTile({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 2),
        Text(
          value,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: valueColor,
              ),
        ),
      ],
    );
  }
}

class _SyncBadge extends StatelessWidget {
  final WalletController controller;

  const _SyncBadge({required this.controller});

  @override
  Widget build(BuildContext context) {
    if (!controller.syncConfig.isConfigured) {
      return ActionChip(
        avatar: const Icon(Icons.cloud_off_outlined, size: 16),
        label: Text(
          controller.pendingOpCount > 0
              ? '本地 ${controller.pendingOpCount} 笔'
              : '仅本地',
          style: const TextStyle(fontSize: 12),
        ),
        onPressed: null,
      );
    }
    if (controller.isSyncing) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final hasError = controller.lastSyncError != null;
    final label = controller.pendingOpCount > 0
        ? '待同步 ${controller.pendingOpCount}'
        : (hasError ? '同步异常' : '已同步');

    return ActionChip(
      avatar: Icon(
        hasError
            ? Icons.sync_problem_outlined
            : (controller.pendingOpCount > 0
                ? Icons.cloud_upload_outlined
                : Icons.cloud_done_outlined),
        size: 16,
      ),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      onPressed: () => controller.syncNow(silent: false),
    );
  }
}
