/// The only errors repositories throw.
library;

import 'dart:async';

sealed class AppError implements Exception {
  const new();

  /// Stable machine code, such as `slot_taken` or `network`.
  String get code;

  /// Whether trying the same thing again can work.
  bool get retryable;

  @override
  String toString() => 'AppError($code)';
}

/// No connection, or no answer in time.
final class NetworkError extends AppError {
  const new();

  @override
  String get code => 'network';

  @override
  bool get retryable => true;
}

/// The session is gone. The app signs out.
final class SignedOutError extends AppError {
  const new();

  @override
  String get code => 'not_signed_in';

  @override
  bool get retryable => false;
}

/// A business rule said no. [message] is the server's sentence, safe to show.
final class RuleError extends AppError {
  const new(
    this.code, {
    this.message = '',
    this.fields = const [],
    this.retryable = false,
  });

  @override
  final String code;
  final String message;

  /// What is missing or wrong, for `incomplete`.
  final List<String> fields;

  @override
  final bool retryable;
}

/// The server, or a provider behind it, failed. Never show its text.
final class ServerError extends AppError {
  const new({this.retryable = true, this.code = 'server'});

  @override
  final bool retryable;

  @override
  final String code;
}

/// Errors the whole app reacts to (closed account, lost consent, stale step).
final class ErrorBus {
  final _errors = StreamController<AppError>.broadcast();

  Stream<AppError> get errors => _errors.stream;

  void add(AppError error) => _errors.add(error);

  Future<void> close() => _errors.close();
}

/// What a screen command returns, so the screen decides how to show a failure.
sealed class Result<T> {
  const new();

  /// Runs [action], turning an [AppError] into [Failed].
  static Future<Result<T>> guard<T>(Future<T> Function() action) async {
    try {
      return Ok(await action());
    } on AppError catch (error) {
      return Failed(error);
    }
  }
}

final class Ok<T> extends Result<T> {
  const new(this.value);

  final T value;
}

final class Failed<T> extends Result<T> {
  const new(this.error);

  final AppError error;
}
