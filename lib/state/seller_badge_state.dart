import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/repositories/after_sale_repository.dart';
import '../data/repositories/feedback_repository.dart';
import '../data/repositories/moderation_repository.dart';
import '../models/question.dart';

/// Кружочки-уведомления продавца: новые предупреждения администратора
/// (в том числе о снятом с продажи товаре) и вопросы без ответа.
/// Показываются на вкладке «Кабинет» и на вкладках внутри кабинета.
class SellerBadgeState extends ChangeNotifier {
  SellerBadgeState(this._moderation, this._feedback, [this._afterSale]);

  final ModerationRepository _moderation;
  final FeedbackRepository _feedback;
  final AfterSaleRepository? _afterSale;
  int _returns = 0;

  /// Заявки на возврат, которые продавец ещё не рассмотрел.
  int get returns => _returns;

  int? _sellerId;
  int _warnings = 0;
  int _questions = 0;
  SellerStatus _status = SellerStatus.active;
  String? _statusReason;
  bool _legalComplete = true;
  Timer? _timer;

  /// Непрочитанные предупреждения.
  int get warnings => _warnings;

  /// Вопросы покупателей, на которые продавец ещё не ответил.
  int get questions => _questions;

  int get total => _warnings + _questions + _returns;

  /// Магазин работает, заморожен или удалён администратором.
  SellerStatus get status => _status;
  String? get statusReason => _statusReason;

  /// Данные продавца (ИИН/БИН, адрес…) заполнены и правила приняты —
  /// без этого выставлять товары нельзя.
  bool get legalComplete => _legalComplete;

  /// Вход продавца — начинаем проверять; покупатель или выход — сброс.
  Future<void> setSeller(int? sellerId) async {
    _timer?.cancel();
    _timer = null;
    _sellerId = sellerId;
    if (sellerId == null) {
      _status = SellerStatus.active;
      _statusReason = null;
      _set(0, 0, 0);
      return;
    }
    // Администратор может снять товар в любой момент — проверяем
    // раз в полминуты (запрос к своей базе, это быстро).
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    await refresh();
  }

  Future<void> refresh() async {
    final int? sellerId = _sellerId;
    if (sellerId == null) return;
    try {
      final int warnings = await _moderation.unreadCount(sellerId);
      final List<Question> questions =
          await _feedback.getQuestionsForSeller(sellerId);
      final (SellerStatus status, String? reason) = await _moderation.statusOf(sellerId);
      final bool legal = (await _moderation.legalOf(sellerId)).complete;
      final int returns = await _afterSale?.pendingReturnsCount(sellerId) ?? 0;
      if (_sellerId != sellerId) return;
      if (status != _status || reason != _statusReason || legal != _legalComplete) {
        _status = status;
        _statusReason = reason;
        _legalComplete = legal;
        notifyListeners();
      }
      _set(warnings, questions.where((q) => q.answer == null).length, returns);
    } on Exception catch (error) {
      debugPrint('Не удалось обновить уведомления продавца: $error');
    }
  }

  void _set(int warnings, int questions, int returns) {
    if (warnings == _warnings && questions == _questions && returns == _returns) return;
    _warnings = warnings;
    _questions = questions;
    _returns = returns;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
