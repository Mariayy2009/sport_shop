import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/constants/app_colors.dart';
import '../core/constants/app_sizes.dart';
import '../core/theme/app_text_styles.dart';
import '../core/utils/formatters.dart';
import '../data/repositories/bonus_repository.dart';

/// Бонусы покупателя: баланс, правила, история.
class BonusSheet extends StatelessWidget {
  const BonusSheet({super.key, required this.userId});

  final int userId;

  static Future<void> show(BuildContext context, int userId) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => BonusSheet(userId: userId),
      );

  Future<(int, List<BonusEntry>)> _load(BonusRepository repository) async =>
      (await repository.balance(userId), await repository.history(userId));

  @override
  Widget build(BuildContext context) {
    final BonusRepository repository = context.read<BonusRepository>();
    return FutureBuilder<(int, List<BonusEntry>)>(
      future: _load(repository),
      builder: (context, snapshot) {
        final (int balance, List<BonusEntry> history) =
            snapshot.data ?? (0, const <BonusEntry>[]);
        return ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.75),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(AppSizes.screenPadding, 0,
                AppSizes.screenPadding, AppSizes.screenPadding),
            children: [
              Text('$balance бонусов', style: AppTextStyles.sectionTitle),
              const SizedBox(height: AppSizes.xs),
              const Text(
                'Отзывы помогают другим покупателям выбрать, а магазинам — стать '
                'лучше. За отзыв о купленном товаре (от '
                '${BonusRepository.minReviewLength} символов) начисляем '
                '${BonusRepository.reviewBonus} бонусов, за фото — ещё '
                '${BonusRepository.photoBonus}. 1 бонус = 1 ₸, ими можно оплатить '
                'до 30% заказа — например, доставку.',
                style: AppTextStyles.bodySecondary,
              ),
              const SizedBox(height: AppSizes.m),
              if (history.isEmpty)
                const Text('Пока операций нет — оцените полученный заказ',
                    style: AppTextStyles.caption),
              for (final BonusEntry e in history)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(e.productName == null
                      ? e.reason
                      : '${e.reason}: ${e.productName}'),
                  subtitle: Text(Formatters.date(e.createdAt)),
                  trailing: Text(
                    '${e.amount > 0 ? '+' : ''}${e.amount}',
                    style: AppTextStyles.body.copyWith(
                      fontWeight: FontWeight.w700,
                      color: e.amount > 0
                          ? AppColors.success
                          : AppColors.textPrimary,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
