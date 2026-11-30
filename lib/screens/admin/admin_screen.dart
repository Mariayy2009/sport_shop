import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_sizes.dart';
import '../../core/routes/app_routes.dart';
import '../../core/routes/main_tab.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_messages.dart';
import '../../core/utils/formatters.dart';
import '../../data/repositories/after_sale_repository.dart';
import '../../data/repositories/buyer_trust_repository.dart';
import '../../data/repositories/feedback_repository.dart';
import '../../data/repositories/moderation_repository.dart';
import '../../data/repositories/order_repository.dart';
import '../../data/repositories/product_repository.dart';
import '../../models/order.dart';
import '../../models/product.dart';
import '../../state/product_state.dart';
import '../../models/product_filter.dart';
import '../../services/moderation/content_checker.dart';
import '../../models/question.dart';
import '../../state/auth_state.dart';
import '../../state/order_state.dart';
import '../../widgets/app_card.dart';
import '../../widgets/law_report_sheet.dart';
import '../../widgets/order_manage_card.dart';
import '../../widgets/warning_sheet.dart';
import '../../widgets/app_scaffold.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/product_image.dart';
import '../../widgets/text_input_sheet.dart';

/// Панель администратора: товары, заказы и вопросы покупателей.
/// Доступна только пользователю с ролью admin.
class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key, this.embedded = false});

  /// Внутри нижней вкладки «Модерация» — без своей шапки и навигации.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    if (!context.watch<AuthState>().isAdmin) {
      return const AppScaffold(
        title: 'Панель администратора',
        navTab: MainTab.profile,
        body: EmptyState(
          icon: Icons.lock_outline,
          title: 'Нет доступа',
          message: 'Раздел доступен только администратору магазина',
        ),
      );
    }
    final Widget content = Column(
      children: [
        Material(
          color: AppColors.surface,
          child: TabBar(
            labelColor: AppColors.textPrimary,
            unselectedLabelColor: AppColors.textSecondary,
            indicatorColor: AppColors.accent,
            labelStyle:
                AppTextStyles.body.copyWith(fontWeight: FontWeight.w700),
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: 'Проверка'),
              Tab(text: 'Товары'),
              Tab(text: 'Заказы'),
              Tab(text: 'Вопросы'),
              Tab(text: 'Жалобы'),
              Tab(text: 'Журнал'),
            ],
          ),
        ),
        const Expanded(
          child: TabBarView(
            children: [
              _ReviewTab(),
              _ProductsTab(),
              _OrdersTab(),
              _QuestionsTab(),
              _ComplaintsTab(),
              _ActionLogTab(),
            ],
          ),
        ),
      ],
    );
    return DefaultTabController(
      length: 6,
      child: embedded
          ? content
          : AppScaffold(
              title: 'Панель администратора',
              navTab: MainTab.profile,
              body: content,
            ),
    );
  }
}

// -----------------------------------------------------------------------------
// Автопроверка
// -----------------------------------------------------------------------------

/// Очередь автопроверки: товары, в которых сторож нашёл подозрительное.
/// Администратору не нужно читать каждое описание до конца — находки
/// показаны сразу, с куском текста вокруг.
class _ReviewTab extends StatefulWidget {
  const _ReviewTab();

