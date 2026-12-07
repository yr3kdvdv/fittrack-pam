/// Строгое чтение JSON-ответов. Любое расхождение с контрактом —
/// FormatException, которую repository превращает в «непонятный ответ».
/// Так приложение не падает с TypeError на неожиданной форме данных и не
/// использует общий catch.
library;

Map<String, Object?> readObject(Object? value, [String what = 'ответ']) {
  if (value is Map<String, Object?>) return value;
  throw FormatException('$what: ожидался JSON-объект');
}

int readInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  throw FormatException('$key: ожидалось целое число');
}

String readString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is String) return value;
  throw FormatException('$key: ожидалась строка');
}

List<Object?> readList(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is List<Object?>) return value;
  throw FormatException('$key: ожидался массив');
}

List<String> readStringList(Map<String, Object?> json, String key) => [
  for (final item in readList(json, key))
    if (item is String) item else throw FormatException('$key: не строка'),
];

List<int> readIntList(Map<String, Object?> json, String key) => [
  for (final item in readList(json, key))
    if (item is int) item else throw FormatException('$key: не число'),
];
