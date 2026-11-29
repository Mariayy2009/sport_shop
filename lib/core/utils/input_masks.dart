import 'package:flutter/services.dart';

/// Телефон Казахстана: вводятся только цифры, не больше 11, и номер сразу
/// показывается как «+7 700 123 45 67». Лишнюю цифру ввести нельзя.
class KzPhoneMask extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    String digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return const TextEditingValue();
    // «8 700…» и «700…» приводим к «7 700…».
    if (digits.startsWith('8')) digits = '7${digits.substring(1)}';
    if (!digits.startsWith('7')) digits = '7$digits';
    if (digits.length > 11) digits = digits.substring(0, 11);
    final StringBuffer out = StringBuffer('+7');
    const List<int> groups = [3, 3, 2, 2];
    int at = 1;
    for (final int size in groups) {
      if (at >= digits.length) break;
      final int end = (at + size).clamp(0, digits.length);
      out
        ..write(' ')
        ..write(digits.substring(at, end));
      at = end;
    }
    final String text = out.toString();
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

/// IBAN Казахстана: только латинские буквы и цифры, заглавными, не больше
/// 20 знаков; показывается группами по 4: «KZ69 9990 0000 0000 0001».
class KzIbanMask extends TextInputFormatter {
  static const int length = 20;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    String raw = newValue.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (raw.length > length) raw = raw.substring(0, length);
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < raw.length; i++) {
      if (i > 0 && i % 4 == 0) out.write(' ');
      out.write(raw[i]);
    }
    final String text = out.toString();
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
