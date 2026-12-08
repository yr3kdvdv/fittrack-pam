import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/auth_session.dart';

/// Вход и регистрация на сервере L5. Форма L3 проверяет формат полей
/// локально, сервер — учётную запись. После успеха роутер сам уводит
/// с этого экрана: он слушает AuthSession.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

/// Простая проверка вида «что-то@что-то.что-то» без пробелов. Полный формат
/// адреса (RFC 5322) сложен, а существование адреса проверит только сервер.
final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// E-mail обязателен и похож на адрес; пробелы по краям не считаются.
String? validateLoginEmail(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Введите e-mail';
  if (!_emailPattern.hasMatch(text)) {
    return 'Введите e-mail в формате name@example.com';
  }
  return null;
}

/// Минимальная длина пароля по заданию L3.
const minPasswordLength = 6;

/// Пароль не обрезается: пробел — тоже символ пароля.
String? validateLoginPassword(String? value) {
  final text = value ?? '';
  if (text.isEmpty) return 'Введите пароль';
  if (text.length < minPasswordLength) {
    return 'Пароль должен быть не короче $minPasswordLength символов';
  }
  return null;
}

/// Имя нужно только при регистрации: сервер хранит его и отдаёт в GET /me.
const maxNameLength = 80;

String? validateRegisterName(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Введите имя';
  if (text.length > maxNameLength) {
    return 'Имя должно быть не длиннее $maxNameLength символов';
  }
  return null;
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  /// После первой неудачной попытки ошибки обновляются сразу при исправлении.
  bool _submitted = false;

  /// false — вход, true — регистрация. Поля e-mail и пароль общие.
  bool _registering = false;

  /// Запрос в пути: кнопка выключена, повторное нажатие или Enter не
  /// отправят второй запрос.
  bool _busy = false;

  /// Русское сообщение сервера/сети о последней попытке.
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_formKey.currentState!.validate()) {
      setState(() => _submitted = true);
      return;
    }
    final session = context.read<AuthSession>();
    session.clearNotice();
    setState(() {
      _busy = true;
      _error = null;
    });
    // E-mail без пробелов по краям; пароль отправляется как введён.
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final error = _registering
        ? await session.register(
            name: _nameController.text.trim(),
            email: email,
            password: password,
          )
        : await session.login(email: email, password: password);
    // При успехе роутер уже уводит с экрана, State может быть уничтожен.
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  void _toggleMode() {
    if (_busy) return;
    // reset убирает ошибки под полями прежнего режима, но заодно чистит
    // текст полей; введённые e-mail и пароль возвращаем.
    final email = _emailController.text;
    final password = _passwordController.text;
    _formKey.currentState?.reset();
    _emailController.text = email;
    _passwordController.text = password;
    setState(() {
      _registering = !_registering;
      _error = null;
      _submitted = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // Почему пользователь снова здесь (например, сервер отверг токен).
    final notice = context.select<AuthSession, String?>((s) => s.notice);
    final message = _error ?? notice;

    return Scaffold(
      body: SafeArea(
        child: Center(
          // Прокрутка нужна, чтобы клавиатура на узком экране не вызывала overflow.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                autovalidateMode: _submitted
                    ? AutovalidateMode.always
                    : AutovalidateMode.disabled,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CircleAvatar(
                      radius: 40,
                      backgroundColor: colorScheme.primaryContainer,
                      child: Icon(
                        Icons.fitness_center,
                        size: 40,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'FitTrack',
                      textAlign: TextAlign.center,
                      style: textTheme.headlineMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Дневник тренировок всегда под рукой',
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 32),
                    if (_registering) ...[
                      TextFormField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Имя',
                          errorMaxLines: 2,
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: validateRegisterName,
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      // next переводит фокус на пароль.
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'E-mail',
                        hintText: 'name@example.com',
                        errorMaxLines: 2,
                        prefixIcon: Icon(Icons.alternate_email),
                      ),
                      validator: validateLoginEmail,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: true,
                      // done на клавиатуре отправляет форму, как кнопка «Войти».
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _submit(),
                      decoration: const InputDecoration(
                        labelText: 'Пароль',
                        errorMaxLines: 2,
                        prefixIcon: Icon(Icons.lock_outline),
                      ),
                      validator: validateLoginPassword,
                    ),
                    if (message != null) ...[
                      const SizedBox(height: 16),
                      // liveRegion: TalkBack зачитывает ошибку сразу.
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          textAlign: TextAlign.center,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_registering ? 'Зарегистрироваться' : 'Войти'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy ? null : _toggleMode,
                      child: Text(
                        _registering
                            ? 'Уже есть аккаунт? Войти'
                            : 'Нет аккаунта? Зарегистрируйтесь',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
