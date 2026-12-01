import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

import '../models/ledger_models.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class PullPayload {
  final int serverSeq;
  final List<CategoryModel> categories;
  final List<LedgerEntryModel> entries;
  final List<RecurringTemplateModel> templates;
  final List<RecurringOccurrenceModel> occurrences;

  const PullPayload({
    required this.serverSeq,
    required this.categories,
    required this.entries,
    required this.templates,
    required this.occurrences,
  });
}

class WalletApiClient {
  final http.Client _http;
  static const _timeout = Duration(seconds: 12);

  WalletApiClient({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  Map<String, String> _headers(SyncConfig cfg) => {
        'Authorization': 'Bearer ${cfg.appToken.trim()}',
        'Content-Type': 'application/json; charset=utf-8',
        'Accept': 'application/json',
      };

  Uri _uri(SyncConfig cfg, String path, [Map<String, String>? query]) {
    final base = Uri.parse('${cfg.normalizedBaseUrl}$path');
    return query == null ? base : base.replace(queryParameters: query);
  }

  Map<String, dynamic> _decodeJsonObject(http.Response resp) {
    final text = utf8.decode(resp.bodyBytes);
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return jsonDecode(text) as Map<String, dynamic>;
    }
    var detail = '请求失败 (HTTP ${resp.statusCode})';
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {}
    throw ApiException(detail, statusCode: resp.statusCode);
  }

  Future<void> verifyConnection(SyncConfig cfg) async {
    if (!cfg.isConfigured) {
      throw const ApiException('请先填写服务器地址与 App 同步凭据');
    }
    try {
      // 同时验证网络连通性与 Bearer 鉴权有效
      final resp = await _http
          .get(
            _uri(cfg, '/api/v1/sync/pull', {'since_seq': '999999999'}),
            headers: _headers(cfg),
          )
          .timeout(_timeout);
      _decodeJsonObject(resp);
    } on TimeoutException {
      throw const ApiException('连接服务器超时，请检查网址或网络状态');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('无法连接到服务器：$e');
    }
  }

  Future<List<String>> pushOperations(
    SyncConfig cfg,
    List<PendingOpModel> ops,
  ) async {
    if (ops.isEmpty) return const [];
    try {
      final resp = await _http
          .post(
            _uri(cfg, '/api/v1/sync/push'),
            headers: _headers(cfg),
            body: jsonEncode({
              'operations': ops
                  .map(
                    (o) => {
                      'op_id': o.opId,
                      'op_type': o.opType,
                      'payload': o.payload,
                    },
                  )
                  .toList(),
            }),
          )
          .timeout(_timeout);
      final data = _decodeJsonObject(resp);
      final results = (data['results'] as List<dynamic>? ?? const []);
      return results
          .map((r) => (r as Map<String, dynamic>)['op_id'] as String)
          .toList();
    } on TimeoutException {
      throw const ApiException('同步推送超时，稍后联网将自动重传');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('同步推送网络异常：$e');
    }
  }

  Future<PullPayload> pullChanges(SyncConfig cfg, int sinceSeq) async {
    try {
      final resp = await _http
          .get(
            _uri(cfg, '/api/v1/sync/pull', {'since_seq': sinceSeq.toString()}),
            headers: _headers(cfg),
          )
          .timeout(_timeout);
      final data = _decodeJsonObject(resp);
      return PullPayload(
        serverSeq: (data['server_seq'] as num).toInt(),
        categories: (data['categories'] as List<dynamic>)
            .map((e) => CategoryModel.fromMap(e as Map<String, dynamic>))
            .toList(),
        entries: (data['entries'] as List<dynamic>)
            .map((e) => LedgerEntryModel.fromMap(e as Map<String, dynamic>))
            .toList(),
        templates: (data['recurring_templates'] as List<dynamic>)
            .map(
              (e) => RecurringTemplateModel.fromMap(e as Map<String, dynamic>),
            )
            .toList(),
        occurrences: (data['recurring_occurrences'] as List<dynamic>)
            .map(
              (e) =>
                  RecurringOccurrenceModel.fromMap(e as Map<String, dynamic>),
            )
            .toList(),
      );
    } on TimeoutException {
      throw const ApiException('拉取更新超时');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('拉取更新失败：$e');
    }
  }

  Future<RecurringTemplateModel> createRecurringTemplate(
    SyncConfig cfg, {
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
    if (!cfg.isConfigured) {
      throw const ApiException('周期记账需联网确认，请先在「设置」中配置服务器');
    }
    try {
      final resp = await _http
          .post(
            _uri(cfg, '/api/v1/recurring'),
            headers: _headers(cfg),
            body: jsonEncode({
              'entry_type': entryType,
              'amount_cents': amountCents,
              'category_id': categoryId,
              'start_date': startDate,
              'frequency_unit': frequencyUnit,
              'interval_count': intervalCount,
              'anchor_day': anchorDay,
              'interval_months': frequencyUnit == 'month' ? intervalCount : 1,
              'channel': channel,
              'channel_note': channelNote,
              'note': note,
            }),
          )
          .timeout(_timeout);
      return RecurringTemplateModel.fromMap(_decodeJsonObject(resp));
    } on TimeoutException {
      throw const ApiException('周期模板保存超时，请联网后重试');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('周期模板需联网确认：$e');
    }
  }

  Future<RecurringTemplateModel> updateRecurringTemplate(
    SyncConfig cfg,
    String templateId,
    Map<String, dynamic> patch,
  ) async {
    if (!cfg.isConfigured) {
      throw const ApiException('修改或启停周期模板需联网确认，请先配置服务器');
    }
    try {
      final resp = await _http
          .patch(
            _uri(cfg, '/api/v1/recurring/$templateId'),
            headers: _headers(cfg),
            body: jsonEncode(patch),
          )
          .timeout(_timeout);
      return RecurringTemplateModel.fromMap(_decodeJsonObject(resp));
    } on TimeoutException {
      throw const ApiException('修改周期模板超时，请检查网络');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('修改周期模板需联网确认：$e');
    }
  }

  Future<void> linkRecurringManual(
    SyncConfig cfg, {
    required String templateId,
    required String entryId,
    String? scheduledDate,
  }) async {
    if (!cfg.isConfigured) {
      throw const ApiException('标记「已手记」需联网由服务器确认');
    }
    try {
      final body = <String, dynamic>{'entry_id': entryId};
      if (scheduledDate != null && scheduledDate.isNotEmpty) {
        body['scheduled_date'] = scheduledDate;
      }
      final resp = await _http
          .post(
            _uri(cfg, '/api/v1/recurring/$templateId/link-manual'),
            headers: _headers(cfg),
            body: jsonEncode(body),
          )
          .timeout(_timeout);
      _decodeJsonObject(resp);
    } on TimeoutException {
      throw const ApiException('关联已手记超时，请检查网络');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('关联已手记失败：$e');
    }
  }
}
