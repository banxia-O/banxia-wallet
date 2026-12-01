import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/money_date.dart';
import '../../models/ledger_models.dart';
import '../../services/wallet_controller.dart';

/// 周期记账页：新建、编辑、暂停和结束模板；显示下一次入账日期、最近生成的期次及关联已手记。
class RecurringScreen extends StatelessWidget {
  final WalletController controller;

  const RecurringScreen({super.key, required this.controller});

  Future<void> _changeStatus(
    BuildContext context,
    RecurringTemplateModel tpl,
    String nextStatus,
  ) async {
    try {
      await controller.updateRecurring(tpl.id, {'status': nextStatus});
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('周期模板状态已更新')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  Future<void> _showLinkManualDialog(
    BuildContext context,
    RecurringTemplateModel tpl,
  ) async {
    final candidates =
        await controller.db.queryLinkableManualEntries(tpl.entryType);
    if (!context.mounted) return;

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('未找到可关联的同类型手记流水，请先在首页或流水页记一笔'),
        ),
      );
      return;
    }

    final occs = controller.recentOccurrences[tpl.id] ?? const [];
    final schedOptions = <String>[
      tpl.nextRunDate,
      ...occs
          .where((o) => o.resolution == 'generated')
          .map((o) => o.scheduledDate),
    ];

