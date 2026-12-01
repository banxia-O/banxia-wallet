import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../core/constants.dart';
import '../core/money_date.dart';
import '../models/ledger_models.dart';

/// 手机端本地优先 SQLite 账本库（含离线待同步队列 pending_ops）。
class LocalLedgerDb {
  final Database _db;
  static const _uuid = Uuid();

  LocalLedgerDb._(this._db);

  static Future<LocalLedgerDb> open({
    DatabaseFactory? factory,
    String? overridePath,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final dbPath = overridePath ??
        p.join(await dbFactory.getDatabasesPath(), 'banxia_wallet_local.db');
    final db = await dbFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 2,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: (db, version) async {
          await _createSchema(db);
          await _seedDefaults(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute(
              "ALTER TABLE recurring_templates ADD COLUMN frequency_unit TEXT NOT NULL DEFAULT 'month';",
            );
            await db.execute(
              'ALTER TABLE recurring_templates ADD COLUMN interval_count INTEGER NOT NULL DEFAULT 1;',
            );
            await db.execute(
              'UPDATE recurring_templates SET interval_count = interval_months;',
            );
          }
        },
      ),
    );
    return LocalLedgerDb._(db);
  }

  Future<void> close() => _db.close();

  static Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE meta (
        key TEXT PRIMARY KEY,
        str_value TEXT NOT NULL
      );
    ''');
    await db.execute('''
      CREATE TABLE categories (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        name TEXT NOT NULL,
        sort_order INTEGER NOT NULL DEFAULT 100,
        is_archived INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        server_seq INTEGER NOT NULL DEFAULT 0
      );
    ''');
    await db.execute('''
      CREATE TABLE entries (
        id TEXT PRIMARY KEY,
        entry_type TEXT NOT NULL,
        amount_cents INTEGER NOT NULL,
        category_id TEXT NOT NULL,
        entry_date TEXT NOT NULL,
        channel TEXT,
        channel_note TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT 'manual',
        recurring_occurrence_key TEXT,
        deleted_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_seq INTEGER NOT NULL DEFAULT 0
      );
    ''');
    await db.execute(
      'CREATE INDEX idx_local_entries_date ON entries(entry_date);',
    );
    await db.execute('''
      CREATE TABLE recurring_templates (
        id TEXT PRIMARY KEY,
        entry_type TEXT NOT NULL,
        amount_cents INTEGER NOT NULL,
        category_id TEXT NOT NULL,
        start_date TEXT NOT NULL,
        frequency_unit TEXT NOT NULL DEFAULT 'month',
        interval_count INTEGER NOT NULL DEFAULT 1,
        anchor_day INTEGER NOT NULL,
        interval_months INTEGER NOT NULL,
        next_run_date TEXT NOT NULL,
        channel TEXT,
        channel_note TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        server_seq INTEGER NOT NULL DEFAULT 0
      );
    ''');
    await db.execute('''
      CREATE TABLE recurring_occurrences (
        occurrence_key TEXT PRIMARY KEY,
        template_id TEXT NOT NULL,
        scheduled_date TEXT NOT NULL,
        resolution TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        server_seq INTEGER NOT NULL DEFAULT 0
      );
    ''');
    await db.execute('''
      CREATE TABLE pending_ops (
        seq_id INTEGER PRIMARY KEY AUTOINCREMENT,
        op_id TEXT NOT NULL UNIQUE,
        op_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');
  }

  static Future<void> _seedDefaults(Database db) async {
    final ts = MoneyDateUtils.nowBeijingIso();
    final batch = db.batch();
    batch.insert(
      'meta',
      {'key': 'since_seq', 'str_value': '0'},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    batch.insert(
      'meta',
      {'key': 'last_sync_at', 'str_value': ''},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    for (final seed in WalletConstants.defaultCategories) {
      batch.insert(
        'categories',
        {
          'id': seed.id,
          'kind': seed.kind,
          'name': seed.name,
          'sort_order': seed.sortOrder,
          'is_archived': 0,
          'updated_at': ts,
          'server_seq': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await batch.commit(noResult: true);
  }

  // ---------------- Meta 同步状态 ----------------

  Future<int> getSinceSeq() async {
    final rows = await _db.query(
      'meta',
      where: 'key = ?',
      whereArgs: ['since_seq'],
    );
    if (rows.isEmpty) return 0;
    return int.tryParse(rows.first['str_value'] as String) ?? 0;
  }

  Future<String> getLastSyncAt() async {
    final rows = await _db.query(
      'meta',
      where: 'key = ?',
      whereArgs: ['last_sync_at'],
    );
    if (rows.isEmpty) return '';
    return rows.first['str_value'] as String;
  }

  // ---------------- 分类读取与写入 ----------------

  Future<List<CategoryModel>> getCategories({bool includeArchived = true}) async {
    final rows = await _db.query(
      'categories',
      where: includeArchived ? null : 'is_archived = 0',
      orderBy: 'sort_order ASC, id ASC',
    );
    return rows.map(CategoryModel.fromMap).toList();
  }

  Future<CategoryModel> saveCategory({
    String? id,
    required String kind,
    required String name,
    int? sortOrder,
    bool isArchived = false,
  }) async {
    final cleanedName = name.trim();
    if (cleanedName.isEmpty) {
      throw ArgumentError('分类名称不能为空');
    }
    final catId = (id != null && id.trim().isNotEmpty)
        ? id.trim()
        : 'cat_${_uuid.v4()}';
    final ts = MoneyDateUtils.nowBeijingIso();
    final opId = 'op_${_uuid.v4()}';
    final order = sortOrder ?? 200;

    late CategoryModel saved;
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'categories',
        where: 'id = ?',
        whereArgs: [catId],
      );
      final actualKind = existing.isNotEmpty
          ? (existing.first['kind'] as String)
          : kind;
      final actualOrder = sortOrder ??
          (existing.isNotEmpty
              ? ((existing.first['sort_order'] as num).toInt())
              : order);
      final seq = existing.isNotEmpty
          ? ((existing.first['server_seq'] as num).toInt())
          : 0;

      saved = CategoryModel(
        id: catId,
        kind: actualKind,
        name: cleanedName,
        sortOrder: actualOrder,
        isArchived: isArchived,
        updatedAt: ts,
        serverSeq: seq,
      );
      await txn.insert(
        'categories',
        saved.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert('pending_ops', {
        'op_id': opId,
        'op_type': 'upsert_category',
        'entity_id': catId,
        'payload_json': jsonEncode({
          'id': catId,
          'kind': actualKind,
          'name': cleanedName,
          'sort_order': actualOrder,
          'is_archived': isArchived,
        }),
        'created_at': ts,
      });
    });
    return saved;
  }

  // ---------------- 流水本地增删改与查询 ----------------

  Future<LedgerEntryModel> saveManualEntry({
    String? id,
    required String entryType,
    required int amountCents,
    required String categoryId,
    required String entryDate,
    String? channel,
    String channelNote = '',
    String note = '',
  }) async {
    final entryId = (id != null && id.trim().isNotEmpty)
        ? id.trim()
        : _uuid.v4();
    final ts = MoneyDateUtils.nowBeijingIso();
    final opId = 'op_${_uuid.v4()}';
    final cleanChannel =
        (channel != null && channel.trim().isNotEmpty) ? channel.trim() : null;
    final cleanChanNote = channelNote.trim();
    final cleanNote = note.trim();

    late LedgerEntryModel saved;
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'entries',
        where: 'id = ?',
        whereArgs: [entryId],
      );
      final createdAt = existing.isNotEmpty
          ? (existing.first['created_at'] as String)
          : ts;
      final source = existing.isNotEmpty
          ? (existing.first['source'] as String)
          : 'manual';
      final occKey = existing.isNotEmpty
          ? (existing.first['recurring_occurrence_key'] as String?)
          : null;
      final seq = existing.isNotEmpty
          ? ((existing.first['server_seq'] as num).toInt())
          : 0;

      saved = LedgerEntryModel(
        id: entryId,
        entryType: entryType,
        amountCents: amountCents,
        categoryId: categoryId,
        entryDate: entryDate,
        channel: cleanChannel,
        channelNote: cleanChanNote,
        note: cleanNote,
        source: source,
        recurringOccurrenceKey: occKey,
        deletedAt: null,
        createdAt: createdAt,
        updatedAt: ts,
        serverSeq: seq,
      );

      await txn.insert(
        'entries',
        saved.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert('pending_ops', {
        'op_id': opId,
        'op_type': 'upsert_entry',
        'entity_id': entryId,
        'payload_json': jsonEncode({
          'id': entryId,
          'entry_type': entryType,
          'amount_cents': amountCents,
          'category_id': categoryId,
          'entry_date': entryDate,
          'channel': cleanChannel,
          'channel_note': cleanChanNote,
          'note': cleanNote,
          'created_at': createdAt,
        }),
        'created_at': ts,
      });
    });
    return saved;
  }

  Future<void> softDeleteEntry(String entryId) async {
    final ts = MoneyDateUtils.nowBeijingIso();
    final opId = 'op_${_uuid.v4()}';
    await _db.transaction((txn) async {
      await txn.update(
        'entries',
        {'deleted_at': ts, 'updated_at': ts},
        where: 'id = ?',
        whereArgs: [entryId],
      );
      await txn.insert('pending_ops', {
        'op_id': opId,
        'op_type': 'delete_entry',
        'entity_id': entryId,
        'payload_json': jsonEncode({'id': entryId}),
        'created_at': ts,
      });
    });
  }

  Future<void> restoreEntry(String entryId) async {
    final ts = MoneyDateUtils.nowBeijingIso();
    final opId = 'op_${_uuid.v4()}';
    await _db.transaction((txn) async {
      await txn.update(
        'entries',
        {'deleted_at': null, 'updated_at': ts},
        where: 'id = ?',
        whereArgs: [entryId],
      );
      await txn.insert('pending_ops', {
        'op_id': opId,
        'op_type': 'restore_entry',
        'entity_id': entryId,
        'payload_json': jsonEncode({'id': entryId}),
        'created_at': ts,
      });
    });
  }

  Future<List<LedgerEntryModel>> queryMonthEntries({
    required String month,
    String? entryType,
    String? categoryId,
    String? channel,
  }) async {
    final clauses = <String>['deleted_at IS NULL', 'entry_date LIKE ?'];
    final args = <Object?>['$month-%'];

    if (entryType != null && entryType.isNotEmpty) {
      clauses.add('entry_type = ?');
      args.add(entryType);
    }
    if (categoryId != null && categoryId.isNotEmpty) {
      clauses.add('category_id = ?');
      args.add(categoryId);
    }
    if (channel != null && channel.isNotEmpty) {
      if (channel == '__empty__') {
        clauses.add('(channel IS NULL OR channel = "")');
      } else {
        clauses.add('channel = ?');
        args.add(channel);
      }
    }

    final rows = await _db.query(
      'entries',
      where: clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'entry_date DESC, created_at DESC, id DESC',
    );
    return rows.map(LedgerEntryModel.fromMap).toList();
  }

  /// 查询可供周期记账「关联已手记」选择的手记流水（未删除且尚未关联其他周期期次）。
  Future<List<LedgerEntryModel>> queryLinkableManualEntries(
    String entryType,
  ) async {
    final rows = await _db.query(
      'entries',
      where:
          'deleted_at IS NULL AND entry_type = ? AND source != ? AND recurring_occurrence_key IS NULL',
      whereArgs: [entryType, 'recurring'],
      orderBy: 'entry_date DESC, created_at DESC',
      limit: 50,
    );
    return rows.map(LedgerEntryModel.fromMap).toList();
  }

  Future<MonthlySummaryModel> computeMonthlySummary(String month) async {
    final rows = await _db.rawQuery('''
      SELECT e.entry_type, e.amount_cents, e.category_id, c.name AS category_name
      FROM entries e
      LEFT JOIN categories c ON c.id = e.category_id
      WHERE e.deleted_at IS NULL AND e.entry_date LIKE ?
    ''', ['$month-%']);

    var incomeCents = 0;
    var grossExpenseCents = 0;
    var refundCents = 0;
    final expBuckets = <String, Map<String, dynamic>>{};
    final incBuckets = <String, Map<String, dynamic>>{};

    for (final r in rows) {
      final etype = r['entry_type'] as String;
      final amt = (r['amount_cents'] as num).toInt();
      final cid = r['category_id'] as String;
      final cname = (r['category_name'] as String?) ?? cid;

      if (etype == 'income') {
        incomeCents += amt;
        final b = incBuckets.putIfAbsent(
          cid,
          () => {'id': cid, 'name': cname, 'amt': 0},
        );
        b['amt'] = (b['amt'] as int) + amt;
      } else if (etype == 'expense') {
        grossExpenseCents += amt;
        final b = expBuckets.putIfAbsent(
          cid,
          () => {'id': cid, 'name': cname, 'exp': 0, 'ref': 0},
        );
        b['exp'] = (b['exp'] as int) + amt;
      } else if (etype == 'refund') {
        refundCents += amt;
        final b = expBuckets.putIfAbsent(
          cid,
          () => {'id': cid, 'name': cname, 'exp': 0, 'ref': 0},
        );
        b['ref'] = (b['ref'] as int) + amt;
      }
    }

    final expList = expBuckets.values
        .map(
          (b) => ExpenseCategoryStat(
            categoryId: b['id'] as String,
            categoryName: b['name'] as String,
            expenseCents: b['exp'] as int,
            refundCents: b['ref'] as int,
          ),
        )
        .toList()
      ..sort((a, b) => b.netExpenseCents.compareTo(a.netExpenseCents));

    final incList = incBuckets.values
        .map(
          (b) => IncomeCategoryStat(
            categoryId: b['id'] as String,
            categoryName: b['name'] as String,
            amountCents: b['amt'] as int,
          ),
        )
        .toList()
      ..sort((a, b) => b.amountCents.compareTo(a.amountCents));

    return MonthlySummaryModel(
      month: month,
      incomeCents: incomeCents,
      grossExpenseCents: grossExpenseCents,
      refundCents: refundCents,
      entryCount: rows.length,
      expenseByCategory: expList,
      incomeByCategory: incList,
    );
  }

  // ---------------- 周期记账本地镜像 ----------------

  Future<List<RecurringTemplateModel>> getRecurringTemplates() async {
    final rows = await _db.query(
      'recurring_templates',
      orderBy: "CASE status WHEN 'active' THEN 0 WHEN 'paused' THEN 1 ELSE 2 END, next_run_date ASC",
    );
    return rows.map(RecurringTemplateModel.fromMap).toList();
  }

  Future<List<RecurringOccurrenceModel>> getRecentOccurrences(
    String templateId,
  ) async {
    final rows = await _db.query(
      'recurring_occurrences',
      where: 'template_id = ?',
      whereArgs: [templateId],
      orderBy: 'scheduled_date DESC',
      limit: 5,
    );
    return rows.map(RecurringOccurrenceModel.fromMap).toList();
  }

  Future<void> upsertRecurringTemplateSnapshot(
    RecurringTemplateModel tpl,
  ) async {
    await _db.insert(
      'recurring_templates',
      tpl.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---------------- 同步队列与增量合并 ----------------

  Future<List<PendingOpModel>> getPendingOps({int limit = 200}) async {
    final rows = await _db.query(
      'pending_ops',
      orderBy: 'seq_id ASC',
      limit: limit,
    );
    return rows
        .map(
          (r) => PendingOpModel(
            seqId: (r['seq_id'] as num).toInt(),
            opId: r['op_id'] as String,
            opType: r['op_type'] as String,
            entityId: r['entity_id'] as String,
            payload: jsonDecode(r['payload_json'] as String)
                as Map<String, dynamic>,
            createdAt: r['created_at'] as String,
          ),
        )
        .toList();
  }

  Future<int> getPendingOpCount() async {
    final res = await _db.rawQuery('SELECT COUNT(*) AS cnt FROM pending_ops;');
    return (res.first['cnt'] as num?)?.toInt() ?? 0;
  }

  Future<void> clearConfirmedOps(List<String> confirmedOpIds) async {
    if (confirmedOpIds.isEmpty) return;
    final batch = _db.batch();
    for (final opId in confirmedOpIds) {
      batch.delete('pending_ops', where: 'op_id = ?', whereArgs: [opId]);
    }
    await batch.commit(noResult: true);
  }

  /// 应用服务端增量，若某实体仍有未同步本地修改则保留本地记录避免静默覆盖。
  Future<int> applyPulledChanges({
    required int serverSeq,
    required List<CategoryModel> categories,
    required List<LedgerEntryModel> entries,
    required List<RecurringTemplateModel> templates,
    required List<RecurringOccurrenceModel> occurrences,
  }) async {
    var skippedConflicts = 0;
    final syncTs = MoneyDateUtils.nowBeijingIso();

    await _db.transaction((txn) async {
      final pendingRows = await txn.query(
        'pending_ops',
        columns: ['entity_id'],
      );
      final dirtyIds = pendingRows
          .map((r) => r['entity_id'] as String)
          .toSet();

      for (final c in categories) {
        if (dirtyIds.contains(c.id)) {
          skippedConflicts++;
          continue;
        }
        await txn.insert(
          'categories',
          c.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final e in entries) {
        if (dirtyIds.contains(e.id)) {
          skippedConflicts++;
          continue;
        }
        await txn.insert(
          'entries',
          e.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final t in templates) {
        await txn.insert(
          'recurring_templates',
          t.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final o in occurrences) {
        await txn.insert(
          'recurring_occurrences',
          o.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      // 仅当无未决脏数据跳过时推进 since_seq，否则下次同步推送完脏数据后还会重拉对账
      if (skippedConflicts == 0) {
        await txn.insert(
          'meta',
          {'key': 'since_seq', 'str_value': serverSeq.toString()},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await txn.insert(
        'meta',
        {'key': 'last_sync_at', 'str_value': syncTs},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });

    return skippedConflicts;
  }

  // ---------------- 导出 CSV（带 UTF-8 BOM 兼容 Excel） ----------------

  Future<String> exportCsvContent() async {
    final rows = await _db.rawQuery('''
      SELECT e.*, c.name AS category_name
      FROM entries e
      LEFT JOIN categories c ON c.id = e.category_id
      WHERE e.deleted_at IS NULL
      ORDER BY e.entry_date DESC, e.created_at DESC
    ''');

    String esc(String val) {
      if (val.contains(',') || val.contains('"') || val.contains('\n')) {
        return '"${val.replaceAll('"', '""')}"';
      }
      return val;
    }

    final buf = StringBuffer('\uFEFF'); // Excel 中文防乱码 BOM
    buf.writeln('日期,类型,分类,金额(元),渠道,渠道备注,备注,来源,记录ID');
    for (final r in rows) {
      final etype = r['entry_type'] as String;
      final typeLabel = WalletConstants.entryTypeLabels[etype] ?? etype;
      final cname = (r['category_name'] as String?) ?? (r['category_id'] as String);
      final cents = (r['amount_cents'] as num).toInt();
      final yuan = '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
      final ch = r['channel'] as String?;
      final chLabel = ch != null ? (WalletConstants.channelLabels[ch] ?? ch) : '';
      final chNote = (r['channel_note'] as String?) ?? '';
      final note = (r['note'] as String?) ?? '';
      final src = r['source'] as String;
      final srcLabel = WalletConstants.sourceLabels[src] ?? src;
      final id = r['id'] as String;

      buf.writeln([
        esc(r['entry_date'] as String),
        esc(typeLabel),
        esc(cname),
        yuan,
        esc(chLabel),
        esc(chNote),
        esc(note),
        esc(srcLabel),
        esc(id),
      ].join(','));
    }
    return buf.toString();
  }
}
