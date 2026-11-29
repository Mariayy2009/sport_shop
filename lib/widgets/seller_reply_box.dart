import 'package:flutter/material.dart';

import '../core/constants/app_colors.dart';
import '../core/constants/app_sizes.dart';
import '../core/theme/app_text_styles.dart';
import '../core/utils/formatters.dart';

/// Ответ продавца под отзывом.
class SellerReplyBox extends StatelessWidget {
  const SellerReplyBox(
      {super.key, required this.reply, this.date, this.shopName});

  final String reply;
  final DateTime? date;
  final String? shopName;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSizes.s),
      padding: const EdgeInsets.all(AppSizes.s),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppSizes.radiusS),
        border:
            const Border(left: BorderSide(color: AppColors.accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ответ продавца${shopName == null ? '' : ' «$shopName»'}'
            '${date == null ? '' : ' · ${Formatters.date(date!)}'}',
            style: AppTextStyles.caption.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(reply, style: AppTextStyles.body),
        ],
      ),
    );
  }
}