    String selectedSched = schedOptions.first;
    String selectedEntryId = candidates.first.id;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('标记当期为「已手记」'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('选择要抵消的周期计划日期（若该期已自动入账，将自动移除重复周期账）：'),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: selectedSched,
                  items: schedOptions.toSet().map((d) {
                    final isNext = d == tpl.nextRunDate;
                    return DropdownMenuItem(
                      value: d,
                      child: Text(isNext ? '$d（下期计划）' : '$d（已自动生成）'),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedSched = v);
                  },
                ),
                const SizedBox(height: 16),
                const Text('关联哪一笔手记流水：'),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: selectedEntryId,
                  isExpanded: true,
                  items: candidates.map((e) {
                    final cat = controller.categoryNameOf(e.categoryId);
                    return DropdownMenuItem(
                      value: e.id,
                      child: Text(
                        '${e.entryDate} · $cat ${MoneyDateUtils.formatCents(e.amountCents)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedEntryId = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认关联'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !context.mounted) return;
    try {
      await controller.linkManualToRecurring(
        templateId: tpl.id,
        entryId: selectedEntryId,
        scheduledDate: selectedSched,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已将 $selectedSched 标记为已手记')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final templates = controller.templates;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('周期记账'),
        actions: [
          IconButton(
            tooltip: '新建周期模板',
            onPressed: () => _RecurringEditorSheet.show(context, controller),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
        children: [
          if (!controller.syncConfig.isConfigured)
            Card(
              elevation: 0,
              color: cs.secondaryContainer.withValues(alpha: 0.65),
              child: const Padding(
                padding: EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 20),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '周期记账由归澜 VPS 服务端按北京时间单点生成。新建、修改、暂停模板请先在「设置」中连接服务器。',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          if (templates.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text('暂无周期记账模板（如每周基金定投、每月补助入账、季度房租）'),
              ),
            )
          else
            ...templates.map((tpl) {
              final catName = controller.categoryNameOf(tpl.categoryId);
              final occs = controller.recentOccurrences[tpl.id] ?? const [];
              final statusLabel = {
                'active': '运行中',
                'paused': '已暂停',
                'ended': '已结束',
              }[tpl.status] ??
                  tpl.status;
              final String freqLabel;
              if (tpl.frequencyUnit == 'day') {
                freqLabel = tpl.intervalCount == 1
                    ? '每日'
                    : '每 ${tpl.intervalCount} 天';
              } else if (tpl.frequencyUnit == 'week') {
                final wk = MoneyDateUtils.weekdayLabel(tpl.nextRunDate);
                freqLabel = tpl.intervalCount == 1
                    ? '每周 · $wk'
                    : '每 ${tpl.intervalCount} 周 · $wk';
              } else {
                freqLabel = tpl.intervalCount == 1
                    ? '每月 ${tpl.anchorDay} 号'
                    : '每 ${tpl.intervalCount} 个月 · ${tpl.anchorDay} 号';
              }

              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$catName · ${MoneyDateUtils.formatCents(tpl.amountCents)}',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              statusLabel,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${tpl.entryType == 'income' ? '固定收入' : '固定支出'} ｜ $freqLabel'
                        '${tpl.note.isNotEmpty ? ' ｜ ${tpl.note}' : ''}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (tpl.status != 'ended') ...[
                        const SizedBox(height: 6),
                        Text(
                          '下一次计划入账：${tpl.nextRunDate}',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: cs.primary,
                          ),
                        ),
                      ],
                      if (occs.isNotEmpty) ...[
                        const Divider(height: 18),
                        Text(
                          '最近入账期次：',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        const SizedBox(height: 4),
                        ...occs.take(3).map(
                              (o) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  '· ${o.scheduledDate}（${o.resolution == 'manual_linked' ? '已关联手记' : '周期自动生成'}）',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ),
                      ],
                      if (tpl.status != 'ended') ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: () => _RecurringEditorSheet.show(
                                context,
                                controller,
                                existing: tpl,
                              ),
                              child: const Text('编辑未来'),
                            ),
                            if (tpl.status == 'active')
                              OutlinedButton(
                                onPressed: () =>
                                    _showLinkManualDialog(context, tpl),
                                child: const Text('当期已手记'),
                              ),
                            if (tpl.status == 'active')
                              TextButton(
                                onPressed: () =>
                                    _changeStatus(context, tpl, 'paused'),
                                child: const Text('暂停'),
                              )
                            else if (tpl.status == 'paused')
                              TextButton(
                                onPressed: () =>
                                    _changeStatus(context, tpl, 'active'),
                                child: const Text('恢复运行'),
                              ),
                            TextButton(
                              onPressed: () =>
                                  _changeStatus(context, tpl, 'ended'),
                              child: Text(
                                '结束',
                                style: TextStyle(color: Colors.red.shade600),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _RecurringEditorSheet.show(context, controller),
        icon: const Icon(Icons.autorenew),
        label: const Text('新建周期'),
      ),
    );
  }
}

class _RecurringEditorSheet extends StatefulWidget {
  final WalletController controller;
  final RecurringTemplateModel? existing;

  const _RecurringEditorSheet({
    required this.controller,
    this.existing,
  });

  static Future<void> show(
    BuildContext context,
    WalletController controller, {
    RecurringTemplateModel? existing,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _RecurringEditorSheet(
        controller: controller,
        existing: existing,
      ),
    );
  }

  @override
  State<_RecurringEditorSheet> createState() => _RecurringEditorSheetState();
}

class _RecurringEditorSheetState extends State<_RecurringEditorSheet> {
  static const List<(String, String)> _presetFrequencies = [
    ('day:1', '每日'),
    ('day:2', '每 2 天'),
    ('week:1', '每周'),
    ('week:2', '每 2 周'),
    ('month:1', '每月'),
    ('month:2', '每 2 个月'),
    ('month:3', '每 3 个月'),
    ('month:6', '每 6 个月'),
    ('month:12', '每 12 个月'),
  ];

  late String _entryType;
  late String _categoryId;
  late String _startOrNextDate;
  late String _frequencyUnit;
  late int _intervalCount;
  late int _anchorDay;
  String? _channel;
  late final TextEditingController _amountCtrl;
  late final TextEditingController _channelNoteCtrl;
  late final TextEditingController _noteCtrl;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final t = widget.existing;
    _entryType = t?.entryType ?? 'expense';
    _startOrNextDate = t?.nextRunDate ?? MoneyDateUtils.todayBeijingStr();
    _frequencyUnit = t?.frequencyUnit ?? 'month';
    _intervalCount = t?.intervalCount ?? 1;
    _anchorDay = t?.anchorDay ?? MoneyDateUtils.parseDateStr(_startOrNextDate).day;
    _channel = t?.channel;
    _amountCtrl = TextEditingController(
      text: t != null ? MoneyDateUtils.centsToInputYuan(t.amountCents) : '',
    );
    _channelNoteCtrl = TextEditingController(text: t?.channelNote ?? '');
    _noteCtrl = TextEditingController(text: t?.note ?? '');

    final cats = widget.controller.activeCategoriesForEntryType(_entryType);
    _categoryId = t?.categoryId ??
        (cats.isNotEmpty
            ? cats.first.id
            : WalletConstants.defaultExpenseOtherId);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _channelNoteCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  String get _selectedFreqKey => '$_frequencyUnit:$_intervalCount';

  String get _previewNextDate {
    if (widget.existing != null) {
      return _startOrNextDate;
    }
    return MoneyDateUtils.previewFirstRunDate(
      startDate: _startOrNextDate,
      frequencyUnit: _frequencyUnit,
      anchorDay: _anchorDay,
      intervalCount: _intervalCount,
    );
  }

  String get _previewRuleHint {
    final next = _previewNextDate;
    if (_frequencyUnit == 'day') {
      final label = _intervalCount == 1 ? '每日' : '每 $_intervalCount 天';
      return '预计下一次入账日：$next（$label自动入账）';
    }
    if (_frequencyUnit == 'week') {
      final wk = MoneyDateUtils.weekdayLabel(next);
      final label = _intervalCount == 1
          ? '每周${wk.substring(1)}'
          : '每 $_intervalCount 周 · $wk';
      return '预计下一次入账日：$next（$label自动入账）';
    }
    return '预计下一次入账日：$next（每月锚定 $_anchorDay 号，缺日月份自动落当月最后一天）';
  }

  Future<void> _pickDate() async {
    final initDt = MoneyDateUtils.parseDateStr(_startOrNextDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initDt,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2035, 12, 31),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null) {
      setState(() {
        _startOrNextDate = MoneyDateUtils.formatDate(
          picked.year,
          picked.month,
          picked.day,
        );
        _anchorDay = picked.day;
      });
    }
  }

  Future<void> _submit() async {
    final cents = MoneyDateUtils.parseYuanToCents(_amountCtrl.text);
    if (cents == null) {
      setState(() => _errorText = '请输入大于 0 的金额');
      return;
    }
    setState(() {
      _errorText = null;
      _saving = true;
    });
    try {
      if (widget.existing == null) {
        await widget.controller.createRecurring(
          entryType: _entryType,
          amountCents: cents,
          categoryId: _categoryId,
          startDate: _startOrNextDate,
          frequencyUnit: _frequencyUnit,
          intervalCount: _intervalCount,
          anchorDay: _anchorDay,
          channel: _channel,
          channelNote: _channelNoteCtrl.text.trim(),
          note: _noteCtrl.text.trim(),
        );
      } else {
        await widget.controller.updateRecurring(widget.existing!.id, {
          'amount_cents': cents,
          'category_id': _categoryId,
          'frequency_unit': _frequencyUnit,
          'interval_count': _intervalCount,
          'interval_months': _frequencyUnit == 'month' ? _intervalCount : 1,
          'anchor_day': _anchorDay,
          'next_run_date': _startOrNextDate,
          'channel': _channel,
          'channel_note': _channelNoteCtrl.text.trim(),
          'note': _noteCtrl.text.trim(),
        });
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = '$e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = 20.0 +
        max(
          MediaQuery.viewPaddingOf(context).bottom,
          MediaQuery.viewInsetsOf(context).bottom,
        );
    final cats = widget.controller.activeCategoriesForEntryType(_entryType);
    final freqItems = <(String, String)>[..._presetFrequencies];
    if (!freqItems.any((item) => item.$1 == _selectedFreqKey)) {
      freqItems.add((_selectedFreqKey, '每 $_intervalCount ($_frequencyUnit)'));
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomPadding),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.existing == null ? '新建周期记账模板' : '编辑周期模板（仅对未来生效）',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            if (widget.existing == null)
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'expense', label: Text('固定支出')),
                  ButtonSegment(value: 'income', label: Text('固定收入')),
                ],
                selected: {_entryType},
                onSelectionChanged: (s) {
                  final next = s.first;
                  final nextCats =
                      widget.controller.activeCategoriesForEntryType(next);
                  setState(() {
                    _entryType = next;
                    if (nextCats.isNotEmpty) {
                      _categoryId = nextCats.first.id;
                    }
                  });
                },
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _amountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                prefixText: '¥ ',
                labelText: '每期金额（元）',
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: cats
                  .map(
                    (c) => ChoiceChip(
                      label: Text(c.name),
                      selected: c.id == _categoryId,
                      onSelected: (_) => setState(() => _categoryId = c.id),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(
                      widget.existing == null
                          ? '首次日期：$_startOrNextDate'
                          : '下次日期：$_startOrNextDate',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                DropdownButton<String>(
                  value: _selectedFreqKey,
                  items: freqItems
                      .map(
                        (item) => DropdownMenuItem<String>(
                          value: item.$1,
                          child: Text(item.$2),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    final parts = v.split(':');
                    setState(() {
                      _frequencyUnit = parts[0];
                      _intervalCount = int.parse(parts[1]);
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primaryContainer
                    .withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _previewRuleHint,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('渠道不填'),
                  selected: _channel == null,
                  onSelected: (_) => setState(() => _channel = null),
                ),
                ...WalletConstants.channelLabels.entries.map(
                  (kv) => ChoiceChip(
                    label: Text(kv.value),
                    selected: _channel == kv.key,
                    onSelected: (_) => setState(
                      () => _channel = _channel == kv.key ? null : kv.key,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(
                labelText: '备注（选填，如每周基金定投 / 补助 / 房租）',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_saving ? '正在向服务器确认…' : '联网确认并保存'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
