import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/money_date.dart';
import '../../models/ledger_models.dart';
import '../../services/wallet_controller.dart';

/// 快捷「记一笔」与「编辑流水」底部面板。
class EntryEditorSheet extends StatefulWidget {
  final WalletController controller;
  final LedgerEntryModel? existing;

  const EntryEditorSheet({
    super.key,
    required this.controller,
    this.existing,
  });

  static Future<bool?> show(
    BuildContext context,
    WalletController controller, {
    LedgerEntryModel? existing,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => EntryEditorSheet(
        controller: controller,
        existing: existing,
      ),
    );
  }

  @override
  State<EntryEditorSheet> createState() => _EntryEditorSheetState();
}

class _EntryEditorSheetState extends State<EntryEditorSheet> {
  late String _entryType;
  late String _selectedCategoryId;
  late String _entryDate;
  String? _selectedChannel;
  late final TextEditingController _amountCtrl;
  late final TextEditingController _channelNoteCtrl;
  late final TextEditingController _noteCtrl;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _entryType = e?.entryType ?? 'expense';
    _entryDate = e?.entryDate ?? MoneyDateUtils.todayBeijingStr();
    _selectedChannel = e?.channel;
    _amountCtrl = TextEditingController(
      text: e != null ? MoneyDateUtils.centsToInputYuan(e.amountCents) : '',
    );
    _channelNoteCtrl = TextEditingController(text: e?.channelNote ?? '');
    _noteCtrl = TextEditingController(text: e?.note ?? '');

    final candidates = _availableCategories(_entryType);
    if (e != null && candidates.any((c) => c.id == e.categoryId)) {
      _selectedCategoryId = e.categoryId;
    } else if (candidates.isNotEmpty) {
      _selectedCategoryId = candidates.first.id;
    } else {
      _selectedCategoryId = _entryType == 'income'
          ? WalletConstants.defaultIncomeOtherId
          : WalletConstants.defaultExpenseOtherId;
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _channelNoteCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  List<CategoryModel> _availableCategories(String entryType) {
    final active = widget.controller.activeCategoriesForEntryType(entryType);
    final existing = widget.existing;
    if (existing != null) {
      final expectedKind = entryType == 'income' ? 'income' : 'expense';
      final origCat = widget.controller.categoryMap[existing.categoryId];
      if (origCat != null &&
          origCat.kind == expectedKind &&
          !active.any((c) => c.id == origCat.id)) {
        return [...active, origCat];
      }
    }
    return active;
  }

  void _onTypeChanged(String nextType) {
    setState(() {
      _entryType = nextType;
      final candidates = _availableCategories(nextType);
      if (!candidates.any((c) => c.id == _selectedCategoryId)) {
        _selectedCategoryId = candidates.isNotEmpty
            ? candidates.first.id
            : (nextType == 'income'
                ? WalletConstants.defaultIncomeOtherId
                : WalletConstants.defaultExpenseOtherId);
      }
    });
  }

  Future<void> _pickDate() async {
    final initial = MoneyDateUtils.parseDateStr(_entryDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2035, 12, 31),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null) {
      setState(() {
        _entryDate = MoneyDateUtils.formatDate(
          picked.year,
          picked.month,
          picked.day,
        );
      });
    }
  }

  Future<void> _submit() async {
    final cents = MoneyDateUtils.parseYuanToCents(_amountCtrl.text);
    if (cents == null) {
      setState(() {
        _errorText = '请输入大于 0 的有效金额（最多两位小数）';
      });
      return;
    }
    setState(() {
      _errorText = null;
      _saving = true;
    });
    try {
      await widget.controller.saveEntry(
        id: widget.existing?.id,
        entryType: _entryType,
        amountCents: cents,
        categoryId: _selectedCategoryId,
        entryDate: _entryDate,
        channel: _selectedChannel,
        channelNote: _channelNoteCtrl.text,
        note: _noteCtrl.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = '保存失败：$e';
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
    final categories = _availableCategories(_entryType);
    final channelTitle = WalletConstants.channelFieldLabel(_entryType);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomPadding),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  widget.existing == null ? '记一笔' : '编辑流水',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                TextButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined, size: 18),
                  label: Text(_entryDate),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'expense', label: Text('支出')),
                ButtonSegment(value: 'income', label: Text('收入')),
                ButtonSegment(value: 'refund', label: Text('退款冲减')),
              ],
              selected: {_entryType},
              onSelectionChanged: (s) => _onTypeChanged(s.first),
            ),
            if (_entryType == 'refund')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '退款会冲减所选支出分类的消费净额，不计入新收入。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                ),
              ),
            const SizedBox(height: 14),
            TextField(
              controller: _amountCtrl,
              autofocus: widget.existing == null,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                prefixText: '¥ ',
                labelText: '金额（元）',
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _entryType == 'income' ? '收入分类' : '支出分类',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: categories.map((cat) {
                final selected = cat.id == _selectedCategoryId;
                return ChoiceChip(
                  label: Text(cat.name),
                  selected: selected,
                  onSelected: (_) {
                    setState(() => _selectedCategoryId = cat.id);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Text(
              '$channelTitle（可选）',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('不填'),
                  selected: _selectedChannel == null,
                  onSelected: (_) => setState(() => _selectedChannel = null),
                ),
                ...WalletConstants.channelLabels.entries.map((entry) {
                  final selected = _selectedChannel == entry.key;
                  return ChoiceChip(
                    label: Text(entry.value),
                    selected: selected,
                    onSelected: (_) {
                      setState(() {
                        _selectedChannel = selected ? null : entry.key;
                      });
                    },
                  );
                }),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _channelNoteCtrl,
                    decoration: const InputDecoration(
                      labelText: '渠道备注（选填，如招行简称）',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              minLines: 1,
              decoration: const InputDecoration(
                labelText: '备注（选填，如补发月份或消费明细）',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _saving ? null : _submit,
              icon: const Icon(Icons.check),
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _saving ? '保存中…' : '保存入账',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
