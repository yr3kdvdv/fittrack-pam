/// Адрес локального backend-а L5 и общий тайм-аут запросов.
library;

/// 10.0.2.2 — адрес компьютера-хоста изнутри эмулятора Android (localhost
/// эмулятора — сам эмулятор). Для телефона или другого порта адрес задаётся
/// при запуске: `flutter run --dart-define=API_BASE_URL=http://192.168.1.5:8080`.
const apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://10.0.2.2:8080',
);

/// Сколько ждать ответа, прежде чем показать ошибку и предложить повтор.
/// Применяется к каждому запросу целиком, включая чтение тела.
const apiTimeout = Duration(seconds: 10);
