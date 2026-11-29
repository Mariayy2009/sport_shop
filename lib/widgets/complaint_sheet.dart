import 'package:flutter/material.dart';

import '../core/constants/app_sizes.dart';
import '../core/theme/app_text_styles.dart';
import '../data/repositories/after_sale_repository.dart';
import 'custom_button.dart';

/// «Пожаловаться» на товар или продавца.
class ComplaintSheet extends StatefulWidget {
  const ComplaintSheet({super.key});

  static Future<(ComplaintReason, String?)?> show(BuildContext context) =>
      showModalBottomSheet<(ComplaintReason, String?)>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => const ComplaintSheet(),
      );

  @override
  State<ComplaintSheet> createState() => _ComplaintSheetState();
}

class _ComplaintSheetState extends State<ComplaintSheet> {
  ComplaintReason _reason = ComplaintReason.fake;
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
            const Text('Пожаловаться', style: AppTextStyles.sectionTitle),
            const SizedBox(height: AppSizes.xs),
            const Text(
              'Жалобу увидит администратор. Если жалоб несколько, товар '
              'автоматически отправится на проверку.',
              style: AppTextStyles.caption,
            ),
            RadioGroup<ComplaintReason>(
              groupValue: _reason,
              onChanged: (value) => setState(() => _reason = value ?? _reason),
              child: Column(
                children: [
                  for (final ComplaintReason reason in ComplaintReason.values)
                    RadioListTile<ComplaintReason>(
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
              decoration: const InputDecoration(hintText: 'Что случилось'),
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
