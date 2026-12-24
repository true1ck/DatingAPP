/// The only place that calls `rpc()` and `functions.invoke()`, and the only
/// place that knows the server's error shapes (api.md 1.3).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/supabase.dart';
import 'package:supabase/supabase.dart';

final errorBusProvider = Provider<ErrorBus>((ref) {
  final bus = ErrorBus();
  ref.onDispose(bus.close);
  return bus;
});

final rpcProvider = Provider<Rpc>(
  (ref) => Rpc(
    ref.watch(supabaseProvider),
    ref.watch(errorBusProvider),
    onReachable: ({required reachable}) =>
        ref.read(connectivityProvider.notifier).report(reachable: reachable),
  ),
);

/// Server calls with a timeout, error mapping, one refresh-and-retry for an
/// expired token, and a note of whether the server could be reached. Logs carry
/// the function name and the error code, nothing else.
final class Rpc {
  new(this.client, this._errors, {this.onReachable});

  static const _readTimeout = Duration(seconds: 15);
  static const _functionTimeout = Duration(seconds: 30);

  /// For tables, storage and auth, through [run].
  final SupabaseClient client;
  final ErrorBus _errors;
  final void Function({required bool reachable})? onReachable;

  /// The signed-in member, for queries of their own rows.
  String get userId =>
      client.auth.currentUser?.id ?? (throw const SignedOutError());

  /// A database function. `void` functions answer with null.
  ///
  /// Pass [optional] for one that only a single screen needs: a server without
  /// it then fails that screen, not the whole app.
  Future<T> call<T>(
    String name, {
    required T Function(Object? data) parse,
    Map<String, Object?>? params,
    Duration timeout = _readTimeout,
    bool optional = false,
  }) => run(
    name,
    () async => parse(await client.rpc<Object?>(name, params: params)),
    timeout: timeout,
    optional: optional,
  );

  /// A database function whose answer is not needed.
  Future<void> command(
    String name, [
    Map<String, Object?>? params,
    bool optional = false,
  ]) => call<void>(name, params: params, parse: (_) {}, optional: optional);

  /// An Edge Function. With [file], [fields] go with it as multipart form data;
  /// otherwise [body] is sent as JSON.
  Future<T> invoke<T>(
    String name, {
    required T Function(Object? data) parse,
    Map<String, Object?>? body,
    Map<String, String>? fields,
    http.MultipartFile Function()? file,
    String? idempotencyKey,
    Duration timeout = _functionTimeout,
  }) => run(name, () async {
    final response = await client.functions.invoke(
      name,
      headers: {'Idempotency-Key': ?idempotencyKey},
      body: file == null ? body ?? const <String, Object?>{} : fields,
      // A multipart file is a one-shot stream, so build it for each attempt.
      files: file == null ? null : [file()],
    );
    return parse(response.data);
  }, timeout: timeout);

  /// Runs one server operation. Table, storage and auth calls use it too.
  Future<T> run<T>(
    String name,
    Future<T> Function() operation, {
    Duration timeout = _readTimeout,
    bool optional = false,
  }) async {
    try {
      T value;
      try {
        value = await operation().timeout(timeout);
      } on Object catch (error) {
        if (!_expiredToken(error) || !await _refresh()) rethrow;
        value = await operation().timeout(timeout);
      }
      onReachable?.call(reachable: true);
      return value;
    } on Object catch (error, stack) {
      final mapped = mapError(error);
      onReachable?.call(reachable: mapped is! NetworkError);
      logError('$name failed', mapped.code);
      if (!optional || mapped.code != 'server_outdated') _errors.add(mapped);
      Error.throwWithStackTrace(mapped, stack);
    }
  }

  Future<bool> _refresh() async {
    try {
      await client.auth.refreshSession();
      return true;
    } on Object catch (error) {
      logError('refresh failed', mapError(error).code);
      return false;
    }
  }

  static bool _expiredToken(Object error) => switch (error) {
    PostgrestException(:final code) =>
      code == 'PGRST301' || code == 'PGRST303' || code == '401',
    FunctionException(:final status) => status == 401,
    _ => false,
  };
}

