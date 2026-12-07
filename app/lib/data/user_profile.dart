/// Профиль пользователя. id, имя и e-mail приходят из GET /me шаблона.
/// Возраст, рост, вес, цель и план сервер L5 не хранит: они null, и экран
/// их не выдумывает (данные демо-профиля L4 реальному аккаунту не
/// показываются).
class UserProfile {
  const UserProfile({
    required this.id,
    required this.fullName,
    required this.email,
    this.age,
    this.heightCm,
    this.weightKg,
    this.goal,
    this.weeklyTarget,
  });

  final String id;
  final String fullName;
  final String email;
  final int? age;
  final int? heightCm;
  final double? weightKg;
  final String? goal;

  /// Сколько тренировок в неделю пользователь планирует.
  final int? weeklyTarget;
}
