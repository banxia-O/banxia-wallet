import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/money_date.dart';
import '../data/local_db.dart';
import '../models/ledger_models.dart';
import 'api_client.dart';
import 'credential_store.dart';

class WalletController extends ChangeNotifier {
  final LocalLedgerDb db;
  final WalletApiClient api;
  final CredentialStore credentialStore;

  String selectedMonth = MoneyDateUtils.currentMonthBeijingStr();
  String? filterEntryType;
  String? filterCategoryId;
  String? filterChannel;

  List<CategoryModel> categories = const [];
  List<LedgerEntryModel> monthEntries = const [];
  MonthlySummaryModel? summary;
  List<RecurringTemplateModel> templates = const [];
  Map<String, List<RecurringOccurrenceModel>> recentOccurrences = const {};

  SyncConfig syncConfig = const SyncConfig(serverUrl: '', appToken: '');
  int pendingOpCount = 0;
  String lastSyncAt = '';
  bool isSyncing = false;
  String? lastSyncError;
  int conflictSkippedCount = 0;

  WalletController({
    required this.db,
    required this.api,
    required this.credentialStore,
  });

  Map<String, CategoryModel> get categoryMap => {
        for (final c in categories) c.id: c,
      };

  List<CategoryModel> activeCategoriesForEntryType(String entryType) {
    final targetKind = entryType == 'income' ? 'income' : 'expense';
    return categories
        .where((c) => c.kind == targetKind && !c.isArchived)
        .toList();
  }

  String categoryNameOf(String categoryId) {
    return categoryMap[categoryId]?.name ?? categoryId;
  }

  Future<void> initialize() async {
    syncConfig = await credentialStore.load();
    await refreshLocalState();
    if (syncConfig.isConfigured) {
      unawaited(syncNow(silent: true));
    }
  }

  Future<void> refreshLocalState() async {
    categories = await db.getCategories(includeArchived: true);
    summary = await db.computeMonthlySummary(selectedMonth);
    monthEntries = await db.queryMonthEntries(
      month: selectedMonth,
      entryType: filterEntryType,
      categoryId: filterCategoryId,
      channel: filterChannel,
    );
    templates = await db.getRecurringTemplates();
    final occMap = <String, List<RecurringOccurrenceModel>>{};
    for (final t in templates) {
      occMap[t.id] = await db.getRecentOccurrences(t.id);
    }
    recentOccurrences = occMap;
    pendingOpCount = await db.getPendingOpCount();
    lastSyncAt = await db.getLastSyncAt();
    notifyListeners();
  }

  Future<void> setSelectedMonth(String month) async {
    selectedMonth = month;
    await refreshLocalState();
  }

  Future<void> shiftSelectedMonth(int delta) async {
    selectedMonth = MoneyDateUtils.shiftMonth(selectedMonth, delta);
    await refreshLocalState();
  }

  Future<void> updateFilters({
    String? entryType,
    String? categoryId,
    String? channel,
    bool clearAll = false,
  }) async {
    if (clearAll) {
      filterEntryType = null;
      filterCategoryId = null;
      filterChannel = null;
    } else {
      filterEntryType = entryType;
      filterCategoryId = categoryId;
      filterChannel = channel;
    }
    await refreshLocalState();
  }

  // ---------------- 本地优先记账动作 ----------------

  Future<LedgerEntryModel> saveEntry({
    String? id,
    required String entryType,
    required int amountCents,
    required String categoryId,
    required String entryDate,
    String? channel,
    String channelNote = '',
    String note = '',
  }) async {
    final entry = await db.saveManualEntry(
      id: id,
      entryType: entryType,
      amountCents: amountCents,
      categoryId: categoryId,
      entryDate: entryDate,
      channel: channel,
      channelNote: channelNote,
      note: note,
    );
    await refreshLocalState();
    if (syncConfig.isConfigured) {
      unawaited(syncNow(silent: true));
    }
    return entry;
  }

  Future<void> deleteEntry(String entryId) async {
    await db.softDeleteEntry(entryId);
    await refreshLocalState();
    if (syncConfig.isConfigured) {
      unawaited(syncNow(silent: true));
    }
  }

  Future<void> undoDeleteEntry(String entryId) async {
    await db.restoreEntry(entryId);
    await refreshLocalState();
    if (syncConfig.isConfigured) {
      unawaited(syncNow(silent: true));
    }
  }

