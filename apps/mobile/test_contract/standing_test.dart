/// What holds introductions back, a selfie asked for later, and what cancelling
/// a date would cost, against the local stack.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/domain/standing.dart';
import 'package:mila/domain/verification.dart';
import 'package:mila/features/intros/data/supabase_standing_repository.dart';
import 'package:mila/features/verification/data/supabase_verification_repository.dart';

import 'dates_pair.dart';
import 'support/stack.dart';

/// A 16x20 JPEG, as small as the server takes.
final Uint8List _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4p'
  'LSwzOko+MzZGNywtQFdBRkxOUlNSMj5aYVpQYEpRUk//2wBDAQ4ODhMREyYVFSZPNS01T09PT09P'
  'T09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT0//wAARCAAUABADASIA'
  'AhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQA'
  'AAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3'
  'ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWm'
  'p6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEA'
  'AwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSEx'
  'BhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElK'
  'U1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3'
  'uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDLooor'
  'kOoKKKKAP//Z',
);

void main() {
  group('standing', skip: noStack, () {
    late Pair pair;
    late SupabaseStandingRepository standing;
    setUp(() async {
      pair = await Pair.create();
      standing = SupabaseStandingRepository(pair.asha.rpc);
    });
    tearDown(() => pair.remove());

    test('nothing holds a member back to begin with', () async {
      final now = await standing.standing();
      expect(now.pausedUntil, isNull);
      expect(now.newSelfie, isNull);
      expect(now.matchingAges, isNull);
    });

    test('a date with no agreed time costs nothing to cancel', () async {
      final warning = await standing.cancelWarning(pair.dateId);
      expect(warning.counts, isFalse);
      await expectLater(
        standing.cancelWarning(newId()),
        throwsA(isA<RuleError>().having((e) => e.code, 'code', 'not_found')),
      );
    });

    test('a selfie asked for is read, sent and then waiting', () async {
      final asked = DateTime.now().toUtc().add(const Duration(days: 7));
      await asAdmin(
        (admin) => admin.from('selfie_checks').insert({
          'user_id': pair.asha.id,
          'reason': 'did_not_match',
          'due_by': asked.toIso8601String(),
        }),
      );
      final before = (await standing.standing()).newSelfie!;
      // Who said what is not told.
      expect(before.reason, NewSelfieReason.check);
      expect(before.waiting, isFalse);
      expect(before.held, isFalse);

      final step = await SupabaseVerificationRepository(pair.asha.rpc)
          .submitSelfie(ref: before.id, jpeg: _jpeg, idempotencyKey: newId());
      expect(step, VerificationStep.call);
      expect((await standing.standing()).newSelfie!.waiting, isTrue);
    });
  });
}