  @override
  State<_ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<_ReviewTab> {
  late Future<(List<Product>, List<Product>)> _future = _load();
  bool _scanning = false;

  /// false — «Ждут решения», true — «Проверено».
  bool _showDone = false;

  Future<(List<Product>, List<Product>)> _load() async {
    final ModerationRepository moderation = context.read<ModerationRepository>();
    return (await moderation.reviewQueue(), await moderation.reviewedProducts());
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _blacklist(Product product) async {
    final ModerationRepository moderation = context.read<ModerationRepository>();
    final ProductState catalog = context.read<ProductState>();
    final bool sure = await AppMessages.showConfirmDialog(
      context,
      title: 'Чёрный список: «${product.sellerTitle}»',
      message: 'Для явной запрещёнки (наркотики, оружие, допинг). Все товары '
          'магазина снимаются, магазин закрывается без апелляции, открыть '
          'новый с тем же email или ИИН/БИН будет нельзя.',
      confirmText: 'В чёрный список',
      isDestructive: true,
    );
    if (!sure || !mounted) return;
    await moderation.blacklistSeller(product.sellerId!,
        'Запрещённый товар «${product.name}»: ${product.risk.map((r) => r.label).join(', ')}');
    if (!mounted) return;
    AppMessages.showSuccess(context, 'Магазин «${product.sellerTitle}» в чёрном списке');
    _reload();
    unawaited(catalog.loadProducts());
  }

  Future<void> _rescan() async {
    final ModerationRepository moderation = context.read<ModerationRepository>();
    final ProductState catalog = context.read<ProductState>();
    setState(() => _scanning = true);
    final int queued = await moderation.rescanCatalog();
    if (!mounted) return;
    setState(() => _scanning = false);
    AppMessages.showInfo(
      context,
      queued == 0
          ? 'Весь каталог проверен — подозрительного нет'
          : 'Каталог проверен: на проверке $queued',
    );
    _reload();
    unawaited(catalog.loadProducts());
  }

  Future<void> _approve(Product product) async {
    final ModerationRepository moderation = context.read<ModerationRepository>();
    final ProductState catalog = context.read<ProductState>();
    await moderation.approveProduct(product);
    if (!mounted) return;
    AppMessages.showSuccess(context, 'Товар одобрен и остаётся в каталоге');
    _reload();
    unawaited(catalog.loadProducts());
  }

  Future<void> _block(Product product) async {
    final ModerationRepository moderation = context.read<ModerationRepository>();
    final ProductState catalog = context.read<ProductState>();
    final (WarningReason, String?)? result = await WarningSheet.show(
      context,
      title: 'Снять «${product.name}» с продажи',
      buttonText: 'Снять с продажи',
    );
    if (result == null) return;
    await moderation.blockProduct(
      product,
      result.$1,
      text: result.$2 ?? product.risk.map((r) => r.label).join(', '),
    );
    if (!mounted) return;
    AppMessages.showSuccess(context, 'Товар снят, продавец получил предупреждение');
    _reload();
    unawaited(catalog.loadProducts());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(List<Product>, List<Product>)>(
      future: _future,
      builder: (context, snapshot) {
        final (List<Product> queue, List<Product> done) =
            snapshot.data ?? (const <Product>[], const <Product>[]);
        return ListView(
          padding: const EdgeInsets.all(AppSizes.screenPadding),
          children: [
            const Text(
              'Каждый товар продавца проверяется автоматически при сохранении: '
              'запрещённые слова (даже через пробелы, латиницей или в самом '
              'конце описания), контакты для сделок вне магазина, «наркотические» '
              'эмодзи, странная цена. Явное скрывается из каталога до вашего '
              'решения, сомнительное остаётся в продаже, но попадает сюда.',
              style: AppTextStyles.caption,
            ),
            const SizedBox(height: AppSizes.s),
            OutlinedButton.icon(
              onPressed: _scanning ? null : _rescan,
              icon: _scanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.manage_search),
              label: const Text('Проверить весь каталог'),
            ),
            const SizedBox(height: AppSizes.m),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text('Ждут решения (${queue.length})')),
                ButtonSegment(value: true, label: Text('Проверено (${done.length})')),
              ],
              selected: {_showDone},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _showDone = v.first),
            ),
            const SizedBox(height: AppSizes.m),
            if (snapshot.connectionState != ConnectionState.done)
              const Center(child: CircularProgressIndicator())
            else if (_showDone)
              if (done.isEmpty)
                const EmptyState(
                  icon: Icons.history,
                  title: 'Решений пока нет',
                  message: 'Здесь будут товары, по которым вы нажали «Всё в порядке» '
                      'или «Снять с продажи»',
                )
              else
                for (final Product product in done)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSizes.s),
                    child: _DecisionCard(
                      product: product,
                      onOpen: () => Navigator.of(context)
                          .pushNamed(AppRoutes.product, arguments: product.id),
                    ),
                  )
            else if (queue.isEmpty)
              const EmptyState(
                icon: Icons.verified_user_outlined,
                title: 'Подозрительных товаров нет',
                message: 'Сюда попадут товары, в которых автопроверка что-то нашла',
              )
            else
              for (final Product product in queue)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSizes.s),
                  child: _ReviewCard(
                    product: product,
                    onOpen: () => Navigator.of(context)
                        .pushNamed(AppRoutes.product, arguments: product.id),
                    onApprove: () => _approve(product),
                    onBlock: () => _block(product),
                    onBlacklist: product.sellerId != null && product.isPendingReview
                        ? () => _blacklist(product)
                        : null,
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.product,
    required this.onOpen,
    required this.onApprove,
    required this.onBlock,
    this.onBlacklist,
  });

  final Product product;
  final VoidCallback onOpen;
  final VoidCallback onApprove;
  final VoidCallback onBlock;

  /// Только для явной запрещёнки (товар уже скрыт автопроверкой).
  final VoidCallback? onBlacklist;

  @override
  Widget build(BuildContext context) {
    final bool hidden = product.isPendingReview;
    return AppCard(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ProductImage(
                imageUrl: product.imageUrl,
                width: 44,
                height: 44,
                borderRadius: AppSizes.radiusS,
              ),
              const SizedBox(width: AppSizes.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: AppTextStyles.body.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${Formatters.price(product.price)} · ${product.sellerTitle}',
                      style: AppTextStyles.caption,
                    ),
                  ],
                ),
              ),
              Text(
                hidden ? 'Заморожен до проверки' : 'В продаже',
                style: AppTextStyles.caption.copyWith(
                  color: hidden ? AppColors.error : const Color(0xFFB45F06),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSizes.s),
          for (final RiskReason reason in product.risk)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSizes.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '⚠ ${reason.label}',
                    style: AppTextStyles.bodySecondary.copyWith(
                      color: AppColors.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(reason.fragment, style: AppTextStyles.caption),
                ],
              ),
            ),
          Wrap(
            spacing: AppSizes.xs,
            children: [
              TextButton.icon(
                onPressed: onApprove,
                icon: const Icon(Icons.check, size: 18, color: AppColors.success),
                label: const Text('Всё в порядке'),
              ),
              TextButton.icon(
                onPressed: onBlock,
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                icon: const Icon(Icons.block, size: 18),
                label: const Text('Снять с продажи'),
              ),
              if (onBlacklist != null)
                TextButton.icon(
                  onPressed: onBlacklist,
                  style: TextButton.styleFrom(foregroundColor: AppColors.error),
                  icon: const Icon(Icons.gpp_bad_outlined, size: 18),
                  label: const Text('Продавца в чёрный список'),
                ),
              if (product.sellerId != null)
                TextButton.icon(
                  onPressed: () => LawReportSheet.show(
                    context,
                    sellerId: product.sellerId!,
                    productId: product.id,
                  ),
                  icon: const Icon(Icons.local_police_outlined, size: 18),
                  label: const Text('Материалы для полиции'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Товар, по которому уже есть решение: что выбрали, кто и когда.
class _DecisionCard extends StatelessWidget {
  const _DecisionCard({required this.product, required this.onOpen});

  final Product product;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final (String label, IconData icon, Color color) = switch (product.decision) {
      'approved' => ('Всё в порядке — оставлен в продаже', Icons.check_circle, AppColors.success),
      'blocked' => ('Снят с продажи', Icons.block, AppColors.error),
      _ => ('Возвращён в продажу', Icons.restore, AppColors.accent),
    };
    final DateTime? at = product.decidedAt;
    return AppCard(
      onTap: onOpen,
      child: Row(
        children: [
          ProductImage(
            imageUrl: product.imageUrl,
            width: 44,
            height: 44,
            borderRadius: AppSizes.radiusS,
          ),
          const SizedBox(width: AppSizes.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(product.name,
                    style: AppTextStyles.body.copyWith(fontWeight: FontWeight.w700)),
                Row(
                  children: [
                    Icon(icon, size: 16, color: color),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(label,
                          style: AppTextStyles.caption
                              .copyWith(color: color, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                Text(
                  '${(product.decidedBy?.isEmpty ?? true) ? 'Система' : product.decidedBy}'
                  '${at == null ? '' : ' · ${Formatters.date(at)} '
                      '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}'}'
                  ' · ${product.sellerTitle}',
                  style: AppTextStyles.caption,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Товары
// -----------------------------------------------------------------------------

class _ProductsTab extends StatefulWidget {
  const _ProductsTab();

  @override
  State<_ProductsTab> createState() => _ProductsTabState();
}

class _ProductsTabState extends State<_ProductsTab>
    with AutomaticKeepAliveClientMixin {
  late Future<List<Product>> _future = _load();
  String _query = '';

  @override
  bool get wantKeepAlive => true;

  // Администратор видит и снятые с продажи товары.
  Future<List<Product>> _load() => context
      .read<ProductRepository>()
      .getProducts(const ProductFilter(includeBlocked: true));

  void _reload() => setState(() => _future = _load());

  Future<void> _block(Product product) async {
    final ModerationRepository moderation =
        context.read<ModerationRepository>();
    final (WarningReason, String?)? result = await WarningSheet.show(
      context,
      title: 'Снять «${product.name}» с продажи',
      buttonText: 'Снять с продажи',
    );
    if (result == null) return;
    final ProductState catalog = context.read<ProductState>();
    await moderation.blockProduct(product, result.$1, text: result.$2);
    if (!mounted) return;
    AppMessages.showSuccess(
      context,
      product.sellerId == null
          ? 'Товар снят с продажи. Из каталога покупателей он пропадёт '
              'в течение минуты'
          : 'Товар снят, продавец получил предупреждение. Из каталога '
              'покупателей он пропадёт в течение минуты',
    );
    _reload();
    // Каталог «Товары» обновляем сразу, не дожидаясь перезапуска.
    unawaited(catalog.loadProducts());
  }

  Future<void> _unblock(Product product) async {
    final ProductState catalog = context.read<ProductState>();
    await context.read<ModerationRepository>().unblockProduct(product.id!);
    if (!mounted) return;
    AppMessages.showSuccess(
      context,
      'Товар снова в продаже — в каталоге появится в течение минуты',
    );
    _reload();
    unawaited(catalog.loadProducts());
  }

  Future<void> _warn(Product product) async {
    final ModerationRepository moderation =
        context.read<ModerationRepository>();
    final (WarningReason, String?)? result = await WarningSheet.show(
      context,
      title: 'Предупреждение продавцу «${product.sellerName}»',
      buttonText: 'Отправить предупреждение',
    );
    if (result == null) return;
    await moderation.warnSeller(
      sellerId: product.sellerId!,
      productId: product.id,
      reason: result.$1,
      text: result.$2,
    );
    if (!mounted) return;
    AppMessages.showSuccess(context, 'Предупреждение отправлено продавцу');
  }

  /// Администратор товары не создаёт и не правит — это работа продавцов
  /// (в том числе магазина SPORT). Он открывает карточку, как её видит
  /// покупатель, и решает: оставить, снять с продажи или предупредить.
  Future<void> _open(Product product) async {
    await Navigator.of(context).pushNamed(AppRoutes.product, arguments: product.id);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<List<Product>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final String query = _query.toLowerCase();
        final List<Product> products = (snapshot.data ?? const [])
            .where((product) => product.name.toLowerCase().contains(query))
            .toList();
        return ListView(
          padding: const EdgeInsets.all(AppSizes.screenPadding),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (value) => setState(() => _query = value.trim()),
                    style: AppTextStyles.body,
                    decoration: InputDecoration(
                      hintText: 'Найти товар',
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.surface,
                      border: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(AppSizes.radiusPill),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSizes.m),
            Text(
              'Товаров: ${products.length}',
              style: AppTextStyles.caption,
            ),
            const SizedBox(height: AppSizes.s),
            for (final Product product in products)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSizes.s),
                child: AppCard(
                  padding: const EdgeInsets.all(AppSizes.s),
                  onTap: () => _open(product),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          ProductImage(
                            imageUrl: product.imageUrl,
                            width: 52,
                            height: 52,
                            borderRadius: AppSizes.radiusS,
                          ),
                          const SizedBox(width: AppSizes.m),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  product.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.body
                                      .copyWith(fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  '${Formatters.price(product.price)} · '
                                  'Продавец: ${product.sellerTitle}',
                                  style: AppTextStyles.caption,
                                ),
                                if (product.isBlocked)
                                  Text(
                                    'Снят с продажи: ${product.blockReason ?? ''}',
                                    style: AppTextStyles.caption.copyWith(
                                      color: AppColors.error,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            product.isAvailable
                                ? '${product.stock} шт.'
                                : 'Нет',
                            style: AppTextStyles.bodySecondary.copyWith(
                              fontWeight: FontWeight.w600,
                              color: product.stock == 0
                                  ? AppColors.error
                                  : product.stock <= 5
                                      ? AppColors.statusInTransitText
                                      : AppColors.success,
                            ),
                          ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                      // Модерация — сразу видна, без скрытых меню.
                      Wrap(
                        spacing: AppSizes.xs,
                        children: [
                          TextButton.icon(
                            onPressed: () => product.isBlocked
                                ? _unblock(product)
                                : _block(product),
                            icon: Icon(
                              product.isBlocked ? Icons.undo : Icons.block,
                              size: 18,
                              color: product.isBlocked
                                  ? AppColors.success
                                  : AppColors.error,
                            ),
                            label: Text(
                              product.isBlocked
                                  ? 'Вернуть в продажу'
                                  : 'Снять с продажи',
                              style: AppTextStyles.caption.copyWith(
                                fontWeight: FontWeight.w700,
                                color: product.isBlocked
                                    ? AppColors.success
                                    : AppColors.error,
                              ),
                            ),
                          ),
                          if (product.sellerId != null)
                            TextButton.icon(
                              onPressed: () => _warn(product),
                              icon: const Icon(Icons.report_outlined, size: 18),
                              label: Text(
                                'Предупредить продавца',
                                style: AppTextStyles.caption
                                    .copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Заказы
// -----------------------------------------------------------------------------

class _OrdersTab extends StatefulWidget {
  const _OrdersTab();

  @override
  State<_OrdersTab> createState() => _OrdersTabState();
}

class _OrdersTabState extends State<_OrdersTab>
    with AutomaticKeepAliveClientMixin {
  late Future<List<Order>> _future = _load();

  @override
  bool get wantKeepAlive => true;

  Future<List<Order>> _load() => context.read<OrderRepository>().getAllOrders();

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<List<Order>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final List<Order> orders = snapshot.data ?? const [];
        if (orders.isEmpty) {
          return const EmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'Заказов пока нет',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(AppSizes.screenPadding),
          itemCount: orders.length,
          separatorBuilder: (context, index) =>
              const SizedBox(height: AppSizes.s),
          itemBuilder: (context, index) => OrderManageCard(
            order: orders[index],
            // Заказы ведут продавцы (и магазин SPORT в своём кабинете);
            // администратор видит их, чтобы разбирать жалобы.
            readOnly: true,
            onChanged: () async {
              // Если это заказ самого администратора — обновим и его историю.
              await context.read<OrderState>().load();
              if (mounted) setState(() => _future = _load());
            },
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Вопросы
// -----------------------------------------------------------------------------

class _QuestionsTab extends StatefulWidget {
  const _QuestionsTab();

  @override
  State<_QuestionsTab> createState() => _QuestionsTabState();
}

class _QuestionsTabState extends State<_QuestionsTab>
    with AutomaticKeepAliveClientMixin {
  late Future<List<Question>> _future = _load();

  @override
  bool get wantKeepAlive => true;

  Future<List<Question>> _load() =>
      context.read<FeedbackRepository>().getAllQuestions();

  Future<void> _answer(Question question) async {
    final FeedbackRepository repository = context.read<FeedbackRepository>();
    final String? text = await TextInputSheet.show(
      context,
      title: 'Ответ магазина',
      subtitle: question.text,
      hint: 'Ответ увидят все покупатели',
      buttonText: 'Опубликовать ответ',
      maxLength: 500,
      initialText: question.answer ?? '',
    );
    if (text == null) return;
    await repository.answerQuestion(question.id!, text);
    if (mounted) setState(() => _future = _load());
  }

  Future<void> _delete(Question question) async {
    final FeedbackRepository repository = context.read<FeedbackRepository>();
    final bool confirmed = await AppMessages.showConfirmDialog(
      context,
      title: 'Удалить вопрос?',
      message: 'Вопрос и ответ на него исчезнут из карточки товара',
      confirmText: 'Удалить',
      isDestructive: true,
    );
    if (!confirmed) return;
    await repository.deleteQuestion(question.id!);
    if (mounted) setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<List<Question>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final List<Question> questions = snapshot.data ?? const [];
        if (questions.isEmpty) {
          return const EmptyState(
            icon: Icons.help_outline,
            title: 'Вопросов пока нет',
            message: 'Вопросы покупателей о товарах появятся здесь',
          );
        }
        final int waiting =
            questions.where((question) => !question.isAnswered).length;
        return ListView(
          padding: const EdgeInsets.all(AppSizes.screenPadding),
          children: [
            Text(
              waiting == 0 ? 'Все вопросы с ответом' : 'Ждут ответа: $waiting',
              style: AppTextStyles.caption,
            ),
            const SizedBox(height: AppSizes.s),
            for (final Question question in questions)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSizes.s),
                child: AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${question.productName ?? 'Товар'} · '
                        '${question.authorName ?? 'Покупатель'} · '
                        '${Formatters.date(question.createdAt)}',
                        style: AppTextStyles.caption,
                      ),
                      const SizedBox(height: AppSizes.xxs),
                      Text(
                        question.text,
                        style: AppTextStyles.body
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (question.isAnswered) ...[
                        const SizedBox(height: AppSizes.xs),
                        Text(question.answer!,
                            style: AppTextStyles.bodySecondary),
                      ],
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => _answer(question),
                            child: Text(
                              question.isAnswered
                                  ? 'Изменить ответ'
                                  : 'Ответить',
                              style: const TextStyle(color: AppColors.accent),
                            ),
                          ),
                          const SizedBox(width: AppSizes.l),
                          TextButton(
                            onPressed: () => _delete(question),
                            child: const Text(
                              'Удалить',
                              style: TextStyle(color: AppColors.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Жалобы и журнал
// -----------------------------------------------------------------------------

/// Жалобы покупателей. Две жалобы ставят товар в «Проверку», четыре —
/// скрывают товар продавца до решения.
class _ComplaintsTab extends StatefulWidget {
  const _ComplaintsTab();

  @override
  State<_ComplaintsTab> createState() => _ComplaintsTabState();
}

class _ComplaintsTabState extends State<_ComplaintsTab> {
  late Future<(List<Complaint>, List<BuyerComplaint>)> _future = _load();

  /// false — жалобы покупателей на товары, true — продавцов на покупателей.
  bool _buyers = false;

  Future<(List<Complaint>, List<BuyerComplaint>)> _load() async => (
        await context.read<AfterSaleRepository>().complaints(),
        await context.read<BuyerTrust>().complaints(),
      );

  Future<void> _dismiss(BuyerComplaint c) async {
    final BuyerTrust trust = context.read<BuyerTrust>();
    final bool sure = await AppMessages.showConfirmDialog(
      context,
      title: 'Отклонить жалобу?',
      message: 'Жалоба «${c.shopName}» на ${c.buyerName} перестанет снижать '
          'рейтинг покупателя.',
      confirmText: 'Отклонить',
    );
    if (!sure) return;
    await trust.dismiss(c.id);
    if (!mounted) return;
    AppMessages.showSuccess(context, 'Жалоба отклонена, рейтинг пересчитан');
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(List<Complaint>, List<BuyerComplaint>)>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final (List<Complaint> complaints, List<BuyerComplaint> buyers) =
            snapshot.data ?? (const <Complaint>[], const <BuyerComplaint>[]);
        return ListView(
          padding: const EdgeInsets.all(AppSizes.screenPadding),
          children: [
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text('На товары (${complaints.length})')),
                ButtonSegment(
                    value: true,
                    label: Text('На покупателей (${buyers.where((c) => c.isActive).length})')),
              ],
              selected: {_buyers},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _buyers = v.first),
            ),
            const SizedBox(height: AppSizes.m),
            if (!_buyers && complaints.isEmpty)
              const EmptyState(
                icon: Icons.flag_outlined,
                title: 'Жалоб нет',
                message: 'Покупатель жалуется кнопкой «Пожаловаться» в карточке товара',
              ),
            if (_buyers && buyers.isEmpty)
              const EmptyState(
                icon: Icons.person_off_outlined,
                title: 'Жалоб на покупателей нет',
                message: 'Продавец жалуется на покупателя из заявки на возврат или отзыва',
              ),
            if (!_buyers)
              for (final Complaint c in complaints)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSizes.s),
                  child: AppCard(
                    onTap: () => Navigator.of(context)
                        .pushNamed(AppRoutes.product, arguments: c.productId),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${c.productName ?? 'Товар'} · ${Formatters.date(c.createdAt)}',
                          style: AppTextStyles.caption,
                        ),
                        const SizedBox(height: AppSizes.xxs),
                        Text(c.reason,
                            style: AppTextStyles.body.copyWith(
                                fontWeight: FontWeight.w700, color: AppColors.error)),
                        if (c.text != null) Text(c.text!, style: AppTextStyles.body),
                        Text('От: ${c.authorName ?? 'покупатель'}',
                            style: AppTextStyles.caption),
                      ],
                    ),
                  ),
                )
            else
              for (final BuyerComplaint c in buyers)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSizes.s),
                  child: AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '«${c.shopName ?? 'Продавец'}» → ${c.buyerName ?? 'покупатель'} · '
                          '${Formatters.date(c.createdAt)}',
                          style: AppTextStyles.caption,
                        ),
                        const SizedBox(height: AppSizes.xxs),
                        Text(c.reason,
                            style: AppTextStyles.body.copyWith(fontWeight: FontWeight.w700)),
                        if (c.text != null) Text(c.text!, style: AppTextStyles.body),
                        if (c.isActive)
                          TextButton.icon(
                            onPressed: () => _dismiss(c),
                            icon: const Icon(Icons.undo, size: 18),
                            label: const Text('Отклонить — жалоба несправедлива'),
                          )
                        else
                          const Text('Отклонена администратором',
                              style: AppTextStyles.caption),
                      ],
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

/// Журнал действий: кто и когда снял товар, заморозил магазин,
/// ответил на апелляцию.
class _ActionLogTab extends StatefulWidget {
  const _ActionLogTab();

  @override
  State<_ActionLogTab> createState() => _ActionLogTabState();
}

class _ActionLogTabState extends State<_ActionLogTab> {
  late Future<List<AdminAction>> _future = _load();

  Future<List<AdminAction>> _load() =>
      context.read<ModerationRepository>().actionLog();

  static String _time(DateTime t) =>
      '${Formatters.date(t)} ${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        final Future<List<AdminAction>> next = _load();
        setState(() => _future = next);
        await next;
      },
      child: FutureBuilder<List<AdminAction>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final List<AdminAction> actions = snapshot.data ?? const [];
          if (actions.isEmpty) {
            return ListView(
              children: const [
                EmptyState(
                  icon: Icons.history,
                  title: 'Журнал пуст',
                  message: 'Здесь появятся действия администраторов: снятие '
                      'товаров, заморозка магазинов, ответы на апелляции',
                ),
              ],
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(AppSizes.screenPadding),
            itemCount: actions.length,
            separatorBuilder: (context, index) => const Divider(height: AppSizes.m),
            itemBuilder: (context, index) {
              final AdminAction a = actions[index];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_time(a.createdAt)} · ${a.adminName ?? 'Система'}',
                    style: AppTextStyles.caption,
                  ),
                  const SizedBox(height: AppSizes.xxs),
                  Text('${a.action}: ${a.target}',
                      style: AppTextStyles.body.copyWith(fontWeight: FontWeight.w600)),
                  if (a.details != null)
                    Text(a.details!, style: AppTextStyles.bodySecondary),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