  Future<void> saveCategory({
    String? id,
    required String kind,
    required String name,
    bool isArchived = false,
  }) async {
    await db.saveCategory(
      id: id,
      kind: kind,
      name: name,
      isArchived: isArchived,
    );
    await refreshLocalState();
    if (syncConfig.isConfigured) {
      unawaited(syncNow(silent: true));
    }
  }

  // ---------------- 同步引擎（先 Push 幂等清队列，再 Pull 增量） ----------------

  Future<bool> syncNow({bool silent = false}) async {
    if (!syncConfig.isConfigured) {
      if (!silent) {
        lastSyncError = '尚未配置服务器地址与凭据';
        notifyListeners();
      }
      return false;
    }
    if (isSyncing) return false;

    isSyncing = true;
    if (!silent) lastSyncError = null;
    notifyListeners();

    try {
      // 1. 分批推送本地离线操作队列，服务端确认后清队列
      while (true) {
        final ops = await db.getPendingOps(limit: 200);
        if (ops.isEmpty) break;
        final confirmedIds = await api.pushOperations(syncConfig, ops);
        await db.clearConfirmedOps(confirmedIds);
        if (confirmedIds.length < ops.length) break;
      }

      // 2. 拉取服务端增量（含 Agent 代记与到期周期生成）
      final sinceSeq = await db.getSinceSeq();
      final pulled = await api.pullChanges(syncConfig, sinceSeq);
      conflictSkippedCount = await db.applyPulledChanges(
        serverSeq: pulled.serverSeq,
        categories: pulled.categories,
        entries: pulled.entries,
        templates: pulled.templates,
        occurrences: pulled.occurrences,
      );

      lastSyncError = null;
      await refreshLocalState();
      return true;
    } catch (e) {
      lastSyncError = e.toString();
      await refreshLocalState();
      return false;
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> updateSyncConfig(SyncConfig newConfig) async {
    await api.verifyConnection(newConfig);
    await credentialStore.save(newConfig);
    syncConfig = SyncConfig(
      serverUrl: newConfig.normalizedBaseUrl,
      appToken: newConfig.appToken.trim(),
    );
    await syncNow(silent: false);
  }

  Future<void> clearSyncConfig() async {
    await credentialStore.clear();
    syncConfig = const SyncConfig(serverUrl: '', appToken: '');
    lastSyncError = null;
    notifyListeners();
  }

  // ---------------- 周期记账（联网原子确认） ----------------

  Future<void> createRecurring({
    required String entryType,
    required int amountCents,
    required String categoryId,
    required String startDate,
    String frequencyUnit = 'month',
    required int intervalCount,
    required int anchorDay,
    String? channel,
    String channelNote = '',
    String note = '',
  }) async {
    await syncNow(silent: true);
    final tpl = await api.createRecurringTemplate(
      syncConfig,
      entryType: entryType,
      amountCents: amountCents,
      categoryId: categoryId,
      startDate: startDate,
      frequencyUnit: frequencyUnit,
      intervalCount: intervalCount,
      anchorDay: anchorDay,
      channel: channel,
      channelNote: channelNote,
      note: note,
    );
    await db.upsertRecurringTemplateSnapshot(tpl);
    await syncNow(silent: false);
  }

  Future<void> updateRecurring(
    String templateId,
    Map<String, dynamic> patch,
  ) async {
    final tpl = await api.updateRecurringTemplate(
      syncConfig,
      templateId,
      patch,
    );
    await db.upsertRecurringTemplateSnapshot(tpl);
    await syncNow(silent: false);
  }

  Future<void> linkManualToRecurring({
    required String templateId,
    required String entryId,
    String? scheduledDate,
  }) async {
    // 先把这笔本地手记流水推上服务器，确保服务端能找到该 entryId
    await syncNow(silent: false);
    if (lastSyncError != null) {
      throw ApiException('请先确保网络通畅完成手记流水同步：$lastSyncError');
    }
    await api.linkRecurringManual(
      syncConfig,
      templateId: templateId,
      entryId: entryId,
      scheduledDate: scheduledDate,
    );
    await syncNow(silent: false);
  }

  // ---------------- CSV 账本导出 ----------------

  Future<String> exportAndShareCsv() async {
    final csv = await db.exportCsvContent();
    final dir = await getTemporaryDirectory();
    final filename =
        'banxia_wallet_${MoneyDateUtils.todayBeijingStr().replaceAll('-', '')}.csv';
    final file = File(p.join(dir.path, filename));
    await file.writeAsString(csv, flush: true);
    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'text/csv')],
      subject: '半夏钱包流水导出 ($filename)',
    );
    return file.path;
  }
}
