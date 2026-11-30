import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_sizes.dart';
import '../../core/errors/app_exception.dart';
import '../../core/routes/main_tab.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_messages.dart';
import '../../core/utils/validators.dart';
import '../../data/repositories/product_repository.dart';
import '../../models/category.dart';
import '../../models/nutrition_facts.dart';
import '../../models/product.dart';
import '../../services/moderation/photo_text_scanner.dart';
import '../../models/sport.dart';
import '../../services/media_storage.dart';
import '../../state/auth_state.dart';
import '../../state/product_state.dart';
import '../../widgets/app_dropdown_field.dart';
import '../../widgets/app_scaffold.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/photo_action_sheet.dart';
import '../../widgets/product_image.dart';

/// Добавление и редактирование товара администратором.
/// Возвращает true, если каталог изменился.
class AdminProductScreen extends StatefulWidget {
  const AdminProductScreen({super.key, this.product, this.sellerId});

  /// null — создаётся новый товар.
  final Product? product;

  /// Продавец, который добавляет товар из своего кабинета.
  final int? sellerId;

  @override
  State<AdminProductScreen> createState() => _AdminProductScreenState();
}

class _AdminProductScreenState extends State<AdminProductScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _price;
  late final TextEditingController _stock;

  /// Цена до скидки — пусто, если скидки нет.
  late final TextEditingController _oldPrice;
  late final TextEditingController _sizes;
  late final TextEditingController _brand;
  late final TextEditingController _material;
  late final TextEditingController _composition;
  late final TextEditingController _certificate;

  // Шаблон спортпита: пищевая ценность на порцию и вкусы.
  late final TextEditingController _portion;
  late final TextEditingController _protein;
  late final TextEditingController _carbs;
  late final TextEditingController _fat;
  late final TextEditingController _kcal;
  late final TextEditingController _flavors;
  int? _sportId;
  int? _categoryId;
  Set<String> _diet = {};
  String? _imageUrl;
  bool _isSaving = false;

  bool get _isNew => widget.product == null;

  @override
  void initState() {
    super.initState();
    final Product? product = widget.product;
    _name = TextEditingController(text: product?.name ?? '');
    _description = TextEditingController(text: product?.description ?? '');
    _price = TextEditingController(
      text: product == null ? '' : product.price.round().toString(),
    );
    _stock = TextEditingController(text: product?.stock.toString() ?? '');
    _oldPrice = TextEditingController(text: product?.oldPrice?.round().toString() ?? '');
    _sizes = TextEditingController(text: product?.size ?? '');
    // Новый товар продавца — сразу с названием его магазина.
    _brand = TextEditingController(
      text: product?.brand ??
          (widget.sellerId == null
              ? ''
              : context.read<AuthState>().currentUser?.shopName ?? ''),
    );
    _material = TextEditingController(text: product?.material ?? '');
    _composition = TextEditingController(text: product?.composition ?? '');
    _certificate = TextEditingController(text: product?.certificate ?? '');
    _sportId = product?.sportId;
    _categoryId = product?.categoryId;
    _diet = {...?product?.diet};
    final NutritionFacts? facts = product?.nutrition;
    String fmt(double? v) => v == null
        ? ''
        : v == v.roundToDouble()
            ? v.toInt().toString()
            : v.toString();
    _portion = TextEditingController(text: fmt(facts?.portion));
    _protein = TextEditingController(text: fmt(facts?.protein));
    _carbs = TextEditingController(text: fmt(facts?.carbs));
    _fat = TextEditingController(text: fmt(facts?.fat));
    _kcal = TextEditingController(text: fmt(facts?.kcal));
    _flavors = TextEditingController(text: facts?.flavors.join(', ') ?? '');
    _imageUrl = product?.imageUrl;
  }

  @override
  void dispose() {
    for (final TextEditingController controller in [
      _name,
      _description,
      _price,
      _stock,
      _oldPrice,
      _sizes,
      _brand,
      _material,
      _composition,
      _certificate,
      _portion,
      _protein,
      _carbs,
      _fat,
      _kcal,
      _flavors,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickImage() async {
    final MediaStorage storage = context.read<MediaStorage>();
    final int? adminId = context.read<AuthState>().currentUser?.id;
    final PhotoAction? action = await PhotoActionSheet.show(
      context,
      title: 'Фото товара',
      canDelete: _imageUrl != null,
    );
    if (action == null || adminId == null) return;
    if (action == PhotoAction.delete) {
      setState(() => _imageUrl = null);
      return;
    }
    try {
      final String? path = await storage.pickAndSave(
        userId: adminId,
        kind: PhotoKind.product,
        source: action == PhotoAction.camera
            ? PhotoSource.camera
            : PhotoSource.gallery,
      );
      if (path != null && mounted) setState(() => _imageUrl = path);
    } on Exception catch (error) {
      debugPrint('Не удалось выбрать фото товара: $error');
      if (mounted) {
        AppMessages.showError(context, 'Не удалось получить фото');
      }
    }
  }

  bool _isNutrition(ProductState catalog) => catalog.categories
      .any((c) => c.id == _categoryId && c.name.toLowerCase().contains('питани'));

  static double? _number(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.'));

  /// Пищевая ценность из полей формы; null — не спортпит или порция пуста.
  NutritionFacts? _nutrition(ProductState catalog) {
    if (!_isNutrition(catalog)) return null;
    final double? portion = _number(_portion);
    if (portion == null || portion <= 0) return null;
    return NutritionFacts(
      portion: portion,
      protein: _number(_protein) ?? 0,
      carbs: _number(_carbs) ?? 0,
      fat: _number(_fat) ?? 0,
      kcal: _number(_kcal) ?? 0,
      flavors: [
        for (final String f in _flavors.text.split(','))
          if (f.trim().isNotEmpty) f.trim(),
      ],
    );
  }

  /// Поле «граммы/ккал»: число от 0 до [max], для порции — обязательно.
  FormFieldValidator<String> _numberValidator(double max, {bool required = false}) =>
      (value) {
        final String text = (value ?? '').trim();
        if (text.isEmpty) return required ? 'Обязательно' : null;
        final double? v = double.tryParse(text.replaceAll(',', '.'));
        if (v == null || v < 0) return 'Число';
        if (v > max) return 'Не больше ${max.toInt()}';
        return null;
      };

  Widget _nutritionFields() {
    Widget field(String label, TextEditingController c, double max, {bool required = false}) =>
        Expanded(
          child: AppTextField(
            label: label,
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]'))],
            maxLength: 6,
            validator: _numberValidator(max, required: required),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Пищевая ценность на порцию', style: AppTextStyles.sectionTitle),
        const SizedBox(height: AppSizes.s),
        Row(children: [
          field('Порция, г', _portion, 500, required: true),
          const SizedBox(width: AppSizes.s),
          field('Калории, ккал', _kcal, 2000),
        ]),
        Row(children: [
          field('Белки, г', _protein, 500),
          const SizedBox(width: AppSizes.s),
          field('Углеводы, г', _carbs, 500),
          const SizedBox(width: AppSizes.s),
          field('Жиры, г', _fat, 500),
        ]),
        AppTextField(
          label: 'Вкусы',
          hint: 'Через запятую: шоколад, ваниль, без вкуса',
          controller: _flavors,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
        ),
        const Padding(
          padding: EdgeInsets.only(left: AppSizes.s, top: AppSizes.xxs),
          child: Text(
            'Покупатель увидит таблицу БЖУ и вкусы, заработает калькулятор '
            'белка. Автопроверка сверяет калории с БЖУ.',
            style: AppTextStyles.caption,
          ),
        ),
        const SizedBox(height: AppSizes.m),
      ],
    );
  }

  String? _nullIfEmpty(TextEditingController controller) {
    final String text = controller.text.trim();
    return text.isEmpty ? null : text;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      AppMessages.showWarning(context, 'Проверьте правильность заполнения полей');
      return;
    }
    final ProductRepository repository = context.read<ProductRepository>();
    final ProductState catalog = context.read<ProductState>();
    final NavigatorState navigator = Navigator.of(context);
    final PhotoTextScanner scanner = context.read<PhotoTextScanner>();
    setState(() => _isSaving = true);

    // Новое фото — читаем на нём текст (ник канала, ссылку в углу):
    // автопроверка смотрит и его.
    String? photoText = widget.product?.photoText;
    if (_imageUrl != widget.product?.imageUrl) {
      photoText = _imageUrl == null ? null : await scanner.scan(_imageUrl!);
    }

    // Размеры храним без пробелов: «S,M,L».
    final String sizes = _sizes.text
        .split(',')
        .map((size) => size.trim())
        .where((size) => size.isNotEmpty)
        .join(',');
    final Product draft = Product(
      id: widget.product?.id,
      name: _name.text.trim(),
      description: _nullIfEmpty(_description),
      price: double.parse(_price.text.trim()),
      categoryId: _categoryId!,
      sportId: _sportId!,
      size: sizes.isEmpty ? null : sizes,
      stock: int.parse(_stock.text.trim()),
      oldPrice: double.tryParse(_oldPrice.text.trim()),
      imageUrl: _imageUrl,
      // Дополнительные фото в форме не редактируются — сохраняем как были.
      gallery: widget.product?.gallery ?? const [],
      variants: widget.product?.variants ?? const [],
      brand: _nullIfEmpty(_brand),
      material: _nullIfEmpty(_material),
      composition: _nullIfEmpty(_composition),
      photoText: photoText,
      certificate: _nullIfEmpty(_certificate),
      diet: _diet.toList(),
      nutrition: _nutrition(catalog),
      rating: widget.product?.rating,
      reviewsCount: widget.product?.reviewsCount ?? 0,
      // Продавец и статус модерации при правке не меняются. Новый товар
      // продавца — его товар; новый товар администратора — магазина SPORT.
      sellerId: widget.product?.sellerId ?? widget.sellerId,
      isBlocked: widget.product?.isBlocked ?? false,
      blockReason: widget.product?.blockReason,
    );
    try {
      final int id;
      if (_isNew) {
        id = (await repository.createProduct(draft)).id!;
      } else {
        await repository.updateProduct(draft);
        id = draft.id!;
      }
      final Product? saved = await repository.getProductById(id);
      await catalog.init();
      if (!mounted) return;
      if (saved?.isPendingReview ?? false) {
        // Автопроверка нашла запрещённое — товар ждёт модератора.
        AppMessages.showWarning(
          context,
          'Товар отправлен на проверку: ${saved!.risk.first.label}. '
          'В каталоге он появится после решения модератора',
        );
        navigator.pop(true);
        return;
      }
      AppMessages.showSuccess(
        context,
        _isNew
            ? 'Товар добавлен! Он появится в каталоге через несколько секунд'
            : 'Изменения сохранены — в каталоге они обновятся через несколько секунд',
      );
      navigator.pop(true);
    } on AppException catch (error) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      AppMessages.showInfoDialog(context, title: 'Не сохранено', message: error.message);
    } on Exception catch (error) {
      debugPrint('Ошибка сохранения товара: $error');
      if (!mounted) return;
      setState(() => _isSaving = false);
      AppMessages.showError(context, 'Не удалось сохранить товар');
    }
  }

  Future<void> _delete() async {
    final ProductRepository repository = context.read<ProductRepository>();
    final ProductState catalog = context.read<ProductState>();
    final NavigatorState navigator = Navigator.of(context);
    final bool confirmed = await AppMessages.showConfirmDialog(
      context,
      title: 'Удалить товар?',
      message: '«${widget.product!.name}» исчезнет из каталога',
      confirmText: 'Удалить',
      isDestructive: true,
    );
    if (!confirmed) return;
    try {
      await repository.deleteProduct(widget.product!.id!);
      await catalog.init();
      if (!mounted) return;
      AppMessages.showSuccess(context, 'Товар удалён');
      navigator.pop(true);
    } on AppException catch (error) {
      if (!mounted) return;
      AppMessages.showInfoDialog(context, title: 'Не удалено', message: error.message);
    } on Exception {
      // Товар есть в заказах: история покупок должна сохраниться.
      if (!mounted) return;
      AppMessages.showInfoDialog(
        context,
        title: 'Товар нельзя удалить',
        message: 'Он есть в заказах покупателей. Чтобы снять товар '
            'с продажи, укажите остаток 0.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ProductState catalog = context.watch<ProductState>();
    return AppScaffold(
      title: _isNew ? 'Новый товар' : 'Редактирование товара',
      navTab: MainTab.profile,
      titleTrailing: _isNew
          ? null
          : IconButton(
              tooltip: 'Удалить товар',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline, color: AppColors.error),
            ),
      bottomAction: CustomButton(
        text: 'Сохранить',
        isLoading: _isSaving,
        onPressed: _save,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSizes.screenPadding),
          children: [
            Row(
              children: [
                ProductImage(imageUrl: _imageUrl, width: 96, height: 96),
                const SizedBox(width: AppSizes.l),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Фото товара', style: AppTextStyles.sectionTitle),
                      const Text(
                        'Светлый фон, товар целиком в кадре',
                        style: AppTextStyles.caption,
                      ),
                      const SizedBox(height: AppSizes.xs),
                      TextButton(
                        onPressed: _pickImage,
                        child: Text(
                          _imageUrl == null ? 'Добавить фото' : 'Заменить фото',
                          style: const TextStyle(color: AppColors.accent),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSizes.l),
            AppTextField(
              label: 'Название',
              controller: _name,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              validator: (value) => (value?.trim().length ?? 0) < 3
                  ? 'Введите название (от 3 символов)'
                  : null,
            ),
            const SizedBox(height: AppSizes.m),
            AppTextField(
              label: 'Описание',
              controller: _description,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: AppSizes.m),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AppTextField(
                    label: 'Цена, ₸',
                    controller: _price,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 8,
                    validator: (value) => Validators.intInRange(
                      value,
                      min: 1,
                      max: 99999999,
                      emptyMessage: 'Укажите цену',
                      rangeMessage: 'Цена должна быть больше 0',
                    ),
                  ),
                ),
                const SizedBox(width: AppSizes.m),
                Expanded(
                  child: AppTextField(
                    label: 'Остаток, шт.',
                    controller: _stock,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 5,
                    validator: (value) => Validators.intInRange(
                      value,
                      min: 0,
                      max: 99999,
                      emptyMessage: 'Укажите остаток',
                      rangeMessage: 'От 0 до 99 999',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSizes.m),
            AppTextField(
              label: 'Цена до скидки, ₸ (необязательно)',
              hint: 'Покупатель увидит её зачёркнутой и процент скидки',
              controller: _oldPrice,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 8,
              validator: (value) {
                final double? old = double.tryParse((value ?? '').trim());
                if (old == null) return null;
                final double? price = double.tryParse(_price.text.trim());
                if (price != null && old <= price) {
                  return 'Должна быть больше текущей цены';
                }
                // Скидка больше 90% — похоже на обман покупателей.
                if (price != null && price < old * 0.1) return 'Скидка не больше 90%';
                return null;
              },
            ),
            const SizedBox(height: AppSizes.m),
            AppDropdownField<int>(
              label: 'Вид спорта',
              hint: 'Выберите вид спорта',
              value: _sportId,
              items: [
                // «Для всех видов спорта» — первым: бутылки, рюкзаки,
                // спортивное питание подходят любому спорту.
                for (final Sport sport in [
                  ...catalog.productSports.where((s) => s.isUniversal),
                  ...catalog.sports,
                ])
                  DropdownMenuItem(value: sport.id, child: Text(sport.name)),
              ],
              validator: (value) => value == null ? 'Выберите вид спорта' : null,
              onChanged: (value) => setState(() => _sportId = value),
            ),
            const SizedBox(height: AppSizes.m),
            AppDropdownField<int>(
              label: 'Категория',
              hint: 'Выберите категорию',
              value: _categoryId,
              items: [
                for (final ProductCategory category in catalog.categories)
                  DropdownMenuItem(value: category.id, child: Text(category.name)),
              ],
              validator: (value) => value == null ? 'Выберите категорию' : null,
              onChanged: (value) => setState(() => _categoryId = value),
            ),
            const SizedBox(height: AppSizes.m),
            AppTextField(
              label: 'Размеры через запятую',
              hint: 'S, M, L или 38, 39, 40 — пусто, если без размера',
              controller: _sizes,
              maxLength: 60,
            ),
            const SizedBox(height: AppSizes.m),
            AppTextField(label: 'Бренд', controller: _brand, maxLength: 40),
            const SizedBox(height: AppSizes.m),
            AppTextField(label: 'Материал', controller: _material, maxLength: 60),
            const SizedBox(height: AppSizes.m),
            AppTextField(
              label: _isNutrition(catalog) ? 'Сертификат или декларация (обязательно)' : 'Сертификат или декларация',
              hint: 'Например: ЕАЭС N RU Д-RU.РА01.В.12345/26',
              controller: _certificate,
              maxLength: 80,
              // Спортивное питание без документа о соответствии продавать нельзя.
              validator: (v) => _isNutrition(catalog) && (v?.trim().length ?? 0) < 5
                  ? 'Для спортивного питания укажите номер сертификата или декларации'
                  : null,
            ),
            const SizedBox(height: AppSizes.m),
            if (_isNutrition(catalog)) _nutritionFields(),
            AppTextField(
              label: 'Состав',
              hint: 'Например: сывороточный белок 80%, какао, подсластитель',
              controller: _composition,
              maxLength: 500,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
            ),
            const Padding(
              padding: EdgeInsets.only(left: AppSizes.s, bottom: AppSizes.xs),
              child: Text(
                'Для спортивного питания — покупатели фильтруют по этим '
                'отметкам.',
                style: AppTextStyles.caption,
              ),
            ),
            Wrap(
              spacing: AppSizes.s,
              children: [
                for (final MapEntry<String, String> tag in DietTag.labels.entries)
                  FilterChip(
                    label: Text(tag.value),
                    selected: _diet.contains(tag.key),
                    onSelected: (on) => setState(() {
                      _diet = on ? {..._diet, tag.key} : ({..._diet}..remove(tag.key));
                    }),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
