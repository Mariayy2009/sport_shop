import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/constants/app_colors.dart';
import '../core/constants/app_sizes.dart';
import '../core/theme/app_text_styles.dart';
import '../core/utils/app_messages.dart';
import '../data/repositories/buyer_trust_repository.dart';
import 'custom_button.dart';

/// Строка «Рейтинг покупателя» и кнопка «Пожаловаться на покупателя»
/// для кабинета продавца (возвраты, отзывы).
class BuyerTrustRow extends StatefulWidget {
  const BuyerTrustRow({
    super.key,
    required this.buyerId,
    required this.sellerId,
    this.orderId,
    this.reviewId,
  });

  final int buyerId;
  final int sellerId;
  final int? orderId;
  final int? reviewId;

  @override
  State<BuyerTrustRow> createState() => _BuyerTrustRowState();
}

class _BuyerTrustRowState extends State<BuyerTrustRow> {
  late Future<(BuyerRating, bool)> _future = _load();

  Future<(BuyerRating, bool)> _load() async {
    final BuyerTrust trust = context.read<BuyerTrust>();
    return (
      await trust.rating(widget.buyerId),
      await trust.hasComplained(
        sellerId: widget.sellerId,
        buyerId: widget.buyerId,
        orderId: widget.orderId,
        reviewId: widget.reviewId,
      ),
    );
  }

  Future<void> _complain() async {
    final BuyerTrust trust = context.read<BuyerTrust>();
    final (BuyerComplaintReason, String?)? result =
        await BuyerComplaintSheet.show(context);
    if (result == null) return;
    await trust.complain(
      buyerId: widget.buyerId,
      sellerId: widget.sellerId,
      orderId: widget.orderId,
      reviewId: widget.reviewId,
      reason: result.$1,
      text: result.$2,
    );
    if (!mounted) return;
    AppMessages.showSuccess(
        context, 'Жалоба отправлена, рейтинг покупателя пересчитан');
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(BuyerRating, bool)>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.data == null) return const SizedBox.shrink();
        final (BuyerRating r, bool complained) = snapshot.data!;
        final Color color = r.rating >= 4.5
            ? AppColors.success
            : r.canOrder
                ? AppColors.warning
                : AppColors.error;
        return Padding(
          padding: const EdgeInsets.only(top: AppSizes.xs),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSizes.s,
            children: [
              Text(
                'Рейтинг покупателя ${r.label}'
                '${r.returns == 0 ? '' : ' · возвратов за 90 дней: ${r.returns}'
                    '${r.defectReturns == 0 ? '' : ', из них «брак»: ${r.defectReturns}'}'}',
                style: AppTextStyles.caption.copyWith(
                  color: r.suspiciousReturns ? AppColors.error : color,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (complained)
                const Text('Вы пожаловались', style: AppTextStyles.caption)
              else
                TextButton.icon(
                  onPressed: _complain,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.person_off_outlined, size: 16),
                  label: const Text('Пожаловаться на покупателя'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class BuyerComplaintSheet extends StatefulWidget {
  const BuyerComplaintSheet({super.key});

  static Future<(BuyerComplaintReason, String?)?> show(BuildContext context) =>
      showModalBottomSheet<(BuyerComplaintReason, String?)>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => const BuyerComplaintSheet(),
      );

  @override
  State<BuyerComplaintSheet> createState() => _BuyerComplaintSheetState();
}

class _BuyerComplaintSheetState extends State<BuyerComplaintSheet> {
  BuyerComplaintReason _reason = BuyerComplaintReason.fakeDefect;
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSizes.screenPadding,
        0,
        AppSizes.screenPadding,
        MediaQuery.of(context).viewInsets.bottom + AppSizes.screenPadding,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Жалоба на покупателя',
                style: AppTextStyles.sectionTitle),
            const SizedBox(height: AppSizes.xs),
            const Text(
              'Каждая жалоба снижает рейтинг покупателя на 0,5 (от одного '
              'магазина — не больше двух). При рейтинге 3,0 и ниже заказы '
              'приостанавливаются. Покупатель получит уведомление, '
              'администратор может отклонить несправедливую жалобу.',
              style: AppTextStyles.caption,
            ),
            RadioGroup<BuyerComplaintReason>(
              groupValue: _reason,
              onChanged: (value) => setState(() => _reason = value ?? _reason),
              child: Column(
                children: [
                  for (final BuyerComplaintReason reason
                      in BuyerComplaintReason.values)
                    RadioListTile<BuyerComplaintReason>(
                      value: reason,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(reason.label, style: AppTextStyles.body),
                    ),
                ],
              ),
            ),
            TextField(
              controller: _text,
              maxLength: 300,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'Что произошло'),
            ),
            const SizedBox(height: AppSizes.s),
            CustomButton(
              text: 'Отправить жалобу',
              onPressed: () => Navigator.of(context).pop(
                (_reason, _text.text.trim().isEmpty ? null : _text.text.trim()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
