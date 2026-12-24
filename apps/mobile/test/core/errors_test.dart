import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mila/core/errors.dart';
import 'package:mila/core/retry.dart';
import 'package:mila/core/rpc.dart';
import 'package:supabase/supabase.dart';

String _describe(AppError error) =>
    '${error.runtimeType}:${error.code}:${error.retryable}';

void main() {
  final cases = <(Object, String)>[
    (
      const PostgrestException(message: 'slot_taken', code: 'P0001'),
      'RuleError:slot_taken:false',
    ),
    (
      const PostgrestException(message: 'not_signed_in', code: 'P0001'),
      'SignedOutError:not_signed_in:false',
    ),
    (
      const PostgrestException(message: 'JWT expired', code: 'PGRST301'),
      'SignedOutError:not_signed_in:false',
    ),
    (
      const PostgrestException(message: 'no function', code: 'PGRST202'),
      'ServerError:server_outdated:false',
    ),
    (
      const PostgrestException(message: 'protected_field', code: '42501'),
      'RuleError:protected_field:false',
    ),
    (
      const PostgrestException(message: 'permission denied', code: '42501'),
      'ServerError:forbidden:false',
    ),
    (
      const PostgrestException(message: 'check violated', code: '23514'),
      'RuleError:invalid_value:false',
    ),
    (
      const PostgrestException(message: 'boom', code: 'XX000'),
      'ServerError:server:true',
    ),
    (
      const FunctionException(
        status: 409,
        details: {
          'error': {'code': 'slot_taken', 'message': 'Gone.'},
        },
      ),
      'RuleError:slot_taken:false',
    ),
    (
      const FunctionException(
        status: 502,
        details: {
          'error': {'code': 'provider_down', 'retryable': true},
        },
      ),
      'RuleError:provider_down:true',
    ),
    (
      const FunctionException(
        status: 500,
        details: {
          'error': {'code': 'server'},
        },
      ),
      'ServerError:server:true',
    ),
    (
      const FunctionException(status: 401),
      'SignedOutError:not_signed_in:false',
    ),
    (const FunctionException(status: 429), 'RuleError:rate_limited:true'),
    (const FunctionException(status: 404), 'ServerError:server:false'),
    (const FunctionException(status: 0), 'NetworkError:network:true'),
    (
      const AuthException('expired', statusCode: '403', code: 'otp_expired'),
      'RuleError:otp_expired:false',
    ),
    (
      const AuthException('Too many wrong codes.', statusCode: '429'),
      'RuleError:rate_limited:true',
    ),
    (
      const AuthException(
        'For security purposes, you can only request this after 13 seconds.',
        statusCode: '429',
        code: 'over_sms_send_rate_limit',
      ),
      'RuleError:code_cooldown:true',
    ),
    (
      const AuthException('sms_failed', statusCode: '422'),
      'RuleError:sms_failed:true',
    ),
    (AuthSessionMissingException(), 'SignedOutError:not_signed_in:false'),
    (AuthRetryableFetchException(), 'NetworkError:network:true'),
    (
      AuthRetryableFetchException(message: 'sms_failed', statusCode: '500'),
      'RuleError:sms_failed:true',
    ),
    (
      const StorageException('too big', statusCode: '413'),
      'RuleError:too_large:false',
    ),
    (
      const StorageException('down', statusCode: '503'),
      'ServerError:server:true',
    ),
    (TimeoutException('slow'), 'NetworkError:network:true'),
    (http.ClientException('offline'), 'NetworkError:network:true'),
    (const FormatException('html'), 'ServerError:bad_response:false'),
    (TypeError(), 'ServerError:bad_response:false'),
    (const RuleError('code_used'), 'RuleError:code_used:false'),
  ];

  test('server errors become app errors', () {
    for (final (thrown, expected) in cases) {
      expect(_describe(mapError(thrown)), expected, reason: '$thrown');
    }
  });

  test('a rule keeps the sentence and the fields the server sent', () {
    final database = mapError(
      const PostgrestException(
        message: 'incomplete',
        code: 'P0001',
        details: 'Finish your profile first.',
        hint: '["photos","prompts"]',
      ),
    );
    expect(
      database,
      isA<RuleError>()
          .having((e) => e.message, 'message', 'Finish your profile first.')
          .having((e) => e.fields, 'fields', ['photos', 'prompts']),
    );
    final function = mapError(
      const FunctionException(
        status: 422,
        details: {
          'error': {
            'code': 'incomplete',
            'message': 'Add a photo.',
            'fields': ['photos'],
          },
        },
      ),
    );
    expect((function as RuleError).fields, ['photos']);
  });

  test('only passing failures are retried, three times', () {
    expect(
      [for (var i = 0; i < 4; i++) providerRetry(i, const NetworkError())],
      const [
        Duration(seconds: 1),
        Duration(seconds: 2),
        Duration(seconds: 4),
        null,
      ],
    );
    expect(providerRetry(0, const ServerError()), isNotNull);
    expect(providerRetry(0, const ServerError(retryable: false)), isNull);
    expect(providerRetry(0, const RuleError('slot_taken')), isNull);
    expect(providerRetry(0, StateError('bug')), isNull);
  });
}
