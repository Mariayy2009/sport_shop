import 'dart:convert';

/// Пищевая ценность спортивного питания на порцию (products.nutrition).
class NutritionFacts {
  const NutritionFacts({
    required this.portion,
    this.protein = 0,
    this.carbs = 0,
    this.fat = 0,
    this.kcal = 0,
    this.flavors = const [],
  });

  /// Порция, г.
  final double portion;

  /// Белки, углеводы, жиры на порцию, г.
  final double protein;
  final double carbs;
  final double fat;

  /// Калорийность порции, ккал.
  final double kcal;

  /// Вкусы: «Шоколад», «Ваниль».
  final List<String> flavors;

  /// Калории по БЖУ: 4 ккал на грамм белка и углеводов, 9 — жиров.
  double get expectedKcal => protein * 4 + carbs * 4 + fat * 9;

  /// Белок на 100 г продукта.
  double get proteinPer100 => portion <= 0 ? 0 : protein * 100 / portion;

  static NutritionFacts? tryParse(String? json) {
    if (json == null || json.trim().isEmpty) return null;
    try {
      final Map<String, Object?> map = jsonDecode(json) as Map<String, Object?>;
      double n(String key) => (map[key] as num?)?.toDouble() ?? 0;
      final double portion = n('portion');
      if (portion <= 0) return null;
      return NutritionFacts(
        portion: portion,
        protein: n('protein'),
        carbs: n('carbs'),
        fat: n('fat'),
        kcal: n('kcal'),
        flavors: [
          for (final Object? f
              in (map['flavors'] as List<Object?>? ?? const []))
            if (f is String && f.trim().isNotEmpty) f.trim(),
        ],
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  String toJson() => jsonEncode({
        'portion': portion,
        'protein': protein,
        'carbs': carbs,
        'fat': fat,
        'kcal': kcal,
        if (flavors.isNotEmpty) 'flavors': flavors,
      });
}