/// Turns anything the client libraries throw into an [AppError].
AppError mapError(Object error) => switch (error) {
  AppError() => error,
  PostgrestException() => _database(error),
  FunctionException() => _function(error),
  AuthException() => _auth(error),
  StorageException() => _storage(error),
  TimeoutException() || http.ClientException() => const NetworkError(),
  // The answer did not have the shape api.md promises.
  TypeError() || FormatException() => const ServerError(
    retryable: false,
    code: 'bad_response',
  ),
  _ => const NetworkError(),
};

AppError _database(PostgrestException error) {
  switch (error.code) {
    case 'P0001':
      if (error.message == 'not_signed_in') return const SignedOutError();
      return RuleError(
        error.message,
        message: error.details?.toString() ?? '',
        fields: _fields(error.hint),
      );
    case 'PGRST202':
      // The app calls a function this server does not have.
      return const ServerError(retryable: false, code: 'server_outdated');
    case 'PGRST301' || 'PGRST303' || '401':
      return const SignedOutError();
    case '42501':
      if (error.message == 'protected_field') {
        return const RuleError('protected_field');
      }
      return const ServerError(retryable: false, code: 'forbidden');
    case '23514':
      return const RuleError('invalid_value');
    default:
      return const ServerError();
  }
}

// `hint` is a JSON string holding a list of field names.
List<String> _fields(String? hint) {
  if (hint == null || !hint.startsWith('[')) return const [];
  try {
    return [
      for (final field in jsonDecode(hint) as List<Object?>)
        if (field is String) field,
    ];
  } on FormatException {
    return const [];
  }
}

AppError _function(FunctionException error) {
  if (error.status == 0) return const NetworkError();
  if (error.status == 401) return const SignedOutError();
  final body = switch (error.details) {
    {'error': final Map<Object?, Object?> body} => body,
    _ => null,
  };
  final code = body?['code'];
  if (body != null && code is String && code != 'server') {
    if (code == 'not_signed_in') return const SignedOutError();
    final fields = body['fields'];
    return RuleError(
      code,
      message: body['message'] as String? ?? '',
      fields: fields is List ? fields.whereType<String>().toList() : const [],
      retryable: body['retryable'] == true,
    );
  }
  if (error.status == 429) {
    return const RuleError('rate_limited', retryable: true);
  }
  return ServerError(retryable: error.status >= 500);
}

AppError _auth(AuthException error) {
  final status = int.tryParse(error.statusCode ?? '');
  if (error is AuthSessionMissingException) return const SignedOutError();
  if (error is AuthRetryableFetchException) {
    if (status == null) return const NetworkError();
    // The SMS hook reports a provider failure as a 500.
    return error.message.contains('sms_failed')
        ? const RuleError('sms_failed', retryable: true)
        : const ServerError();
  }
  // A code for this number went out moments ago. The words for it name the
  // seconds left, which would sit on the screen and never count down.
  if (status == 429 && error.message.startsWith('For security purposes')) {
    return const RuleError('code_cooldown', retryable: true);
  }
  // Messages from the server's own hooks are written for members.
  if (status == 429) {
    return RuleError('rate_limited', message: error.message, retryable: true);
  }
  if (error.code == 'otp_expired') return const RuleError('otp_expired');
  if (error.code == 'sms_send_failed' || error.message.contains('sms_failed')) {
    return const RuleError('sms_failed', retryable: true);
  }
  if (status == 401) return const SignedOutError();
  return RuleError(error.code ?? 'sign_in_failed', message: error.message);
}

AppError _storage(StorageException error) {
  final status = int.tryParse(error.statusCode ?? '') ?? 0;
  return switch (status) {
    401 => const SignedOutError(),
    403 => const RuleError('not_allowed'),
    404 => const RuleError('not_found'),
    409 => const RuleError('duplicate'),
    413 => const RuleError('too_large'),
    >= 500 => const ServerError(),
    _ => const ServerError(retryable: false),
  };
}
