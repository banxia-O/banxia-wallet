import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/money_date.dart';
import '../../models/ledger_models.dart';
import '../../services/wallet_controller.dart';
import '../widgets/entry_editor_sheet.dart';

/// 流水页：按月查看，按类型、分类或渠道筛选；支持新增、编辑、删除与瞬时撤销，标明来源。
class EntriesScreen extends StatelessWidget {
  final WalletController controller;

  const EntriesScreen({super.key, required this.controller});

  Future<void> _deleteWithUndo(
    BuildContext context,
    LedgerEntryModel entry,
  ) async {
    final catName = controller.categoryNameOf(entry.categoryId);
    await controller.deleteEntry(entry.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        content: Text(
          '已删除「$catName ${MoneyDateUtils.formatCents(entry.amountCents)}」',
        ),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            controller.undoDeleteEntry(entry.id);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = controller.monthEntries;
    final hasFilter = controller.filterEntryType != null ||
        controller.filterCategoryId != null ||
        controller.filterChannel != null;

    // 按日期分组
    final grouped = <String, List<LedgerEntryModel>>{};
    for (final e in entries) {
      grouped.putIfAbsent(e.entryDate, () => []).add(e);
    }
    final sortedDates = grouped.keys.toList()..sort((a, b) => b.compareTo(a));

    return Scaffold(
      appBar: AppBar(
        title: const Text('账本流水'),
        actions: [
          if (hasFilter)
            TextButton(
              onPressed: () => controller.updateFilters(clearAll: true),
              child: const Text('重置筛选'),
            ),
          IconButton(
            tooltip: '记一笔',
            onPressed: () => EntryEditorSheet.show(context, controller),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: Column(
        children: [
          // 月份切换 + 筛选栏
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => controller.shiftSelectedMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  MoneyDateUtils.formatMonthDisplay(controller.selectedMonth),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  onPressed: () => controller.shiftSelectedMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
                const Spacer(),
                Text(
                  '共 ${entries.length} 笔',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                _FilterDropdown<String?>(
                  hint: '全部类型',
                  value: controller.filterEntryType,
                  items: const [
                    DropdownMenuItem(value: null, child: Text('全部类型')),
                    DropdownMenuItem(value: 'expense', child: Text('仅支出')),
                    DropdownMenuItem(value: 'income', child: Text('仅收入')),
                    DropdownMenuItem(value: 'refund', child: Text('仅退款')),
                  ],
                  onChanged: (val) => controller.updateFilters(
                    entryType: val,
                    categoryId: controller.filterCategoryId,
                    channel: controller.filterChannel,
                  ),
                ),
                const SizedBox(width: 8),
                _FilterDropdown<String?>(
                  hint: '全部分类',
                  value: controller.filterCategoryId,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全部分类')),
                    ...controller.categories.map(
                      (c) => DropdownMenuItem(
                        value: c.id,
                        child: Text(
                          '${c.kind == 'income' ? '[收]' : '[支]'} ${c.name}',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (val) => controller.updateFilters(
                    entryType: controller.filterEntryType,
                    categoryId: val,
                    channel: controller.filterChannel,
                  ),
                ),
                const SizedBox(width: 8),
                _FilterDropdown<String?>(
                  hint: '全部渠道',
                  value: controller.filterChannel,
                  items: const [
                    DropdownMenuItem(value: null, child: Text('全部渠道')),
                    DropdownMenuItem(value: 'alipay', child: Text('支付宝')),
                    DropdownMenuItem(value: 'wechat', child: Text('微信')),
                    DropdownMenuItem(value: 'bank', child: Text('银行卡')),
                    DropdownMenuItem(value: '__empty__', child: Text('未填渠道')),
                  ],
                  onChanged: (val) => controller.updateFilters(
                    entryType: controller.filterEntryType,
                    categoryId: controller.filterCategoryId,
                    channel: val,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 8),
          Expanded(
            child: sortedDates.isEmpty
                ? Center(
                    child: Text(
                      hasFilter ? '当前筛选条件下没有流水' : '当月暂无记账流水',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 88),
                    itemCount: sortedDates.length,
                    itemBuilder: (context, idx) {
                      final dateKey = sortedDates[idx];
                      final dayItems = grouped[dateKey]!;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest
                                .withValues(alpha: 0.35),
                            child: Text(
                              dateKey,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          ...dayItems.map(
                            (e) => Dismissible(
                              key: ValueKey('entry_${e.id}'),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                color: Colors.red.shade400,
                                child: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.white,
                                ),
                              ),
                              onDismissed: (_) => _deleteWithUndo(context, e),
                              child: _EntryRow(
                                entry: e,
                                categoryName:
                                    controller.categoryNameOf(e.categoryId),
                                onTap: () => EntryEditorSheet.show(
                                  context,
                                  controller,
                                  existing: e,
                                ),
                                onDelete: () => _deleteWithUndo(context, e),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => EntryEditorSheet.show(context, controller),
        tooltip: '记一笔',
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  final LedgerEntryModel entry;
  final String categoryName;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _EntryRow({
    required this.entry,
    required this.categoryName,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final srcLabel = WalletConstants.sourceLabels[entry.source] ?? entry.source;
    final chField = WalletConstants.channelFieldLabel(entry.entryType);
    final chValue = entry.channel != null
        ? (WalletConstants.channelLabels[entry.channel!] ?? entry.channel!)
        : '';

    final subtitleParts = <String>[];
    if (chValue.isNotEmpty || entry.channelNote.isNotEmpty) {
      final combined = [
        if (chValue.isNotEmpty) chValue,
        if (entry.channelNote.isNotEmpty) entry.channelNote,
      ].join(' · ');
      subtitleParts.add('$chField：$combined');
    }
    if (entry.note.isNotEmpty) {
      subtitleParts.add(entry.note);
    }

    final prefix = entry.entryType == 'income'
        ? '+'
        : (entry.entryType == 'refund' ? '退款 ' : '-');
    final isPositiveVisual =
        entry.entryType == 'income' || entry.entryType == 'refund';

    return ListTile(
      onTap: onTap,
      title: Row(
        children: [
          Flexible(
            child: Text(
              categoryName,
              style: const TextStyle(fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: entry.source == 'manual'
                  ? cs.surfaceContainerHighest
                  : cs.secondaryContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              srcLabel,
              style: TextStyle(
                fontSize: 11,
                color: entry.source == 'manual'
                    ? cs.onSurfaceVariant
                    : cs.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
      subtitle: subtitleParts.isEmpty
          ? null
          : Text(
              subtitleParts.join(' ｜ '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$prefix${MoneyDateUtils.formatCents(entry.amountCents)}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: isPositiveVisual ? Colors.teal.shade700 : null,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '删除',
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline, size: 19),
          ),
        ],
      ),
    );
  }
}

class _FilterDropdown<T> extends StatelessWidget {
  final String hint;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  const _FilterDropdown({
    required this.hint,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(10),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          hint: Text(hint, style: const TextStyle(fontSize: 13)),
          isDense: true,
          style: Theme.of(context).textTheme.bodyMedium,
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}
