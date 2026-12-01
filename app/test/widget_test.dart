import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:banxia_wallet/core/money_date.dart';
import 'package:banxia_wallet/data/local_db.dart';
import 'package:banxia_wallet/main.dart';
import 'package:banxia_wallet/models/ledger_models.dart';
import 'package:banxia_wallet/services/api_client.dart';
import 'package:banxia_wallet/services/credential_store.dart';
import 'package:banxia_wallet/services/wallet_controller.dart';

void main() {
  sqfliteFfiInit();

  test('金额整数分换算与月末锚定日计算准确', () {
    expect(MoneyDateUtils.parseYuanToCents('30'), 3000);
    expect(MoneyDateUtils.parseYuanToCents('12.5'), 1250);
    expect(MoneyDateUtils.parseYuanToCents('0.08'), 8);
    expect(MoneyDateUtils.parseYuanToCents('0'), isNull);
    expect(MoneyDateUtils.parseYuanToCents('12.345'), isNull);

    final feb = MoneyDateUtils.advanceMonthsAnchored('2026-01-31', 1, 31);
    expect(feb, '2026-02-28');
    final mar = MoneyDateUtils.advanceMonthsAnchored(feb, 1, 31);
    expect(mar, '2026-03-31');
  });

  test('离线记账、跨月退款核算、撤销恢复与同步推拉全链路', () async {
    final db = await LocalLedgerDb.open(
      factory: databaseFactoryFfi,
      overridePath: inMemoryDatabasePath,
    );
    addTearDown(() => db.close());

    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/v1/sync/push') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final ops = body['operations'] as List<dynamic>;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'server_seq': 20,
              'results': ops
                  .map(
                    (o) => {
                      'op_id': (o as Map<String, dynamic>)['op_id'],
                      'status': 'applied',
                      'entity_id': 'ok',
                      'server_seq': 20,
                    },
                  )
                  .toList(),
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/api/v1/sync/pull') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'server_seq': 25,
              'categories': [],
              'entries': [
                {
                  'id': 'agent_entry_1',
                  'entry_type': 'expense',
                  'amount_cents': 3000,
                  'category_id': 'exp_study',
                  'entry_date': '2026-12-01',
                  'channel': null,
                  'channel_note': '',
                  'note': '买书',
                  'source': 'agent',
                  'recurring_occurrence_key': null,
                  'deleted_at': null,
                  'created_at': '2026-12-01T12:00:00+08:00',
                  'updated_at': '2026-12-01T12:00:00+08:00',
                  'server_seq': 25,
                },
              ],
              'recurring_templates': [],
              'recurring_occurrences': [],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('Not Found', 404);
    });

    final controller = WalletController(
      db: db,
      api: WalletApiClient(httpClient: mockClient),
      credentialStore: MemoryCredentialStore(),
    );
    await controller.initialize();
    await controller.setSelectedMonth('2026-12');

    // 1. 离线记一笔支出（渠道备注留空）+ 一笔退款冲减
    final exp = await controller.saveEntry(
      entryType: 'expense',
      amountCents: 10000,
      categoryId: 'exp_daily',
      entryDate: '2026-12-01',
    );
    await controller.saveEntry(
      entryType: 'refund',
      amountCents: 4000,
      categoryId: 'exp_daily',
      entryDate: '2026-12-02',
      channel: 'alipay',
    );
    expect(controller.summary!.netExpenseCents, 6000);
    expect(controller.pendingOpCount, 2);

    // 2. 删除与瞬时撤销
    await controller.deleteEntry(exp.id);
    expect(controller.summary!.netExpenseCents, -4000);
    await controller.undoDeleteEntry(exp.id);
    expect(controller.summary!.netExpenseCents, 6000);

    // 3. 绑定服务器同步：离线队列清空，且拉回归澜 Agent 代记的 30 元买书
    await controller.updateSyncConfig(
      const SyncConfig(
        serverUrl: 'https://wallet.example.com',
        appToken: 'bx_app_secret',
      ),
    );
    expect(controller.pendingOpCount, 0);
    expect(controller.summary!.netExpenseCents, 9000); // 60 + 30 = 90 元

    // 4. CSV 导出带 UTF-8 BOM
    final csv = await db.exportCsvContent();
    expect(csv.startsWith('\uFEFF日期,类型,分类'), isTrue);
    expect(csv.contains('Agent'), isTrue);
  });

  testWidgets('四大页面渲染且首页不含账户余额字样', (WidgetTester tester) async {
    late LocalLedgerDb db;
    late WalletController controller;
    await tester.runAsync(() async {
      db = await LocalLedgerDb.open(
        factory: databaseFactoryFfi,
        overridePath: inMemoryDatabasePath,
      );
      controller = WalletController(
        db: db,
        api: WalletApiClient(),
        credentialStore: MemoryCredentialStore(),
      );
      await controller.initialize();
    });
    addTearDown(() async {
      await tester.runAsync(() => db.close());
    });

    await tester.pumpWidget(BanxiaWalletApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('半夏钱包'), findsOneWidget);
    expect(find.text('本月生活结余（收入 － 生活支出）'), findsOneWidget);
    expect(find.text('记一笔'), findsOneWidget);
    expect(find.textContaining('可用余额'), findsNothing);

    await tester.tap(find.text('流水'));
    await tester.pumpAndSettle();
    expect(find.text('账本流水'), findsOneWidget);

    await tester.tap(find.text('周期记账'));
    await tester.pumpAndSettle();
    expect(find.text('新建周期'), findsOneWidget);

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('VPS 同步与凭据'), findsOneWidget);
  });
}
