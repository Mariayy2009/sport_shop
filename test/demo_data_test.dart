import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/di/app_dependencies.dart';
import 'package:sport_shop/data/database/app_database.dart';
import 'package:sport_shop/data/datasources/local/session_local_datasource.dart';
import 'package:sport_shop/data/repositories/moderation_repository.dart';
import 'package:sport_shop/data/repositories/preferences_repository.dart';
import 'package:sport_shop/models/product.dart';
import 'package:sport_shop/services/assistant/ai_key_store.dart';
import 'package:sport_shop/services/demo_data_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('демо-режим: заказы, возврат, жалобы, подозрительный товар, апелляция',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final AppDependencies deps = AppDependencies.local(
      AppDatabase.withPath(inMemoryDatabasePath),
      sessionStorage: InMemorySessionStorage(),
      aiKeyStore: InMemoryAiKeyStore(),
      preferencesRepository: InMemoryPreferencesRepository(),
    );
    final DemoDataService demo = deps.demoDataService;
    expect(await demo.isFilled(), isFalse);
    final List<String> added = await demo.fill();
    expect(added, isNotEmpty);
    expect(await demo.isFilled(), isTrue);
    expect(await demo.fill(), isEmpty, reason: 'повторно не добавляется');

    final List<Product> queue = await deps.moderationRepository.reviewQueue();
    expect(queue.map((p) => p.name), contains(DemoDataService.suspiciousName));
    expect(
      queue
          .firstWhere((p) => p.name == DemoDataService.suspiciousName)
          .isPendingReview,
      isTrue,
    );
    expect(queue.any((p) => p.risk.any((r) => r.label == 'Жалобы покупателей')),
        isTrue);
    final List<SellerAppeal> appeals =
        await deps.moderationRepository.pendingAppeals();
    expect(appeals.map((a) => a.shopName), contains(DemoDataService.demoShop));
    expect((await deps.afterSaleRepository.complaints()).length, 2);
    final List<AdminAction> log = await deps.moderationRepository.actionLog();
    expect(log.map((a) => a.action), contains('Заморозил магазин'));
  });
}
