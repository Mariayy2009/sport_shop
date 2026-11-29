import '../../models/question.dart';
import '../../models/review.dart';

/// Контракт работы с отзывами и вопросами о товарах.
abstract class FeedbackRepository {
  Future<List<Review>> getReviews(int productId);

  /// Отзывы пользователя: id товара → отзыв.
  Future<Map<int, Review>> getReviewsByUser(int userId);

  /// Отзывы о товарах магазина: продавца [sellerId] или, если null,
  /// самого магазина SPORT. Новые — первыми.
  Future<List<Review>> getShopReviews(int? sellerId, {int limit = 30});

  /// Средняя оценка и число отзывов магазина.
  Future<(double?, int)> shopRating(int? sellerId);

  /// Пользователь получил этот товар (есть доставленный заказ).
  Future<bool> hasPurchased(int userId, int productId);

  /// Сохраняет отзыв (повторный заменяет прежний) и пересчитывает
  /// рейтинг товара как среднюю оценку.
  Future<void> saveReview(Review review);

  Future<void> deleteReview(int userId, int productId);

  /// Ответ продавца на отзыв; автор отзыва получает уведомление.
  Future<void> replyToReview(int reviewId, String reply);

  Future<List<Question>> getQuestions(int productId);

  /// Все вопросы для администратора: сначала без ответа.
  Future<List<Question>> getAllQuestions();

  /// Вопросы о товарах продавца — он на них отвечает.
  Future<List<Question>> getQuestionsForSeller(int sellerId);

  Future<void> askQuestion(Question question);

  Future<void> answerQuestion(int questionId, String answer);

  Future<void> deleteQuestion(int questionId);
}
