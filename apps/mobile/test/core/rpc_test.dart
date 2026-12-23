import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:supabase/supabase.dart';

/// A client whose requests are answered by [handler].
({Rpc rpc, List<AppError> seen, List<bool> reachable}) _rpc(
  Future<http.Response> Function(http.Request request) handler,
) {
  final bus = ErrorBus();
  final seen = <AppError>[];
  final seenReachable = <bool>[];
  bus.errors.listen(seen.add);
  final client = SupabaseClient(
    'http://server.test',
    'publishable',
    httpClient: MockClient(handler),
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
  );
  addTearDown(client.dispose);
  addTearDown(bus.close);
  return (
    rpc: Rpc(
      client,
      bus,
      onReachable: ({required reachable}) => seenReachable.add(reachable),
    ),
    seen: seen,
    reachable: seenReachable,
  );
}

// PostgREST reads the request back off the response.
http.Response _json(http.Request request, Object? body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      request: request,
      headers: {'content-type': 'application/json'},
    );

void main() {
  test('calls the function with its parameters and parses', () async {
    late http.Request sent;
    final server = _rpc((request) async {
      sent = request;
      return _json(request, {'kind': 'invite'});
    });
    final kind = await server.rpc.call(
      'check_code',
      params: {'code': 'ABC'},
      parse: (data) => (data! as Map)['kind'],
    );
    expect(kind, 'invite');
    expect(sent.url.path, '/rest/v1/rpc/check_code');
    expect(jsonDecode(sent.body), {'code': 'ABC'});
    expect(server.reachable, [true]);
  });

  test('a refusal is thrown and announced to the app', () async {
    final server = _rpc(
      (request) async => _json(request, {
        'code': 'P0001',
        'message': 'account_closed',
        'details': 'This account is closed.',
      }, 400),
    );
    await expectLater(
      server.rpc.command('mark_drop_seen'),
      throwsA(isA<RuleError>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(server.seen.single.code, 'account_closed');
    // The server answered, so the member is not offline.
    expect(server.reachable, [true]);
  });

  test('no connection is a NetworkError and counts as offline', () async {
    final server = _rpc(
      (request) async => throw http.ClientException('unreachable'),
    );
    await expectLater(
      server.rpc.command('mark_drop_seen'),
      throwsA(isA<NetworkError>()),
    );
    expect(server.reachable, [false]);
  });

  test('an answer of the wrong shape is a server fault', () async {
    final server = _rpc((request) async => _json(request, ['not', 'a', 'map']));
    await expectLater(
      server.rpc.call(
        'get_onboarding',
        parse: (data) => data! as Map<String, Object?>,
      ),
      throwsA(isA<ServerError>().having((e) => e.code, 'code', 'bad_response')),
    );
  });

  test('a slow call gives up', () async {
    final server = _rpc(
      (request) => Future.delayed(
        const Duration(milliseconds: 200),
        () => _json(request, null),
      ),
    );
    await expectLater(
      server.rpc.call<void>(
        'get_dates',
        parse: (_) {},
        timeout: const Duration(milliseconds: 20),
      ),
      throwsA(isA<NetworkError>()),
    );
  });

  test('a function call sends JSON and its idempotency key', () async {
    late http.Request sent;
    final server = _rpc((request) async {
      sent = request;
      return _json(request, {'ok': true});
    });
    await server.rpc.invoke(
      'payments-create-order',
      body: {'date_id': 'd1'},
      idempotencyKey: 'key-1',
      parse: (_) {},
    );
    expect(sent.url.path, '/functions/v1/payments-create-order');
    expect(sent.headers['Idempotency-Key'], 'key-1');
    expect(jsonDecode(sent.body), {'date_id': 'd1'});
  });
}
