/// The ticket has to open at a door with no signal.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/domain/json.dart';
import 'package:mila/features/events/data/supabase_events_repository.dart';
import 'package:supabase/supabase.dart';

import '../../support/app.dart';
import '../../support/json.dart';

final class _Server {
  bool online = true;
  Json reserved = eventJson();

  Future<http.Response> handle(http.Request request) async {
    if (!online) throw http.ClientException('no network', request.url);
    final Object? body = switch (request.url.pathSegments.last) {
      'list_events' => {
        'upcoming': [
          {...eventJson(), 'my_rsvp': null},
        ],
        'past': <Object>[],
      },
      'get_event' => {...eventJson(), 'my_rsvp': null},
      _ => reserved,
    };
    return http.Response(
      jsonEncode(body),
      200,
      request: request,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<(SupabaseEventsRepository, _Server)> _repository() async {
  final server = _Server();
  final bus = ErrorBus();
  final client = SupabaseClient(
    'http://server.test',
    'publishable',
    httpClient: MockClient(server.handle),
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
  );
  addTearDown(client.dispose);
  addTearDown(bus.close);
  final cache = memoryCache();
  await cache.bindUser(userId);
  return (SupabaseEventsRepository(Rpc(client, bus), cache), server);
}

void main() {
  test('a ticket just reserved opens with no connection', () async {
    final (events, server) = await _repository();
    await events.events();
    await events.event(eventId);
    await events.rsvp(eventId, going: true);

    server.online = false;
    expect((await events.event(eventId)).myRsvp?.ticketCode, 'ABCD1234');
    final list = await events.events();
    expect(list.upcoming.single.myRsvp?.ticketCode, 'ABCD1234');
  });

  test('an event only seen in the list opens with no connection', () async {
    final (events, server) = await _repository();
    await events.events();

    server.online = false;
    expect((await events.event(eventId)).title, 'Board games');
    await expectLater(events.event('unknown'), throwsA(isA<NetworkError>()));
  });
}
