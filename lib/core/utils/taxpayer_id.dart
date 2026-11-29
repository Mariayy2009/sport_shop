/// Что можно узнать из самого ИИН или БИН, без запроса в госбазы.
///
/// ИИН: первые 6 цифр — дата рождения ГГММДД, 7-я — век и пол
/// (1, 2 — XIX век; 3, 4 — XX; 5, 6 — XXI; нечётная — мужской).
/// БИН: первые 4 цифры — год и месяц регистрации ГГММ, 5-я — тип
/// (4 — юрлицо-резидент, 5 — нерезидент, 6 — ИП в совместной форме),
/// 6-я — головная организация или филиал.
///
/// Наличие и налоговый статус налогоплательщика проверяются в Комитете
/// госдоходов (portal.kgd.gov.kz) — это делает администратор при проверке
/// продавца или будущий сервер площадки.
class TaxpayerId {
  TaxpayerId._();

  static const String kgdPortal = 'https://portal.kgd.gov.kz';

  /// Дата рождения из ИИН; null — номер не похож на ИИН.
  static DateTime? birthDate(String iin) {
    if (!RegExp(r'^\d{12}$').hasMatch(iin)) return null;
    final int century = switch (iin[6]) {
      '1' || '2' => 1800,
      '3' || '4' => 1900,
      '5' || '6' => 2000,
      _ => -1,
    };
    if (century < 0) return null;
    final int year = century + int.parse(iin.substring(0, 2));
    final int month = int.parse(iin.substring(2, 4));
    final int day = int.parse(iin.substring(4, 6));
    final DateTime date = DateTime(year, month, day);
    // 31 февраля и т. п. DateTime «переносит» на март — такой даты нет.
    return date.month == month && date.day == day ? date : null;
  }

  static bool isFemale(String iin) => int.tryParse(iin[6])?.isEven ?? false;

  /// Полных лет на дату [today].
  static int? age(String iin, {DateTime? today}) {
    final DateTime? born = birthDate(iin);
    if (born == null) return null;
    final DateTime now = today ?? DateTime.now();
    int years = now.year - born.year;
    if (now.month < born.month || (now.month == born.month && now.day < born.day)) years--;
    return years;
  }

  /// Расшифровка для формы и для администратора.
  static String describe(String number, {required bool bin}) {
    if (!RegExp(r'^\d{12}$').hasMatch(number)) return '';
    if (!bin) {
      final DateTime? born = birthDate(number);
      if (born == null) return '';
      String two(int v) => v.toString().padLeft(2, '0');
      return 'Дата рождения ${two(born.day)}.${two(born.month)}.${born.year}, '
          '${isFemale(number) ? 'женский' : 'мужской'} пол, ${age(number)} лет';
    }
    final String type = switch (number[4]) {
      '4' => 'юридическое лицо — резидент',
      '5' => 'юридическое лицо — нерезидент',
      '6' => 'ИП в совместной форме',
      _ => 'тип не определён',
    };
    final String unit = switch (number[5]) {
      '0' => 'головная организация',
      '1' => 'филиал',
      '2' => 'представительство',
      _ => '',
    };
    return 'Зарегистрирован в ${number.substring(2, 4)}.20${number.substring(0, 2)}, $type'
        '${unit.isEmpty ? '' : ', $unit'}';
  }

  /// Казахстанский IBAN: KZ, 2 контрольные цифры, 3 цифры банка,
  /// 13 знаков счёта — всего 20; контроль — остаток от деления на 97.
  static bool isValidKzIban(String value) {
    final String iban = value.replaceAll(' ', '').toUpperCase();
    if (!RegExp(r'^KZ\d{2}\d{3}[0-9A-Z]{13}$').hasMatch(iban)) return false;
    final String moved = iban.substring(4) + iban.substring(0, 4);
    int rest = 0;
    for (final int code in moved.codeUnits) {
      final String part = code >= 65 ? '${code - 55}' : String.fromCharCode(code);
      for (final int digit in part.codeUnits) {
        rest = (rest * 10 + digit - 48) % 97;
      }
    }
    return rest == 1;
  }
}
