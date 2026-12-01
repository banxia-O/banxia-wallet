/// 客户端核心领域模型。
class CategoryModel {
  final String id;
  final String kind; // 'expense' | 'income'
  final String name;
  final int sortOrder;
  final bool isArchived;
  final String updatedAt;
  final int serverSeq;

  const CategoryModel({
    required this.id,
    required this.kind,
    required this.name,
    required this.sortOrder,
    required this.isArchived,
    required this.updatedAt,
    required this.serverSeq,
  });

  factory CategoryModel.fromMap(Map<String, dynamic> map) {
    final archivedRaw = map['is_archived'];
    final isArchived = archivedRaw is bool
        ? archivedRaw
        : ((archivedRaw as num?)?.toInt() ?? 0) == 1;
    return CategoryModel(
      id: map['id'] as String,
      kind: map['kind'] as String,
      name: map['name'] as String,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 100,
      isArchived: isArchived,
      updatedAt: (map['updated_at'] as String?) ?? '',
      serverSeq: (map['server_seq'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'kind': kind,
        'name': name,
        'sort_order': sortOrder,
        'is_archived': isArchived ? 1 : 0,
        'updated_at': updatedAt,
        'server_seq': serverSeq,
      };
}

class LedgerEntryModel {
  final String id;
  final String entryType; // 'expense' | 'income' | 'refund'
  final int amountCents;
  final String categoryId;
  final String entryDate; // 'YYYY-MM-DD'
  final String? channel; // 'alipay' | 'wechat' | 'bank' | null
  final String channelNote;
  final String note;
  final String source; // 'manual' | 'agent' | 'recurring'
  final String? recurringOccurrenceKey;
  final String? deletedAt;
  final String createdAt;
  final String updatedAt;
  final int serverSeq;

  const LedgerEntryModel({
    required this.id,
    required this.entryType,
    required this.amountCents,
    required this.categoryId,
    required this.entryDate,
    this.channel,
    this.channelNote = '',
    this.note = '',
    required this.source,
    this.recurringOccurrenceKey,
    this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
    this.serverSeq = 0,
  });

  bool get isDeleted => deletedAt != null && deletedAt!.isNotEmpty;

  factory LedgerEntryModel.fromMap(Map<String, dynamic> map) {
    final rawChannel = map['channel'] as String?;
    return LedgerEntryModel(
      id: map['id'] as String,
      entryType: map['entry_type'] as String,
      amountCents: (map['amount_cents'] as num).toInt(),
      categoryId: map['category_id'] as String,
      entryDate: map['entry_date'] as String,
      channel: (rawChannel != null && rawChannel.isNotEmpty) ? rawChannel : null,
      channelNote: (map['channel_note'] as String?) ?? '',
      note: (map['note'] as String?) ?? '',
      source: (map['source'] as String?) ?? 'manual',
      recurringOccurrenceKey: map['recurring_occurrence_key'] as String?,
      deletedAt: map['deleted_at'] as String?,
      createdAt: (map['created_at'] as String?) ?? '',
      updatedAt: (map['updated_at'] as String?) ?? '',
      serverSeq: (map['server_seq'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'entry_type': entryType,
        'amount_cents': amountCents,
        'category_id': categoryId,
        'entry_date': entryDate,
        'channel': channel,
        'channel_note': channelNote,
        'note': note,
        'source': source,
        'recurring_occurrence_key': recurringOccurrenceKey,
        'deleted_at': deletedAt,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'server_seq': serverSeq,
      };
}

class RecurringTemplateModel {
  final String id;
  final String entryType; // 'expense' | 'income'
  final int amountCents;
  final String categoryId;
  final String startDate;
  final String frequencyUnit; // 'day' | 'week' | 'month'
  final int intervalCount;
  final int anchorDay;
  final int intervalMonths;
  final String nextRunDate;
  final String? channel;
  final String channelNote;
  final String note;
  final String status; // 'active' | 'paused' | 'ended'
  final String createdAt;
  final String updatedAt;
  final int serverSeq;

  const RecurringTemplateModel({
    required this.id,
    required this.entryType,
    required this.amountCents,
    required this.categoryId,
    required this.startDate,
    this.frequencyUnit = 'month',
    this.intervalCount = 1,
    required this.anchorDay,
    required this.intervalMonths,
    required this.nextRunDate,
    this.channel,
    this.channelNote = '',
    this.note = '',
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.serverSeq = 0,
  });

  factory RecurringTemplateModel.fromMap(Map<String, dynamic> map) {
    final rawChannel = map['channel'] as String?;
    final compatMonths = (map['interval_months'] as num?)?.toInt() ?? 1;
    final freq = (map['frequency_unit'] as String?) ?? 'month';
    final count = (map['interval_count'] as num?)?.toInt() ?? compatMonths;
    return RecurringTemplateModel(
      id: map['id'] as String,
      entryType: map['entry_type'] as String,
      amountCents: (map['amount_cents'] as num).toInt(),
      categoryId: map['category_id'] as String,
      startDate: map['start_date'] as String,
      frequencyUnit: freq,
      intervalCount: count,
      anchorDay: (map['anchor_day'] as num).toInt(),
      intervalMonths: compatMonths,
      nextRunDate: map['next_run_date'] as String,
      channel: (rawChannel != null && rawChannel.isNotEmpty) ? rawChannel : null,
      channelNote: (map['channel_note'] as String?) ?? '',
      note: (map['note'] as String?) ?? '',
      status: map['status'] as String,
      createdAt: (map['created_at'] as String?) ?? '',
      updatedAt: (map['updated_at'] as String?) ?? '',
      serverSeq: (map['server_seq'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'entry_type': entryType,
        'amount_cents': amountCents,
        'category_id': categoryId,
        'start_date': startDate,
        'frequency_unit': frequencyUnit,
        'interval_count': intervalCount,
        'anchor_day': anchorDay,
        'interval_months': intervalMonths,
        'next_run_date': nextRunDate,
        'channel': channel,
        'channel_note': channelNote,
        'note': note,
        'status': status,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'server_seq': serverSeq,
      };
}

class RecurringOccurrenceModel {
  final String occurrenceKey;
  final String templateId;
  final String scheduledDate;
  final String resolution; // 'generated' | 'manual_linked'
  final String entryId;
  final String createdAt;
  final int serverSeq;

  const RecurringOccurrenceModel({
    required this.occurrenceKey,
    required this.templateId,
    required this.scheduledDate,
    required this.resolution,
    required this.entryId,
    required this.createdAt,
    this.serverSeq = 0,
  });

  factory RecurringOccurrenceModel.fromMap(Map<String, dynamic> map) {
    return RecurringOccurrenceModel(
      occurrenceKey: map['occurrence_key'] as String,
      templateId: map['template_id'] as String,
      scheduledDate: map['scheduled_date'] as String,
      resolution: map['resolution'] as String,
      entryId: map['entry_id'] as String,
      createdAt: (map['created_at'] as String?) ?? '',
      serverSeq: (map['server_seq'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'occurrence_key': occurrenceKey,
        'template_id': templateId,
        'scheduled_date': scheduledDate,
        'resolution': resolution,
        'entry_id': entryId,
        'created_at': createdAt,
        'server_seq': serverSeq,
      };
}

class ExpenseCategoryStat {
  final String categoryId;
  final String categoryName;
  final int expenseCents;
  final int refundCents;

  const ExpenseCategoryStat({
    required this.categoryId,
    required this.categoryName,
    required this.expenseCents,
    required this.refundCents,
  });

  int get netExpenseCents => expenseCents - refundCents;
}

class IncomeCategoryStat {
  final String categoryId;
  final String categoryName;
  final int amountCents;

  const IncomeCategoryStat({
    required this.categoryId,
    required this.categoryName,
    required this.amountCents,
  });
}

class MonthlySummaryModel {
  final String month;
  final int incomeCents;
  final int grossExpenseCents;
  final int refundCents;
  final int entryCount;
  final List<ExpenseCategoryStat> expenseByCategory;
  final List<IncomeCategoryStat> incomeByCategory;

  const MonthlySummaryModel({
    required this.month,
    required this.incomeCents,
    required this.grossExpenseCents,
    required this.refundCents,
    required this.entryCount,
    required this.expenseByCategory,
    required this.incomeByCategory,
  });

  int get netExpenseCents => grossExpenseCents - refundCents;
  int get balanceCents => incomeCents - netExpenseCents;
}

class PendingOpModel {
  final int seqId;
  final String opId;
  final String opType;
  final String entityId;
  final Map<String, dynamic> payload;
  final String createdAt;

  const PendingOpModel({
    required this.seqId,
    required this.opId,
    required this.opType,
    required this.entityId,
    required this.payload,
    required this.createdAt,
  });
}

class SyncConfig {
  final String serverUrl;
  final String appToken;

  const SyncConfig({required this.serverUrl, required this.appToken});

  bool get isConfigured =>
      serverUrl.trim().isNotEmpty && appToken.trim().isNotEmpty;

  String get normalizedBaseUrl {
    var u = serverUrl.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }
}
