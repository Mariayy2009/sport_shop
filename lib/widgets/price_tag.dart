import 'package:flutter/material.dart';

import '../core/constants/app_colors.dart';
import '../core/constants/app_sizes.dart';
import '../core/theme/app_text_styles.dart';
import '../core/utils/formatters.dart';
import '../models/product.dart';

/// Цена товара; при скидке — новая цена красным, старая зачёркнута.
class PriceTag extends StatelessWidget {
  const PriceTag(
      {super.key, required this.product, this.large = false, this.style});

  final Product product;
  final bool large;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final TextStyle base =
        style ?? (large ? AppTextStyles.priceLarge : AppTextStyles.price);
    if (!product.hasDiscount)
      return Text(Formatters.price(product.price), style: base);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSizes.xs,
      children: [
        Text(Formatters.price(product.price),
            style: base.copyWith(color: AppColors.logoRed)),
        Text(
          Formatters.price(product.oldPrice!),
          style: (large ? AppTextStyles.body : AppTextStyles.caption).copyWith(
            color: AppColors.textSecondary,
            decoration: TextDecoration.lineThrough,
          ),
        ),
        if (large) DiscountBadge(product: product),
      ],
    );
  }
}

/// Плашка «−20%» на фото или рядом с ценой.
class DiscountBadge extends StatelessWidget {
  const DiscountBadge({super.key, required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    if (!product.hasDiscount) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.logoRed,
        borderRadius: BorderRadius.circular(AppSizes.radiusS),
      ),
      child: Text(
        'Скидка −${product.discountPercent}%',
        style: AppTextStyles.caption
            .copyWith(color: AppColors.white, fontWeight: FontWeight.w700),
      ),
    );
  }
}
