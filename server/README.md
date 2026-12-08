# FitTrack backend — Dart + Shelf + SQLite

Локальный REST-сервер учебного проекта FitTrack (курс PAM, тема T2,
лабораторная L5). Язык сервера — Dart, как и у приложения.

## Происхождение

Основа — эталонный порт «Dart + Shelf» backend-шаблона курса PAM, версия
`1.0.0` из `pubspec.yaml`. Получен из архива `dart.zip` комплекта
«PAM - BackEnd (project example)», который предоставил преподаватель
(SHA-256 архива `fa629da1ff8b8bd7e6d0aa379f88710f95e758953d1805e1d9b5f48b7000da66`).
Шаблон взят без изменений: README, манифест, lock, `analysis_options.yaml`,
`.gitignore`, `bin/` и `lib/`; затем на нём сделаны правки FitTrack (ниже).

Исходный README ссылался на `openapi.yaml`, корневые README шаблона и
каталог `conformance/` из полного комплекта. В полученных архивах этих
файлов нет, поэтому ссылки удалены. Официальные OpenAPI и conformance
отсутствуют, их статус — NOT RUN (не запускались и не имитировались); вместо него есть собственная HTTP-проверка темы
(ниже), которая не претендует на официальный статус.

Файлы шаблона `auth.dart`, `notes.dart`, `files.dart` не менялись.
FitTrack добавил `exercise_seed.dart`, `exercises.dart`,
`workout_sessions.dart`, таблицы в `db.dart`, один код ошибки в
`errors.dart` и маршруты в `bin/server.dart`.

## Запуск

Нужен Dart 3.5+ (проверено на Dart 3.13.4, macOS). Из корня репозитория:

```sh
cd server
dart pub get
dart run
```

Сервер слушает `http://localhost:8080` на всех IPv4-интерфейсах.
`app.db` (SQLite) и `uploads/` создаются в текущем каталоге при первом
запуске и в Git не попадают. Чистая база: остановить сервер, удалить
`app.db`, запустить снова.

- `PORT` — порт (по умолчанию 8080): `PORT=8081 dart run`.
- `JWT_SECRET` — ключ подписи токенов. Значение по умолчанию
  `dev-secret-change-me` годится только для лабораторной. Смена ключа
  делает все выданные токены недействительными (401).
- Адрес для приложения: эмулятор Android — `http://10.0.2.2:8080`
  (псевдоним localhost хоста), Flutter на macOS/iOS-симуляторе —
  `http://localhost:8080`.
- Windows: `package:sqlite3` нужна `sqlite3.dll` в PATH или рядом с
  исполняемым файлом (macOS/Linux используют системную библиотеку).

## Проверки

```sh
cd server
dart analyze
dart test
```

`dart test` запускает настоящий процесс `bin/server.dart` во временном
каталоге на свободном порту localhost и проверяет по HTTP: базовый
контракт шаблона (выборочно), каталог, дневник, изоляцию пользователей,
сохранность после перезапуска и 401 после смены `JWT_SECRET`.
Та же проверка вручную против уже запущенного сервера:

```sh
dart run tool/fittrack_probe.dart http://127.0.0.1:8080
```

Скрипт создаёт пользователей со случайными данными и не печатает токены
и пароли.

## Контракт

Все защищённые маршруты требуют `Authorization: Bearer <JWT>`; без
действующего токена — 401. Ошибки имеют общий вид
`{"error": {"code": "…", "message": "…"}}`; коды: `VALIDATION_ERROR` (400),
`UNAUTHORIZED` (401), `NOT_FOUND` (404), `EMAIL_TAKEN` и
`EXERCISE_IN_USE` (409). `DELETE` отвечает 204 без тела. Списки отвечают
`{items, page, limit, total}`; параметры `page` (от 1), `limit` (1–100,
по умолчанию 20) и `search` (подстрока).

### Шаблон (без изменений)

| Маршрут | Ответ |
|---|---|
| `GET /health` | 200 `{"status":"ok"}` |
| `POST /auth/register` `{email, password, name}` | 201 `{token, user:{id,email,name}}`; 400; 409 `EMAIL_TAKEN` |
| `POST /auth/login` `{email, password}` | 200 `{token, user}`; 401 |
| `GET /me` | 200 `{id, email, name}` |
| `GET/POST /notes`, `GET/PUT/DELETE /notes/{id}` | пример CRUD шаблона |
| `POST /files` (multipart), `GET /files/{id}` | загрузка до 5 МБ, скачивание |

