import 'package:flutter/material.dart';

import '../core/constants/app_colors.dart';
import '../core/constants/app_sizes.dart';
import '../core/theme/app_text_styles.dart';
import '../data/repositories/after_sale_repository.dart';
import 'custom_button.dart';

/// Что покупатель выбрал в форме возврата.
class ReturnChoice {
  const ReturnChoice(this.exchange, this.reason, this.comment);

  final bool exchange;
  final ReturnReason reason;
  final String? comment;
}

/// «Вернуть товар»: возврат или обмен, причина, комментарий.
class ReturnSheet extends StatefulWidget {
  const ReturnSheet({super.key, required this.productName, required this.food});

  final String productName;

  /// Спортивное питание: вернуть можно только брак или пересорт.
  final bool food;

  static Future<ReturnChoice?> show(
    BuildContext context, {
    required String productName,
    required bool food,
  }) =>
      showModalBottomSheet<ReturnChoice>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => ReturnSheet(productName: productName, food: food),
      );

  @override
  State<ReturnSheet> createState() => _ReturnSheetState();
}

class _ReturnSheetState extends State<ReturnSheet> {
  bool _exchange = false;
  late ReturnReason _reason = _reasons.first;
  final TextEditingController _comment = TextEditingController();

  List<ReturnReason> get _reasons => [
        for (final ReturnReason r in ReturnReason.values)
          if (!widget.food || r.anyGoods) r,
      ];

  @override
  void dispose() {
    _comment.dispose();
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
            Text('Вернуть «${widget.productName}»',
                style: AppTextStyles.sectionTitle),
            const SizedBox(height: AppSizes.m),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Вернуть деньги')),
                ButtonSegment(value: true, label: Text('Обменять')),
              ],
              selected: {_exchange},
              showSelectedIcon: false,
              onSelectionChanged: (value) =>
                  setState(() => _exchange = value.first),
            ),
            const SizedBox(height: AppSizes.s),
            RadioGroup<ReturnReason>(
              groupValue: _reason,
              onChanged: (value) => setState(() => _reason = value ?? _reason),
              child: Column(
                children: [
                  for (final ReturnReason reason in _reasons)
                    RadioListTile<ReturnReason>(
                      value: reason,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(reason.label, style: AppTextStyles.body),
                    ),
                ],
              ),
            ),
            if (widget.food)
              const Padding(
                padding: EdgeInsets.only(bottom: AppSizes.s),
                child: Text(
                  'Спортивное питание надлежащего качества по закону не '
                  'возвращается — только брак, повреждённая упаковка или '
                  'не тот товар.',
                  style: AppTextStyles.caption,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: AppSizes.s),
                child: Text(
                  'Вернуть можно в течение ${AfterSaleRepository.returnDays} дней, '
                  'если сохранены бирки и товарный вид.',
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.textSecondary),
                ),
              ),
            TextField(
              controller: _comment,
              maxLength: 300,
              maxLines: 3,
              decoration: InputDecoration(
                hintText: _exchange
                    ? 'На что обменять: размер, цвет'
                    : 'Комментарий для продавца (необязательно)',
              ),
            ),
            const SizedBox(height: AppSizes.s),
            CustomButton(
              text: 'Отправить заявку',
              onPressed: () => Navigator.of(context).pop(ReturnChoice(
                _exchange,
                _reason,
                _comment.text.trim().isEmpty ? null : _comment.text.trim(),
              )),
            ),
          ],
        ),
      ),
    );
  }
}
