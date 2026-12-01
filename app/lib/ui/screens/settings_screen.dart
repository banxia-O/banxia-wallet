import 'package:flutter/material.dart';

import '../../models/ledger_models.dart';
import '../../services/wallet_controller.dart';

/// 设置页：服务器同步与授权配置、收支分类管理（新增/改名/归档隐藏）、CSV 导出。
class SettingsScreen extends StatefulWidget {
  final WalletController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _catKindTab = 'expense';
  bool _obscureToken = true;

  Future<void> _openSyncConfigDialog() async {
    final urlCtrl = TextEditingController(
      text: widget.controller.syncConfig.serverUrl,
    );
    final tokenCtrl = TextEditingController(
      text: widget.controller.syncConfig.appToken,
    );
    String? errorMsg;
    bool testing = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('配置归澜 VPS 同步服务'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'HTTPS 服务地址',
                    hintText: 'https://wallet.example.com',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: tokenCtrl,
                  obscureText: _obscureToken,
                  decoration: InputDecoration(
                    labelText: 'App 同步凭据 (BANXIA_APP_TOKEN)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureToken
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () {
                        setDialogState(() => _obscureToken = !_obscureToken);
                      },
                    ),
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errorMsg!,
                    style: TextStyle(
                      color: Theme.of(ctx).colorScheme.error,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (widget.controller.syncConfig.isConfigured)
              TextButton(
                onPressed: testing
                    ? null
                    : () async {
                        await widget.controller.clearSyncConfig();
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                child: Text(
                  '清除凭据',
                  style: TextStyle(color: Colors.red.shade600),
                ),
              ),
            TextButton(
              onPressed: testing ? null : () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: testing
                  ? null
                  : () async {
                      setDialogState(() {
                        testing = true;
                        errorMsg = null;
                      });
                      try {
                        await widget.controller.updateSyncConfig(
                          SyncConfig(
                            serverUrl: urlCtrl.text,
                            appToken: tokenCtrl.text,
                          ),
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        setDialogState(() {
                          errorMsg = '$e';
                          testing = false;
                        });
                      }
                    },
              child: Text(testing ? '验证同步中…' : '验证并保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCategoryDialog({CategoryModel? existing}) async {
    final ctrl = TextEditingController(text: existing?.name ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? '新增分类' : '修改分类名称'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 20,
          decoration: InputDecoration(
            labelText: existing == null
                ? '${_catKindTab == 'income' ? '收入' : '支出'}分类名称'
                : '新分类名称（历史流水将自动显示新名称）',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    await widget.controller.saveCategory(
      id: existing?.id,
      kind: existing?.kind ?? _catKindTab,
      name: ctrl.text.trim(),
      isArchived: existing?.isArchived ?? false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final filteredCats =
        c.categories.where((cat) => cat.kind == _catKindTab).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('设置与管理')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          // 1. 同步状态与设备授权卡片
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.cloud_sync_outlined),
                      const SizedBox(width: 8),
                      Text(
                        'VPS 同步与凭据',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    c.syncConfig.isConfigured
                        ? '已绑定：${c.syncConfig.serverUrl}'
                        : '当前为纯离线模式（配置归澜 VPS 后可自动同步与启用 Agent 代记）',
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '本地待同步操作：${c.pendingOpCount} 笔'
                    '${c.lastSyncAt.isNotEmpty ? '\n最近同步：${c.lastSyncAt}' : ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (c.conflictSkippedCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '提示：有 ${c.conflictSkippedCount} 条未同步本地修改已受保护保留，未被远端覆盖。',
                        style: const TextStyle(
                          color: Colors.orange,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  if (c.lastSyncError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '同步提示：${c.lastSyncError}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _openSyncConfigDialog,
                        icon: const Icon(Icons.vpn_key_outlined, size: 18),
                        label: Text(
                          c.syncConfig.isConfigured ? '修改连接与凭据' : '配置服务器',
                        ),
                      ),
                      if (c.syncConfig.isConfigured)
                        OutlinedButton.icon(
                          onPressed: c.isSyncing
                              ? null
                              : () => c.syncNow(silent: false),
                          icon: const Icon(Icons.sync, size: 18),
                          label: Text(c.isSyncing ? '同步中…' : '立即同步'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 2. 分类管理卡片
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '收支分类管理',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      TextButton.icon(
                        onPressed: () => _openCategoryDialog(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('新增分类'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'expense', label: Text('支出分类')),
                      ButtonSegment(value: 'income', label: Text('收入分类')),
                    ],
                    selected: {_catKindTab},
                    onSelectionChanged: (s) =>
                        setState(() => _catKindTab = s.first),
                  ),
                  const SizedBox(height: 8),
                  ...filteredCats.map(
                    (cat) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        cat.name,
                        style: TextStyle(
                          decoration: cat.isArchived
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      subtitle: cat.isArchived ? const Text('已归档隐藏') : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '改名',
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            onPressed: () =>
                                _openCategoryDialog(existing: cat),
                          ),
                          IconButton(
                            tooltip: cat.isArchived ? '恢复显示' : '归档隐藏',
                            icon: Icon(
                              cat.isArchived
                                  ? Icons.unarchive_outlined
                                  : Icons.archive_outlined,
                              size: 18,
                            ),
                            onPressed: () => c.saveCategory(
                              id: cat.id,
                              kind: cat.kind,
                              name: cat.name,
                              isArchived: !cat.isArchived,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 3. 导出与说明卡片
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '数据导出',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '导出完整有效流水为 CSV 表格（UTF-8 BOM，Excel 可直接打开查阅）；换手机重装时直接配置上方 VPS 凭据即可拉回全部账本。',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await c.exportAndShareCsv();
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('导出失败：$e')),
                        );
                      }
                    },
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: const Text('导出并发送 CSV'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