JWT — HS256 на `package:crypto`, срок 7 дней, `sub` = id пользователя.
Пароли — PBKDF2-HMAC-SHA256, 100 000 итераций, случайная соль.
`GET /files/{id}` отдаёт `Content-Disposition: attachment` и
`Content-Security-Policy: default-src 'none'; sandbox`, чтобы загруженный
HTML/SVG не исполнялся в браузере на origin API.

### Упражнения — общий каталог

```json
{"id": 1, "name": "Приседания со штангой на спине", "muscleGroup": "Ноги",
 "description": "…", "imageUrl": "/media/exercises/back-squat.jpg",
 "technique": ["Положите гриф на верх трапеций…", "…"]}
```

| Маршрут | Ответ |
|---|---|
| `GET /exercises?page&limit&search` | 200 список по id; `search` по названию, группе и описанию |
| `GET /exercises/{id}` | 200; 404 |
| `POST /exercises` | 201; 400 |
| `PUT /exercises/{id}` | 200; 400; 404 |
| `DELETE /exercises/{id}` | 204; 404; 409 `EXERCISE_IN_USE` |

Тело POST/PUT: `name` и `muscleGroup` — непустые строки; `description`,
`imageUrl` — строки (по умолчанию пустые); `technique` — массив непустых
строк (по умолчанию пустой). PUT заменяет упражнение целиком. Каталог один
на всех пользователей (нет `user_id`): изменять его может любой вошедший
пользователь — упрощение лабораторной. Приложение каталог только читает.

При первом создании таблицы в неё записываются десять упражнений с
техникой — тот же каталог, что был в приложении на L4. Повторный запуск
seed не повторяет. Упражнение, которое входит хотя бы в одну тренировку
(любого пользователя), не удаляется: 409 `EXERCISE_IN_USE`, связи в
дневниках остаются целыми.

### Тренировки — личный дневник

```json
{"id": 5, "userId": 2, "date": "2026-10-17", "exerciseIds": [5, 1],
 "durationMin": 50, "notes": "Подтягивания 4×8"}
```

| Маршрут | Ответ |
|---|---|
| `GET /workout-sessions?page&limit&search` | 200 только свои; сначала новые (`date`, затем `id` по убыванию) |
| `GET /workout-sessions/{id}` | 200; 404 для отсутствующей и чужой |
| `POST /workout-sessions` | 201; 400 |
| `PUT /workout-sessions/{id}` | 200; 400; 404 для чужой |
| `DELETE /workout-sessions/{id}` | 204; 404 для чужой |

`id` и `userId` выдаёт сервер; значения из тела игнорируются. Правила
повторяют форму приложения: `date` — существующий календарный день
`YYYY-MM-DD`; `durationMin` — целое число больше 0; `exerciseIds` —
непустой массив id существующих упражнений без повторов, порядок
сохраняется; `notes` — необязательная строка, пробелы по краям обрезаются.
`search` без учёта регистра (включая кириллицу) ищет в заметке и в
названиях упражнений тренировки.

### Схема SQLite

```
users(id, email UNIQUE, password_hash, name, created_at)          — шаблон
notes(id, user_id → users, title, content, created_at)            — шаблон
files(id, user_id → users, name, mime_type, size, path, created_at) — шаблон
exercises(id, name, muscle_group, description, image_url,
          technique JSON-массив, created_at)
workout_sessions(id, user_id → users, date, duration_min, notes, created_at)
workout_session_exercises(session_id → workout_sessions ON DELETE CASCADE,
                          exercise_id → exercises, position,
                          PRIMARY KEY (session_id, exercise_id))
```

Включён `PRAGMA foreign_keys = ON`. Поиск без учёта регистра использует
функцию `ci_contains`, зарегистрированную на Dart в `db.dart`: встроенный
`LIKE` SQLite не сравнивает кириллицу без учёта регистра.

## Структура

```
bin/server.dart          — запуск: env, маршруты, middleware (CORS, лог)
lib/db.dart              — схема SQLite, seed каталога, ci_contains
lib/auth.dart            — register/login/me, PBKDF2, JWT (шаблон)
lib/notes.dart           — пример CRUD шаблона
lib/files.dart           — multipart-загрузка и скачивание (шаблон)
lib/errors.dart          — формат ошибок и JSON-помощники
lib/exercise_seed.dart   — начальный каталог FitTrack
lib/exercises.dart       — каталог упражнений
lib/workout_sessions.dart — дневник тренировок
tool/fittrack_probe.dart — HTTP-проверка темы
test/                    — запуск probe на отдельном процессе сервера
```

Значения по умолчанию (открытый CORS, учебный секрет JWT, лимит 5 МБ)
предназначены для лабораторной, а не для production.
